--[[
  wbgt.lua

  Wet Bulb Globe Temperature (WBGT), outdoor/sun-exposed variant only --
  OSHA/military/sports heat-safety guidelines require this specific,
  standardized metric by name, separate from feels_like_c (Lu-Romps
  Extended Heat Index is already more direct/accurate physics -- WBGT is
  not an improvement to that, just a second, differently-standardized
  number some callers need for compliance). See handoff/HANDOFF.md's v3
  variable-audit entry.

  Faithfully ported from the real Liljegren, Carter, Amos & Craig (2008)
  "Modeling the Wet Bulb Globe Temperature Using Standard Meteorological
  Measurements" (J Occup Environ Hyg 5(10):645-655) algorithm, via its
  widely-used C reference port (github.com/mdljts/wbgt, itself a
  translation of Liljegren's original Fortran) -- same faithful-port
  methodology as solar_gain.lua's SolarCal derivation. Extracted and
  cross-checked against the primary paper and other independent ports
  (R: anacv/HeatStress, Cython: PyWBGT) 2026-08-12; no formula/constant
  disagreements found among sources.

  NOT ported from the C source (deliberately out of scope, see
  handoff/HANDOFF.md):
  - solarposition() -- Liljegren's own ~230-line ephemeris. This project
    already computes solar position for SolarCal (solar_position.lua);
    the caller passes cza (cosine of solar zenith angle) directly rather
    than this module re-deriving it from date/time/lat/lon a second time.
  - est_wind_speed()/stab_srdt() -- the EPA stability-class wind-height
    adjustment (~150+ lines). wind_ms is fed directly into the
    convective-coefficient formulas below with NO height adjustment --
    Liljegren's own code assumes wind is measured at REF_HEIGHT=2.0m;
    this project's wind_ms is typically a higher (e.g. 10m) meteorological
    reading elsewhere. Deferred, not silently ignored -- see
    handoff/HANDOFF.md.
  - calc_solar_parameters()'s own fdir (direct-beam fraction) estimator,
    an empirical clearness-index fit (Liljegren et al. 2008 Eq. 13) built
    for callers who only have a single global-solar reading. This project
    already has real, separately-measured direct_wm2/diffuse_wm2
    (Open-Meteo) -- fdir = direct_wm2/(direct_wm2+diffuse_wm2) is used
    instead, a deliberate, more-accurate-than-the-original substitution
    given better input data (consistent with solar_gain.lua's identical
    deviation for the same reason). Correspondingly, this module does NOT
    port Liljegren's normsolar-based clamp/rescale of the solar input --
    this project already trusts real measured/forecast irradiance
    elsewhere (see CLAUDE.md's Validation discipline section) rather than
    re-deriving or re-bounding it against a theoretical clear-sky max.

  Indoor/no-sun WBGT is NOT implemented here. Liljegren's algorithm only
  ever produces the outdoor formula (0.1*Tair+0.2*Tg+0.7*Tnwb) -- there is
  no solar==0 special case in the source. A commonly-cited indoor formula
  (WBGT=0.7*Tnwb+0.3*Tg) exists but is a SEPARATE lineage (ISO 7243,
  historically paired with a physically measured globe reading, not
  Liljegren's modeled Tg) whose atmosphere/sky-view-factor assumptions
  don't straightforwardly hold indoors (no open sky, a room isn't
  atmosphere-radiating the way this Tg solve assumes). Deferred as a
  separate task -- see handoff/HANDOFF.md.
]]

local M = {}

-- ============================================================
-- Constants (Liljegren et al. 2008 / the C reference port). Values are
-- the model's own assumed sensor/surface properties, not this project's
-- guesses -- see handoff/HANDOFF.md for the full constants table this
-- was extracted from.
-- ============================================================

local STEFANB = 5.6696e-8     -- W/(m^2*K^4), Stefan-Boltzmann constant
local CP = 1003.5             -- J/(kg*K), specific heat of air
local M_AIR = 28.97           -- g/mol, molar mass of dry air
local M_H2O = 18.015          -- g/mol, molar mass of water
local RATIO = CP * M_AIR / M_H2O -- psychrometric-constant-analog conversion
local R_GAS = 8314.34         -- J/(kmol*K), universal gas constant
local R_AIR = R_GAS / M_AIR   -- J/(kg*K), specific gas constant, dry air
local PR = CP / (CP + 1.25 * R_AIR) -- Prandtl number of air (Eucken-relation-consistent)

local EMIS_WICK = 0.95
local ALB_WICK = 0.4
local D_WICK = 0.007          -- m, wick diameter (7mm)
local L_WICK = 0.0254         -- m, wick length (1 inch)

local EMIS_GLOBE = 0.95
local ALB_GLOBE = 0.05
local D_GLOBE = 0.0508        -- m, globe diameter (2in, ISO 7726 standard globe)

local EMIS_SFC = 0.999
local ALB_SFC = 0.45

local MIN_SPEED = 0.13        -- m/s, wind speed floor (avoids div-by-zero at low Re)
local CONVERGENCE = 0.02      -- K, iteration tolerance for Tg/Tnwb solves
local MAX_ITER = 500

local BEDINGFIELD_DREW_A = 0.56 -- Chilton-Colburn exponent (evap term & cylinder Nu)
local BEDINGFIELD_DREW_B = 0.281
local BEDINGFIELD_DREW_C = 0.4

-- ============================================================
-- Psychrometric / transport-property helpers, all Kelvin/mb in, per
-- Liljegren's own cited sources (see handoff/HANDOFF.md's constants
-- table for full attribution: Buck 1981, BSL, Van Wylen & Sonntag, Oke).
-- ============================================================

-- Buck (1981) fit to Wexler (1976), saturation vapor pressure, mb.
-- phase: 0 = liquid, 1 = ice.
local function esat(tk, phase)
  local es
  if phase == 1 then
    local y = (tk - 273.15) / (tk - 0.6)
    es = 6.1115 * math.exp(22.452 * y)
  else
    local y = (tk - 273.15) / (tk - 32.18)
    es = 6.1121 * math.exp(17.502 * y)
  end
  return 1.004 * es -- moist-air correction, valid for total pressure > 800mb
end

-- Bird, Stewart & Lightfoot p.23 -- Chapman-Enskog/Lennard-Jones viscosity of air, kg/(m*s).
local function viscosity(tair_k)
  local sigma, eps_kappa = 3.617, 97.0
  local tr = tair_k / eps_kappa
  local omega = (tr - 2.9) / 0.4 * (-0.034) + 1.048
  return 2.6693e-6 * math.sqrt(M_AIR * tair_k) / (sigma ^ 2 * omega)
end

-- BSL p.257 -- Eucken-type thermal conductivity of air, W/(m*K).
local function thermal_cond(tair_k)
  return (CP + 1.25 * R_AIR) * viscosity(tair_k)
end

-- BSL p.505 -- critical-property diffusivity of water vapor in air, m^2/s.
-- pair_mb: station pressure, mb.
local function diffusivity(tair_k, pair_mb)
  local pcrit_air, pcrit_h2o = 36.4, 218.0
  local tcrit_air, tcrit_h2o = 132.0, 647.3
  local a, b = 3.640e-4, 2.334
  local pcrit13 = (pcrit_air * pcrit_h2o) ^ (1 / 3)
  local tcrit512 = (tcrit_air * tcrit_h2o) ^ (5 / 12)
  local tcrit12 = math.sqrt(tcrit_air * tcrit_h2o)
  local mmix = math.sqrt(1 / M_AIR + 1 / M_H2O)
  local patm = pair_mb / 1013.25
  return a * (tair_k / tcrit12) ^ b * pcrit13 * tcrit512 * mmix / patm * 1e-4
end

-- Van Wylen & Sonntag Table A.1.1, linear fit, J/kg. Valid 283-313K.
local function evap(tair_k)
  return (313.15 - tair_k) / 30 * (-71100) + 2.4073e6
end

-- Oke, Boundary Layer Climates 2nd ed. p.373 -- clear-sky atmospheric emissivity.
-- rh_frac: 0-1.
local function emis_atm(tair_k, rh_frac)
  local e = rh_frac * esat(tair_k, 0)
  return 0.575 * e ^ 0.143
end

-- BSL p.409 -- convective coefficient, sphere in cross-flow (Ranz-Marshall-family).
local function h_sphere_in_air(diameter, tref_k, pair_mb, speed_ms)
  local density = pair_mb * 100 / (R_AIR * tref_k)
  local re = math.max(speed_ms, MIN_SPEED) * density * diameter / viscosity(tref_k)
  local nu = 2.0 + 0.6 * math.sqrt(re) * PR ^ (1 / 3)
  return nu * thermal_cond(tref_k) / diameter
end

-- Bedingfield & Drew eqn 32 -- convective coefficient, cylinder in cross-flow.
local function h_cylinder_in_air(diameter, tref_k, pair_mb, speed_ms)
  local density = pair_mb * 100 / (R_AIR * tref_k)
  local re = math.max(speed_ms, MIN_SPEED) * density * diameter / viscosity(tref_k)
  local nu = BEDINGFIELD_DREW_B * re ^ (1 - BEDINGFIELD_DREW_C) * PR ^ (1 - BEDINGFIELD_DREW_A)
  return nu * thermal_cond(tref_k) / diameter
end

-- ============================================================
-- Black globe temperature (Tglobe) -- radiative-convective energy
-- balance, damped fixed-point iteration (Liljegren's own scheme: 90/10
-- successive-substitution damping, not Newton/bisection).
--
-- cza: cosine of solar zenith angle. fdir: direct-beam fraction (0-1),
-- 0 whenever solar is 0 -- callers must pass fdir=0 at night/no-sun so
-- the 1/(2*cza) term is masked out (see note below on why this avoids a
-- div-by-zero/negative-cza issue without needing Liljegren's own
-- toasolar-based cza clamp).
--
-- Returns Tglobe (deg C), or nil on non-convergence.
-- ============================================================
local function tglobe_c(tair_c, rh_frac, pair_mb, speed_ms, solar_wm2, fdir, cza)
  local tair_k = tair_c + 273.15
  local tglobe_prev = tair_k
  local ea = emis_atm(tair_k, rh_frac)

  local direct_term = 0.0
  if fdir > 0 then
    -- fdir is only ever nonzero when solar > 0 (fed by direct_wm2>0), so
    -- cza here always corresponds to daytime -- but clamp defensively
    -- against a caller passing a degenerate near-zero cza with nonzero
    -- fdir, matching Liljegren's own CZA_MIN=0.00873 numerical guard.
    direct_term = fdir * (1.0 / (2.0 * math.max(cza, 0.00873)) - 1.0)
  end

  for _ = 1, MAX_ITER do
    local tref = 0.5 * (tglobe_prev + tair_k)
    local h = h_sphere_in_air(D_GLOBE, tref, pair_mb, speed_ms)

    local base = 0.5 * (ea * tair_k ^ 4 + EMIS_SFC * tair_k ^ 4)
      - h / (STEFANB * EMIS_GLOBE) * (tglobe_prev - tair_k)
      + solar_wm2 / (2.0 * STEFANB * EMIS_GLOBE) * (1.0 - ALB_GLOBE)
        * (direct_term + 1.0 + ALB_SFC)

    if base < 0 then return nil end -- no real 4th root -- non-physical inputs
    local tglobe_new = base ^ 0.25

    if math.abs(tglobe_new - tglobe_prev) < CONVERGENCE then
      return tglobe_new - 273.15
    end
    tglobe_prev = 0.9 * tglobe_prev + 0.1 * tglobe_new
  end
  return nil
end

-- ============================================================
-- Natural wet bulb temperature (Twb) -- same damped fixed-point scheme.
-- rad: true for the real natural wet bulb (radiation term included),
-- false for the plain psychrometric wet bulb (no radiation) -- the same
-- solver produces both in the original code; this module only needs the
-- rad=true case for WBGT, exposed as an internal helper.
--
-- Returns Twb (deg C), or nil on non-convergence.
-- ============================================================
local function twb_c(tair_c, rh_frac, pair_mb, speed_ms, solar_wm2, fdir, cza, rad)
  local tair_k = tair_c + 273.15
  local eair = rh_frac * esat(tair_k, 0)
  -- First guess: dew point of ambient air (Buck 1981 inverse).
  local z = math.log(eair / (6.1121 * 1.004))
  local twb_prev = 273.15 + 240.97 * z / (17.502 - z)
  local ea = emis_atm(tair_k, rh_frac)

  local sza = math.acos(math.max(-1.0, math.min(1.0, cza)))
  local direct_geom = 0.0
  if fdir > 0 then
    direct_geom = fdir * (math.tan(sza) / math.pi + 0.25 * D_WICK / L_WICK)
  end
  local diffuse_geom = (1.0 - fdir) * (1.0 + 0.25 * D_WICK / L_WICK)

  for _ = 1, MAX_ITER do
    local tref = 0.5 * (twb_prev + tair_k)
    local h = h_cylinder_in_air(D_WICK, tref, pair_mb, speed_ms)

    local fatm = STEFANB * EMIS_WICK * (0.5 * (ea * tair_k ^ 4 + EMIS_SFC * tair_k ^ 4) - twb_prev ^ 4)
      + (1.0 - ALB_WICK) * solar_wm2 * (diffuse_geom + direct_geom + ALB_SFC)

    local density = pair_mb * 100 / (R_AIR * tref)
    local sc = viscosity(tref) / (density * diffusivity(tref, pair_mb))
    local ewick = esat(twb_prev, 0)

    local twb_new = tair_k
      - evap(tref) / RATIO * (ewick - eair) / (pair_mb - ewick) * (PR / sc) ^ BEDINGFIELD_DREW_A
      + (rad and (fatm / h) or 0.0)

    if math.abs(twb_new - twb_prev) < CONVERGENCE then
      return twb_new - 273.15
    end
    twb_prev = 0.9 * twb_prev + 0.1 * twb_new
  end
  return nil
end

--[[
  M.wbgt_outdoor_c(temp_c, rh, wind_ms, direct_wm2, diffuse_wm2, cza, pressure_hpa)

  temp_c, rh (0-100), wind_ms: same as the rest of this project.
  direct_wm2, diffuse_wm2: real measured/forecast solar (Open-Meteo).
  cza: cosine of solar zenith angle (0 = horizon, 1 = overhead) -- reuse
    this project's own solar_position.lua rather than a second ephemeris.
    Pass 0 or negative for night/sun-below-horizon; fdir is derived from
    direct_wm2/diffuse_wm2 and comes out 0 whenever both are 0, which
    correctly masks out the cza-dependent geometry terms regardless.
  pressure_hpa: optional, station pressure in mb/hPa. Defaults to 1013.25
    (sea-level standard atmosphere) if nil -- a real, flagged
    approximation (this project has no pressure input elsewhere); a
    caller with a real reading should supply it, since density/Reynolds
    number/diffusivity all depend on it.

  Returns wbgt_c, or nil on solver non-convergence (caller should surface
  a WBGT_NOCONVERGE-style warning in that case, not treat nil as 0).
]]
function M.wbgt_outdoor_c(temp_c, rh, wind_ms, direct_wm2, diffuse_wm2, cza, pressure_hpa)
  local pair_mb = pressure_hpa or 1013.25
  local rh_frac = rh / 100.0
  local total_solar = direct_wm2 + diffuse_wm2
  local fdir = (total_solar > 0) and (direct_wm2 / total_solar) or 0.0

  local tg = tglobe_c(temp_c, rh_frac, pair_mb, wind_ms, total_solar, fdir, cza)
  local tnwb = twb_c(temp_c, rh_frac, pair_mb, wind_ms, total_solar, fdir, cza, true)
  if tg == nil or tnwb == nil then
    return nil
  end

  return 0.1 * temp_c + 0.2 * tg + 0.7 * tnwb
end

return M
