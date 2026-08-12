--[[
  rain_gain.lua

  Rain's evaporative-cooling effect on skin (direct_outdoors only) --
  wind-driven rain wets exposed skin, adding an evaporative-cooling
  pathway independent of sweat. See handoff/HANDOFF.md's v3 plan item 3
  and the LIVE OPEN TASK #3-adjacent research record (2026-08-12) for the
  full citation trail; this header covers the physics/formulas only.

  Two-paper synthesis for the evaporative-flux physics:
  - Ji, Zhang, Ouyang, Cao & Tian (2026), "Hypothermia risk assessment for
    a mountain marathon in extreme weather using a simplified
    thermoregulation model," Int. J. Thermal Sciences 221:110471 --
    supplies the rain-wetted-fraction mass-balance concept (their Eq.12,
    drs/dt = (m_rain - m_evap)/(rho_w*h_w*A)), used here at steady-state
    equilibrium (drs/dt=0) since a thin water film's equilibration
    timescale is short (seconds) compared to this project's other
    lagged-state models (e.g. direct_indoors' multi-hour thermal mass) --
    no history/state carried between calls.
  - Oh, Ooka, Nakano, Kikumoto, Ogawa & Choi (2020), "Development of
    physiological human model considering mist wettedness for
    mist-spraying environments," Building and Environment 180:106706 --
    supplies the validated evaporative-flux formula (E = LR*hc*w*(p*-pa),
    LR=16.5 kPa^-1, their own primary-source-confirmed Lewis relation
    constant) and the real combination rule for two independent wetness
    sources (their Eq.34, A_mist/A_D=(1-w_sk)*w_mist -- experimentally
    validated, 65 human subjects, real skin-temperature measurements).

  Wind-driven rain incidence geometry (how much of a nominal, rain-gauge
  vertical rainfall rate actually impacts a standing person, given wind
  drives rain in at an angle) -- two independent literatures converge on
  the same formula:
  - Building physics (Hoppestad 1955 -> Lacy 1965/1977 -> Straube 1998,
    formalized as ISO 15927-3's driving rain index): R_dr = kappa*U*R_h,
    kappa=1/V_t (Straube's identity -- the driving-rain coefficient is
    exactly the inverse of raindrop terminal velocity).
  - Physics-education kinematics (Ehrmann & Blachowicz 2011, "Walking or
    running in the rain -- a simple derivation of a general solution,"
    Eur. J. Phys. 32:355-361): models a person as a cylinder, splits body
    area into A_H=pi*r^2 (top, unmodified vertical rain) and A_v=2*h*r
    (frontal, wind-driven component). For a stationary person this
    reduces to dW/dt ~ A_H*V_t + A_v*wind_ms -- algebraically identical
    to the building-physics result with kappa=1/V_t.
  Cylinder constants (r~=0.16m, h~=1.7m, average standing adult) are a
  flagged, fixed approximation -- this project has no existing "effective
  cylinder" concept (heatindex_extended.lua uses Steadman's own
  DuBois-reference-body physics, a different quantity).

  Terminal velocity V_t: derived from Atlas, Srivastava & Sekhon (1973)'s
  fit to Gunn & Kinzer (1949)'s measured raindrop terminal velocities,
  V_t=9.65-10.3*exp(-0.6*D) (D in mm), fed by a representative median drop
  diameter from the Marshall & Palmer (1948) raindrop-size distribution,
  Lambda=4.1*R^-0.21 (cm^-1, R in mm/h), D0=3.67/Lambda (the standard
  median-volume-diameter relation for an exponential size distribution).
  Deliberately NOT a first-principles force-balance (gravity vs. drag on
  the droplet) -- researched directly (2026-08-12): a constant-drag-
  coefficient force balance does not reproduce Gunn-Kinzer's real
  measurements well (raindrops deform/flatten above ~3mm, which a rigid-
  sphere model can't capture), so it would trade the one guessed constant
  it's meant to remove for a different, comparably uncertain one (Cd or
  its Reynolds-dependent parameterization) -- the Atlas fit is a better-
  validated shortcut, fit directly to the real measurements. Horizontal
  wind coupling (v_x=wind_ms) is kept as the simpler Ehrmann-Blachowicz
  assumption rather than a coupled drag-relaxation ODE -- researched
  directly (2026-08-12): real wind-driven-rain literature (Derome,
  Kubilay, Defraeye, Blocken & Carmeliet 2017, "Ten questions concerning
  wind-driven rain modeling in the built environment," Building and
  Environment 114:495-506) confirms horizontal lag is real but
  diameter-dependent and matters most for large stationary surfaces
  (building facades) in complex, spatially-varying flow -- a standing
  person's short fall-height exposure near the ground is a small fraction
  of a raindrop's total cloud-to-ground fall distance, so most drops have
  already equilibrated with ambient wind well before reaching head
  height. A full coupled ODE would trade V_t/kappa's uncertainty for a
  comparable Cd(Re)-derived one without a correspondingly large accuracy
  gain at this scale -- fails this project's own "prefer real physics
  only if it doesn't just reintroduce a different guess" bar.

  Physical-consistency safeguard (region-gated, not a continuous
  derivation): rain and sweat both evaporate into the same air -- the
  atmosphere's vapor-carrying capacity is one shared, finite resource,
  not two independent additive budgets. Naively summing rain's flux on
  top of whatever the base Lu-Romps solve already implies for sweat risks
  double-counting that shared capacity, worst in Steadman regions V/VI
  ("evaporative cooling capacity exhausted") where sweat is already at
  its ceiling. therefeel.lua's rain correction applies this module's
  formulas normally in regions I-IV and zeroes the correction in regions
  V/VI (using the region label heatindex_extended.lua already returns) --
  cheaper than deriving a continuous effective sweat-wettedness from
  Lu-Romps' solved skin resistance/mass flux, while still avoiding the
  worst failure mode (overestimating cooling in exactly the hot/humid/
  saturated conditions a heat-safety tool getting wrong matters most).
]]

local M = {}

local RHO_WATER_KG_M3 = 1000.0
local LR_KPA = 16.5 -- Lewis relation coefficient, kPa^-1 (Oh et al. 2020)

-- Average standing adult, flagged approximation -- see header. r: radius (m), h: height (m).
local CYLINDER_R_M = 0.16
local CYLINDER_H_M = 1.7

--[[
  M.terminal_velocity_ms(rain_rate_mmh)

  Marshall & Palmer (1948) median drop diameter -> Atlas et al. (1973)
  terminal velocity fit to Gunn & Kinzer (1949). rain_rate_mmh: mm/h,
  must be > 0. Returns V_t in m/s.
]]
function M.terminal_velocity_ms(rain_rate_mmh)
  local lambda_per_cm = 4.1 * rain_rate_mmh ^ (-0.21)
  local d0_mm = 36.7 / lambda_per_cm -- 3.67/Lambda, Lambda converted cm^-1 -> mm^-1
  return 9.65 - 10.3 * math.exp(-0.6 * d0_mm)
end

--[[
  M.effective_rain_intensity_mmh(rain_rate_mmh, wind_ms, v_terminal_ms)

  Wind-driven rain incidence weighting -- see header. rain_rate_mmh: the
  nominal (gauge, vertical) rainfall rate, mm/h. wind_ms: horizontal wind
  speed. v_terminal_ms: from M.terminal_velocity_ms.

  Returns the effective rain intensity (mm/h-equivalent) actually
  impacting a standing person's rain-catching surfaces, area-weighted
  between top (unmodified) and frontal (wind-driven) contributions.
]]
function M.effective_rain_intensity_mmh(rain_rate_mmh, wind_ms, v_terminal_ms)
  local a_h = math.pi * CYLINDER_R_M ^ 2
  local a_v = 2.0 * CYLINDER_H_M * CYLINDER_R_M
  local a_total = a_h + a_v
  return rain_rate_mmh * (a_h / a_total + (a_v / a_total) * (wind_ms / v_terminal_ms))
end

--[[
  M.max_evaporative_flux_wm2(h_c, p_skin_kpa, p_a_kpa)

  Oh et al. (2020)'s Lewis-relation evaporative ceiling: the maximum
  evaporative heat flux any water film at the given skin/surface vapor
  pressure could sustain against the given ambient vapor pressure, via
  he=LR*hc. Deliberately uses UNSALTED p_skin_kpa (pvstar at the surface
  temperature, not heatindex_extended.lua's phi_salt-reduced sweat
  ceiling) -- rainwater isn't salty, so it isn't subject to sweat's
  slightly-lower salt-limited vapor pressure cap.

  Returns W/m^2 (0 if p_skin_kpa <= p_a_kpa -- no evaporative potential).
]]
function M.max_evaporative_flux_wm2(h_c, p_skin_kpa, p_a_kpa)
  return math.max(0.0, LR_KPA * h_c * (p_skin_kpa - p_a_kpa))
end

--[[
  M.rain_wetted_fraction(effective_rain_mmh, e_max_wm2, latent_heat_j_per_kg)

  Ji et al. (2026)'s wetted-fraction mass balance at steady-state
  equilibrium (drs/dt=0): the fraction of rain-catching area that stays
  wetted is capped by how much of the arriving rain can actually
  evaporate at the given evaporative ceiling. effective_rain_mmh: from
  M.effective_rain_intensity_mmh. e_max_wm2: from M.max_evaporative_flux_wm2.

  Returns 0-1 (ratio of rain mass arrival rate to max evaporative mass
  removal rate, capped at 1 -- excess rain simply runs off rather than
  contributing further evaporative cooling).
]]
function M.rain_wetted_fraction(effective_rain_mmh, e_max_wm2, latent_heat_j_per_kg)
  if e_max_wm2 <= 0.0 then
    return 0.0
  end
  local m_rain_kg_m2s = effective_rain_mmh * RHO_WATER_KG_M3 / 1000.0 / 3600.0 -- mm/h -> kg/(m^2*s)
  local m_evap_max_kg_m2s = e_max_wm2 / latent_heat_j_per_kg
  return math.min(1.0, m_rain_kg_m2s / m_evap_max_kg_m2s)
end

return M
