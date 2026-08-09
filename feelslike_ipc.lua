--[[
  feelslike_monolith.lua

  Single-file build combining solar_position, heatindex_extended,
  glasshouse, and feelslike into one module. Mechanically assembled from
  the four source files (renamed internal module tables to avoid
  collisions, otherwise unmodified) -- behavior is identical to using
  them separately via require(). See the individual files for full
  inline citations and derivation notes.

  Usage: local fl = require("feelslike_monolith")
         fl.compute({ ... })
]]

-- ============================================================
-- MODULE: solar_position
-- ============================================================
local sp_mod = {}
local function deg2rad(d) return d * math.pi / 180.0 end
local function rad2deg(r) return r * 180.0 / math.pi end

--[[
  day_of_year: 1-365(366)
  hour_utc: decimal UTC hour (0-24)
  lat_deg, lon_deg: latitude/longitude in degrees (lon positive East)

  Returns: solar zenith angle in degrees (0 = sun directly overhead,
           90 = sun at horizon, >90 = sun below horizon / night)
]]
function sp_mod.zenith_angle_deg(day_of_year, hour_utc, lat_deg, lon_deg)
  local gamma = 2 * math.pi / 365 * (day_of_year - 1 + (hour_utc - 12) / 24)

  -- equation of time (minutes) and solar declination (radians)
  local eqtime = 229.18 * (0.000075 + 0.001868 * math.cos(gamma) - 0.032077 * math.sin(gamma)
    - 0.014615 * math.cos(2*gamma) - 0.040849 * math.sin(2*gamma))
  local decl = 0.006918 - 0.399912*math.cos(gamma) + 0.070257*math.sin(gamma)
    - 0.006758*math.cos(2*gamma) + 0.000907*math.sin(2*gamma)
    - 0.002697*math.cos(3*gamma) + 0.00148*math.sin(3*gamma)

  local time_offset = eqtime + 4 * lon_deg -- minutes
  local true_solar_time = hour_utc * 60 + time_offset -- minutes
  local hour_angle_deg = (true_solar_time / 4) - 180 -- degrees
  local hour_angle = deg2rad(hour_angle_deg)

  local lat = deg2rad(lat_deg)

  local cos_zenith = math.sin(lat) * math.sin(decl) + math.cos(lat) * math.cos(decl) * math.cos(hour_angle)
  cos_zenith = math.max(-1, math.min(1, cos_zenith)) -- clamp for float safety

  local zenith = rad2deg(math.acos(cos_zenith))
  return zenith, cos_zenith
end

-- Convenience: returns cos(zenith), clamped to 0 when sun is below horizon
-- (i.e. no negative contribution at night -- physically correct, since
-- there's no direct beam at all once the sun has set)
function sp_mod.cos_zenith_clamped(day_of_year, hour_utc, lat_deg, lon_deg)
  local _, cos_z = sp_mod.zenith_angle_deg(day_of_year, hour_utc, lat_deg, lon_deg)
  return math.max(0, cos_z)
end

-- ============================================================
-- MODULE: heatindex_extended
-- ============================================================
local hi_mod = {}
-- ============================================================
-- Thermodynamic constants (verbatim from source)
-- ============================================================

local Ttrip = 273.16      -- K
local ptrip = 611.65      -- Pa
local E0v   = 2.3740e6    -- J/kg
local E0s   = 0.3337e6    -- J/kg
local rgasa = 287.04      -- J/kg/K
local rgasv = 461.0       -- J/kg/K
local cva   = 719.0       -- J/kg/K
local cvv   = 1418.0      -- J/kg/K
local cvl   = 4119.0      -- J/kg/K
local cvs   = 1861.0      -- J/kg/K
local cpa   = cva + rgasa
local cpv   = cvv + rgasv

-- Saturation vapor pressure
local function pvstar(T)
  if T == 0.0 then
    return 0.0
  elseif T < Ttrip then
    return ptrip * (T / Ttrip) ^ ((cpv - cvs) / rgasv)
      * math.exp((E0v + E0s - (cvv - cvs) * Ttrip) / rgasv * (1.0 / Ttrip - 1.0 / T))
  else
    return ptrip * (T / Ttrip) ^ ((cpv - cvl) / rgasv)
      * math.exp((E0v - (cvv - cvl) * Ttrip) / rgasv * (1.0 / Ttrip - 1.0 / T))
  end
end

-- Latent heat of vaporization of water
local function Le(T)
  return E0v + (cvv - cvl) * (T - Ttrip) + rgasv * T
end

-- ============================================================
-- Thermoregulatory parameters (verbatim from source)
-- ============================================================

local sigma    = 5.67e-8  -- W/m^2/K^4, Stefan-Boltzmann constant
local epsilon  = 0.97     -- emissivity of surface (Steadman 1979)
local Mmass    = 83.6     -- kg, mass of average US adult (Fryar 2018)
local Hheight  = 1.69     -- m, height of average US adult (Fryar 2018)
local Askin    = 0.202 * (Mmass ^ 0.425) * (Hheight ^ 0.725) -- m^2, DuBois formula
local cpc      = 3492.0   -- J/kg/K, specific heat capacity of core (Gagge 1972)
local Ccap     = Mmass * cpc / Askin -- heat capacity of core
local r_const  = 124.0    -- Pa/K, Zf/Rf (Steadman 1979)
local Qmet     = 180.0    -- W/m^2, metabolic rate per skin area (Steadman 1979)
local phi_salt = 0.9      -- vapor saturation pressure level of saline solution
local Tc_const = 310.0    -- K, core temperature (Steadman 1979)
local Pc       = phi_salt * pvstar(Tc_const) -- core vapor pressure
local Lval     = Le(310.0) -- latent heat of vaporization at 310K
local patm     = 1.013e5  -- Pa, atmospheric pressure
local eta      = 1.43e-6  -- kg/J, "inhaled mass" / "metabolic rate" (Steadman 1979)
local Pa0      = 1.6e3    -- Pa, reference air vapor pressure in regions III-VI

-- ============================================================
-- Thermoregulatory functions (verbatim from source)
-- ============================================================

-- respiratory heat loss, W/m^2
local function Qv(Ta, Pa)
  return eta * Qmet * (cpa * (Tc_const - Ta) + Lval * rgasa / (patm * rgasv) * (Pc - Pa))
end

-- mass transfer resistance through skin, Pa m^2/W
local function Zs(Rs)
  if Rs == 0.0387 then
    return 52.1
  else
    return 6.0e8 * Rs ^ 5
  end
end

-- heat transfer resistance through air, exposed part of skin, K m^2/W
local function Ra(Ts, Ta)
  local hc = 17.4
  local phi_rad = 0.85
  local hr = epsilon * phi_rad * sigma * (Ts ^ 2 + Ta ^ 2) * (Ts + Ta)
  return 1.0 / (hc + hr)
end

-- heat transfer resistance through air, clothed part of skin, K m^2/W
local function Ra_bar(Tf, Ta)
  local hc = 11.6
  local phi_rad = 0.79
  local hr = epsilon * phi_rad * sigma * (Tf ^ 2 + Ta ^ 2) * (Tf + Ta)
  return 1.0 / (hc + hr)
end

-- heat transfer resistance through air, when naked, K m^2/W
local function Ra_un(Ts, Ta)
  local hc = 12.3
  local phi_rad = 0.80
  local hr = epsilon * phi_rad * sigma * (Ts ^ 2 + Ta ^ 2) * (Ts + Ta)
  return 1.0 / (hc + hr)
end

local Za     = 60.6 / 17.4 -- Pa m^2/W, mass transfer resistance through air, exposed skin
local Za_bar = 60.6 / 11.6 -- Pa m^2/W, mass transfer resistance through air, clothed skin
local Za_un  = 60.6 / 12.3 -- Pa m^2/W, mass transfer resistance through air, naked

-- ============================================================
-- Bisection root solver (verbatim logic from source's solve())
-- ============================================================

local tol     = 1e-8
local tolT    = 1e-8
local maxIter = 100

local function solve(f, x1, x2, tolerance, max_iter)
  local a, b = x1, x2
  local fa, fb = f(a), f(b)
  if fa * fb > 0.0 then
    error("wrong initial interval in the root solver")
  end
  local c, fc
  for i = 1, max_iter do
    c = (a + b) / 2.0
    fc = f(c)
    if fb * fc > 0.0 then
      b, fb = c, fc
    else
      a, fa = c, fc
    end
    if math.abs(a - b) < tolerance then
      return c
    end
    if i == max_iter then
      error("reaching maximum iteration in the root solver")
    end
  end
  return c
end

-- ============================================================
-- Core region-finding logic (verbatim translation from source)
-- ============================================================

-- Given air temperature (K) and relative humidity (0-1), find equivalent
-- physiological variable and which of Steadman's six regions applies.
local function find_eqvar(Ta, RH)
  local Pa = RH * pvstar(Ta)
  local Rs = 0.0387    -- m^2K/W, heat transfer resistance through skin
  local phi = 0.84     -- covering fraction
  local dTcdt = 0.0    -- K/s, rate of change in Tc

  local m     = (Pc - Pa) / (Zs(Rs) + Za)
  local m_bar = (Pc - Pa) / (Zs(Rs) + Za_bar)

  local Ts = solve(function(Ts_) return (Ts_ - Ta) / Ra(Ts_, Ta) + (Pc - Pa) / (Zs(Rs) + Za) - (Tc_const - Ts_) / Rs end,
    math.max(0.0, math.min(Tc_const, Ta) - Rs * math.abs(m)),
    math.max(Tc_const, Ta) + Rs * math.abs(m),
    tol, maxIter)

  local Tf = solve(function(Tf_) return (Tf_ - Ta) / Ra_bar(Tf_, Ta) + (Pc - Pa) / (Zs(Rs) + Za_bar) - (Tc_const - Tf_) / Rs end,
    math.max(0.0, math.min(Tc_const, Ta) - Rs * math.abs(m_bar)),
    math.max(Tc_const, Ta) + Rs * math.abs(m_bar),
    tol, maxIter)

  local flux1 = Qmet - Qv(Ta, Pa) - (1.0 - phi) * (Tc_const - Ts) / Rs
  local flux2 = Qmet - Qv(Ta, Pa) - (1.0 - phi) * (Tc_const - Ts) / Rs - phi * (Tc_const - Tf) / Rs

  local eqvar_name
  local Rf

  if flux1 <= 0.0 then
    -- region I
    eqvar_name = "phi"
    phi = 1.0 - (Qmet - Qv(Ta, Pa)) * Rs / (Tc_const - Ts)
    Rf = math.huge
  elseif flux2 <= 0.0 then
    -- region II & III
    eqvar_name = "Rf"
    local Ts_bar = Tc_const - (Qmet - Qv(Ta, Pa)) * Rs / phi + (1.0 / phi - 1.0) * (Tc_const - Ts)
    Tf = solve(function(Tf_)
      return (Tf_ - Ta) / Ra_bar(Tf_, Ta)
        + (Pc - Pa) * (Tf_ - Ta) / ((Zs(Rs) + Za_bar) * (Tf_ - Ta) + r_const * Ra_bar(Tf_, Ta) * (Ts_bar - Tf_))
        - (Tc_const - Ts_bar) / Rs
    end, Ta, Ts_bar, tol, maxIter)
    Rf = Ra_bar(Tf, Ta) * (Ts_bar - Tf) / (Tf - Ta)
  else
    -- regions IV, V, VI
    Rf = 0.0
    local flux3 = Qmet - Qv(Ta, Pa) - (Tc_const - Ta) / Ra_un(Tc_const, Ta) - (phi_salt * pvstar(Tc_const) - Pa) / Za_un
    if flux3 < 0.0 then
      -- region IV, V
      Ts = solve(function(Ts_)
        return (Ts_ - Ta) / Ra_un(Ts_, Ta) + (Pc - Pa) / (Zs((Tc_const - Ts_) / (Qmet - Qv(Ta, Pa))) + Za_un) - (Qmet - Qv(Ta, Pa))
      end, 0.0, Tc_const, tol, maxIter)
      Rs = (Tc_const - Ts) / (Qmet - Qv(Ta, Pa))
      eqvar_name = "Rs"
      local Ps = Pc - (Pc - Pa) * Zs(Rs) / (Zs(Rs) + Za_un)
      if Ps > phi_salt * pvstar(Ts) then
        -- region V
        Ts = solve(function(Ts_)
          return (Ts_ - Ta) / Ra_un(Ts_, Ta) + (phi_salt * pvstar(Ts_) - Pa) / Za_un - (Qmet - Qv(Ta, Pa))
        end, 0.0, Tc_const, tol, maxIter)
        Rs = (Tc_const - Ts) / (Qmet - Qv(Ta, Pa))
        eqvar_name = "Rs*"
      end
    else
      -- region VI
      Rs = 0.0
      eqvar_name = "dTcdt"
      dTcdt = (1.0 / Ccap) * flux3
    end
  end

  return { name = eqvar_name, phi = phi, Rf = Rf, Rs = Rs, dTcdt = dTcdt }
end

-- Given the equivalent variable, find the Heat Index temperature (K)
local function find_T(eqvar_name, eqvar)
  local T, region

  if eqvar_name == "phi" then
    T = solve(function(T_) return find_eqvar(T_, 1.0).phi - eqvar end, 0.0, 240.0, tolT, maxIter)
    region = "I"
  elseif eqvar_name == "Rf" then
    T = solve(function(T_) return find_eqvar(T_, math.min(1.0, Pa0 / pvstar(T_))).Rf - eqvar end, 230.0, 300.0, tolT, maxIter)
    region = (Pa0 > pvstar(T)) and "II" or "III"
  elseif eqvar_name == "Rs" or eqvar_name == "Rs*" then
    T = solve(function(T_) return find_eqvar(T_, Pa0 / pvstar(T_)).Rs - eqvar end, 295.0, 350.0, tolT, maxIter)
    region = (eqvar_name == "Rs") and "IV" or "V"
  else
    T = solve(function(T_) return find_eqvar(T_, Pa0 / pvstar(T_)).dTcdt - eqvar end, 340.0, 1000.0, tolT, maxIter)
    region = "VI"
  end

  return T, region
end

--[[
  heatindex_kelvin(Ta, RH)

  Ta: air temperature in Kelvin
  RH: relative humidity, 0-1

  Returns: heat index in Kelvin, and the physiological region label (string)
]]
function hi_mod.heatindex_kelvin(Ta, RH)
  if Ta == 0.0 then
    return 0.0, "N/A"
  end

  local eqvars = find_eqvar(Ta, RH)
  local eqvar_value
  if eqvars.name == "phi" then
    eqvar_value = eqvars.phi
  elseif eqvars.name == "Rf" then
    eqvar_value = eqvars.Rf
  elseif eqvars.name == "Rs" or eqvars.name == "Rs*" then
    eqvar_value = eqvars.Rs
  else
    eqvar_value = eqvars.dTcdt
  end

  local T, region = find_T(eqvars.name, eqvar_value)
  return T, region
end

-- ============================================================
-- Convenience wrapper: Celsius in/out, matching feelslike.lua's units
-- ============================================================

--[[
  heatindex_c(temp_c, rh_percent)

  temp_c: air temperature in Celsius
  rh_percent: relative humidity, 0-100

  Returns: extended heat index in Celsius, and region label
]]
function hi_mod.heatindex_c(temp_c, rh_percent)
  local Ta = temp_c + 273.15
  local RH = rh_percent / 100.0
  local T_k, region = hi_mod.heatindex_kelvin(Ta, RH)
  return T_k - 273.15, region
end

-- ============================================================
-- MODULE: glasshouse
-- ============================================================
local gh_mod = {}
gh_mod.config = {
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
function gh_mod.window_heat_gain_w(irradiance_wm2, area_m2, shgc, shading_factor)
  area_m2 = area_m2 or gh_mod.config.window_area_m2
  shgc = shgc or gh_mod.config.shgc
  shading_factor = shading_factor or gh_mod.config.shading_device_factor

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
function gh_mod.temp_rise_rate_c_per_hour(heat_gain_w, room_volume_m3)
  room_volume_m3 = room_volume_m3 or gh_mod.config.room_volume_m3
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
function gh_mod.glasshouse_equilibrium_temp_c(irradiance_wm2, T_outdoor_c, area_m2, room_volume_m3, shgc, glazing_U_value, shading_factor, ach)
  area_m2 = area_m2 or gh_mod.config.window_area_m2
  room_volume_m3 = room_volume_m3 or gh_mod.config.room_volume_m3
  shgc = shgc or gh_mod.config.shgc
  shading_factor = shading_factor or gh_mod.config.shading_device_factor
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
function gh_mod.stack_ventilation_ach(T_room_c, T_outdoor_c, vent_area_m2, vent_height_diff_m, room_volume_m3)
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
function gh_mod.glasshouse_vented_equilibrium_temp_c(irradiance_wm2, T_outdoor_c, area_m2, room_volume_m3, shgc, glazing_U_value, shading_factor, floor_area_m2, vent_height_diff_m, vent_floor_area_fraction)
  area_m2 = area_m2 or gh_mod.config.window_area_m2
  room_volume_m3 = room_volume_m3 or gh_mod.config.room_volume_m3
  shgc = shgc or gh_mod.config.shgc
  shading_factor = shading_factor or gh_mod.config.shading_device_factor
  glazing_U_value = glazing_U_value or 2.8
  vent_floor_area_fraction = vent_floor_area_fraction or 0.175 -- ASABE midpoint

  local vent_area_m2 = floor_area_m2 * vent_floor_area_fraction

  -- iterative solve: start with a guess (e.g. sealed/no-ventilation result),
  -- compute the ACH that guess would produce, recompute T_room with that
  -- ACH, repeat until it converges (typically very fast, few iterations)
  local T_room = gh_mod.glasshouse_equilibrium_temp_c(irradiance_wm2, T_outdoor_c, area_m2, room_volume_m3, shgc, glazing_U_value, shading_factor, 0.0)

  for _iteration = 1, 20 do
    local ach = gh_mod.stack_ventilation_ach(T_room, T_outdoor_c, vent_area_m2, vent_height_diff_m, room_volume_m3)
    local T_room_new = gh_mod.glasshouse_equilibrium_temp_c(irradiance_wm2, T_outdoor_c, area_m2, room_volume_m3, shgc, glazing_U_value, shading_factor, ach)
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
gh_mod.HAZARD_THRESHOLD_C = 60.0

function gh_mod.is_hazardous(T_room_c)
  return T_room_c >= gh_mod.HAZARD_THRESHOLD_C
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
function gh_mod.window_forcing_bump_c(irradiance_wm2, area_m2, shgc, shading_factor, room_volume_m3)
  local Q = gh_mod.window_heat_gain_w(irradiance_wm2, area_m2, shgc, shading_factor)
  -- treat this as a 1-hour contribution (matches feelslike.lua's hourly
  -- Euler integration step) -- rise rate C/hour IS the bump for a 1h step
  return gh_mod.temp_rise_rate_c_per_hour(Q, room_volume_m3)
end

-- ============================================================
-- MODULE: feelslike
-- ============================================================
local fl_mod = {}
-- ============================================================
-- Tunable constants (v0.1 defaults, open to calibration)
-- ============================================================

fl_mod.config = {
  -- solar noon window: inside this -> shaded default, outside -> direct default
  solar_shade_window_hours = 3.0,

  -- indoor wind attenuation (fraction of ambient wind that reaches skin indoors)
  indoor_wind_factor = 0.15,

  -- sol-air temperature params (ASHRAE-style)
  wall_absorptivity = 0.55,        -- alpha, default: mid-tone paint (e.g. leaf green)
  surface_heat_transfer_h = 20.0,  -- h, W/(m^2*K), moderate outdoor wind

  -- wall thermal lag time constant (hours). Derivation suggested 7-27h
  -- depending on boundary assumptions; defaulting near the lower/more
  -- plausible end pending empirical calibration-wizard data.
  wall_time_constant_hours = 8.0,

  -- lookback window for the lagged indoor radiant term
  lag_lookback_hours = 12,

  -- material blend (informational / for future re-derivation of tau;
  -- not directly consumed by the runtime calc, tau above is the actual knob)
  material_blend = { concrete = 0.15, brick = 0.85 },
}

-- ============================================================
-- Unit helpers
-- ============================================================

local function c_to_f(c) return c * 9 / 5 + 32 end
local function f_to_c(f) return (f - 32) * 5 / 9 end

-- ============================================================
-- 1. Base term: Rothfusz heat index regression (NWS)
--    Input T in Celsius, RH in %. Output in Celsius.
--    Valid range (per NWS): T >= ~27C (80F), RH >= 40%.
--    Outside that range, heat index is not meaningfully different
--    from plain air temperature, so we fall back to T.
-- ============================================================

-- ============================================================
-- 1. Base term: Lu & Romps (2022) Extended Heat Index
--    Solves Steadman's physiological heat-balance model directly via
--    root-finding, valid across ALL temperature/humidity combinations
--    (unlike the Rothfusz polynomial, which diverges by up to 10C
--    outside its originally fitted range -- a real problem for climates
--    like Malaysia's that regularly sit near/above that range).
--    Ported and validated against the official reference implementation
--    in heatindex_extended.lua (see that file for citation + provenance).
-- ============================================================

local heatindex_ext = hi_mod

function fl_mod.heat_index_c(temp_c, rh)
  local hi_c, _region = heatindex_ext.heatindex_c(temp_c, rh)
  return hi_c
end

-- ============================================================
-- 2. Solar terms: sun-angle-weighted direct + diffuse radiation
--
--    Replaces the old clock-time +/-3h shade/direct binary with real
--    solar geometry. Direct-beam contribution is weighted by cos(zenith)
--    for unshaded exposure (strongest when sun is high/near-overhead) or
--    by (1 - cos(zenith)) for shaded exposure (only sneaks in at low sun
--    angle, e.g. under a tree/overhang near sunrise/sunset -- blocked
--    once the sun climbs high enough that the shade structure intercepts
--    it). Diffuse (sky) radiation isn't blocked by simple overhead shade,
--    so it contributes the same way in both cases.
-- ============================================================

local solar_position = sp_mod

-- direct-beam and diffuse weighting constants (tunable)
fl_mod.config.k_direct = 0.09   -- per W/m^2, weight for direct-beam contribution
fl_mod.config.k_diffuse = 0.03  -- per W/m^2, weight for diffuse contribution (gentler)

--[[
  solar_correction_c(direct_wm2, diffuse_wm2, wind_ms, cos_zenith, shaded)

  direct_wm2, diffuse_wm2: from Open-Meteo's direct_radiation / diffuse_radiation
  cos_zenith: from solar_position.cos_zenith_clamped(...), 0 (horizon/night) to ~1 (overhead)
  shaded: boolean -- true for shaded exposure, false for direct/unshaded
]]
function fl_mod.solar_correction_c(direct_wm2, diffuse_wm2, wind_ms, cos_zenith, shaded)
  local wind_term = wind_ms + 10.0 -- avoid div-by-zero, damps bump with wind as before

  local direct_weight
  if shaded then
    direct_weight = (1.0 - cos_zenith) -- low angle sneaks under shade, high angle blocked
  else
    direct_weight = cos_zenith -- high angle = strongest unshaded exposure
  end

  local direct_term = direct_wm2 * direct_weight * fl_mod.config.k_direct
  local diffuse_term = diffuse_wm2 * fl_mod.config.k_diffuse -- unaffected by simple overhead shade

  local bump = (direct_term + diffuse_term) / wind_term -- wind damps total, matches old formula's scale
  return bump
end

function fl_mod.outdoors_c(temp_c, rh, wind_ms, direct_wm2, diffuse_wm2, cos_zenith, shaded)
  local base = fl_mod.heat_index_c(temp_c, rh)
  local solar = fl_mod.solar_correction_c(direct_wm2, diffuse_wm2, wind_ms, cos_zenith, shaded)
  return base + solar
end

-- ============================================================
-- 3. Shaded indoors: heat index + attenuated wind
--    No radiation term. Wind indoors is a small fraction of ambient.
-- ============================================================

function fl_mod.shaded_indoors_c(temp_c, rh, wind_ms)
  local base = fl_mod.heat_index_c(temp_c, rh)
  local effective_wind = wind_ms * fl_mod.config.indoor_wind_factor
  -- Small wind-chill-shaped relief term; only matters when effective_wind
  -- is non-trivial (i.e. user has a fan / real airflow indoors).
  local relief = effective_wind * 0.3
  return base - relief
end

-- ============================================================
-- 4. Direct indoors: heat index + lagged sol-air room term
--
--    Physical picture: outdoor irradiance drives a "sol-air temperature"
--    (the ASHRAE concept -- an equivalent outdoor temp that would produce
--    the same heat gain as actual irradiance + convection). Room air
--    temperature lags behind that forcing via a first-order system:
--
--      dT_room/dt = (T_forcing(t) - T_room) / tau
--
--    We discretize this over the past N hours of irradiance history
--    using simple forward Euler integration, starting from ambient temp
--    as the initial condition (i.e. "no excess heat stored" at t-12h).
-- ============================================================

-- sol-air temperature at a single point in time
function fl_mod.sol_air_temp_c(ambient_c, irradiance_wm2)
  local alpha = fl_mod.config.wall_absorptivity
  local h = fl_mod.config.surface_heat_transfer_h
  return ambient_c + (alpha * irradiance_wm2) / h
end

-- infiltration: how strongly T_room is pulled toward CURRENT outdoor air temp,
-- independent of the wall's stored heat. This models air exchange through gaps,
-- cracked windows, non-airtight construction -- the "trying to be a house" case.
-- Set to 0 for a sealed worst-case room (hostel/hotel, fixed windows, no airflow
-- path) where the only heat-loss route is slow conduction back through the wall
-- itself, i.e. the original lag-only behavior.
fl_mod.config.infiltration_time_constant_hours = 4.0  -- how fast T_room chases outdoor air
                                                   -- (separate, faster constant than
                                                   -- the wall's tau -- air exchange is
                                                   -- typically quicker than wall conduction)

--[[
  Compute T_room via Euler-integrated first-order lag, now with two competing
  pull terms: the wall's stored/re-radiated heat (T_forcing, slow, tau_hours),
  and infiltration toward current outdoor air (fast, infiltration_time_constant_hours).

  history: array of { ambient_c = <C>, irradiance_wm2 = <W/m^2> },
           ordered oldest -> newest, one entry per hour.

  worst_case: if true, disables infiltration entirely (sealed room, e.g. hostel/
              hotel with no operable window/airflow path) -- reproduces the
              original lag-only behavior, room heat has nowhere to go but slowly
              back out through the wall.

  Returns T_room in Celsius at the final (current) timestep.
]]
function fl_mod.lagged_room_temp_c(history, worst_case)
  assert(#history >= 2, "need at least 2 history points to integrate")
  worst_case = worst_case or false

  local tau_wall_hours = fl_mod.config.wall_time_constant_hours
  local tau_infil_hours = fl_mod.config.infiltration_time_constant_hours
  local dt = 1.0 -- assume hourly samples

  local T_room = history[1].ambient_c

  for i = 1, #history do
    local sample = history[i]
    local T_forcing = fl_mod.sol_air_temp_c(sample.ambient_c, sample.irradiance_wm2)

    local wall_pull = (dt / tau_wall_hours) * (T_forcing - T_room)
    local infil_pull = 0.0
    if not worst_case then
      infil_pull = (dt / tau_infil_hours) * (sample.ambient_c - T_room)
    end

    T_room = T_room + wall_pull + infil_pull
  end

  return T_room
end

function fl_mod.direct_indoors_c(rh, history, worst_case)
  local T_room = fl_mod.lagged_room_temp_c(history, worst_case)
  -- Feed the lagged room temperature into heat index as the effective
  -- ambient temperature a person indoors is actually sitting in.
  -- Wind is not applied here (still air, direct-indoors case by definition).
  return fl_mod.heat_index_c(T_room, rh)
end

-- ============================================================
-- State selection
-- ============================================================

local glasshouse = gh_mod

--[[
  Top-level entry point.

  params = {
    temp_c          = <current ambient air temp, C>,
    rh              = <relative humidity, %>,
    wind_ms         = <wind speed, m/s>,
    direct_wm2      = <direct-beam radiation, W/m^2>,   -- Open-Meteo direct_radiation
    diffuse_wm2     = <diffuse radiation, W/m^2>,        -- Open-Meteo diffuse_radiation
    day_of_year     = <1-365/366>,
    hour_utc        = <decimal UTC hour>,
    lat_deg, lon_deg = <coordinates>,
    location        = "indoor" | "outdoor" | "glasshouse",   -- user-set, required
    shaded          = true | false,           -- for outdoor/indoor: user-set exposure.
                                               -- NOT used for glasshouse (glazing has
                                               -- no opaque shade state -- use
                                               -- shading_factor instead, see below)
    history         = { ... }                 -- required only for indoor + shaded=false
                                               -- (direct_indoors); see lagged_room_temp_c
    worst_case_sealed_room = true | false,    -- indoor + shaded=false only: disables
                                               -- infiltration for a fully sealed room

    -- glasshouse-only params (all optional, fall back to glasshouse.config defaults):
    glasshouse_vented          = true | false,  -- false (default) = sealed, worst case;
                                                 -- true = stack-effect passive ventilation
    glasshouse_area_m2         = <total glazed envelope area>,
    glasshouse_volume_m3       = <interior air volume>,
    glasshouse_floor_area_m2   = <required if glasshouse_vented=true, for ASABE vent sizing>,
    glasshouse_vent_height_m   = <required if glasshouse_vented=true, inlet-outlet rise>,
    glasshouse_shgc            = <Solar Heat Gain Coefficient, 0-1>,
    glasshouse_U_value         = <glazing U-value, W/m^2/K>,
    glasshouse_shading_factor  = <1.0 = no shading, down to ~0.3 = heavy shading>,
    glasshouse_ach             = <sealed variant only: air changes/hour, default 1.0>,
  }

  Solar geometry (cos of zenith angle) is computed from real sun position
  given day_of_year/hour_utc/lat/lon for outdoor states. shaded/direct is
  still a user (or app-inferred) choice about what's actually overhead.

  Returns: feels_like_c (number), state (string label)
    Note: for location="glasshouse", if the result exceeds
    glasshouse.HAZARD_THRESHOLD_C, feels_like_c is returned as nil and the
    state label indicates a hazard rather than a feels-like temperature --
    callers MUST check for this rather than assuming a number.
]]
function fl_mod.compute(params)
  assert(params.location == "indoor" or params.location == "outdoor" or params.location == "glasshouse",
    "params.location must be 'indoor', 'outdoor', or 'glasshouse'")

  local warnings = {}
  local function warn_if_present(key, message)
    if params[key] ~= nil then
      table.insert(warnings, message)
    end
  end

  if params.location == "glasshouse" then
    warn_if_present("shaded",
      "params.shaded is ignored for location=glasshouse (glazing has no opaque shade state -- use glasshouse_shading_factor instead)")
    warn_if_present("history",
      "params.history is ignored for location=glasshouse (that's for indoor+direct's wall lag model -- glasshouse uses its own equilibrium formula)")
    warn_if_present("worst_case_sealed_room",
      "params.worst_case_sealed_room is ignored for location=glasshouse (use glasshouse_vented=false for the sealed/worst-case variant instead)")
    warn_if_present("custom_alpha",
      "params.custom_alpha is ignored for location=glasshouse (use glasshouse_shgc instead -- glazing heat gain is governed by SHGC, not wall absorptivity)")
    warn_if_present("custom_tau_hours",
      "params.custom_tau_hours is ignored for location=glasshouse (glazing has negligible thermal mass, so there's no wall time constant to apply)")

    assert(type(params.temp_c) == "number", "glasshouse requires numeric temp_c")
    assert(type(params.rh) == "number", "glasshouse requires numeric rh")
    assert(type(params.glasshouse_area_m2) == "number", "glasshouse requires numeric glasshouse_area_m2")
    assert(type(params.glasshouse_volume_m3) == "number", "glasshouse requires numeric glasshouse_volume_m3")
    assert(params.direct_wm2 ~= nil or params.irradiance_wm2 ~= nil,
      "glasshouse requires either direct_wm2 (+ optional diffuse_wm2) or irradiance_wm2")

    local T_room
    local vented = params.glasshouse_vented or false
    local state = vented and "glasshouse_vented" or "glasshouse_sealed"

    if vented then
      assert(type(params.glasshouse_floor_area_m2) == "number", "glasshouse_vented requires numeric glasshouse_floor_area_m2")
      assert(type(params.glasshouse_vent_height_m) == "number", "glasshouse_vented requires numeric glasshouse_vent_height_m")
      T_room = glasshouse.glasshouse_vented_equilibrium_temp_c(
        params.direct_wm2 and (params.direct_wm2 + (params.diffuse_wm2 or 0)) or params.irradiance_wm2,
        params.temp_c,
        params.glasshouse_area_m2, params.glasshouse_volume_m3,
        params.glasshouse_shgc, params.glasshouse_U_value, params.glasshouse_shading_factor,
        params.glasshouse_floor_area_m2, params.glasshouse_vent_height_m)
    else
      T_room = glasshouse.glasshouse_equilibrium_temp_c(
        params.direct_wm2 and (params.direct_wm2 + (params.diffuse_wm2 or 0)) or params.irradiance_wm2,
        params.temp_c,
        params.glasshouse_area_m2, params.glasshouse_volume_m3,
        params.glasshouse_shgc, params.glasshouse_U_value, params.glasshouse_shading_factor,
        params.glasshouse_ach)
    end

    if glasshouse.is_hazardous(T_room) then
      return nil, state .. "_HAZARD", warnings
    end

    return fl_mod.heat_index_c(T_room, params.rh), state, warnings
  end

  -- Note: glasshouse-only geometry/glazing params (glasshouse_area_m2,
  -- glasshouse_shgc, etc.) are silently ignored here if present -- that's
  -- much more likely a caller passing a fixed superset of fields (e.g. a
  -- form or struct that always populates every possible key) than someone
  -- under a genuine misconception about how the model works, so it's not
  -- worth erroring on. Contrast with `shaded`/history/etc. below, which
  -- DO get rejected loudly, because passing those in the wrong place
  -- signals a likely misunderstanding of which physical mechanism applies
  -- where (see the glasshouse branch above for the same reasoning in
  -- reverse).

  assert(type(params.temp_c) == "number" or params.location == "indoor",
    "outdoor requires numeric temp_c") -- indoor+direct doesn't need temp_c (uses history instead)
  assert(type(params.rh) == "number", params.location .. " requires numeric rh")
  assert(params.shaded ~= nil, "params.shaded must be true or false (user-set)")

  -- history/worst_case_sealed_room/custom_alpha/custom_tau_hours only apply
  -- to indoor+direct (the wall lag model). Warn (don't reject) if present
  -- elsewhere -- could be a genuine misconception about which state uses
  -- which mechanism, but could just as easily be a caller/IPC wrapper that
  -- always populates a fixed superset of fields regardless of state. Either
  -- way it doesn't impede computing a real answer, so surface it as a
  -- warning the caller can inspect rather than aborting the whole call.
  local applies_to_indoor_direct = (params.location == "indoor" and params.shaded == false)
  if not applies_to_indoor_direct then
    for _, k in ipairs({"history", "worst_case_sealed_room", "custom_alpha", "custom_tau_hours"}) do
      warn_if_present(k,
        "params." .. k .. " is ignored outside location=indoor with shaded=false (the direct_indoors wall lag model)")
    end
  end

  local state = (params.shaded and "shaded" or "direct") .. "_" .. (params.location == "outdoor" and "outdoors" or "indoors")

  local feels_like_c

  if params.location == "outdoor" then
    assert(type(params.wind_ms) == "number", "outdoor requires numeric wind_ms")
    assert(type(params.direct_wm2) == "number", "outdoor requires numeric direct_wm2")
    assert(type(params.diffuse_wm2) == "number", "outdoor requires numeric diffuse_wm2")
    assert(type(params.day_of_year) == "number", "outdoor requires numeric day_of_year")
    assert(type(params.hour_utc) == "number", "outdoor requires numeric hour_utc")
    assert(type(params.lat_deg) == "number", "outdoor requires numeric lat_deg")
    assert(type(params.lon_deg) == "number", "outdoor requires numeric lon_deg")

    local cos_zenith = solar_position.cos_zenith_clamped(
      params.day_of_year, params.hour_utc, params.lat_deg, params.lon_deg)
    feels_like_c = fl_mod.outdoors_c(params.temp_c, params.rh, params.wind_ms,
      params.direct_wm2, params.diffuse_wm2, cos_zenith, params.shaded)

  else -- indoor
    if params.shaded then
      assert(type(params.temp_c) == "number", "shaded indoors requires numeric temp_c")
      assert(type(params.wind_ms) == "number", "shaded indoors requires numeric wind_ms")
      feels_like_c = fl_mod.shaded_indoors_c(params.temp_c, params.rh, params.wind_ms)
    else
      assert(params.history, "direct_indoors requires params.history (past irradiance/ambient data)")
      feels_like_c = fl_mod.direct_indoors_c(params.rh, params.history, params.worst_case_sealed_room)
    end
  end

  return feels_like_c, state, warnings
end


-- ============================================================
-- CLI entry point: ffmpeg-style flags in, newline-separated
-- key=value (INI-style) on stdout.
--
-- Usage:
--   feelslike -location outdoor -shaded true -temp_c 31.3 -rh 61 \
--             -wind_ms 3.7 -direct_wm2 646.4 -diffuse_wm2 161.6 \
--             -day_of_year 221 -hour_utc 5 -lat_deg 3.4886 -lon_deg 103.3975
--
--   feelslike -location indoor -shaded false -rh 85 \
--             -worst_case_sealed_room true \
--             -ambience-irr_hist "32.1:816 30.1:737 29.5:625 29.6:402 29.3:274 29.0:102 28.7:3 28.8:0 28.9:0 28.9:0 28.7:0 28.1:0"
--
-- All flags are "-name value" (single dash, space-separated, ffmpeg-
-- style). Booleans take literal "true"/"false". Numbers are parsed as
-- Lua numbers. -ambience-irr_hist takes a single SPACE-separated string
-- of "ambient_c:irradiance_wm2" pairs, oldest first (12 entries expected
-- for direct_indoors). Ambient and irradiance are kept linked per-hour
-- rather than passed as two separate flat lists, so the pairing can't
-- silently desync (wrong count, misaligned order) between the two.
--
-- Output on success: newline-separated key=value pairs, e.g.
--   feels_like_c=39.914202
--   state=direct_outdoors
--   status=ok
--
-- Output on hazard (glasshouse exceeding solver range):
--   feels_like_c=
--   state=glasshouse_sealed_HAZARD
--   status=hazard
--
-- Output on error (missing/invalid params):
--   status=error
--   error=<message>
--
-- Exit code: 0 on ok or hazard (both are valid model outputs), 1 on error.
-- ============================================================

local function parse_bool(s)
  if s == "true" then return true
  elseif s == "false" then return false
  else return nil end
end

local function parse_args(argv)
  local params = {}
  local i = 1
  while i <= #argv do
    local flag = argv[i]
    if flag:sub(1, 1) ~= "-" then
      error("expected a -flag, got: " .. tostring(flag))
    end
    local key = flag:sub(2)
    local value = argv[i + 1]
    if value == nil then
      error("flag -" .. key .. " is missing a value")
    end

    if key == "ambience-irr_hist" then
      -- "amb:irr amb:irr ..." (space-separated) -> array of {ambient_c=, irradiance_wm2=}
      local history = {}
      for pair in value:gmatch("%S+") do
        local amb_str, irr_str = pair:match("([^:]+):([^:]+)")
        if not amb_str then
          error("malformed -ambience-irr_hist entry: " .. pair .. " (expected ambient:irradiance)")
        end
        table.insert(history, {
          ambient_c = tonumber(amb_str),
          irradiance_wm2 = tonumber(irr_str),
        })
      end
      params.history = history
    elseif key == "location" then
      params.location = value
    else
      -- try bool, then number, then fall back to raw string
      local b = parse_bool(value)
      if b ~= nil then
        params[key] = b
      else
        local n = tonumber(value)
        if n ~= nil then
          params[key] = n
        else
          params[key] = value
        end
      end
    end

    i = i + 2
  end
  return params
end

local function print_kv(key, value)
  if value == nil then
    print(key .. "=")
  elseif type(value) == "number" then
    print(key .. "=" .. string.format("%.6f", value))
  else
    print(key .. "=" .. tostring(value))
  end
end

if arg then
  local ok, params_or_err = pcall(parse_args, arg)

  if not ok then
    print_kv("status", "error")
    print_kv("error", params_or_err)
    os.exit(1)
  end

  local params = params_or_err

  local compute_ok, result_or_err, state, warnings = pcall(fl_mod.compute, params)

  if not compute_ok then
    print_kv("status", "error")
    print_kv("error", result_or_err)
    print_kv("warnings", "none")
    os.exit(1)
  end

  local feels_like_c = result_or_err

  print_kv("feels_like_c", feels_like_c)
  print_kv("state", state)

  if feels_like_c == nil then
    print_kv("status", "hazard")
  else
    print_kv("status", "ok")
  end

  -- warnings: always present as a key so a caller can rely on its
  -- existence rather than needing to check for it. "none" when empty,
  -- otherwise a semicolon-joined list (semicolon, not newline, since
  -- this whole output format is one-value-per-line -- a warning message
  -- containing a literal newline would break the KV parsing downstream)
  if warnings and #warnings > 0 then
    print_kv("warnings", table.concat(warnings, "; "))
  else
    print_kv("warnings", "none")
  end

  os.exit(0)
end

return fl_mod -- the main entry point (fl_mod.compute etc.), unchanged for require() use
