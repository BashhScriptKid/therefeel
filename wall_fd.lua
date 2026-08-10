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

  -- Stability: Fourier number Fo = alpha_diff * dt / dx^2 must be <= 0.5
  -- for an explicit interior-node scheme. Auto-select a safe internal
  -- sub-timestep and substep count so the caller can pass a full hour
  -- (3600s) without needing to know about numerical stability at all.
  local max_stable_dt = 0.5 * dx * dx / alpha_diff
  local n_substeps = math.max(1, math.ceil(dt_seconds / max_stable_dt))
  local sub_dt = dt_seconds / n_substeps

  local Fo = alpha_diff * sub_dt / (dx * dx)

  for _substep = 1, n_substeps do
    local old = {}
    for i = 1, wall.n_layers do old[i] = wall.layers[i] end

    for i = 1, wall.n_layers do
      if i == 1 then
        -- outermost layer: conducts to layer 2 internally, exchanges
        -- with outside forcing temperature via surface film coefficient
        local Bi_out = h_outside * dx / wall.k -- Biot-number-style surface term
        local T_neighbor = (wall.n_layers > 1) and old[2] or T_inside_c
        wall.layers[i] = old[i] + Fo * (T_neighbor - old[i]) + Fo * Bi_out * (T_outside_forcing_c - old[i])

      elseif i == wall.n_layers then
        -- innermost layer: conducts to layer n-1, exchanges with room air
        local Bi_in = h_inside * dx / wall.k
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

  Returns final room air temperature (C) -- room air is treated as a
  well-mixed node exchanging with the wall's innermost layer AND
  (unless worst_case) with outdoor air via the same infiltration term
  used in therefeel.lua, applied per-hour alongside the wall step.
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

  for i = 1, #history do
    local sample = history[i]

    -- sol-air forcing temperature at the outside face, same formula as
    -- therefeel.lua's sol_air_temp_c
    local T_forcing = sample.ambient_c + (alpha * sample.irradiance_wm2) / h_outside

    local T_inner_layer = M.step(wall, T_forcing, T_room, dt_seconds, h_outside, h_inside)

    -- room air update: conducts from the wall's inner face, plus
    -- optional infiltration toward outdoor ambient (same mechanism as
    -- therefeel.lua's worst_case toggle)
    local room_dt_hours = dt_seconds / 3600
    local wall_pull = (room_dt_hours / 1.0) * (T_inner_layer - T_room) * 0.5 -- damping factor,
                                                                               -- room air has its
                                                                               -- own thermal mass
                                                                               -- too, doesn't
                                                                               -- instantly equal
                                                                               -- the wall surface
    local infil_pull = 0.0
    if not worst_case then
      infil_pull = (room_dt_hours / tau_infil_hours) * (sample.ambient_c - T_room)
    end

    T_room = T_room + wall_pull + infil_pull
  end

  return T_room, wall
end

return M
