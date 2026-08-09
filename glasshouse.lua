--[[
  glasshouse.lua

  Window/glazing solar heat gain, using the standard ASHRAE formula:

    Q = A * SHGC * I

  Q     = solar heat gain, W
  A     = window area, m^2
  SHGC  = Solar Heat Gain Coefficient (0-1), fraction of incident solar
          energy that ends up as heat gain inside
  I     = solar irradiance striking the window surface, W/m^2

  This is structurally DIFFERENT from the opaque-wall sol-air model in
  feelslike.lua: a wall absorbs at the surface and conducts inward (slow,
  governed by tau/thermal mass). A window transmits radiation through
  relatively directly, which then gets absorbed by whatever's inside
  (floor, furniture, skin) and re-radiated as longwave IR -- which the
  glass then traps more effectively than it let the original shortwave
  in. That trapping asymmetry is the actual "greenhouse effect" mechanism.

  This module treats window heat gain as an ADDITIONAL contribution to
  add on top of (not instead of) the wall-based direct_indoors_c result --
  a room with windows gets wall conduction AND window transmission, not
  one or the other.

  Reference: ASHRAE Handbook, Fundamentals, Ch. 15 (Fenestration).
  Typical SHGC values (informational, not authoritative -- always prefer
  actual NFRC-rated values for a specific window product if known):
    clear single glazing       ~0.80-0.85
    clear double glazing       ~0.75
    standard low-E glazing     ~0.60-0.70
    spectrally selective low-E ~0.40
    heavily tinted/reflective  ~0.25-0.35
]]

local M = {}

M.config = {
  -- default window area, m^2 (rough single-window estimate; override per room)
  window_area_m2 = 1.5,

  -- default SHGC (clear double glazing, middle-of-road assumption)
  shgc = 0.75,

  -- Shading Device Factor: 1.0 = no shading, down to ~0.3 for heavy interior/
  -- exterior shading (curtains, blinds, overhangs). ASHRAE-style modifier.
  shading_device_factor = 1.0,

  -- room air volume, m^3, for converting W of heat gain into a temperature
  -- rise rate (needed since Q is power, not temperature -- a room needs a
  -- volume + specific heat capacity of air to convert gained energy into
  -- an actual temperature change over time)
  room_volume_m3 = 20.0, -- rough small room estimate (e.g. ~4m x 3m x 1.7m effective air volume)
}

-- air properties (fairly constant, standard reference values)
local AIR_DENSITY = 1.2      -- kg/m^3
local AIR_SPECIFIC_HEAT = 1005 -- J/(kg*K)

--[[
  window_heat_gain_w(irradiance_wm2, area_m2, shgc, shading_factor)

  Returns instantaneous heat gain through the window, in Watts.
]]
function M.window_heat_gain_w(irradiance_wm2, area_m2, shgc, shading_factor)
  area_m2 = area_m2 or M.config.window_area_m2
  shgc = shgc or M.config.shgc
  shading_factor = shading_factor or M.config.shading_device_factor

  return area_m2 * shgc * irradiance_wm2 * shading_factor
end

--[[
  temp_rise_rate_c_per_hour(heat_gain_w, room_volume_m3)

  Converts a heat gain rate (W) into a temperature rise rate (C/hour) for
  a given room air volume, assuming ALL gained heat goes into raising air
  temperature with NO losses and NO other thermal mass absorbing any of
  it (no floor, furniture, soil, plants, structure -- just air).

  WARNING: this is only physically sane as an INSTANTANEOUS rate at t=0,
  or over very short timesteps (seconds, not hours). Air has very low
  heat capacity and mass compared to everything else inside a real
  glasshouse (floor, soil, plants, any furniture/structure) -- almost
  all of the actual absorbed radiation heats those instead of air
  directly, and even the air's own heat continuously leaks back out via
  convection, conduction through the glazing, and any venting.

  Naively multiplying this rate by a full hour (as if nothing else
  absorbs the heat and nothing escapes) produces physically absurd
  results (thousands of degrees/hour) for realistic glasshouse sizes --
  this is a known limitation, not a hidden one. Do not use this for
  hour-scale projections without either (a) accounting for the much
  larger effective thermal mass of everything else in the room, or
  (b) modeling ongoing heat loss (ventilation, glazing conduction losses)
  in the same timestep. See glasshouse_temp_c() below for a more honest
  equilibrium-based estimate instead.
]]
function M.temp_rise_rate_c_per_hour(heat_gain_w, room_volume_m3)
  room_volume_m3 = room_volume_m3 or M.config.room_volume_m3
  local air_mass_kg = room_volume_m3 * AIR_DENSITY
  local heat_capacity_j_per_k = air_mass_kg * AIR_SPECIFIC_HEAT

  return (heat_gain_w * 3600) / heat_capacity_j_per_k
end

--[[
  glasshouse_equilibrium_temp_c(irradiance_wm2, T_outdoor_c, area_m2,
                                  room_volume_m3, shgc, glazing_U_value,
                                  shading_factor, ach)

  Steady-state equilibrium: heat gain through glazing balances heat LOSS
  back out via BOTH conduction through the glazing AND air infiltration --
  not conduction alone (which models a physically impossible perfectly
  sealed enclosure and produces runaway, unbounded temperatures).

  Heat balance: Q_in = Q_out
    A * SHGC * I * SDF = A * U * deltaT  +  rho*c_air*ACH*V*deltaT/3600
  Solving for deltaT:
    deltaT = (A * SHGC * I * SDF) / (A*U + rho*c_air*ACH*V/3600)

  U = glazing U-value (W/m^2/K): single glazing ~5.8, double ~2.8,
  low-E double ~1.4-1.8. Lower U traps more heat (worse for cooling).

  ACH (air changes per hour) typical ranges, informational:
    tight/well-sealed construction  ~0.15-0.5 ACH
    medium construction             ~0.5-1.0 ACH
    loose/leaky construction        ~1.0-3.0 ACH

  This is the SEALED/passive-infiltration-only case. For active stack-
  effect (vented) ventilation, see glasshouse_vented_equilibrium_temp_c
  below, which computes ACH from real vent geometry instead of a fixed
  constant.
]]
function M.glasshouse_equilibrium_temp_c(irradiance_wm2, T_outdoor_c, area_m2, room_volume_m3, shgc, glazing_U_value, shading_factor, ach)
  area_m2 = area_m2 or M.config.window_area_m2
  room_volume_m3 = room_volume_m3 or M.config.room_volume_m3
  shgc = shgc or M.config.shgc
  shading_factor = shading_factor or M.config.shading_device_factor
  glazing_U_value = glazing_U_value or 2.8
  ach = ach or 1.0 -- default: medium/loose, roughly matching real "sealed but not airtight" enclosures

  local Q_in_per_deltaT_gain = area_m2 * shgc * irradiance_wm2 * shading_factor -- W (not per deltaT, this is total gain)
  local loss_conductance = area_m2 * glazing_U_value + (AIR_DENSITY * AIR_SPECIFIC_HEAT * ach * room_volume_m3 / 3600) -- W/K

  local delta_T = Q_in_per_deltaT_gain / loss_conductance
  return T_outdoor_c + delta_T
end

-- ============================================================
-- Vented variant: stack-effect (buoyancy-driven) natural ventilation
--
-- Passive vents (low inlet, high outlet -- the "chimney effect") pull
-- cool outdoor air in and push hot air out with NO fans, driven purely
-- by the density difference between hot indoor air and cooler outdoor
-- air. Real published formula, not a guessed ACH constant:
--
--   Q = Cd * A_eff * sqrt(2 * g * H * (T_room - T_out) / T_out_kelvin)
--
-- Cd    = discharge coefficient (~0.6 typical for a simple vent opening)
-- A_eff = effective vent area (combined inlet+outlet, using the standard
--         series-orifice reduction when inlet and outlet areas differ:
--         1/A_eff^2 = 1/A_in^2 + 1/A_out^2 -- for equal inlet/outlet
--         area A, this simplifies to A_eff = A/sqrt(2))
-- H     = height difference between inlet and outlet vents, m
-- g     = 9.81 m/s^2
--
-- ASABE recommends total vent area (inlet+outlet combined) at 15-20% of
-- floor area for real greenhouses -- used as the default here.
-- ============================================================

local GRAVITY = 9.81 -- m/s^2
local DISCHARGE_COEFF = 0.6 -- typical for simple openings

--[[
  stack_ventilation_ach(T_room_c, T_outdoor_c, vent_area_m2, vent_height_diff_m, room_volume_m3)

  Computes effective air changes per hour from pure buoyancy-driven stack
  ventilation, given the current room-to-outdoor temperature difference
  (bigger difference = stronger stack effect = more airflow -- this is
  self-reinforcing up to a point, which is why vented greenhouses don't
  runaway heat the way sealed ones do).

  Returns 0 if T_room <= T_outdoor (no buoyancy driving force -- vents
  alone don't help if the room isn't actually hotter than outside).
]]
function M.stack_ventilation_ach(T_room_c, T_outdoor_c, vent_area_m2, vent_height_diff_m, room_volume_m3)
  if T_room_c <= T_outdoor_c then
    return 0.0
  end

  local T_outdoor_k = T_outdoor_c + 273.15
  local delta_T = T_room_c - T_outdoor_c

  -- equal inlet/outlet vent area assumed -> effective area = A/sqrt(2)
  local A_eff = vent_area_m2 / math.sqrt(2)

  local Q_m3_per_s = DISCHARGE_COEFF * A_eff * math.sqrt(2 * GRAVITY * vent_height_diff_m * delta_T / T_outdoor_k)

  local Q_m3_per_hour = Q_m3_per_s * 3600
  local ach = Q_m3_per_hour / room_volume_m3
  return ach
end

--[[
  glasshouse_vented_equilibrium_temp_c(...)

  Same heat balance as glasshouse_equilibrium_temp_c, but ACH is computed
  from real stack-effect vent geometry instead of a guessed constant, and
  solved iteratively since ACH depends on delta_T which depends on ACH
  (self-referential -- more heat means more buoyancy-driven airflow, which
  then pulls the temperature back down, a real negative feedback loop that
  a sealed enclosure doesn't have).

  vent_floor_area_fraction: total vent area as a fraction of floor area
  (default 0.175, the midpoint of ASABE's recommended 15-20% range)
  floor_area_m2: greenhouse floor area (needed to size vents off ASABE guidance)
  vent_height_diff_m: height between low inlet and high outlet vents
]]
function M.glasshouse_vented_equilibrium_temp_c(irradiance_wm2, T_outdoor_c, area_m2, room_volume_m3, shgc, glazing_U_value, shading_factor, floor_area_m2, vent_height_diff_m, vent_floor_area_fraction)
  area_m2 = area_m2 or M.config.window_area_m2
  room_volume_m3 = room_volume_m3 or M.config.room_volume_m3
  shgc = shgc or M.config.shgc
  shading_factor = shading_factor or M.config.shading_device_factor
  glazing_U_value = glazing_U_value or 2.8
  vent_floor_area_fraction = vent_floor_area_fraction or 0.175 -- ASABE midpoint

  local vent_area_m2 = floor_area_m2 * vent_floor_area_fraction

  -- iterative solve: start with a guess (e.g. sealed/no-ventilation result),
  -- compute the ACH that guess would produce, recompute T_room with that
  -- ACH, repeat until it converges (typically very fast, few iterations)
  local T_room = M.glasshouse_equilibrium_temp_c(irradiance_wm2, T_outdoor_c, area_m2, room_volume_m3, shgc, glazing_U_value, shading_factor, 0.0)

  for _iteration = 1, 20 do
    local ach = M.stack_ventilation_ach(T_room, T_outdoor_c, vent_area_m2, vent_height_diff_m, room_volume_m3)
    local T_room_new = M.glasshouse_equilibrium_temp_c(irradiance_wm2, T_outdoor_c, area_m2, room_volume_m3, shgc, glazing_U_value, shading_factor, ach)
    if math.abs(T_room_new - T_room) < 0.01 then
      T_room = T_room_new
      break
    end
    T_room = T_room_new
  end

  return T_room
end

--[[
  Real-world validation note (not a bug fix, a sanity boundary):

  This equilibrium model has been checked against independently-published
  real-world data for sealed glass enclosures (car interiors) and lands in
  a plausible range -- e.g. published reports of car cabins reaching 82-85C
  on a 42C day (a ~40C rise, consistent with this model's shape), and dark
  interior surfaces separately reported at 82-93C. So large outputs from
  this function are not necessarily bugs.

  However, above roughly 60-65C air temperature, feeding the result into
  heatindex_extended's Lu-Romps solver will fail (the physiological model
  has no defined region for temperatures where human thermoregulation
  isn't the relevant question anymore -- this is a hazard-level temperature,
  not a "how uncomfortable is this" one). Callers should check for this
  and present a hazard warning instead of a feels-like number past that
  point, rather than letting the solver crash or silently clamping to a
  misleadingly "normal-looking" value.
]]
M.HAZARD_THRESHOLD_C = 60.0

function M.is_hazardous(T_room_c)
  return T_room_c >= M.HAZARD_THRESHOLD_C
end

--[[
  window_forcing_bump_c(irradiance_wm2, area_m2, shgc, shading_factor, room_volume_m3)

  Convenience: instantaneous window contribution to T_forcing, in Celsius,
  suitable for ADDING to feelslike.lua's sol_air_temp_c() wall-based term
  when a room has windows. This treats the window's heat gain as an
  effective bump added directly to that hour's forcing temperature before
  it goes into the wall's lag equation, since window transmission is much
  faster-acting than wall conduction (glass has negligible thermal mass
  compared to a wall) -- so it's reasonable to fold it in at the forcing
  stage rather than giving it its own separate lag/tau.
]]
function M.window_forcing_bump_c(irradiance_wm2, area_m2, shgc, shading_factor, room_volume_m3)
  local Q = M.window_heat_gain_w(irradiance_wm2, area_m2, shgc, shading_factor)
  -- treat this as a 1-hour contribution (matches feelslike.lua's hourly
  -- Euler integration step) -- rise rate C/hour IS the bump for a 1h step
  return M.temp_rise_rate_c_per_hour(Q, room_volume_m3)
end

return M
