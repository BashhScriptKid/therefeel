--[[
  therefeel.lua

  Four-state "feels like" temperature model.

  States (chosen by exposure, not just clock time):
    1. shaded_outdoors  - Rothfusz heat index only
    2. direct_outdoors  - heat index + instantaneous solar correction (AT-style)
    3. shaded_indoors   - heat index + attenuated wind, no radiation term
    4. direct_indoors   - heat index + lagged "stale room air" term driven by
                           sol-air temperature and a wall thermal time constant

  Solar state (shaded vs direct) defaults from clock time relative to solar
  noon: within +/- SOLAR_SHADE_WINDOW_HOURS of solar noon -> shaded (peak sun,
  people/buildings seek shade); outside that window -> direct.
  Indoor/outdoor is always user-set, never inferred.

  Units: Celsius, %RH, m/s wind, W/m^2 irradiance, hours.
]]

local M = {}

-- ============================================================
-- Tunable constants (v0.1 defaults, open to calibration)
-- ============================================================

M.config = {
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

  -- reference body activity/clothing for the clothing-surface-temperature
  -- solve (h_r derivation) -- ASHRAE 55: 70 W/m^2 = 1.2 met, "standing,
  -- relaxed" (matches this project's standing-posture default elsewhere);
  -- 0.36 clo = "walking shorts, short-sleeve shirt" (matches this
  -- project's hot-climate real test locations). See
  -- solar_gain.clothing_surface_temp_c and handoff/citations.md.
  solar_met_wm2 = 70.0,
  solar_clo = 0.36,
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

local heatindex_ext = require("heatindex_extended")

function M.heat_index_c(temp_c, rh)
  return heatindex_ext.heatindex_c(temp_c, rh)
end

-- ============================================================
-- 1b. Cold-weather alternative: NWS wind chill
--
--    The heat index above has no wind-chill term (it's a heat-stress
--    model -- humidity barely moves the needle in the cold, so it just
--    converges toward plain air temperature there). This is the
--    standard public NWS formula, opt-in via params.windchill, applied
--    only within its documented validity range (T<=10C/50F, wind>=1.34
--    m/s/3mph) -- outside that range it's not meaningfully different
--    from plain air temperature either, so we don't extrapolate it.
--    Source: NWS/JAG/TI 2001 formula, see handoff/citations.md.
-- ============================================================

M.config.wind_chill_max_temp_c = 10.0        -- NWS validity ceiling, 50F
M.config.wind_chill_min_wind_ms = 1.34112    -- NWS validity floor, 3mph

function M.wind_chill_c(temp_c, wind_ms)
  local T_f = c_to_f(temp_c)
  local V_mph = wind_ms * 2.236936
  local V_pow = V_mph ^ 0.16
  local WC_f = 35.74 + 0.6215 * T_f - 35.75 * V_pow + 0.4275 * T_f * V_pow
  return f_to_c(WC_f)
end

-- ============================================================
-- 1c. Indoor relative humidity derivation (opt-in)
--
--    direct_indoors and glasshouse both compute an indoor T_room that
--    can run well above outdoor ambient (solar heating, sealed room).
--    Without this, params.rh gets applied unchanged to that elevated
--    T_room -- but RH is temperature-dependent (RH = Pv/pvstar(T)), so
--    at roughly constant absolute moisture (no venting/moisture source)
--    RH should actually DROP as T_room rises above the outdoor
--    temperature the rh reading was taken at, the same way a sealed car
--    interior feels drier than the humid air outside it. Conserving
--    absolute vapor pressure (Pv) from outdoor conditions to T_room
--    captures that. Opt-in via params.derive_indoor_rh, since rh is
--    otherwise assumed to already BE the correct indoor value (a caller
--    with a real indoor hygrometer should not have it overridden).
-- ============================================================

function M.conserved_rh_percent(rh_outdoor_pct, T_outdoor_c, T_room_c)
  local Pv = (rh_outdoor_pct / 100.0) * heatindex_ext.pvstar_c(T_outdoor_c)
  local rh_room_pct = 100.0 * Pv / heatindex_ext.pvstar_c(T_room_c)
  return math.min(rh_room_pct, 100.0) -- vapor pressure can't exceed saturation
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

local solar_position = require("solar_position")
local solar_gain = require("solar_gain")
local wbgt = require("wbgt")
local rain_gain = require("rain_gain")

--[[
  solar_correction_c(temp_c, direct_wm2, diffuse_wm2, wind_ms, altitude_deg,
                      shaded, solar_asw, solar_posture, solar_svv)

  Real ASHRAE 55 Appendix C SolarCal methodology (solar_gain.lua), not a
  guessed direct/diffuse weighting -- see handoff/HANDOFF.md task #1 for
  the derivation. Superseded the old k_direct/k_diffuse constants (2026-08-10).

  temp_c: air temperature (C) -- needed for t_r = temp_c + delta_mrt, which
    feeds both the operative-temperature weighting and the h_r solve below.
  direct_wm2, diffuse_wm2: from Open-Meteo's direct_radiation / diffuse_radiation
  altitude_deg: solar altitude, degrees above horizon (0 = horizon, 90 = overhead)
  shaded: boolean -- true for shaded exposure, false for direct/unshaded.
    Shaded omits the direct-beam (fp-weighted) term entirely rather than
    using a complementary weight -- this is the structural fix for the
    direct/shaded inversion at low sun angles found 2026-08-10 (a shaded
    person could previously compute HOTTER than an unshaded one near
    sunrise/sunset; shade blocks the direct beam path, full stop, so it
    can no longer receive more direct-beam contribution than unshaded).
  solar_asw, solar_posture: optional, see M.compute's docstring. Default
    to ASHRAE's own stated defaults (0.7, "standing") if nil.
  solar_svv: optional, see M.compute's docstring. Sky view factor for the
    diffuse/reflected terms (Oke 1981 canyon geometry, or a direct value);
    defaults to 1.0 (fully open sky) if nil -- existing callers unaffected.
  solar_floor_reflectance: optional, see M.compute's docstring. Ground
    albedo for the ground-reflected solar term; defaults to 0.2 (generic
    urban/outdoor ground) if nil -- existing callers unaffected.

  SHARP (solar horizontal angle relative to body facing direction) is
  fixed at 0 (worst-case: always facing the sun) rather than exposed as a
  parameter -- consistent with this project's other worst-case-leaning
  defaults (e.g. worst_case_sealed_room). Most callers have no way to
  know a real person's actual orientation, and it changes constantly in
  practice; better to overestimate a heatstroke-relevant number than
  underestimate it.

  Converts the resulting delta_mrt (mean radiant temperature increase due
  to solar) into an effective air-temperature increment via ASHRAE's real
  operative-temperature formula, t_o = A*t_a + (1-A)*t_r (t_r = t_a +
  delta_mrt), so the increment fed into heat_index_c is (1-A)*delta_mrt.
  A = h_c/(h_c+h_r) (ASHRAE Fundamentals Ch.9 Eq.8, a real physical
  weighting, not curve-fit) -- see solar_correction_c's body for the h_c/
  h_r sourcing (handoff/citations.md has the full derivation; both h_c
  and h_r are now real formulas, resolved 2026-08-11).

  Returns: the effective temperature increment (deg C, see above), plus
  h_c and h_r (W/(m^2*K), 2026-08-12) as 2nd/3rd return values -- exposed
  so rain_correction_c can reuse the same convective/radiative
  coefficients rather than recomputing them a second time.
]]
function M.solar_correction_c(temp_c, direct_wm2, diffuse_wm2, wind_ms, altitude_deg, shaded, solar_asw, solar_posture, solar_svv, wind_z_ref_m, h_c_turbulence_factor, solar_floor_reflectance)
  local include_direct = not shaded
  local dmrt = solar_gain.delta_mrt(altitude_deg, 0.0, direct_wm2, diffuse_wm2, include_direct, {
    asw = solar_asw,
    posture = solar_posture,
    f_svv = solar_svv,
    floor_reflectance = solar_floor_reflectance,
  })
  local t_r = temp_c + dmrt

  -- h_c: Abouelhamd, Kuga & Ito (2024) single-standing-person outdoor
  -- CFD formula, h_c = 10.25*U_AVE^0.73, validated on U_AVE 0.71-14.23
  -- m/s. U_AVE is a body-averaged velocity (ground-1.8m), NOT the same
  -- quantity as wind_ms (a 10m meteorological reading) -- wind_ms is
  -- much closer to the paper's own U_ref (a reference-height velocity),
  -- so it needs converting via the paper's own power-law profile,
  -- U_AVE = U_ref/(1+0.27)*(1.8/Z_ref)^0.27, before use. Z_ref is never
  -- stated in the paper (confirmed 2026-08-11 by reading the actual
  -- primary text directly, not an AI summary); back-solved instead from
  -- the paper's own worked example (U_ref=1.0 -> U_AVE=0.71) to
  -- Z_ref=2.64m -- real, primary-source-derived, but resting on a
  -- single data point (see handoff/citations.md for the full multi-tool
  -- verification history behind this number, including several
  -- real-citation-wrong-paper mixups from AI research tools along the
  -- way). wind_z_ref_m lets a caller who knows their wind data's real
  -- reference height override the 2.64m default -- see
  -- solar_gain.wind_uave_ratio's doc comment.
  local U_AVE = solar_gain.wind_uave_ratio(wind_z_ref_m) * wind_ms -- wind_ms treated as U_ref
  local h_c = 10.25 * U_AVE ^ 0.73

  -- Turbulence intensity is a real, documented gap in h_c above (real
  -- pedestrian-wind literature: ignoring it underestimates h_c by
  -- ~30-50%, up to 67% in some conditions), but this project has no
  -- working formula to turn raw turbulence data into a correction --
  -- the real method found (an "equivalent wind speed" Ueq, needing
  -- turbulence intensity AND a turbulence length scale) sits behind a
  -- paywall, and even if found, the length-scale input has no
  -- realistic data source for a general caller anyway (see
  -- handoff/HANDOFF.md and citations.md). Rather than guess a
  -- correction, this is left as a direct fill-in-the-blank: a caller
  -- who already has the real correction factor (a meteorologist,
  -- civil/aircraft engineer, or a weather provider with actual
  -- turbulence data and their own means of computing Ueq) can supply
  -- it directly via h_c_turbulence_factor. Defaults to 1.0 (no
  -- correction) -- existing callers see zero behavior change.
  if h_c_turbulence_factor ~= nil then
    h_c = h_c * h_c_turbulence_factor
  end

  -- h_r: real ASHRAE Fundamentals Ch.9 Eq.35 formula,
  -- h_r = 4*eps*sigma*(Ar/AD)*Tm^3, replacing the old ASHRAE indoor
  -- stock constant (4.71) -- resolved 2026-08-11 after finding a
  -- steady-state (not dynamic-ODE) way to estimate the clothed-surface
  -- temperature t_cl the formula needs: the real ISO 7730/ASHRAE 55
  -- (Fanger 1970) fixed-point iteration, ported in
  -- solar_gain.clothing_surface_temp_c. No core-body-temperature state
  -- required, unlike every other t_cl proxy investigated (Mairiaux,
  -- Mehnert, Lai et al. -- see handoff/HANDOFF.md task #1 follow-up).
  local t_cl = solar_gain.clothing_surface_temp_c(temp_c, t_r, wind_ms, M.config.solar_met_wm2, M.config.solar_clo)
  local T_m = ((t_cl + 273.15) + (t_r + 273.15)) / 2.0
  local eps, sigma, ar_ad = 0.95, 5.67e-8, 0.73 -- standing; see citations.md
  local h_r = 4.0 * eps * sigma * ar_ad * T_m ^ 3

  local A = h_c / (h_c + h_r)

  return (1.0 - A) * dmrt, h_c, h_r
end

--[[
  rain_adjusted_rh(temp_c, rh, wind_ms, Tsurf_c, region, h_c,
                    rain_rate_mmh, rain_effectiveness_factor,
                    rain_wind_terminal_velocity_ms)

  Rain's evaporative-cooling effect on skin -- see rain_gain.lua's header
  for the full two-paper-plus-wind-geometry citation trail. direct_outdoors
  only (see M.compute's doc comment for why shaded_outdoors is excluded --
  an assumed umbrella/shade blocks rain the same way it already blocks the
  direct solar beam).

  DELIBERATELY does NOT convert rain's extra evaporative flux into a raw
  temperature delta via flux/(h_c+h_r) -- that's the wrong physical
  channel (h_c+h_r is a SENSIBLE-heat/radiative coefficient; a first
  attempt at this used it anyway, by loose analogy to solar_correction_c,
  and produced absurd tens-of-degrees swings, since evaporative flux
  routinely reaches magnitudes comparable to strong solar irradiance and
  a naive linear division amplifies that into nonsense). The correct
  analog to "copy" from solar_correction_c isn't its specific formula --
  it's the PATTERN of converting a flux into a real, bounded physical
  quantity via an already-trusted piece of physics (solar uses the
  Stefan-Boltzmann relation to get an equivalent MRT; rain has no
  radiative-temperature analog, but it DOES compete for the same
  vapor-pressure-deficit resource RH already governs in the base model).
  So: convert E_rain into an equivalent DROP IN AMBIENT VAPOR PRESSURE,
  and let heat_index_c's own unmodified, already-validated solver do the
  actual nonlinear translation into feels_like_c -- same "adjust an
  input, trust the solver" pattern as derive_indoor_rh elsewhere in this
  file. Algebraically: since E_rain=eta*omega_rain*LR*h_c*(p_skin-p_a),
  dividing back out gives dPa_equiv=eta*omega_rain*(p_skin-p_a) -- exactly
  the fraction of the ORIGINAL vapor-pressure headroom rain's evaporation
  is using. This is inherently bounded (eta*omega_rain<=1, so
  dPa_equiv<=p_skin-p_a) -- effective ambient vapor pressure can never be
  pushed below "as dry as the skin surface itself," so this can't
  overshoot the way the flux/coefficient approach did. It also self-limits
  near Region V/VI saturation without needing a discrete gate to do all
  the work: (p_skin-p_a) itself shrinks toward zero as saturation is
  approached, so dPa_equiv shrinks too.

  temp_c, rh, wind_ms: same as the rest of this project.
  Tsurf_c: the REAL solved skin/surface temperature at the TRUE (pre-rain)
    conditions -- heatindex_extended.lua's 3rd heatindex_c return value
    (2026-08-12). Used as-is (not re-solved at the rain-adjusted RH) --
    a flagged, simpler approximation than a fully self-consistent
    fixed-point re-solve.
  region: heatindex_extended.lua's region label -- used for the physical-
    consistency safeguard (see below), on top of the self-limiting
    behavior described above.
  h_c: from solar_correction_c's 2nd return value -- reused rather than
    recomputed.
  rain_rate_mmh: nominal (gauge, vertical) rainfall rate, mm/h. nil or <=0
    means no rain -- returns rh unchanged (zero behavior change).
  rain_effectiveness_factor: optional, defaults to 1.0 -- see M.compute's
    doc comment.
  rain_wind_terminal_velocity_ms: optional override for
    rain_gain.terminal_velocity_ms's computed value -- see M.compute's doc
    comment.

  Physical-consistency safeguard: regions V/VI ("evaporative cooling
  capacity exhausted" per heatindex_extended.lua's own region label) get
  rh returned UNCHANGED, not a partial adjustment -- rain and sweat both
  evaporate into the same finite atmosphere; letting rain's flux draw down
  effective RH on top of an already-saturated base solve would still risk
  double-counting that shared capacity even with the self-limiting
  behavior above providing some protection. See rain_gain.lua's header for
  the full reasoning (this project's own validated Pekan-Malaysia-style
  tropical use case routinely combines heat+humidity+rain, so this isn't
  a rare edge case to hand-wave away).

  Returns effective_rh (0-100, <= the input rh; equals rh unchanged if no
  rain or in regions V/VI) -- feed this into heat_index_c in place of the
  true rh.
]]
function M.rain_adjusted_rh(temp_c, rh, wind_ms, Tsurf_c, region, h_c,
    rain_rate_mmh, rain_effectiveness_factor, rain_wind_terminal_velocity_ms)
  if rain_rate_mmh == nil or rain_rate_mmh <= 0.0 then
    return rh
  end
  if region == "V" or region == "VI" then
    return rh
  end

  local eta_rain = rain_effectiveness_factor or 1.0
  local v_t = rain_wind_terminal_velocity_ms or rain_gain.terminal_velocity_ms(rain_rate_mmh)
  local effective_rain_mmh = rain_gain.effective_rain_intensity_mmh(rain_rate_mmh, wind_ms, v_t)

  local p_a_kpa = (rh / 100.0) * heatindex_ext.pvstar_c(temp_c) / 1000.0
  local p_skin_kpa = heatindex_ext.pvstar_c(Tsurf_c) / 1000.0
  local e_max = rain_gain.max_evaporative_flux_wm2(h_c, p_skin_kpa, p_a_kpa)

  local latent_heat = wbgt.evap_j_per_kg(Tsurf_c + 273.15)
  local omega_rain = rain_gain.rain_wetted_fraction(effective_rain_mmh, e_max, latent_heat)

  local dPa_equiv_kpa = eta_rain * omega_rain * (p_skin_kpa - p_a_kpa)
  local effective_pa_kpa = math.max(0.0, p_a_kpa - dPa_equiv_kpa)
  local pvstar_ta_kpa = heatindex_ext.pvstar_c(temp_c) / 1000.0
  return math.min(rh, 100.0 * effective_pa_kpa / pvstar_ta_kpa)
end

function M.outdoors_c(temp_c, rh, wind_ms, direct_wm2, diffuse_wm2, altitude_deg, shaded, solar_asw, solar_posture, solar_svv, wind_z_ref_m, h_c_turbulence_factor, solar_floor_reflectance,
    rain_rate_mmh, rain_effectiveness_factor, rain_wind_terminal_velocity_ms)
  local base, region, Tsurf_c = M.heat_index_c(temp_c, rh)
  local solar, h_c = M.solar_correction_c(temp_c, direct_wm2, diffuse_wm2, wind_ms, altitude_deg, shaded, solar_asw, solar_posture, solar_svv, wind_z_ref_m, h_c_turbulence_factor, solar_floor_reflectance)

  if not shaded and rain_rate_mmh ~= nil then
    -- shaded_outdoors gets no rain term at all -- an assumed umbrella/shade
    -- blocks it the same way it already blocks the direct solar beam (see
    -- rain_adjusted_rh's doc comment).
    local effective_rh = M.rain_adjusted_rh(temp_c, rh, wind_ms, Tsurf_c, region, h_c,
      rain_rate_mmh, rain_effectiveness_factor, rain_wind_terminal_velocity_ms)
    if effective_rh ~= rh then
      base, region = M.heat_index_c(temp_c, effective_rh)
    end
  end

  return base + solar, region
end

-- ============================================================
-- 3. Shaded indoors: heat index + attenuated wind
--    No radiation term. Wind indoors is a small fraction of ambient.
-- ============================================================

function M.shaded_indoors_c(temp_c, rh, wind_ms)
  local base, region = M.heat_index_c(temp_c, rh)
  local effective_wind = wind_ms * M.config.indoor_wind_factor
  -- Small wind-chill-shaped relief term; only matters when effective_wind
  -- is non-trivial (i.e. user has a fan / real airflow indoors).
  local relief = effective_wind * 0.3
  return base - relief, region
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
--[[
  sol_air_temp_c(ambient_c, irradiance_wm2, alpha)

  alpha (optional): surface absorptivity override, 0-1. Falls back to
  M.config.wall_absorptivity (0.55, mid-tone paint default) if omitted.
  Pass a custom value for a specific known wall color/finish -- see
  config comment above for typical ranges (white ~0.3-0.4, mid-tone
  ~0.5-0.6, dark ~0.7-0.8, black ~0.9+).
]]
function M.sol_air_temp_c(ambient_c, irradiance_wm2, alpha)
  alpha = alpha or M.config.wall_absorptivity
  local h = M.config.surface_heat_transfer_h
  return ambient_c + (alpha * irradiance_wm2) / h
end

-- infiltration: how strongly T_room is pulled toward CURRENT outdoor air temp,
-- independent of the wall's stored heat. This models air exchange through gaps,
-- cracked windows, non-airtight construction -- the "trying to be a house" case.
-- Set to 0 for a sealed worst-case room (hostel/hotel, fixed windows, no airflow
-- path) where the only heat-loss route is slow conduction back through the wall
-- itself, i.e. the original lag-only behavior.
--
-- IMPORTANT, do not "fix" this: this pull is intentionally DIRECTION-BLIND --
-- it can raise OR lower T_room depending on whether current outdoor air happens
-- to be hotter or cooler than the room right now. This is correct for what it
-- claims to model (passive, uncontrolled leakage -- a leaky building doesn't
-- know which direction helps you), and produces real, verified behavior: a
-- "ventilated" room can compute HOTTER than a sealed one when outdoor temp is
-- currently rising past what the sealed room's slower wall lag has caught up
-- to (confirmed 2026-08-10 against real Miami/NYC/Albuquerque data -- the
-- effect scales with each location's actual diurnal swing, not a fixed
-- glitch, which is what distinguishes it from the earlier synthetic-cosine
-- "ventilated hotter than sealed" bug this project already caught once). This
-- matches real building-science advice (night-flush cooling exists BECAUSE
-- ventilating when it's hotter outside than in is actively counterproductive)
-- -- it is emergent from the honest mechanism (two competing pulls, each
-- toward its own real target), not a designed-in feature, and it should stay
-- that way. Do NOT gate this by direction (e.g. "only apply if ambient_c <
-- T_room") to make it match a naive always-cools intuition -- that would
-- silently swap in ONE specific occupant-behavior assumption (smart/active
-- window management) in place of what this models today (passive leakage),
-- and there is no single correct definition of "smart" ventilation to pick
-- (night-flush-only, thermostat-deadband, minimum-ACH-for-air-quality, and
-- fixed-schedule occupant behavior are all real and mutually inconsistent).
-- A caller who wants direction-aware ventilation control should build that
-- policy themselves on top of this function's output (T_room and ambient_c
-- are both available per hour), not have it imposed here.
M.config.infiltration_time_constant_hours = 4.0  -- how fast T_room chases outdoor air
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
--[[
  synthetic_history_from_hilo(hi_c, lo_c, day_of_year, hour_utc, lat_deg, lon_deg,
                               cloud_cover_percent)

  *** ALWAYS emits WALLLAG_SYNTHETIC_HISTORY_USED when used (see compute())
  -- do not silently trust this path. ***

  Approximates a 12h {ambient_c, irradiance_wm2} history from just a
  day's forecast high/low, for callers who don't have real hourly data
  (see handoff/HANDOFF.md 2026-08-10 discussion). This is fabricated
  data, not measured -- it exists as a lower-accessibility-bar fallback,
  not a recommended default. Real hourly history (Open-Meteo or
  equivalent) should always be preferred when available.

  Deliberately NOT a naive symmetric sine between hi and lo -- this
  project already has a real, documented bug from exactly that shape
  (a symmetric cosine curve accidentally pinning "current" to the
  hottest synthetic sample). Two things this does instead, both real,
  citable simplifications rather than arbitrary choices:
    1. Temperature peaks ~3h after local solar noon, not AT solar noon
       -- a well-known real effect (atmospheric thermal lag: peak air
       temperature trails peak solar input) rather than a symmetric
       curve centered on the sun's actual position.
    2. Irradiance is derived from REAL solar geometry
       (solar_position.cos_zenith_clamped) scaled by a simple clear-sky
       approximation (~1000 W/m2 * cos_zenith, a common rough clear-sky
       rule of thumb -- NOT a real measured value).

  cloud_cover_percent (optional, 0-100, default 0/clear sky): scales the
  clear-sky irradiance proxy via Kasten & Czeplak (1980, Solar Energy
  24:177-189): clear_sky_fraction = 1 - 0.75*(cloud_fraction)^3.4 -- NOT
  a naive linear (1 - cloud/100) reduction. Tested 2026-08-11 against
  real cloud data from two real days: a linear version was tried first
  and badly OVERSHOT at high cloud fractions (real clouds are often
  thin/broken enough to still transmit most radiation even when "cloud
  cover %" -- sky area covered, not opacity -- reads high; verified
  against a real ~96%-cloud Mumbai monsoon day where linear undershot
  the true room temp by ~15.5C, worse than omitting cloud cover
  entirely). The Kasten-Czeplak version roughly halves that gap
  (~8.6C on the same Mumbai day) and is a no-op-ish improvement on a
  real mostly-clear Miami day (as expected -- low cloud fractions barely
  attenuate under a cubic power law). Still real, unresolved error:
  ~8-9C on genuinely heavy/uniform cloud days, smaller on clear/light
  cloud. Omitting cloud_cover_percent entirely defaults to clear-sky,
  which also has a real measured gap (~11C, on an actual clear-sky
  record-heat day -- see handoff/HANDOFF.md 2026-08-10/11 discussion
  for both real test cases and their numbers). Still fundamentally
  fabricated either way: no real day is a clean cosine, and cloud cover
  (when supplied) is applied as a flat daily scalar across all 12 hours,
  not hour-by-hour real cloud data -- an uneven cloud day (partly cloudy
  with brief heavy spells) won't be captured well by a single average.
]]
function M.synthetic_history_from_hilo(hi_c, lo_c, day_of_year, hour_utc, lat_deg, lon_deg, cloud_cover_percent)
  local mean_c = (hi_c + lo_c) / 2.0
  local amplitude_c = (hi_c - lo_c) / 2.0
  local peak_solar_hour = 15.0 -- 3pm local solar time, real afternoon thermal-lag offset
  -- Kasten & Czeplak (1980), Solar Energy 24:177-189: clear-sky index =
  -- 1 - 0.75*N^3.4 (N = cloud fraction 0-1, coefficient 0.75 = their
  -- all-cloud-types average). NOT a naive linear (1-N) reduction --
  -- tested 2026-08-11 against real Mumbai/Miami cloud data and linear
  -- badly overshot at high cloud fractions (real clouds are often thin/
  -- broken enough to still transmit most radiation even when "cloud
  -- cover %" -- sky area covered, not opacity -- is high).
  local cloud_fraction = (cloud_cover_percent or 0) / 100.0
  local clear_sky_fraction = 1.0 - 0.75 * (cloud_fraction ^ 3.4)

  local history = {}
  for i = 1, 12 do
    local hours_ago = 12 - i
    local h_utc = hour_utc - hours_ago
    local solar_hour = (h_utc + lon_deg / 15.0) % 24.0

    local temp_c = mean_c + amplitude_c * math.cos((solar_hour - peak_solar_hour) / 24.0 * 2 * math.pi)

    local cos_zenith = solar_position.cos_zenith_clamped(day_of_year, h_utc, lat_deg, lon_deg)
    local irradiance_wm2 = 1000.0 * cos_zenith * clear_sky_fraction -- rough clear-sky proxy, see doc comment above

    history[i] = { ambient_c = temp_c, irradiance_wm2 = irradiance_wm2 }
  end
  return history
end

--[[
  ach50_to_natural_ach(ach50, n)

  Converts a real blower-door test result (ACH50 -- air changes/hour at
  50 Pa pressure difference) to an estimated natural (unpressurized) air
  change rate, via the LBL/Sherman "divide by N" rule of thumb:
  ACH_natural = ACH50 / N.

  n (optional): defaults to 20 -- Sherman's own cited general-case value
  (Sherman, M. and Walker, I. (2012), "Philosophy and approaches for
  airtightness requirements in the USA," LBNL-5713E, Proc. International
  Airtightness Workshop, Brussels). This is a real, citable
  single-value simplification, not a from-scratch guess -- but it IS a
  simplification: the real ASHRAE 136 method is AI = Ln*W (normalized
  leakage from ASHRAE 119, times a location-specific weather factor from
  a table keyed by North American city), and real N varies 9.8-29.4
  depending on building height, local wind shielding, and climate zone.
  Both of those standards are paywalled beyond a first-page preview --
  see handoff/citations.md for the full access attempt and why this
  project stopped at the flat default rather than the precise method.

  Returns natural ACH.
]]
function M.ach50_to_natural_ach(ach50, n)
  n = n or 20.0
  return ach50 / n
end

--[[
  lagged_room_temp_c(history, worst_case, alpha, custom_tau_hours)

  custom_tau_hours (optional): override the wall thermal time constant.
  Falls back to M.config.wall_time_constant_hours (8.0h default) if
  omitted. Derivation suggested a physically-grounded range of roughly
  7-27h depending on boundary assumptions (see earlier notes) -- pass a
  specific value once real-world/calibration-wizard data narrows it down
  for a specific wall thickness/material, rather than relying on the
  guessed default.

  custom_infiltration_tau_hours (optional): override the infiltration
  time constant. Falls back to M.config.infiltration_time_constant_hours
  (4.0h default, also an unvalidated guess) if omitted. Pass a value
  derived from a real blower-door test (ACH50, converted to natural ACH
  via e.g. the LBL/Sherman divide-by-N rule) once available for a
  specific building, rather than relying on the guessed default.
]]
function M.lagged_room_temp_c(history, worst_case, alpha, custom_tau_hours, custom_infiltration_tau_hours)
  assert(#history >= 2, "need at least 2 history points to integrate")
  worst_case = worst_case or false

  local tau_wall_hours = custom_tau_hours or M.config.wall_time_constant_hours
  local tau_infil_hours = custom_infiltration_tau_hours or M.config.infiltration_time_constant_hours
  local dt = 1.0 -- assume hourly samples

  local T_room = history[1].ambient_c

  for i = 1, #history do
    local sample = history[i]
    local T_forcing = M.sol_air_temp_c(sample.ambient_c, sample.irradiance_wm2, alpha)

    local wall_pull = (dt / tau_wall_hours) * (T_forcing - T_room)
    local infil_pull = 0.0
    if not worst_case then
      infil_pull = (dt / tau_infil_hours) * (sample.ambient_c - T_room)
    end

    T_room = T_room + wall_pull + infil_pull
  end

  return T_room
end

function M.direct_indoors_c(rh, history, worst_case, alpha, custom_tau_hours, custom_infiltration_tau_hours)
  local T_room = M.lagged_room_temp_c(history, worst_case, alpha, custom_tau_hours, custom_infiltration_tau_hours)
  -- Feed the lagged room temperature into heat index as the effective
  -- ambient temperature a person indoors is actually sitting in.
  -- Wind is not applied here (still air, direct-indoors case by definition).
  return M.heat_index_c(T_room, rh)
end

-- ============================================================
-- State selection
-- ============================================================

local glasshouse = require("glasshouse")
local wall_fd = require("wall_fd")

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
    windchill       = true | false,           -- outdoor only: use NWS wind chill instead
                                               -- of heat index when within its validity
                                               -- range (temp_c<=10C, wind_ms>=1.34).
                                               -- Heat index has no wind-chill term, so
                                               -- without this it just converges toward
                                               -- plain air temperature in cold weather.
                                               -- Falls back to heat index (with a
                                               -- warning) outside that range.
    solar_asw       = <0.57-0.84, optional>   -- outdoor only: short-wave absorptivity
                                               -- (skin tone + clothing color -- darker
                                               -- absorbs more solar). Falls back to
                                               -- ASHRAE's own default (0.7) if omitted.
                                               -- Feeds the real SolarCal solar
                                               -- correction (solar_gain.lua) --
                                               -- see M.solar_correction_c.
    solar_posture   = "standing" | "sitting", -- outdoor only: affects the f_p
                                               -- projected-area-factor table used by
                                               -- the solar correction. Falls back to
                                               -- "standing" if omitted. "supine" is not
                                               -- supported (not a relevant posture for
                                               -- this project's outdoor states).
    solar_svv       = <0-1, optional>         -- outdoor only: sky view factor (fraction
                                               -- of sky vault visible -- 1.0 = fully open,
                                               -- lower = obstructed by surrounding
                                               -- buildings). Feeds delta_mrt's f_svv,
                                               -- reducing the diffuse/reflected solar term
                                               -- independently of `shaded` (which only
                                               -- gates the direct beam). Falls back to 1.0
                                               -- (open sky) if omitted -- existing callers
                                               -- see zero behavior change. If both this AND
                                               -- building_height_m/street_width_m are given,
                                               -- this explicit value wins (warns
                                               -- SOLARGAIN_SVV_OVERRIDE).
    building_height_m,
    street_width_m  = <m, m, optional>        -- outdoor only, ALTERNATIVE to solar_svv:
                                               -- real canyon geometry, converted to f_svv
                                               -- via solar_gain.sky_view_factor (Oke 1981)
                                               -- -- e.g. 20/15 (dense urban) gives f_svv
                                               -- around 0.3. Both required together if
                                               -- used; ignored if solar_svv is also given.
    wind_z_ref_m    = <m, optional>           -- outdoor only: reference height for the
                                               -- Abouelhamd et al. (2024) h_c wind-speed
                                               -- conversion (see solar_correction_c). This
                                               -- project defaults to 2.64m, back-solved from
                                               -- the paper's own worked example since Z_ref
                                               -- is never stated numerically in the source
                                               -- (see handoff/citations.md) -- pass a real
                                               -- value here if you know your wind data's
                                               -- actual reference height/convention (e.g. a
                                               -- provider documenting a 10m gradient
                                               -- reference, or a pedestrian-level sensor).
    h_c_turbulence_factor = <multiplier, optional> -- outdoor only: real pedestrian-wind
                                               -- literature shows ignoring turbulence
                                               -- intensity underestimates h_c by ~30-50%
                                               -- (up to 67% in some conditions), but this
                                               -- project has no formula to compute the
                                               -- correction itself (needs turbulence
                                               -- intensity AND a length scale, via a
                                               -- paywalled "equivalent wind speed" method --
                                               -- see handoff/HANDOFF.md). Fill-in-the-blank
                                               -- for a caller who already has the real
                                               -- correction (a meteorologist, civil/aircraft
                                               -- engineer, or a weather provider with actual
                                               -- turbulence data) -- multiplies h_c directly.
                                               -- Defaults to 1.0 (no correction) if omitted.
    turbulence_intensity = <0-1, optional>,   -- outdoor only: informational pass-through --
    turbulence_length_scale_m = <m, optional>, -- this project can't turn these into a
                                               -- correction itself (see h_c_turbulence_factor
                                               -- above); given without h_c_turbulence_factor,
                                               -- warns TURBULENCE_DATA_UNUSED rather than
                                               -- silently doing nothing.
    compute_wbgt     = <bool, optional>       -- outdoor or indoor: also compute a real Wet
                                               -- Bulb Globe Temperature (wbgt.lua) as a
                                               -- SEPARATE returned value (see M.compute's
                                               -- return list) -- not a physics improvement to
                                               -- feels_like_c, a second standardized metric
                                               -- OSHA/military/sports heat-safety guidelines
                                               -- require by name. Outdoor: faithfully ported
                                               -- from Liljegren et al. 2008's real sky-
                                               -- radiative Tg solve. Indoor (2026-08-12): a
                                               -- separate ISO-7243-formula (0.7*Tnwb+0.3*Tg)
                                               -- lineage, with Tg derived from an assumed mean
                                               -- radiant temperature via a real, peer-reviewed
                                               -- globe heat-balance -- see wbgt.lua's header
                                               -- for the full citation trail and confidence
                                               -- notes (some steps MEDIUM confidence, not the
                                               -- same validation bar as the outdoor variant).
                                               -- Not valid on glasshouse. Defaults to false --
                                               -- existing callers see zero behavior change.
                                               -- Can fail to converge on some inputs; check for
                                               -- WBGT_NOCONVERGE in warnings rather than
                                               -- assuming the 5th return value is always
                                               -- populated when this is true.
    pressure_hpa     = <mb/hPa, optional>     -- outdoor/indoor + compute_wbgt=true only:
                                               -- station pressure, feeds WBGT's air-density/
                                               -- Reynolds-number/diffusivity terms. Defaults to
                                               -- 1013.25 (sea-level standard atmosphere) if
                                               -- omitted -- a real, flagged approximation; this
                                               -- project has no other pressure input. Pass a
                                               -- real reading if you have one, especially at
                                               -- meaningful elevation.
    wbgt_indoor_tr_c = <deg C, optional>      -- indoor + compute_wbgt=true only: overrides the
                                               -- assumed mean radiant temperature used to
                                               -- derive indoor Tg. Defaults to the resolved
                                               -- indoor air temp (temp_c for shaded_indoors,
                                               -- T_room for direct_indoors) if omitted -- this
                                               -- project has no separate indoor surface-temp
                                               -- model, so "walls roughly in equilibrium with
                                               -- room air" is the best available default. Pass
                                               -- a real measured/modeled surface temperature if
                                               -- you have one.
    wbgt_wind_height_m = <m, optional>        -- outdoor + compute_wbgt=true only: the height
                                               -- wind_ms was actually measured at. Defaults to
                                               -- 10m if omitted (this project's own documented
                                               -- assumption about wind_ms elsewhere). Feeds the
                                               -- EPA-454/R-99-005 power-law wind-height
                                               -- adjustment (Liljegren's convective-coefficient
                                               -- formulas assume 2.0m) -- a no-op if this equals
                                               -- 2.0m exactly. See wbgt.lua's header for the
                                               -- primary-source verification, including a real
                                               -- transcription bug found and corrected vs. the
                                               -- widely-copied C reference port.
    wbgt_dt_c        = <deg C, optional>      -- outdoor + compute_wbgt=true only, nighttime-
                                               -- only: two-level vertical temperature difference
                                               -- (upper minus lower), used to pick the EPA
                                               -- stability table's dT<0 vs dT>=0 column. Defaults
                                               -- to the dT<0 (near-neutral) column if omitted --
                                               -- this project has no two-level temperature
                                               -- measurement to supply a real value.
    wbgt_urban       = <bool, optional>       -- outdoor + compute_wbgt=true only: terrain
                                               -- classification for the wind-height power-law
                                               -- exponent table (EPA-454/R-99-005 Table 6-2).
                                               -- Defaults to false (rural) if omitted.
    rain_rate_mmh    = <mm/h, optional>       -- direct_outdoors only (location=outdoor,
                                               -- shaded=false): nominal (gauge, vertical)
                                               -- rainfall rate. Triggers rain's evaporative-
                                               -- cooling effect on skin (rain_gain.lua) as a
                                               -- SEPARATE additive correction to feels_like_c
                                               -- (not a new return value, unlike wbgt_c) --
                                               -- see rain_gain.lua's header for the full
                                               -- two-paper-plus-wind-geometry citation trail.
                                               -- Omitted -> zero behavior change. shaded_outdoors
                                               -- gets no rain term at all (assumed umbrella
                                               -- blocks it, same treatment as the direct solar
                                               -- beam) -- warns RAINGAIN_SHADED_IGNORED if given
                                               -- there. Suppressed (RAINGAIN_SATURATED_IGNORED)
                                               -- in regions V/VI as a physical-consistency
                                               -- safeguard -- rain and sweat share the same
                                               -- finite atmospheric vapor-carrying capacity, so
                                               -- naively adding rain's flux on top of an
                                               -- already-saturated base solve would double-count
                                               -- it. No effect when WINDCHILL_APPLIED (warns
                                               -- RAINGAIN_WINDCHILL_IGNORED) -- cold-weather rain
                                               -- is a different, unmodeled mechanism (conductive
                                               -- heat loss to rainwater, a hypothermia-risk
                                               -- concern, not evaporative cooling in heat).
    rain_effectiveness_factor = <0-1+, optional>, -- direct_outdoors only: caller-suppliable
                                               -- correction for rain-catching-area effectiveness
                                               -- (Oh et al. 2020's eta_mist equivalent -- their
                                               -- 0.34-0.72 was calibrated for side-sprayed mist
                                               -- specifically and does NOT transfer to rain's
                                               -- overhead delivery geometry). Defaults to 1.0
                                               -- (no correction, full assumed coverage) if
                                               -- omitted -- flagged as unvalidated-for-rain,
                                               -- same shape as h_c_turbulence_factor.
    rain_wind_terminal_velocity_ms = <m/s, optional>, -- direct_outdoors only: overrides the
                                               -- computed raindrop terminal velocity (Atlas et
                                               -- al. 1973, fed by a Marshall-Palmer median-
                                               -- diameter estimate from rain_rate_mmh -- see
                                               -- rain_gain.lua). Pass a real value if you have
                                               -- actual drop-size data.
    solar_floor_reflectance = <0-1, optional>, -- outdoor only: ground albedo for delta_mrt's
                                               -- ground-reflected solar term. Defaults to 0.2
                                               -- (generic urban/outdoor ground) if omitted --
                                               -- existing callers see zero behavior change.
                                               -- Fresh snow is ~0.8-0.9; a caller who knows
                                               -- actual ground conditions (snow cover, wintry
                                               -- mix, bare ground) should pass a real value --
                                               -- this project has no category-string mapping
                                               -- (e.g. precipitation type) to derive it from,
                                               -- deliberately (see handoff/HANDOFF.md's v3
                                               -- variable-audit entry for why).
    history         = { ... }                 -- required only for indoor + shaded=false
                                               -- (direct_indoors); see lagged_room_temp_c.
                                               -- PREFERRED over hi_temp_c/lo_temp_c below --
                                               -- real hourly data, not fabricated.
    hi_temp_c, lo_temp_c = <C, C>,            -- indoor + shaded=false only, ALTERNATIVE to
                                               -- history: day's forecast high/low, used to
                                               -- fabricate an approximate 12h history (see
                                               -- M.synthetic_history_from_hilo) for callers
                                               -- without real hourly data. Both required
                                               -- together if used. Always triggers
                                               -- WALLLAG_SYNTHETIC_HISTORY_USED. Requires
                                               -- day_of_year/hour_utc/lat_deg/lon_deg too
                                               -- (to shape the curve). Ignored if history
                                               -- is also given.
    cloud_cover_percent = <0-100, optional>,  -- indoor + shaded=false + hi_temp_c/lo_temp_c
                                               -- only: scales the hi/lo fallback's clear-sky
                                               -- irradiance proxy down. Defaults to 0 (clear
                                               -- sky) if omitted -- the single biggest lever
                                               -- for narrowing that approximation; see
                                               -- synthetic_history_from_hilo's doc comment.
    worst_case_sealed_room = true | false,    -- indoor + shaded=false only: disables
                                               -- infiltration for a fully sealed room
    custom_alpha            = <0-1, optional> -- indoor + shaded=false only: override
                                               -- wall surface absorptivity for
                                               -- sol_air_temp_c. Falls back to
                                               -- M.config.wall_absorptivity (0.55,
                                               -- mid-tone paint) if omitted. See
                                               -- config comment for typical ranges by
                                               -- wall color/finish.
    custom_tau_hours        = <hours, optional> -- indoor + shaded=false only: override
                                               -- wall thermal time constant. Falls
                                               -- back to M.config.wall_time_constant_hours
                                               -- (8.0h default, itself an unvalidated
                                               -- guess within a derived 7-27h range) if
                                               -- omitted. Pass a calibrated value once
                                               -- available for a specific room.
    custom_infiltration_tau_hours = <hours, optional> -- indoor + shaded=false
                                               -- only: override the infiltration time
                                               -- constant. Falls back to
                                               -- M.config.infiltration_time_constant_hours
                                               -- (4.0h default, also an unvalidated guess)
                                               -- if omitted. No effect if
                                               -- worst_case_sealed_room is true (infiltration
                                               -- is disabled entirely). See ach50 below for a
                                               -- real blower-door-test-driven alternative to
                                               -- guessing this directly.
    ach50           = <ACH50, optional>       -- indoor+shaded=false (non-worst-case) or
                                               -- glasshouse (sealed variant) only:
                                               -- ALTERNATIVE to custom_infiltration_tau_hours/
                                               -- glasshouse_ach -- a real blower-door test
                                               -- result (air changes/hour at 50 Pa), converted
                                               -- via M.ach50_to_natural_ach (LBL/Sherman
                                               -- divide-by-N rule, N defaults to 20 -- see
                                               -- that function's doc comment for why this is a
                                               -- flagged simplification of the real ASHRAE
                                               -- 136 method, not the precise method itself).
                                               -- For indoor: natural ACH is inverted to a time
                                               -- constant (tau_hours = 1/ACH_natural). For
                                               -- glasshouse: used directly as ACH. Ignored if
                                               -- custom_infiltration_tau_hours/glasshouse_ach
                                               -- is also given (explicit already-converted
                                               -- value wins, warns ACH50_OVERRIDE). Always
                                               -- emits ACH50_USED when actually applied.
    ach50_n         = <N, optional>           -- ach50 only: override the divide-by-N factor.
                                               -- Falls back to 20 (Sherman's general-case
                                               -- default) if omitted.
    use_wall_fd             = true | false,   -- indoor + shaded=false only: use
                                               -- wall_fd.lua's multi-layer finite-difference
                                               -- wall model instead of the lumped single-node
                                               -- model above (custom_tau_hours has no
                                               -- meaning here -- ignored, see
                                               -- WALLFD_CUSTOMTAU_IGNORED). Real physics
                                               -- (Stephenson 1957 matrix method), with a
                                               -- modest ~6-7% decrement-factor gap vs. its
                                               -- real CIBSE reference construction -- see
                                               -- handoff/HANDOFF.md task #2. Always emits
                                               -- WALLFD_USED so this is visible to the
                                               -- caller. worst_case_sealed_room and
                                               -- custom_alpha/custom_infiltration_tau_hours
                                               -- still apply (same meaning as the lumped
                                               -- model).
                                               --
                                               -- DEFAULT (2026-08-11): if omitted, resolves
                                               -- to true when worst_case_sealed_room=true,
                                               -- false otherwise -- the lumped model has no
                                               -- amplitude-damping mechanism at all in the
                                               -- sealed-room case (see handoff/HANDOFF.md
                                               -- task #2's documented lean), so wall_fd is
                                               -- now the better-supported default there.
                                               -- Non-worst-case direct_indoors is unchanged
                                               -- (still defaults to the lumped model -- the
                                               -- two agree closely outside the sealed-room
                                               -- case). Pass use_wall_fd=false explicitly to
                                               -- opt back into the lumped model even when
                                               -- worst_case_sealed_room=true.
    wall_fd_n_layers        = <int, optional> -- use_wall_fd only: spatial resolution.
                                               -- Defaults to 16 here (not wall_fd.lua's own
                                               -- module default of 8) -- coarser resolution
                                               -- has real, measured discretization error
                                               -- (8 layers overestimates decrement factor by
                                               -- ~20% vs. the continuum limit; 16 roughly
                                               -- halves that gap for roughly 2x the compute).
    wall_fd_thickness_m,                      -- use_wall_fd only: wall thickness. Defaults
                                               -- to wall_fd.lua's own default (0.23m) if
                                               -- omitted.
    wall_fd_concrete_fraction,
    wall_fd_brick_fraction   = <0-1, optional> -- use_wall_fd only: material blend, same
                                               -- meaning as blended_diffusivity's params.
                                               -- Default 0.15/0.85 if omitted.
    wall_fd_h_outside,
    wall_fd_h_inside        = <W/m^2/K, optional> -- use_wall_fd only: surface film
                                               -- coefficients. Default 20.0/8.0 if omitted
                                               -- (same defaults as the lumped model's
                                               -- surface_heat_transfer_h / indoor default).
    derive_indoor_rh        = true | false,   -- indoor+shaded=false, or glasshouse, only:
                                               -- when set, `rh` is treated as OUTDOOR
                                               -- relative humidity and indoor RH is
                                               -- derived from it via conservation of
                                               -- absolute vapor pressure as T_room rises
                                               -- above outdoor temp (RH drops as dry-bulb
                                               -- rises at constant moisture -- see
                                               -- M.conserved_rh_percent). Off (default)
                                               -- means `rh` is used as-is, i.e. assumed to
                                               -- already BE the correct indoor value.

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
                                               -- see ach50 above for a real blower-door-test
                                               -- alternative to setting this directly.
    forceEmitC                 = true | false,  -- glasshouse only: bypass the >=60C
                                               -- hazard-threshold guard and attempt
                                               -- feels_like_c anyway. May fail outright
                                               -- (solver has no defined region above a
                                               -- point) or succeed but be numerically
                                               -- untrustworthy -- either way, warnings
                                               -- will say so. Off (safe default) unless set.
  }

  Solar geometry (cos of zenith angle) is computed from real sun position
  given day_of_year/hour_utc/lat/lon for outdoor states. shaded/direct is
  still a user (or app-inferred) choice about what's actually overhead.

  Returns: feels_like_c (number), state (string label), warnings (array of
  strings), region (string, one of Steadman's six thermoregulatory regions
  "I".."VI" from the underlying heat-index solve, or "N/A" for its own
  degenerate edge case -- see heatindex_extended.lua's REGION_DESCRIPTIONS
  for plain-language meaning; nil on hazard, since the solver was never run),
  wbgt_c (number, only when params.compute_wbgt=true and location=outdoor
  or location=indoor; nil otherwise, including on WBGT_NOCONVERGE -- a
  SEPARATE metric from feels_like_c, not a component of it, see
  compute_wbgt's doc comment above)
    Note: for location="glasshouse", if the result exceeds
    glasshouse.HAZARD_THRESHOLD_C, feels_like_c is returned as nil and the
    state label indicates a hazard rather than a feels-like temperature --
    callers MUST check for this rather than assuming a number.
]]
function M.compute(params)
  assert(params.location == "indoor" or params.location == "outdoor" or params.location == "glasshouse",
    "params.location must be 'indoor', 'outdoor', or 'glasshouse'")

  -- Each warning starts with a stable, unambiguous code token (first
  -- space-delimited word) so callers can switch on it programmatically
  -- instead of matching on prose. Codes are namespaced by subsystem:
  -- GH_*      glasshouse param/hazard warnings
  -- WALLLAG_* indoor-direct wall-lag param warnings
  -- FORCEC_*  forceEmitC misuse warnings
  local warnings = {}
  local function warn_if_present(key, code, message)
    if params[key] ~= nil then
      table.insert(warnings, code .. ": " .. message)
    end
  end

  if params.location == "glasshouse" then
    warn_if_present("shaded", "GH_SHADED_IGNORED",
      "shaded has no effect for location=glasshouse; use glasshouse_shading_factor")
    warn_if_present("history", "GH_HISTORY_IGNORED",
      "history is indoor-direct-only (wall lag model); glasshouse uses its own equilibrium formula")
    warn_if_present("worst_case_sealed_room", "GH_WORSTCASE_IGNORED",
      "worst_case_sealed_room has no effect for location=glasshouse; use glasshouse_vented=false instead")
    warn_if_present("custom_alpha", "GH_CUSTOMALPHA_IGNORED",
      "custom_alpha has no effect for location=glasshouse; use glasshouse_shgc instead (SHGC governs glazing gain, not wall absorptivity)")
    warn_if_present("custom_tau_hours", "GH_CUSTOMTAU_IGNORED",
      "custom_tau_hours has no effect for location=glasshouse; glazing has negligible thermal mass")
    warn_if_present("custom_infiltration_tau_hours", "GH_CUSTOMINFILTAU_IGNORED",
      "custom_infiltration_tau_hours has no effect for location=glasshouse; use glasshouse_ach instead")
    warn_if_present("compute_wbgt", "WBGT_WRONG_STATE_IGNORED",
      "compute_wbgt only applies to location=outdoor or location=indoor; ignored here")
    warn_if_present("pressure_hpa", "WBGT_WRONG_STATE_IGNORED",
      "pressure_hpa only applies to location=outdoor or location=indoor with compute_wbgt=true; ignored here")
    warn_if_present("wbgt_indoor_tr_c", "WBGT_WRONG_STATE_IGNORED",
      "wbgt_indoor_tr_c only applies to location=indoor with compute_wbgt=true; ignored here")
    warn_if_present("wbgt_wind_height_m", "WBGT_WRONG_STATE_IGNORED",
      "wbgt_wind_height_m only applies to location=outdoor with compute_wbgt=true; ignored here")
    warn_if_present("wbgt_dt_c", "WBGT_WRONG_STATE_IGNORED",
      "wbgt_dt_c only applies to location=outdoor with compute_wbgt=true; ignored here")
    warn_if_present("wbgt_urban", "WBGT_WRONG_STATE_IGNORED",
      "wbgt_urban only applies to location=outdoor with compute_wbgt=true; ignored here")
    warn_if_present("rain_rate_mmh", "RAINGAIN_WRONG_STATE_IGNORED",
      "rain_rate_mmh only applies to location=outdoor with shaded=false (direct_outdoors); ignored here")
    warn_if_present("rain_effectiveness_factor", "RAINGAIN_WRONG_STATE_IGNORED",
      "rain_effectiveness_factor only applies to location=outdoor with shaded=false (direct_outdoors); ignored here")
    warn_if_present("rain_wind_terminal_velocity_ms", "RAINGAIN_WRONG_STATE_IGNORED",
      "rain_wind_terminal_velocity_ms only applies to location=outdoor with shaded=false (direct_outdoors); ignored here")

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
      warn_if_present("ach50", "ACH50_IGNORED",
        "ach50 has no effect for location=glasshouse with glasshouse_vented=true; vented ACH is computed from stack-effect physics, not infiltration")
      assert(type(params.glasshouse_floor_area_m2) == "number", "glasshouse_vented requires numeric glasshouse_floor_area_m2")
      assert(type(params.glasshouse_vent_height_m) == "number", "glasshouse_vented requires numeric glasshouse_vent_height_m")
      T_room = glasshouse.glasshouse_vented_equilibrium_temp_c(
        params.direct_wm2 and (params.direct_wm2 + (params.diffuse_wm2 or 0)) or params.irradiance_wm2,
        params.temp_c,
        params.glasshouse_area_m2, params.glasshouse_volume_m3,
        params.glasshouse_shgc, params.glasshouse_U_value, params.glasshouse_shading_factor,
        params.glasshouse_floor_area_m2, params.glasshouse_vent_height_m)
    else
      local ach = params.glasshouse_ach
      if ach ~= nil and params.ach50 ~= nil then
        table.insert(warnings, "ACH50_OVERRIDE: ach50 and glasshouse_ach both given; using glasshouse_ach directly, ach50 ignored")
      elseif ach == nil and params.ach50 ~= nil then
        ach = M.ach50_to_natural_ach(params.ach50, params.ach50_n)
        table.insert(warnings, string.format(
          "ACH50_USED: glasshouse_ach derived from ach50=%.2f (N=%.1f, LBL/Sherman divide-by-N rule, "
            .. "not the precise ASHRAE 136 method) -> %.3f ACH",
          params.ach50, params.ach50_n or 20.0, ach))
      end
      T_room = glasshouse.glasshouse_equilibrium_temp_c(
        params.direct_wm2 and (params.direct_wm2 + (params.diffuse_wm2 or 0)) or params.irradiance_wm2,
        params.temp_c,
        params.glasshouse_area_m2, params.glasshouse_volume_m3,
        params.glasshouse_shgc, params.glasshouse_U_value, params.glasshouse_shading_factor,
        ach)
    end

    local effective_rh = params.rh
    if params.derive_indoor_rh then
      effective_rh = M.conserved_rh_percent(params.rh, params.temp_c, T_room)
      table.insert(warnings, string.format(
        "RHDERIVE_APPLIED: indoor RH derived from outdoor rh=%.1f%% at T_outdoor=%.1fC conserved to "
          .. "T_room=%.1fC -> %.1f%%",
        params.rh, params.temp_c, T_room, effective_rh))
    end

    local hazardous = glasshouse.is_hazardous(T_room)
    if not hazardous then
      warn_if_present("forceEmitC", "FORCEC_NOOP",
        "no effect; T_room below hazard threshold, feels_like_c already computed normally")
    end

    if hazardous then
      if params.forceEmitC then
        -- Caller explicitly opted in to bypass the hazard guard. The
        -- solver's physiological model has no defined region above a
        -- point, so it can throw a hard error() there rather than
        -- return a number -- pcall it so that failure surfaces as a
        -- warning instead of crashing the whole compute() call.
        local ok, hi_c, region = pcall(M.heat_index_c, T_room, effective_rh)
        if ok then
          table.insert(warnings, string.format(
            "GH_HAZARD_FORCED_OOR: feels_like_c=%.6f forced past hazard threshold "
              .. "(T_room=%.1fC >= %.1fC); value outside solver's validated range, accuracy not guaranteed",
            hi_c, T_room, glasshouse.HAZARD_THRESHOLD_C))
          return hi_c, state .. "_HAZARD", warnings, region
        end
        table.insert(warnings, string.format(
          "GH_HAZARD_FORCE_FAILED: solver error at T_room=%.1fC (%s); no defined physiological "
            .. "region past this point, forceEmitC cannot recover a value",
          T_room, tostring(hi_c)))
        return nil, state .. "_HAZARD", warnings, nil
      end

      table.insert(warnings, string.format(
        "GH_HAZARD_OMITTED: T_room=%.1fC >= %.1fC hazard threshold; solver has no defined region "
          .. "past this point, feels_like_c omitted (retry with forceEmitC=true to attempt anyway)",
        T_room, glasshouse.HAZARD_THRESHOLD_C))
      return nil, state .. "_HAZARD", warnings, nil
    end

    local hi_c, region = M.heat_index_c(T_room, effective_rh)
    return hi_c, state, warnings, region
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

  warn_if_present("forceEmitC", "FORCEC_WRONG_LOCATION",
    "forceEmitC only applies to location=glasshouse; ignored")

  if params.location == "indoor" then
    warn_if_present("windchill", "WINDCHILL_WRONG_LOCATION",
      "windchill only applies to location=outdoor; ignored")
  end

  -- history/worst_case_sealed_room/custom_alpha/custom_tau_hours only apply
  -- to indoor+direct (the wall lag model). Warn (don't reject) if present
  -- elsewhere -- could be a genuine misconception about which state uses
  -- which mechanism, but could just as easily be a caller/IPC wrapper that
  -- always populates a fixed superset of fields regardless of state. Either
  -- way it doesn't impede computing a real answer, so surface it as a
  -- warning the caller can inspect rather than aborting the whole call.
  local applies_to_indoor_direct = (params.location == "indoor" and params.shaded == false)
  if not applies_to_indoor_direct then
    local wall_lag_codes = {
      history                 = "WALLLAG_HISTORY_IGNORED",
      worst_case_sealed_room  = "WALLLAG_WORSTCASE_IGNORED",
      custom_alpha            = "WALLLAG_CUSTOMALPHA_IGNORED",
      custom_tau_hours        = "WALLLAG_CUSTOMTAU_IGNORED",
      custom_infiltration_tau_hours = "WALLLAG_CUSTOMINFILTAU_IGNORED",
      hi_temp_c               = "WALLLAG_HILO_IGNORED",
      lo_temp_c               = "WALLLAG_HILO_IGNORED",
      use_wall_fd             = "WALLFD_WRONG_STATE_IGNORED",
      wall_fd_n_layers        = "WALLFD_WRONG_STATE_IGNORED",
      wall_fd_thickness_m     = "WALLFD_WRONG_STATE_IGNORED",
      wall_fd_concrete_fraction = "WALLFD_WRONG_STATE_IGNORED",
      wall_fd_brick_fraction  = "WALLFD_WRONG_STATE_IGNORED",
      wall_fd_h_outside       = "WALLFD_WRONG_STATE_IGNORED",
      wall_fd_h_inside        = "WALLFD_WRONG_STATE_IGNORED",
    }
    for _, k in ipairs({"history", "worst_case_sealed_room", "custom_alpha", "custom_tau_hours",
        "custom_infiltration_tau_hours", "hi_temp_c", "lo_temp_c", "use_wall_fd", "wall_fd_n_layers",
        "wall_fd_thickness_m", "wall_fd_concrete_fraction", "wall_fd_brick_fraction",
        "wall_fd_h_outside", "wall_fd_h_inside"}) do
      warn_if_present(k, wall_lag_codes[k],
        k .. " is indoor-direct-only (location=indoor, shaded=false); ignored outside that state")
    end
    warn_if_present("derive_indoor_rh", "RHDERIVE_WRONG_STATE",
      "derive_indoor_rh only applies to location=indoor with shaded=false, or location=glasshouse; ignored here")
  end

  -- ach50/ach50_n are valid in TWO states (indoor-direct or glasshouse
  -- sealed), unlike every other param above which is valid in exactly
  -- one -- can't reuse the wall_lag_codes group above without wrongly
  -- warning it in the glasshouse-sealed case where it's actually valid.
  local applies_to_glasshouse_sealed = (params.location == "glasshouse" and not params.glasshouse_vented)
  if not applies_to_indoor_direct and not applies_to_glasshouse_sealed then
    warn_if_present("ach50", "ACH50_IGNORED",
      "ach50 only applies to location=indoor with shaded=false, or location=glasshouse with glasshouse_vented=false; ignored here")
    warn_if_present("ach50_n", "ACH50_IGNORED",
      "ach50_n only applies to location=indoor with shaded=false, or location=glasshouse with glasshouse_vented=false; ignored here")
  end

  if params.location ~= "outdoor" then
    warn_if_present("solar_asw", "SOLARGAIN_ASW_IGNORED",
      "solar_asw only applies to location=outdoor (feeds the SolarCal solar correction); ignored here")
    warn_if_present("solar_posture", "SOLARGAIN_POSTURE_IGNORED",
      "solar_posture only applies to location=outdoor (feeds the SolarCal solar correction); ignored here")
    warn_if_present("solar_svv", "SOLARGAIN_SVV_IGNORED",
      "solar_svv only applies to location=outdoor (feeds the SolarCal solar correction); ignored here")
    warn_if_present("building_height_m", "SOLARGAIN_SVV_IGNORED",
      "building_height_m only applies to location=outdoor (feeds the SolarCal solar correction); ignored here")
    warn_if_present("street_width_m", "SOLARGAIN_SVV_IGNORED",
      "street_width_m only applies to location=outdoor (feeds the SolarCal solar correction); ignored here")
    warn_if_present("wind_z_ref_m", "SOLARGAIN_ZREF_IGNORED",
      "wind_z_ref_m only applies to location=outdoor (feeds the h_c wind-speed conversion); ignored here")
    warn_if_present("h_c_turbulence_factor", "SOLARGAIN_TURBULENCE_IGNORED",
      "h_c_turbulence_factor only applies to location=outdoor (multiplies the h_c wind-speed formula); ignored here")
    warn_if_present("turbulence_intensity", "SOLARGAIN_TURBULENCE_IGNORED",
      "turbulence_intensity only applies to location=outdoor; ignored here")
    warn_if_present("turbulence_length_scale_m", "SOLARGAIN_TURBULENCE_IGNORED",
      "turbulence_length_scale_m only applies to location=outdoor; ignored here")
    warn_if_present("solar_floor_reflectance", "SOLARGAIN_FLOORREFLECT_IGNORED",
      "solar_floor_reflectance only applies to location=outdoor (feeds delta_mrt's ground-reflected solar term); ignored here")
    warn_if_present("wbgt_wind_height_m", "WBGT_WRONG_STATE_IGNORED",
      "wbgt_wind_height_m only applies to location=outdoor with compute_wbgt=true (the EPA wind-height adjustment feeds Liljegren's sky-radiative Tg solve); ignored here")
    warn_if_present("wbgt_dt_c", "WBGT_WRONG_STATE_IGNORED",
      "wbgt_dt_c only applies to location=outdoor with compute_wbgt=true; ignored here")
    warn_if_present("wbgt_urban", "WBGT_WRONG_STATE_IGNORED",
      "wbgt_urban only applies to location=outdoor with compute_wbgt=true; ignored here")
    warn_if_present("rain_rate_mmh", "RAINGAIN_WRONG_STATE_IGNORED",
      "rain_rate_mmh only applies to location=outdoor with shaded=false (direct_outdoors); ignored here")
    warn_if_present("rain_effectiveness_factor", "RAINGAIN_WRONG_STATE_IGNORED",
      "rain_effectiveness_factor only applies to location=outdoor with shaded=false (direct_outdoors); ignored here")
    warn_if_present("rain_wind_terminal_velocity_ms", "RAINGAIN_WRONG_STATE_IGNORED",
      "rain_wind_terminal_velocity_ms only applies to location=outdoor with shaded=false (direct_outdoors); ignored here")
  end

  -- compute_wbgt/pressure_hpa are valid for location=outdoor (Liljegren's
  -- sky-radiative Tg solve) AND location=indoor (2026-08-12: the
  -- indoor Tg-from-assumed-Tr variant, see wbgt.lua's header) -- this
  -- point is only reached for outdoor/indoor (glasshouse returns earlier
  -- above, where its own WBGT_WRONG_STATE_IGNORED checks live).
  if params.location == "outdoor" then
    warn_if_present("wbgt_indoor_tr_c", "WBGT_WRONG_STATE_IGNORED",
      "wbgt_indoor_tr_c only applies to location=indoor (the outdoor Tg solve uses real sky/solar geometry, not an assumed Tr); ignored here")
  end

  local state = (params.shaded and "shaded" or "direct") .. "_" .. (params.location == "outdoor" and "outdoors" or "indoors")

  local feels_like_c, region
  local wbgt_c

  -- pressure_hpa is meaningful for compute_wbgt on either outdoor or
  -- indoor (this point is only reached for those two; glasshouse returns
  -- earlier above, where its own WBGT_PRESSURE_UNUSED-equivalent doesn't
  -- apply since compute_wbgt is unconditionally wrong-state there).
  if params.pressure_hpa ~= nil and not params.compute_wbgt then
    table.insert(warnings, "WBGT_PRESSURE_UNUSED: pressure_hpa was given but compute_wbgt is not "
      .. "true, so it has no effect; pass compute_wbgt=true to use it")
  end

  if params.location == "outdoor" then
    -- solar_svv (direct) vs. building_height_m/street_width_m (derived via
    -- Oke 1981 sky_view_factor) -- both feed the same f_svv slot in
    -- solar_correction_c. Explicit solar_svv wins if both given.
    local svv = params.solar_svv
    if svv == nil and params.building_height_m ~= nil and params.street_width_m ~= nil then
      svv = solar_gain.sky_view_factor(params.building_height_m, params.street_width_m)
    elseif svv ~= nil and (params.building_height_m ~= nil or params.street_width_m ~= nil) then
      table.insert(warnings, "SOLARGAIN_SVV_OVERRIDE: solar_svv and building_height_m/street_width_m "
        .. "both given; using solar_svv directly, geometry ignored")
    end
    assert(type(params.wind_ms) == "number", "outdoor requires numeric wind_ms")
    assert(type(params.direct_wm2) == "number", "outdoor requires numeric direct_wm2")
    assert(type(params.diffuse_wm2) == "number", "outdoor requires numeric diffuse_wm2")
    assert(type(params.day_of_year) == "number", "outdoor requires numeric day_of_year")
    assert(type(params.hour_utc) == "number", "outdoor requires numeric hour_utc")
    assert(type(params.lat_deg) == "number", "outdoor requires numeric lat_deg")
    assert(type(params.lon_deg) == "number", "outdoor requires numeric lon_deg")

    local zenith_deg = solar_position.zenith_angle_deg(
      params.day_of_year, params.hour_utc, params.lat_deg, params.lon_deg)
    local altitude_deg = 90.0 - zenith_deg

    if (params.turbulence_intensity ~= nil or params.turbulence_length_scale_m ~= nil)
        and params.h_c_turbulence_factor == nil then
      table.insert(warnings, "TURBULENCE_DATA_UNUSED: turbulence_intensity/turbulence_length_scale_m "
        .. "were given but this project has no formula to turn them into an h_c correction (the real "
        .. "method needs both plus a paywalled equation) -- supply h_c_turbulence_factor directly "
        .. "with your own computed correction if you want this to have an effect")
    end

    if params.windchill then
      local applicable = params.temp_c <= M.config.wind_chill_max_temp_c
        and params.wind_ms >= M.config.wind_chill_min_wind_ms
      if applicable then
        local base = M.wind_chill_c(params.temp_c, params.wind_ms)
        local solar = M.solar_correction_c(params.temp_c, params.direct_wm2, params.diffuse_wm2,
          params.wind_ms, altitude_deg, params.shaded, params.solar_asw, params.solar_posture, svv, params.wind_z_ref_m, params.h_c_turbulence_factor, params.solar_floor_reflectance)
        feels_like_c = base + solar
        region = nil -- wind chill doesn't come from the heat-index solver, no region applies
        table.insert(warnings, string.format(
          "WINDCHILL_APPLIED: feels_like_c uses NWS wind chill, not heat index "
            .. "(temp_c=%.1fC <= %.1fC, wind_ms=%.2f >= %.2f); region is not applicable",
          params.temp_c, M.config.wind_chill_max_temp_c, params.wind_ms, M.config.wind_chill_min_wind_ms))
        if params.rain_rate_mmh ~= nil then
          table.insert(warnings, "RAINGAIN_WINDCHILL_IGNORED: rain_rate_mmh has no effect when "
            .. "WINDCHILL_APPLIED -- rain evaporative cooling needs heat_index_c's region/skin-"
            .. "temperature solve, which the NWS wind chill formula doesn't produce; cold-weather "
            .. "rain is a different (conductive, hypothermia-risk) mechanism this project doesn't model")
        end
      else
        local reason = (params.temp_c > M.config.wind_chill_max_temp_c)
          and string.format("temp_c=%.1fC > %.1fC validity ceiling", params.temp_c, M.config.wind_chill_max_temp_c)
          or string.format("wind_ms=%.2f < %.2f validity floor", params.wind_ms, M.config.wind_chill_min_wind_ms)
        table.insert(warnings, "WINDCHILL_NOOP: outside NWS formula's validity range (" .. reason
          .. "); computed via heat index instead")
        feels_like_c, region = M.outdoors_c(params.temp_c, params.rh, params.wind_ms,
          params.direct_wm2, params.diffuse_wm2, altitude_deg, params.shaded, params.solar_asw, params.solar_posture, svv, params.wind_z_ref_m, params.h_c_turbulence_factor, params.solar_floor_reflectance,
          params.rain_rate_mmh, params.rain_effectiveness_factor, params.rain_wind_terminal_velocity_ms)
      end
    else
      feels_like_c, region = M.outdoors_c(params.temp_c, params.rh, params.wind_ms,
        params.direct_wm2, params.diffuse_wm2, altitude_deg, params.shaded, params.solar_asw, params.solar_posture, svv, params.wind_z_ref_m, params.h_c_turbulence_factor, params.solar_floor_reflectance,
        params.rain_rate_mmh, params.rain_effectiveness_factor, params.rain_wind_terminal_velocity_ms)
    end

    if params.shaded and params.rain_rate_mmh ~= nil then
      table.insert(warnings, "RAINGAIN_SHADED_IGNORED: rain_rate_mmh has no effect for shaded_outdoors "
        .. "-- an assumed umbrella/shade blocks rain the same way it already blocks the direct solar "
        .. "beam (see rain_gain.lua's header for why this isn't a partial weighting)")
    elseif not params.shaded and params.rain_rate_mmh ~= nil and (region == "V" or region == "VI") then
      table.insert(warnings, string.format(
        "RAINGAIN_SATURATED_IGNORED: rain_rate_mmh was given but region=%s (\"evaporative cooling "
          .. "capacity exhausted\") -- rain's evaporative-cooling correction is suppressed as a "
          .. "physical-consistency safeguard (rain and sweat share the same finite atmospheric vapor-"
          .. "carrying capacity; see rain_gain.lua's header)", region))
    end

    if params.compute_wbgt then
      -- cza (cosine of solar zenith angle) = cos(90-altitude) = sin(altitude) --
      -- reuses the zenith angle already computed above rather than a second
      -- ephemeris (Liljegren's own solarposition() is deliberately not ported;
      -- see wbgt.lua's header).
      local cza = math.sin(altitude_deg * math.pi / 180.0)
      wbgt_c = wbgt.wbgt_outdoor_c(params.temp_c, params.rh, params.wind_ms,
        params.direct_wm2, params.diffuse_wm2, cza, params.pressure_hpa,
        params.wbgt_wind_height_m, params.wbgt_dt_c, params.wbgt_urban)
      if wbgt_c == nil then
        table.insert(warnings, "WBGT_NOCONVERGE: the WBGT globe/wet-bulb solver did not converge "
          .. "for these inputs; wbgt_c is not populated")
      end
    end

  else -- indoor
    if params.shaded then
      assert(type(params.temp_c) == "number", "shaded indoors requires numeric temp_c")
      assert(type(params.wind_ms) == "number", "shaded indoors requires numeric wind_ms")
      feels_like_c, region = M.shaded_indoors_c(params.temp_c, params.rh, params.wind_ms)
      if params.compute_wbgt then
        local air_velocity_ms = params.wind_ms * M.config.indoor_wind_factor
        wbgt_c = wbgt.wbgt_indoor_c(params.temp_c, params.rh, air_velocity_ms,
          params.wbgt_indoor_tr_c, params.pressure_hpa)
        if wbgt_c == nil then
          table.insert(warnings, "WBGT_NOCONVERGE: the indoor WBGT globe/wet-bulb solver did not "
            .. "converge for these inputs; wbgt_c is not populated")
        end
      end
    else
      local history = params.history
      if not history then
        assert(type(params.hi_temp_c) == "number" and type(params.lo_temp_c) == "number",
          "direct_indoors requires either params.history (real hourly data, preferred) or "
            .. "both params.hi_temp_c and params.lo_temp_c (fabricated fallback -- see "
            .. "M.synthetic_history_from_hilo)")
        assert(type(params.day_of_year) == "number" and type(params.hour_utc) == "number"
          and type(params.lat_deg) == "number" and type(params.lon_deg) == "number",
          "hi_temp_c/lo_temp_c fallback requires numeric day_of_year, hour_utc, lat_deg, lon_deg "
            .. "(needed to shape the synthetic diurnal curve and derive solar geometry)")
        history = M.synthetic_history_from_hilo(params.hi_temp_c, params.lo_temp_c,
          params.day_of_year, params.hour_utc, params.lat_deg, params.lon_deg, params.cloud_cover_percent)
        if params.cloud_cover_percent then
          table.insert(warnings, string.format(
            "WALLLAG_SYNTHETIC_HISTORY_USED: approximated from hi_temp_c/lo_temp_c, narrowed with "
              .. "cloud_cover_percent=%.0f; expect variance up to 9C on uniformly cloudy days, less on "
              .. "clear/light-cloud days; real history still preferred",
            params.cloud_cover_percent))
        else
          table.insert(warnings, "WALLLAG_SYNTHETIC_HISTORY_USED: approximated from hi_temp_c/lo_temp_c "
            .. "(clear-sky assumed); expect variance up to 15C; pass cloud_cover_percent to narrow, or real history if available")
        end
      end
      -- Default resolution (2026-08-11): wall_fd's decrement-factor physics
      -- is now verified to ~6-7% against a real CIBSE reference, while the
      -- lumped model's worst_case_sealed_room behavior has no amplitude-
      -- damping mechanism at all and rests on an already-flagged guessed
      -- constant (wall_time_constant_hours) -- see handoff/HANDOFF.md task
      -- #2's documented lean. So worst_case_sealed_room defaults to wall_fd
      -- now unless the caller explicitly opts out (use_wall_fd=false).
      -- Non-worst-case direct_indoors is untouched -- the two models agree
      -- closely there, so there's no evidenced reason to switch it.
      local use_wall_fd = params.use_wall_fd
      if use_wall_fd == nil then
        use_wall_fd = (params.worst_case_sealed_room == true)
      end

      local infil_tau = params.custom_infiltration_tau_hours
      if infil_tau ~= nil and params.ach50 ~= nil then
        table.insert(warnings, "ACH50_OVERRIDE: ach50 and custom_infiltration_tau_hours both given; "
          .. "using custom_infiltration_tau_hours directly, ach50 ignored")
      elseif infil_tau == nil and params.ach50 ~= nil then
        local ach_natural = M.ach50_to_natural_ach(params.ach50, params.ach50_n)
        infil_tau = 1.0 / ach_natural
        table.insert(warnings, string.format(
          "ACH50_USED: infiltration time constant derived from ach50=%.2f (N=%.1f, LBL/Sherman "
            .. "divide-by-N rule, not the precise ASHRAE 136 method) -> %.3f ACH -> tau=%.2fh",
          params.ach50, params.ach50_n or 20.0, ach_natural, infil_tau))
      end

      local T_room
      if use_wall_fd then
        T_room = wall_fd.simulate_room_temp_c(history, {
          n_layers = params.wall_fd_n_layers or 16, -- coarser than wall_fd.lua's own
                                                      -- default (8); see WALLFD param doc
          thickness_m = params.wall_fd_thickness_m,
          concrete_fraction = params.wall_fd_concrete_fraction,
          brick_fraction = params.wall_fd_brick_fraction,
          alpha = params.custom_alpha,
          h_outside = params.wall_fd_h_outside,
          h_inside = params.wall_fd_h_inside,
          infiltration_time_constant_hours = infil_tau,
          worst_case = params.worst_case_sealed_room,
        })
        if params.use_wall_fd == nil then
          table.insert(warnings, "WALLFD_USED: worst_case_sealed_room defaults to the multi-layer "
            .. "finite-difference wall model now (not explicitly requested) -- pass "
            .. "use_wall_fd=false to opt back into the lumped single-node model; known ~6-7% "
            .. "decrement-factor gap vs. its CIBSE reference target")
        else
          table.insert(warnings, "WALLFD_USED: room temperature computed via the multi-layer "
            .. "finite-difference wall model instead of the lumped single-node model; known "
            .. "~6-7% decrement-factor gap vs. its CIBSE reference target")
        end
        if params.custom_tau_hours then
          table.insert(warnings, "WALLFD_CUSTOMTAU_IGNORED: custom_tau_hours is a lumped-model-only "
            .. "concept; wall_fd uses real thickness/material/n_layers instead -- use "
            .. "wall_fd_thickness_m / wall_fd_n_layers / wall_fd_concrete_fraction / "
            .. "wall_fd_brick_fraction to tune the finite-difference model")
        end
        if params.worst_case_sealed_room then
          table.insert(warnings, "WALLFD_WORSTCASE_DIVERGENCE: worst_case_sealed_room removes the "
            .. "lumped model's masking infiltration pull, exposing that it has no amplitude-damping "
            .. "mechanism (unlike wall_fd's real decrement-factor physics) -- the two models can "
            .. "diverge by 10-20C+ here depending on conditions")
        end
      else
        T_room = M.lagged_room_temp_c(history, params.worst_case_sealed_room, params.custom_alpha, params.custom_tau_hours, infil_tau)
      end
      local effective_rh = params.rh
      if params.derive_indoor_rh then
        local T_outdoor_c = history[#history].ambient_c -- most recent reading
        effective_rh = M.conserved_rh_percent(params.rh, T_outdoor_c, T_room)
        table.insert(warnings, string.format(
          "RHDERIVE_APPLIED: indoor RH derived from outdoor rh=%.1f%% at T_outdoor=%.1fC conserved to "
            .. "T_room=%.1fC -> %.1f%%",
          params.rh, T_outdoor_c, T_room, effective_rh))
      end
      feels_like_c, region = M.heat_index_c(T_room, effective_rh)
      if params.compute_wbgt then
        -- direct_indoors has no wind_ms input at all (sealed/lagged room
        -- model) -- natural convection only.
        wbgt_c = wbgt.wbgt_indoor_c(T_room, effective_rh, 0.0,
          params.wbgt_indoor_tr_c, params.pressure_hpa)
        if wbgt_c == nil then
          table.insert(warnings, "WBGT_NOCONVERGE: the indoor WBGT globe/wet-bulb solver did not "
            .. "converge for these inputs; wbgt_c is not populated")
        end
      end
    end
  end

  return feels_like_c, state, warnings, region, wbgt_c
end

return M
