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

  Indoor WBGT (2026-08-12, LIVE OPEN TASK #3 follow-up): WBGT_indoor =
  0.7*Tnwb + 0.3*Tg (no solar term) -- confirmed via OSHA's Technical
  Manual (Section III Ch.4, a live primary US-government source) and
  multiple independent secondary sources (NIOSH, AIHA), all mutually
  consistent; ISO 7243's own clause text remains paywalled/unreadable, so
  the specific "ISO 7243" attribution is MEDIUM confidence even though
  the formula itself is HIGH confidence. This is a SEPARATE lineage from
  Liljegren's outdoor Tg solve (which assumes open-sky/atmospheric
  radiative exchange) -- indoors there is no sky, so Tg is instead
  derived from an assumed mean radiant temperature (Tr, defaulting to
  indoor air temp -- this project has no separate indoor surface-temp
  model) via the standard globe heat-balance:

    t_r = [t_g^4 + (h_cg/(EMIS_GLOBE_STD*D_GLOBE_STD^0.4))*(t_g-t_a)]^(1/4)  (Kelvin)

  General form: Teitelbaum, Chen, Meggers, Guo, Houchois, Pantelic &
  Rysanek, "Globe thermometer free convection error potentials",
  Scientific Reports 10:2652 (2020), Eq.1-2 (D_GLOBE_STD=0.15m,
  EMIS_GLOBE_STD=0.95, the 150mm standard globe -- NOT the same globe as
  the outdoor solve's D_GLOBE=0.0508m/2in). h_cg (the convective
  coefficient) uses the max of two real, peer-reviewed, experimentally-
  validated correlations from d'Ambrosio Alfano, Dell'Isola, Ficco,
  Palella & Riccio, "Small globes and pocket heat stress meters for WBGT
  and PHS evaluations", Building and Environment 226:109781 (2022),
  Eq.7-8 -- chosen over the older ISO 7726/McIntyre coefficient because
  this paper's own controlled-black-enclosure experiments show that
  older coefficient underestimates radiative load by up to several C at
  low air velocity (exactly this project's typical indoor case), while
  Eq.7/8 bring the error to near-zero:
    natural: h_cg = 0.52/D^0.5 * |t_g-t_a|^0.475
    forced:  h_cg = 1.05*v_a^0.455/D^1.12
  Taking max(natural, forced) rather than assuming pure natural
  convection matches ISO 7726 practice (cross-checked independently via
  Elsevier's own literature-search assistant, which arrived at the same
  combined-equation substitution independently -- see
  handoff/HANDOFF.md's LIVE OPEN TASK #3 for the full citation trail).
  CONFIDENCE NOTE: the natural/forced coefficients (Eq.7/8) are HIGH
  confidence; substituting them into the Teitelbaum et al. general form
  above is MEDIUM confidence -- no source was found that shows this
  exact combination in one place (both my own reasoning and Elsevier's
  assistant converged on it independently, which is corroborating but
  not a citable single source).

  Indoor natural wet bulb (Tnwb) reuses this module's own twb_c() with
  rad=false (plain psychrometric wet bulb, no radiative term) -- no
  ISO 7243 indoor-specific radiative wet-bulb correction was found, and
  twb_c's existing rad=true radiative term is built around outdoor
  sky/ground assumptions (emis_atm, ALB_SFC) that don't apply indoors.
  This is a real, flagged simplification (indoor Tnwb ignores any
  radiant asymmetry the wick itself would sense), not a researched
  indoor-specific formula.

  Indoor air velocity: reuses whatever this project's caller already has
  per indoor state (shaded_indoors' wind_ms*indoor_wind_factor, or 0.0
  for direct_indoors which has no wind_ms input at all -- see
  therefeel.lua's compute() wiring). Same "use what's already available,
  flag what isn't" treatment as the rest of this module.

  Outdoor wind-height adjustment (2026-08-12, LIVE OPEN TASK #3's second
  follow-up): faithfully ported from est_wind_speed()/stab_srdt(), the
  EPA stability-class wind-height adjustment previously scoped OUT of
  the initial outdoor port. Both functions are cited in-source to
  EPA-454/R-99-005 ("Meteorological Monitoring Guidance for Regulatory
  Modeling Applications", Feb 2000, US EPA OAQPS), Section 6.2.5 (wind
  power-law extrapolation) and Section 6.4.2 (the Solar Radiation/Delta-T
  stability classification method, "SRDT", based on Bowen, Dewart & Chen
  1983) -- the actual EPA PDF was fetched and read directly (2026-08-12)
  to verify these tables, per this project's usual primary-source
  discipline, rather than trusting the C port's numbers as-is.

  DISCREPANCY FOUND AND CORRECTED: the widely-copied C reference port's
  nighttime stability lookup table has a real transcription bug at the
  "wind speed 2.0-2.5 m/s" row -- it duplicates the "<2.0 m/s" row's
  values (stability E for dT<0, F for dT>=0) instead of the EPA
  document's actual Table 6-7 values for that row (D for dT<0, E for
  dT>=0). Confirmed via direct extraction of EPA-454/R-99-005's Table 6-7
  (pdftotext -layout, since the PDF's raw text stream doesn't preserve
  column alignment without it). This module implements the EPA-correct
  table below, NOT the C port's table -- same "primary source overrides
  a popular secondary copy" resolution as the CIBSE table-entry
  correction elsewhere in this project (see handoff/HANDOFF.md task #2).
  The daytime table and both urban/rural power-law exponent tables
  (Table 6-2) matched the C port exactly; no other corrections needed.

  New inputs this subsystem needs beyond the base outdoor call (all
  optional, all genuinely new data this project never had before):
  - wind_height_m: the height wind_ms was actually measured at. Defaults
    to 10m if omitted (this project's own documented assumption
    elsewhere about wind_ms being "typically a higher (e.g. 10m)
    meteorological reading" -- see CLAUDE.md). The whole adjustment is a
    no-op if this equals REF_HEIGHT_WIND=2.0m exactly.
  - dt_c: nighttime-only, a two-level vertical temperature difference
    (upper level minus lower level, e.g. Liljegren's own reference
    example is T(10m)-T(2m)), needed only to pick between the dT<0 vs.
    dT>=0 column of the nighttime stability table. This project has no
    two-level temperature measurement anywhere -- if omitted, defaults
    to the dT<0 (no inversion, near-neutral) column rather than the more
    stable dT>=0 (inversion) column, i.e. the less-extreme assumption
    when the real data isn't available.
  - urban: terrain classification (true=urban, false=rural), selects
    which of Table 6-2's two exponent columns to use. Defaults to false
    (rural) if omitted -- no strong argument either way for this
    project's typical use case, so this just matches a generic
    open-country meteorological siting assumption rather than assuming
    either extreme.
  This is a strict wind-speed substitution only: nothing else in
  tglobe_c/twb_c changes. Reuses cza (already passed to wbgt_outdoor_c)
  for the daytime/nighttime split -- no dependency on Liljegren's own
  solarposition() ephemeris beyond that, matching this project's existing
  cza-substitution strategy for the rest of this module.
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

-- Indoor-only: 150mm standard globe (d'Ambrosio Alfano et al. 2022 / ISO
-- 7726 standard globe) -- distinct from D_GLOBE above, which is the
-- outdoor solve's 2in/0.0508m globe from Liljegren's own source.
local D_GLOBE_STD = 0.15
local EMIS_GLOBE_STD = 0.95

-- EPA-454/R-99-005 Sec 6.2.5 -- wind-height adjustment reference height,
-- distinct from D_GLOBE_STD's indoor globe diameter despite unrelated meaning.
local REF_HEIGHT_WIND = 2.0 -- m

-- EPA-454/R-99-005 Table 6-2 -- power-law wind-profile exponents by
-- Pasquill-Gifford stability class (index 1=A .. 6=F), urban vs rural.
-- Verified against the primary EPA PDF (2026-08-12), matches the C port exactly.
local WIND_EXP_URBAN = { 0.15, 0.15, 0.20, 0.25, 0.30, 0.30 }
local WIND_EXP_RURAL = { 0.07, 0.07, 0.10, 0.15, 0.35, 0.55 }

-- EPA-454/R-99-005 Table 6-7 (the "SRDT" method, Bowen, Dewart & Chen
-- 1983) -- Pasquill-Gifford stability class (1=A .. 6=F) as a function of
-- daytime solar radiation or nighttime vertical temperature gradient,
-- each crossed with wind speed. Verified against the primary EPA PDF
-- (2026-08-12) via pdftotext -layout -- see this file's header for the
-- real transcription bug found and corrected vs. the widely-copied C
-- reference port (its nighttime 2.0-2.5 m/s row wrongly duplicated the
-- <2.0 m/s row instead of using Table 6-7's actual D/E values).
--
-- Row index (wind speed bin, m/s): day 0=<2, 1=2-3, 2=3-5, 3=5-6, 4=>=6;
--                                  night 0=<2.0, 1=2.0-2.5, 2=>=2.5.
-- Day column index (solar W/m^2): 0=>=925, 1=675-925, 2=175-675, 3=<175.
-- Night column index (dT degC):   0=dT<0, 1=dT>=0.
local SRDT_DAY = {
  { 1, 1, 2, 4 },
  { 1, 2, 3, 4 },
  { 2, 2, 3, 4 },
  { 3, 3, 4, 4 },
  { 3, 4, 4, 4 },
}
local SRDT_NIGHT = {
  { 5, 6 },
  { 4, 5 }, -- EPA-correct D,E -- the C port wrongly repeats the <2.0 row's E,F here
  { 4, 4 },
}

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

-- d'Ambrosio Alfano et al. 2022 Eq.7 -- natural (free) convection globe
-- coefficient, W/(m^2*K). diameter in m; tg_k/ta_k in Kelvin (only their
-- difference matters, so C would work identically).
local function h_cg_natural(diameter, tg_k, ta_k)
  return 0.52 / diameter ^ 0.5 * math.abs(tg_k - ta_k) ^ 0.475
end

-- d'Ambrosio Alfano et al. 2022 Eq.8 -- forced convection globe coefficient, W/(m^2*K).
local function h_cg_forced(diameter, speed_ms)
  return 1.05 * speed_ms ^ 0.455 / diameter ^ 1.12
end

-- ============================================================
-- Indoor black globe temperature (Tg), solved from an assumed mean
-- radiant temperature (Tr) rather than Liljegren's outdoor sky-radiative
-- balance -- see this file's header for the full derivation and
-- confidence notes. Same damped fixed-point scheme as tglobe_c/twb_c.
--
-- Returns Tglobe (deg C), or nil on non-convergence.
-- ============================================================
local function tglobe_indoor_c(tr_c, tair_c, air_velocity_ms)
  local tr_k = tr_c + 273.15
  local tair_k = tair_c + 273.15
  local tglobe_prev = tair_k
  local v_a = air_velocity_ms or 0.0

  for _ = 1, MAX_ITER do
    local h_natural = h_cg_natural(D_GLOBE_STD, tglobe_prev, tair_k)
    local h_forced = (v_a > 0) and h_cg_forced(D_GLOBE_STD, v_a) or 0.0
    local h_cg = math.max(h_natural, h_forced) -- ISO 7726 practice: larger of the two regimes

    local base = tr_k ^ 4 - (h_cg / (EMIS_GLOBE_STD * D_GLOBE_STD ^ 0.4)) * (tglobe_prev - tair_k)
    if base < 0 then return nil end
    local tglobe_new = base ^ 0.25

    if math.abs(tglobe_new - tglobe_prev) < CONVERGENCE then
      return tglobe_new - 273.15
    end
    tglobe_prev = 0.9 * tglobe_prev + 0.1 * tglobe_new
  end
  return nil
end

--[[
  M.wbgt_indoor_c(temp_c, rh, air_velocity_ms, tr_c, pressure_hpa)

  temp_c, rh (0-100): indoor air temperature/humidity (already the
    caller's resolved indoor values -- e.g. therefeel.lua's T_room for
    direct_indoors, or temp_c directly for shaded_indoors).
  air_velocity_ms: indoor air speed; 0.0 for still/sealed air (natural
    convection only, direct_indoors' case -- no wind_ms input exists
    there).
  tr_c: assumed mean radiant temperature, deg C. Defaults to temp_c if
    nil (walls/furniture roughly in equilibrium with room air -- this
    project has no separate indoor surface-temp model to do better).
  pressure_hpa: optional, same meaning/default as wbgt_outdoor_c.

  Returns wbgt_c, or nil on solver non-convergence.
]]
function M.wbgt_indoor_c(temp_c, rh, air_velocity_ms, tr_c, pressure_hpa)
  local pair_mb = pressure_hpa or 1013.25
  local rh_frac = rh / 100.0
  local tr = tr_c or temp_c

  local tg = tglobe_indoor_c(tr, temp_c, air_velocity_ms or 0.0)
  local tnwb = twb_c(temp_c, rh_frac, pair_mb, air_velocity_ms or 0.0, 0.0, 0.0, 1.0, false)
  if tg == nil or tnwb == nil then
    return nil
  end

  return 0.7 * tnwb + 0.3 * tg
end

-- EPA-454/R-99-005 Sec 6.4.2 (the SRDT method) -- Pasquill-Gifford
-- stability class (1=A .. 6=F) from solar radiation (day) or vertical
-- temperature gradient (night), crossed with wind speed. dt_c may be nil
-- at night -- see wbgt_outdoor_c's dt_c doc comment for the default.
local function stab_srdt(daytime, speed_ms, solar_wm2, dt_c)
  if daytime then
    local j
    if solar_wm2 >= 925.0 then j = 1
    elseif solar_wm2 >= 675.0 then j = 2
    elseif solar_wm2 >= 175.0 then j = 3
    else j = 4 end

    local i
    if speed_ms >= 6.0 then i = 5
    elseif speed_ms >= 5.0 then i = 4
    elseif speed_ms >= 3.0 then i = 3
    elseif speed_ms >= 2.0 then i = 2
    else i = 1 end

    return SRDT_DAY[i][j]
  else
    -- dt_c=nil defaults to the dT<0 (near-neutral, no inversion) column.
    local j = (dt_c ~= nil and dt_c >= 0.0) and 2 or 1

    local i
    if speed_ms >= 2.5 then i = 3
    elseif speed_ms >= 2.0 then i = 2
    else i = 1 end

    return SRDT_NIGHT[i][j]
  end
end

-- EPA-454/R-99-005 Sec 6.2.5 -- power-law extrapolation of wind speed to
-- REF_HEIGHT_WIND (2.0m), the height Liljegren's convective-coefficient
-- formulas assume. No-op if measured_height_m already equals
-- REF_HEIGHT_WIND (matches the original C source's own gating check).
local function est_wind_speed(speed_ms, measured_height_m, stability_class, urban)
  if measured_height_m == REF_HEIGHT_WIND then
    return speed_ms
  end
  local exponent = (urban and WIND_EXP_URBAN or WIND_EXP_RURAL)[stability_class]
  local est_speed = speed_ms * (REF_HEIGHT_WIND / measured_height_m) ^ exponent
  return math.max(est_speed, MIN_SPEED)
end

--[[
  M.wbgt_outdoor_c(temp_c, rh, wind_ms, direct_wm2, diffuse_wm2, cza,
    pressure_hpa, wind_height_m, dt_c, urban)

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
  wind_height_m: optional, the height wind_ms was actually measured at.
    Defaults to 10m if nil (this project's own documented assumption
    about wind_ms elsewhere -- see CLAUDE.md). The EPA wind-height
    adjustment (est_wind_speed/stab_srdt, see this file's header) is a
    no-op if this equals 2.0m exactly.
  dt_c: optional, nighttime-only, a two-level vertical temperature
    difference (upper minus lower, deg C) used only to pick the
    stability table's dT<0 vs dT>=0 column. Defaults to the dT<0
    (near-neutral) column if nil -- this project has no two-level
    temperature measurement to supply a real value.
  urban: optional bool, terrain classification for the wind-height
    power-law exponent table. Defaults to false (rural) if nil.

  Returns wbgt_c, or nil on solver non-convergence (caller should surface
  a WBGT_NOCONVERGE-style warning in that case, not treat nil as 0).
]]
function M.wbgt_outdoor_c(temp_c, rh, wind_ms, direct_wm2, diffuse_wm2, cza, pressure_hpa,
    wind_height_m, dt_c, urban)
  local pair_mb = pressure_hpa or 1013.25
  local rh_frac = rh / 100.0
  local total_solar = direct_wm2 + diffuse_wm2
  local fdir = (total_solar > 0) and (direct_wm2 / total_solar) or 0.0

  local speed = wind_ms
  local measured_height = wind_height_m or 10.0
  if measured_height ~= REF_HEIGHT_WIND then
    local daytime = cza > 0
    local stability_class = stab_srdt(daytime, wind_ms, total_solar, dt_c)
    speed = est_wind_speed(wind_ms, measured_height, stability_class, urban or false)
  end

  local tg = tglobe_c(temp_c, rh_frac, pair_mb, speed, total_solar, fdir, cza)
  local tnwb = twb_c(temp_c, rh_frac, pair_mb, speed, total_solar, fdir, cza, true)
  if tg == nil or tnwb == nil then
    return nil
  end

  return 0.1 * temp_c + 0.2 * tg + 0.7 * tnwb
end

--[[
  M.evap_j_per_kg(tair_k)

  Public wrapper around the internal Van Wylen & Sonntag latent-heat-of-
  vaporization fit (see evap() above) -- exposed (2026-08-12) so other
  modules (rain_gain.lua's evaporative-cooling physics) can reuse the same
  cited formula rather than introducing a second, inconsistent one. Same
  precedent as heatindex_extended.lua's M.pvstar_c.
]]
function M.evap_j_per_kg(tair_k)
  return evap(tair_k)
end

return M
