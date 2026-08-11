--[[
  wall_fd.lua

  Multi-layer finite-difference wall conduction model.

  Replaces therefeel.lua's single-lumped-node sol_air_temp_c/tau model with
  a real discretized transient heat conduction solve: the wall is split
  into N layers, and each layer only exchanges heat with its immediate
  neighbors per timestep (an explicit finite-difference scheme for the
  1D heat equation, dT/dt = alpha_diff * d^2T/dx^2).

  This is the same "locality" structure as sliding window attention --
  each node/layer only directly interacts with its immediate neighbors
  in a single step, and information from further away only propagates
  after multiple steps (multiple hours, in this case) through the chain
  of neighbor-to-neighbor exchanges. That's a genuinely more physically
  accurate picture of how heat actually moves through a real wall than
  a single lumped RC time constant (tau) -- real walls don't have one
  uniform internal temperature, they have a gradient from hot outside
  face to cooler inside face, and that gradient's SHAPE is what
  determines how fast heat actually reaches the inside surface.

  Reference: standard explicit finite-difference method for 1D transient
  conduction (e.g. Incropera & DeWitt, "Fundamentals of Heat and Mass
  Transfer", the standard textbook treatment of this exact numerical
  scheme -- not a novel derivation, this is textbook numerical heat
  transfer).

  STABILITY WARNING: explicit finite-difference schemes are only
  numerically stable if the Fourier number Fo = alpha_diff*dt/dx^2 stays
  below a critical threshold (0.5 for a simple 1D interior node). This
  module enforces that by auto-selecting dt (sub-stepping within each
  hour) rather than trusting the caller to pick a stable combination --
  an unstable timestep would produce oscillating, physically nonsensical
  temperatures, silently.
]]

local M = {}

-- ============================================================
-- Material properties (same values used in the original tau derivation
-- -- concrete/brick blend -- now used per-layer instead of collapsed
-- into one time constant)
-- ============================================================

M.materials = {
  concrete = { k = 1.4, rho = 2300, c = 880 },   -- W/(m*K), kg/m^3, J/(kg*K)
  brick    = { k = 0.8, rho = 1900, c = 840 },
  mortar   = { k = 0.84, rho = 2003, c = 880 },  -- cement mortar; k is a commonly-cited
                                                    -- reference value (real mixes vary >35%),
                                                    -- rho/c from a cement-mortar density/
                                                    -- specific-heat proxy (see handoff/HANDOFF.md
                                                    -- "mortar joints" investigation)
}

--[[
  blended_diffusivity(concrete_fraction, brick_fraction)

  Returns thermal diffusivity (m^2/s) for a weighted blend, using the
  same k/rho/c weighting approach as the original tau derivation.
]]
function M.blended_diffusivity(concrete_fraction, brick_fraction)
  concrete_fraction = concrete_fraction or 0.15
  brick_fraction = brick_fraction or 0.85

  local mats = M.materials
  local k = concrete_fraction * mats.concrete.k + brick_fraction * mats.brick.k
  local rho = concrete_fraction * mats.concrete.rho + brick_fraction * mats.brick.rho
  local c = concrete_fraction * mats.concrete.c + brick_fraction * mats.brick.c

  return k / (rho * c), k, rho, c
end

--[[
  parallel_path_effective_properties(mortar_joint_area_fraction)

  Isothermal-planes / parallel-path method for a real brick+mortar-joint
  composite wall -- distinct from blended_diffusivity's volumetric blend,
  which doesn't correspond to any actual masonry construction detail.
  Conductivity is AREA-weighted across the two parallel heat-flow paths
  (brick vs. mortar joint, each spanning the full wall thickness), since
  heat flowing through a real coursed wall takes whichever path it's in
  for the wall's full depth. Volumetric heat capacity (rho*c) is instead
  VOLUME-weighted, since thermal mass is additive regardless of flow-path
  geometry. mortar_joint_area_fraction is the fraction of the wall's FACE
  area occupied by mortar joints for typical standard coursing
  (~0.15-0.20 is a commonly-cited range), not a volumetric fraction.

  See handoff/HANDOFF.md task #2 -- this was checked as a candidate
  explanation for the model's decrement-factor gap vs. a real CIBSE
  reference wall. A back-of-envelope check (mortar k~0.84 vs. brick
  k~0.8, too similar to matter) suggested this alone likely wouldn't
  close the gap; implemented properly here to confirm/refute with a real
  periodic-steady-state run rather than leaving it as an estimate.
]]
function M.parallel_path_effective_properties(mortar_joint_area_fraction)
  mortar_joint_area_fraction = mortar_joint_area_fraction or 0.17 -- typical standard coursing
  local brick_fraction = 1 - mortar_joint_area_fraction
  local mats = M.materials

  local k_eff = mortar_joint_area_fraction * mats.mortar.k + brick_fraction * mats.brick.k
  local rho_c_eff = mortar_joint_area_fraction * (mats.mortar.rho * mats.mortar.c)
    + brick_fraction * (mats.brick.rho * mats.brick.c)
  local rho_eff = mortar_joint_area_fraction * mats.mortar.rho + brick_fraction * mats.brick.rho
  local c_eff = rho_c_eff / rho_eff

  return k_eff / rho_c_eff, k_eff, rho_eff, c_eff
end

-- ============================================================
-- Layer discretization and explicit finite-difference solve
-- ============================================================

--[[
  new_wall(thickness_m, n_layers, concrete_fraction, brick_fraction, initial_temp_c)

  Sets up a discretized wall: n_layers nodes evenly spaced across
  thickness_m, all initialized to initial_temp_c. Returns a wall state
  table to be passed into step() repeatedly.
]]
function M.new_wall(thickness_m, n_layers, concrete_fraction, brick_fraction, initial_temp_c)
  n_layers = n_layers or 8
  thickness_m = thickness_m or 0.23 -- 230mm / 9" standard wall, matches original derivation
  initial_temp_c = initial_temp_c or 28.0

  local alpha_diff, k, rho, c = M.blended_diffusivity(concrete_fraction, brick_fraction)

  local layers = {}
  for i = 1, n_layers do
    layers[i] = initial_temp_c
  end

  return {
    layers = layers,
    n_layers = n_layers,
    dx = thickness_m / n_layers,
    alpha_diff = alpha_diff,
    k = k, rho = rho, c = c,
  }
end

--[[
  step(wall, T_outside_forcing_c, T_inside_c, dt_seconds, h_outside, h_inside)

  Advances the wall state by dt_seconds using explicit finite-difference:
    - Layer 1 (outermost) exchanges with T_outside_forcing_c via a surface
      film coefficient h_outside (W/m^2/K)
    - Layer n (innermost) exchanges with T_inside_c (the room air) via
      h_inside
    - Interior layers only exchange with their immediate left/right
      neighbors (the locality structure) via pure conduction

  Auto-substeps internally to stay within the stability limit
  (Fourier number <= 0.5) regardless of what dt_seconds the caller
  requests -- this is what makes the explicit scheme safe to call with
  a full hour's dt without producing unstable oscillation.

  Returns nothing; mutates wall.layers in place, and also returns the
  innermost layer's temperature (what actually reaches the room) as a
  convenience.
]]
function M.step(wall, T_outside_forcing_c, T_inside_c, dt_seconds, h_outside, h_inside)
  h_outside = h_outside or 20.0 -- W/m^2/K, matches original surface_heat_transfer_h default
  h_inside = h_inside or 8.0    -- W/m^2/K, typical indoor still-air film coefficient

  local dx = wall.dx
  local alpha_diff = wall.alpha_diff
  local Bi_out = h_outside * dx / wall.k
  local Bi_in = h_inside * dx / wall.k

  -- Stability: Fo=alpha_diff*dt/dx^2 <= 0.5 is only the *interior*-node
  -- limit. Boundary nodes have an extra Fo*Bi term in their update (see
  -- below), which tightens the true bound to Fo <= 1/(1+Bi_out) and
  -- Fo <= 1/(1+Bi_in) respectively (Fo <= 1/(Bi_out+Bi_in) for the
  -- degenerate single-layer case, which has both terms and no interior
  -- conduction term at all). Ignoring this let the explicit scheme blow
  -- up silently at high film coefficients (h_outside=h_inside=200
  -- observed diverging to factor=-68411151) instead of auto-substepping
  -- further -- fixed 2026-08-11.
  local max_stable_fo = 0.5
  if wall.n_layers == 1 then
    max_stable_fo = math.min(max_stable_fo, 1.0 / (Bi_out + Bi_in))
  else
    max_stable_fo = math.min(max_stable_fo, 1.0 / (1.0 + Bi_out), 1.0 / (1.0 + Bi_in))
  end

  -- Auto-select a safe internal sub-timestep and substep count so the
  -- caller can pass a full hour (3600s) without needing to know about
  -- numerical stability at all.
  local max_stable_dt = max_stable_fo * dx * dx / alpha_diff
  local n_substeps = math.max(1, math.ceil(dt_seconds / max_stable_dt))
  local sub_dt = dt_seconds / n_substeps

  local Fo = alpha_diff * sub_dt / (dx * dx)

  for _substep = 1, n_substeps do
    local old = {}
    for i = 1, wall.n_layers do old[i] = wall.layers[i] end

    for i = 1, wall.n_layers do
      if wall.n_layers == 1 then
        -- degenerate single-layer wall: simultaneously outermost AND
        -- innermost -- both boundaries exchange directly with this one
        -- layer via their own film coefficients, no interior-neighbor
        -- conduction term at all (there's no neighbor). Previously fell
        -- through to the i==1 branch below, which used a plain
        -- unscaled Fo weight for the room side instead of the proper
        -- Fo*Bi_in film-coefficient term -- fixed 2026-08-11.
        wall.layers[i] = old[i] + Fo * Bi_out * (T_outside_forcing_c - old[i])
          + Fo * Bi_in * (T_inside_c - old[i])

      elseif i == 1 then
        -- outermost layer: conducts to layer 2 internally, exchanges
        -- with outside forcing temperature via surface film coefficient
        wall.layers[i] = old[i] + Fo * (old[2] - old[i]) + Fo * Bi_out * (T_outside_forcing_c - old[i])

      elseif i == wall.n_layers then
        -- innermost layer: conducts to layer n-1, exchanges with room air
        wall.layers[i] = old[i] + Fo * (old[i - 1] - old[i]) + Fo * Bi_in * (T_inside_c - old[i])

      else
        -- interior layer: ONLY exchanges with immediate left/right
        -- neighbors -- this is the locality/"sliding window" structure.
        -- No direct interaction with layers further away in one step.
        wall.layers[i] = old[i] + Fo * (old[i - 1] - 2 * old[i] + old[i + 1])
      end
    end
  end

  return wall.layers[wall.n_layers]
end

--[[
  simulate_room_temp_c(history, wall_params)

  Drop-in-ish replacement for therefeel.lua's lagged_room_temp_c, but
  using the multi-layer FD wall instead of a single lumped tau.

  history: same shape as before -- array of {ambient_c, irradiance_wm2},
           oldest first, one entry per hour
  wall_params: optional table -- {
     thickness_m, n_layers, concrete_fraction, brick_fraction,
     alpha (surface absorptivity), h_outside, h_inside,
     infiltration_time_constant_hours, worst_case (bool)
  }

  FIX (see handoff/HANDOFF.md live task #2): the original version called
  M.step() with the *previous* hour's T_room as the wall's inside boundary
  for the whole hour, then updated T_room afterward from the result -- a
  sequential/lagged coupling that produced a physically backwards layer
  profile on real oscillating data (verified broken on real Pekan history).
  This version resolves wall and room simultaneously within each hour via
  fixed-point iteration: re-run the wall step from a snapshot with an
  updated T_room guess until both the wall's innermost layer and T_room
  stop changing, instead of only ever seeing last hour's T_room.

  Returns final room air temperature (C), the wall object, and the number
  of fixed-point iterations used on the final hour (diagnostic).
]]
function M.simulate_room_temp_c(history, wall_params)
  assert(#history >= 2, "need at least 2 history points to simulate")
  wall_params = wall_params or {}

  local wall = M.new_wall(
    wall_params.thickness_m,
    wall_params.n_layers,
    wall_params.concrete_fraction,
    wall_params.brick_fraction,
    history[1].ambient_c
  )

  local alpha = wall_params.alpha or 0.55
  local h_outside = wall_params.h_outside or 20.0
  local h_inside = wall_params.h_inside or 8.0
  local tau_infil_hours = wall_params.infiltration_time_constant_hours or 4.0
  local worst_case = wall_params.worst_case or false

  local T_room = history[1].ambient_c
  local dt_seconds = 3600 -- one hour per history entry
  local room_dt_hours = dt_seconds / 3600

  local EPSILON_C = 1e-4
  local MAX_ITERS = 50
  local RELAXATION = 0.5 -- damped update on the guess, avoids oscillating past convergence

  local iters_used = 0

  for i = 1, #history do
    local sample = history[i]
    local T_room_prev = T_room

    -- sol-air forcing temperature at the outside face, same formula as
    -- therefeel.lua's sol_air_temp_c
    local T_forcing = sample.ambient_c + (alpha * sample.irradiance_wm2) / h_outside

    -- snapshot the wall's state at the start of this hour so each
    -- fixed-point trial restarts from the same point rather than
    -- accumulating multiple hours of physical time per iteration
    local wall_snapshot = {}
    for li = 1, wall.n_layers do wall_snapshot[li] = wall.layers[li] end

    local T_room_guess = T_room_prev
    local T_room_new = T_room_prev
    local T_inner_layer

    for iter = 1, MAX_ITERS do
      for li = 1, wall.n_layers do wall.layers[li] = wall_snapshot[li] end

      T_inner_layer = M.step(wall, T_forcing, T_room_guess, dt_seconds, h_outside, h_inside)

      local wall_pull = (room_dt_hours / 1.0) * (T_inner_layer - T_room_prev) * 0.5 -- damping
                                                                                       -- factor, room
                                                                                       -- air has its
                                                                                       -- own thermal
                                                                                       -- mass too
      local infil_pull = 0.0
      if not worst_case then
        infil_pull = (room_dt_hours / tau_infil_hours) * (sample.ambient_c - T_room_prev)
      end

      T_room_new = T_room_prev + wall_pull + infil_pull
      iters_used = iter

      if math.abs(T_room_new - T_room_guess) < EPSILON_C then
        break
      end

      T_room_guess = T_room_guess + RELAXATION * (T_room_new - T_room_guess)
    end

    -- leave the wall in the state consistent with the converged guess
    for li = 1, wall.n_layers do wall.layers[li] = wall_snapshot[li] end
    M.step(wall, T_forcing, T_room_guess, dt_seconds, h_outside, h_inside)

    T_room = T_room_new
  end

  return T_room, wall, iters_used
end

--[[
  thomas_solve(a, b, c, d)

  Standard Thomas algorithm for a tridiagonal system of size n:
    a[i]*x[i-1] + b[i]*x[i] + c[i]*x[i+1] = d[i]
  a[1] and c[n] are unused (no left/right neighbor at the ends).
  Returns x as an array of length n. Textbook forward-elimination /
  back-substitution, O(n).
]]
local function thomas_solve(a, b, c, d)
  local n = #b
  local cp, dp = {}, {}
  cp[1] = c[1] / b[1]
  dp[1] = d[1] / b[1]
  for i = 2, n do
    local m = b[i] - a[i] * cp[i - 1]
    cp[i] = c[i] / m
    dp[i] = (d[i] - a[i] * dp[i - 1]) / m
  end
  local x = {}
  x[n] = dp[n]
  for i = n - 1, 1, -1 do
    x[i] = dp[i] - cp[i] * x[i + 1]
  end
  return x
end

--[[
  simulate_room_temp_c_implicit(history, wall_params)

  Second, more rigorous fix for the same coupling problem (see live task
  #2 in handoff/HANDOFF.md): a genuine simultaneous solve, rather than
  the fixed-point iteration above. Each hour, the n wall layers AND the
  room air node are solved together as one backward-Euler (implicit)
  system. Room only exchanges heat with the innermost layer, so the
  system is still purely tridiagonal (room slots in as node n+1) --
  solved directly via Thomas algorithm, no iteration needed. Backward
  Euler is unconditionally stable, so this does NOT need step()'s
  Fourier-number substepping; it uses the full hour as one implicit step.

  Same signature/return shape as simulate_room_temp_c, minus the
  iteration-count diagnostic (implicit solve has no iterations).
]]
function M.simulate_room_temp_c_implicit(history, wall_params)
  assert(#history >= 2, "need at least 2 history points to simulate")
  wall_params = wall_params or {}

  local wall = M.new_wall(
    wall_params.thickness_m,
    wall_params.n_layers,
    wall_params.concrete_fraction,
    wall_params.brick_fraction,
    history[1].ambient_c
  )

  local alpha = wall_params.alpha or 0.55
  local h_outside = wall_params.h_outside or 20.0
  local h_inside = wall_params.h_inside or 8.0
  local tau_infil_hours = wall_params.infiltration_time_constant_hours or 4.0
  local worst_case = wall_params.worst_case or false

  local n = wall.n_layers
  local dx = wall.dx
  local alpha_diff = wall.alpha_diff
  local k = wall.k

  local T_room = history[1].ambient_c
  local dt_seconds = 3600
  local dt_hours = dt_seconds / 3600

  local Fo = alpha_diff * dt_seconds / (dx * dx)
  local Bi_out = h_outside * dx / k
  local Bi_in = h_inside * dx / k
  local wf = 0.5 * dt_hours -- same room<-wall damping factor as the iterative version

  for i = 1, #history do
    local sample = history[i]
    local T_forcing = sample.ambient_c + (alpha * sample.irradiance_wm2) / h_outside
    local infil = worst_case and 0.0 or (dt_hours / tau_infil_hours)

    -- unknowns x[1..n] = new layer temps, x[n+1] = new T_room
    local a, b, c, d = {}, {}, {}, {}

    if n == 1 then
      -- degenerate single-layer wall: row 1 is simultaneously outermost
      -- AND innermost, so it must carry BOTH boundary couplings at once
      -- (no interior conduction term -- there's no neighbor). Previously,
      -- the outermost assignment below was set here first, then
      -- unconditionally overwritten by the innermost assignment further
      -- down (since that ran unconditionally at index n, which equals 1
      -- here), silently discarding the T_forcing/Bi_out coupling
      -- entirely -- fixed 2026-08-11.
      a[1], b[1], c[1] = 0, 1 + Fo * Bi_out + Fo * Bi_in, -Fo * Bi_in
      d[1] = wall.layers[1] + Fo * Bi_out * T_forcing
    else
      a[1], b[1], c[1] = 0, 1 + Fo + Fo * Bi_out, -Fo
      d[1] = wall.layers[1] + Fo * Bi_out * T_forcing

      for li = 2, n - 1 do
        a[li], b[li], c[li] = -Fo, 1 + 2 * Fo, -Fo
        d[li] = wall.layers[li]
      end

      a[n], b[n], c[n] = -Fo, 1 + Fo + Fo * Bi_in, -Fo * Bi_in
      d[n] = wall.layers[n]
    end

    a[n + 1], b[n + 1], c[n + 1] = -wf, 1 + wf + infil, 0
    d[n + 1] = T_room + infil * sample.ambient_c

    local x = thomas_solve(a, b, c, d)

    for li = 1, n do wall.layers[li] = x[li] end
    T_room = x[n + 1]
  end

  return T_room, wall
end

return M
