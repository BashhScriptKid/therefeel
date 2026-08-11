--[[
  solar_gain.lua

  Real ASHRAE 55 Appendix C "SolarCal" methodology for solar heat gain on
  the human body -- the projected-area factor (f_p) table, effective
  radiant field (ERF), and delta mean radiant temperature (delta_mrt).

  Faithfully ported from pythermalcomfort's solar_gain.py (MIT-licensed,
  open source: https://github.com/pythermalcomfort/pythermalcomfort),
  which itself implements the real ASHRAE 55-2023 Appendix C tables and
  equations -- same faithful-port-then-validate methodology used for
  heatindex_extended.lua (Lu-Romps) and glasshouse.lua elsewhere in this
  project. See handoff/HANDOFF.md task #1 for the derivation history:
  this table was the reason task #1 stalled for a while, since ASHRAE 55
  itself is paywalled -- pythermalcomfort's open-source implementation
  was the way around that, same as the original plan described.

  Deliberate deviation from pythermalcomfort's public API: their
  solar_gain() always internally approximates diffuse radiation as
  0.2*direct and never accepts a real separately-measured diffuse value.
  This project already has genuinely measured diffuse_wm2 (Open-Meteo),
  which CLAUDE.md explicitly documents as preferred over any direct/
  diffuse-split guess -- so delta_mrt() below takes diffuse_wm2 directly
  instead of re-deriving it from direct_wm2.
]]

local M = {}

-- fp is the projected area factor. Rows = SHARP angle (M.AZ_RANGE),
-- columns = solar altitude (M.ALT_RANGE). Values from ASHRAE 55-2023
-- Appendix C, via pythermalcomfort's solar_gain.py.
M.ALT_RANGE = { 0.0, 15.0, 30.0, 45.0, 60.0, 75.0, 90.0 }
M.AZ_RANGE = { 0.0, 15.0, 30.0, 45.0, 60.0, 75.0, 90.0, 105.0, 120.0, 135.0, 150.0, 165.0, 180.0 }

M.FP_TABLE_STANDING = {
  { 0.35, 0.35, 0.314, 0.258, 0.206, 0.144, 0.082 },
  { 0.342, 0.342, 0.31, 0.252, 0.2, 0.14, 0.082 },
  { 0.33, 0.33, 0.3, 0.244, 0.19, 0.132, 0.082 },
  { 0.31, 0.31, 0.275, 0.228, 0.175, 0.124, 0.082 },
  { 0.283, 0.283, 0.251, 0.208, 0.16, 0.114, 0.082 },
  { 0.252, 0.252, 0.228, 0.188, 0.15, 0.108, 0.082 },
  { 0.23, 0.23, 0.214, 0.18, 0.148, 0.108, 0.082 },
  { 0.242, 0.242, 0.222, 0.18, 0.153, 0.112, 0.082 },
  { 0.274, 0.274, 0.245, 0.203, 0.165, 0.116, 0.082 },
  { 0.304, 0.304, 0.27, 0.22, 0.174, 0.121, 0.082 },
  { 0.328, 0.328, 0.29, 0.234, 0.183, 0.125, 0.082 },
  { 0.344, 0.344, 0.304, 0.244, 0.19, 0.128, 0.082 },
  { 0.347, 0.347, 0.308, 0.246, 0.191, 0.128, 0.082 },
}

M.FP_TABLE_SITTING = {
  { 0.29, 0.324, 0.305, 0.303, 0.262, 0.224, 0.177 },
  { 0.292, 0.328, 0.294, 0.288, 0.268, 0.227, 0.177 },
  { 0.288, 0.332, 0.298, 0.29, 0.264, 0.222, 0.177 },
  { 0.274, 0.326, 0.294, 0.289, 0.252, 0.214, 0.177 },
  { 0.254, 0.308, 0.28, 0.276, 0.241, 0.202, 0.177 },
  { 0.23, 0.282, 0.262, 0.26, 0.233, 0.193, 0.177 },
  { 0.216, 0.26, 0.248, 0.244, 0.22, 0.186, 0.177 },
  { 0.234, 0.258, 0.236, 0.227, 0.208, 0.18, 0.177 },
  { 0.262, 0.26, 0.224, 0.208, 0.196, 0.176, 0.177 },
  { 0.28, 0.26, 0.21, 0.192, 0.184, 0.17, 0.177 },
  { 0.298, 0.256, 0.194, 0.174, 0.168, 0.168, 0.177 },
  { 0.306, 0.25, 0.18, 0.156, 0.156, 0.166, 0.177 },
  { 0.3, 0.24, 0.168, 0.152, 0.152, 0.164, 0.177 },
}

-- Finds i such that arr[i+1] >= x >= arr[i] (1-indexed). Returns nil if x
-- is out of the table's domain -- same "fail explicitly rather than wrap
-- to a plausible-looking wrong value" reasoning as the original's numba
-- version (see its comment on why range(n-1), not range(n)).
local function find_span(arr, x)
  for i = 1, #arr - 1 do
    if arr[i + 1] >= x and x >= arr[i] then
      return i
    end
  end
  return nil
end

local function bilinear_fp(fp_table, sharp_deg, sol_altitude_deg)
  local az_i = find_span(M.AZ_RANGE, sharp_deg)
  local alt_i = find_span(M.ALT_RANGE, sol_altitude_deg)
  if not az_i or not alt_i then
    return nil -- out of the table's 0-90 (altitude) / 0-180 (SHARP) domain
  end

  local fp11 = fp_table[az_i][alt_i]
  local fp12 = fp_table[az_i][alt_i + 1]
  local fp21 = fp_table[az_i + 1][alt_i]
  local fp22 = fp_table[az_i + 1][alt_i + 1]
  local az1, az2 = M.AZ_RANGE[az_i], M.AZ_RANGE[az_i + 1]
  local alt1, alt2 = M.ALT_RANGE[alt_i], M.ALT_RANGE[alt_i + 1]

  local fp = fp11 * (az2 - sharp_deg) * (alt2 - sol_altitude_deg)
    + fp21 * (sharp_deg - az1) * (alt2 - sol_altitude_deg)
    + fp12 * (az2 - sharp_deg) * (sol_altitude_deg - alt1)
    + fp22 * (sharp_deg - az1) * (sol_altitude_deg - alt1)
  fp = fp / ((az2 - az1) * (alt2 - alt1))
  return fp
end

--[[
  delta_mrt(sol_altitude_deg, sharp_deg, direct_wm2, diffuse_wm2,
            include_direct, params)

  sol_altitude_deg: solar altitude, 0-90 (= 90 - zenith angle)
  sharp_deg: solar horizontal angle relative to the front of the person,
             0-180 (0 = facing the sun, 180 = sun directly behind)
  direct_wm2, diffuse_wm2: real measured/modeled radiation (not
             pythermalcomfort's internal 0.2*direct approximation --
             see module comment above)
  include_direct: false for a shaded person -- omits the fp-weighted
             direct-beam term entirely (shade blocks the direct beam
             path), while diffuse skylight and ground-reflected light
             still reach a shaded person, so those terms still apply.
             This is the structural fix for the direct/shaded weighting
             inversion found 2026-08-10 (see handoff/HANDOFF.md task #1)
             -- a shaded person can no longer receive MORE direct-beam
             contribution than an unshaded one, because shaded gets none
             at all, rather than a complementary (1-cos_zenith) weight.
  params: optional table -- { asw (0.57-0.84, default 0.7), posture
             ("standing"/"sitting", default "standing"), f_svv (default
             1.0, unobstructed open sky), f_bes (default 1.0, fully
             exposed -- ASHRAE's f_bes/f_svv model obstruction from
             windows/overhangs, which doesn't apply to this project's
             outdoor states), transmittance (default 1.0, no glazing
             outdoors), floor_reflectance (default 0.2, see below) }

  floor_reflectance default corrected 2026-08-10: pythermalcomfort's own
  default (0.6) is for an INDOOR floor material near a window (SolarCal's
  original use case is solar gain through glazing) -- reusing it for this
  project's fully OUTDOOR ground-reflection term without checking the
  context was a real bug, not a defensible simplification. It was the
  dominant term in the shaded solar correction and produced an implausible
  overshoot (shaded_outdoors exceeding the day's NWS-forecast heat-index
  peak hours before the actual peak -- caught by comparing against a real
  active Heat Advisory's stated forecast ceiling). Real outdoor ground
  reflectance is much lower: grass ~0.20, asphalt ~0.05-0.20, concrete
  ~0.25-0.46, and "urban environment" (mixed pedestrian surfaces --
  sidewalks, streets -- the realistic default case) ~0.14-0.22. 0.2 is a
  well-sourced representative value for that last case, not an average
  dressed up as rigor. Exposed as floor_reflectance for a caller who knows
  their actual surface (e.g. beach sand vs. downtown pavement).

  Returns delta_mrt (C) -- the increase in mean radiant temperature due
  to solar exposure. Returns 0 if sol_altitude_deg/sharp_deg fall outside
  the table's domain (e.g. sun below horizon) or if direct_wm2 and
  diffuse_wm2 are both ~0 -- no sun, no solar gain, not an error.
]]
function M.delta_mrt(sol_altitude_deg, sharp_deg, direct_wm2, diffuse_wm2, include_direct, params)
  params = params or {}
  local asw = params.asw or 0.7
  local posture = params.posture or "standing"
  local f_svv = params.f_svv or 1.0
  local f_bes = params.f_bes or 1.0
  local transmittance = params.transmittance or 1.0
  local floor_reflectance = params.floor_reflectance or 0.2

  if sol_altitude_deg < 0 or (direct_wm2 <= 0 and diffuse_wm2 <= 0) then
    return 0.0 -- night, sun below horizon, or no radiation -- no solar gain
  end

  local f_eff = (posture == "sitting") and 0.696 or 0.725 -- standing/supine share 0.725
  local fp_table = (posture == "sitting") and M.FP_TABLE_SITTING or M.FP_TABLE_STANDING

  local fp = 0.0
  if include_direct then
    fp = bilinear_fp(fp_table, sharp_deg, sol_altitude_deg) or 0.0
  end

  local lw_abs = 0.95
  local altitude_rad = sol_altitude_deg * math.pi / 180.0

  local e_diff = f_eff * f_svv * 0.5 * transmittance * diffuse_wm2
  local e_direct = f_eff * fp * transmittance * f_bes * direct_wm2
  local e_reflected = f_eff * f_svv * 0.5 * transmittance
    * (direct_wm2 * math.sin(altitude_rad) + diffuse_wm2) * floor_reflectance

  local e_solar = e_diff + e_direct + e_reflected
  local erf = e_solar * (asw / lw_abs)
  local hr = 6 -- radiative heat transfer coefficient, W/m^2/K, ASHRAE default
  return erf / (hr * f_eff)
end

--[[
  sky_view_factor(building_height_m, street_width_m)

  Real geometric sky view factor at street level, midblock, in a
  symmetric urban street canyon -- Oke (1981), the foundational formula
  in urban climate literature: psi_sky = cos(beta), beta = atan(2H/W).
  Intended as a real value for delta_mrt's f_svv param (default 1.0,
  i.e. fully open sky, unobstructed -- correct for open terrain but a
  real, substantial overestimate in a genuine urban canyon: this
  formula gives ~0.45 at H/W=1 (compact city-center baseline), ~0.24 at
  H/W=2 (dense urban, e.g. parts of Hong Kong), ~0.16 at H/W=3 -- not a
  minor rounding difference).

  This models the diffuse-sky/reflected-solar reduction from
  surrounding buildings specifically -- a different effect from this
  project's `shaded` state, which is a binary gate on the direct beam
  only. A person can be "direct" (unshaded from the sun's own position)
  and still have most of the sky vault blocked by buildings around
  them; f_svv is what captures that, shaded/f_bes doesn't.

  building_height_m: height of the buildings forming the canyon walls.
  street_width_m: distance between the two building faces.
  Returns 1.0 (fully open sky) if street_width_m is very large relative
  to height, or if building_height_m is 0 -- both degrade correctly to
  the no-obstruction case without a special-cased branch, since
  atan(0) = 0 and cos(0) = 1.
]]
function M.sky_view_factor(building_height_m, street_width_m)
  assert(street_width_m > 0, "street_width_m must be positive")
  local beta = math.atan(2 * building_height_m / street_width_m)
  return math.cos(beta)
end

--[[
  clothing_surface_temp_c(t_a, t_r, vr, met_wm2, clo, wme_wm2)

  Real ISO 7730 / ASHRAE 55 (Fanger 1970) clothing surface temperature
  fixed-point iteration -- faithfully ported from pythermalcomfort's
  _pmv_ppd_optimized (same faithful-port-then-validate source already
  trusted for this module's f_p table). Steady-state algebraic
  iteration, not a dynamic thermoregulation ODE -- no core body
  temperature required, unlike every other t_cl proxy investigated for
  this project's h_r gap (Mairiaux 1987, Mehnert 2000, Lai et al. 2017 --
  see handoff/HANDOFF.md task #1 follow-up for why those were rejected).

  t_a: air temperature (C)
  t_r: mean radiant temperature (C)
  vr: relative air velocity (m/s)
  met_wm2: metabolic rate (W/m^2) -- this project uses 70 (1.2 met,
    "standing, relaxed", ASHRAE 55) elsewhere, matching this project's
    standing-posture default
  clo: clothing insulation (clo units) -- this project uses 0.36
    ("walking shorts, short-sleeve shirt", ASHRAE 55) elsewhere,
    matching this project's hot-climate real test locations
  wme_wm2: external work (W/m^2), defaults to 0 (no work)

  Returns clothing surface temperature (C).
]]
function M.clothing_surface_temp_c(t_a, t_r, vr, met_wm2, clo, wme_wm2)
  wme_wm2 = wme_wm2 or 0.0
  local icl = 0.155 * clo
  local mw = met_wm2 - wme_wm2

  local f_cl
  if icl <= 0.078 then
    f_cl = 1 + 1.29 * icl
  else
    f_cl = 1.05 + 0.645 * icl
  end

  local hcf = 12.1 * math.sqrt(vr)
  local hc = hcf
  local taa = t_a + 273.0
  local tra = t_r + 273.0
  local t_cla = taa + (35.5 - t_a) / (3.5 * (6.45 * icl + 0.1))

  local p1 = icl * f_cl
  local p2 = p1 * 3.96
  local p3 = p1 * 100
  local p4 = p1 * taa
  local p5 = (308.7 - 0.028 * mw) + (p2 * (tra / 100.0) ^ 4)
  local xn = t_cla / 100
  local xf = t_cla / 50
  local eps = 0.00015

  local n = 0
  while math.abs(xn - xf) > eps do
    xf = (xf + xn) / 2
    local hcn = 2.38 * math.abs(100.0 * xf - taa) ^ 0.25
    hc = math.max(hcn, hcf)
    xn = (p5 + p4 * hc - p2 * xf ^ 4) / (100 + p3 * hc)
    n = n + 1
    if n > 150 then
      error("clothing_surface_temp_c: exceeded max iterations")
    end
  end

  return 100 * xn - 273.0
end

--[[
  wind_uave_ratio(z_ref_m)

  Ratio U_AVE/U_ref for Abouelhamd, Kuga & Ito (2024)'s body-averaged
  wind velocity power-law profile (see therefeel.lua's solar_correction_c
  h_c derivation), as a function of the profile's reference height
  Z_ref -- derived from the paper's own integration:
  U_AVE/U_ref = (1/(1+alpha)) * (H_body/Z_ref)^alpha, alpha=0.27
  (Meng & Hibi 1998 exponent), H_body=1.8m (ground to head, per the
  paper's own definition of U_AVE).

  z_ref_m (optional): defaults to 2.64m, back-solved 2026-08-11 from the
  paper's own worked example (U_ref=1.0 -> U_AVE=0.71) since Z_ref is
  never stated numerically in the paper itself -- see
  handoff/citations.md for the full verification chain (this rests on a
  single data point, and the "assume 10m" alternative was independently
  investigated and downgraded, not adopted). Pass a real z_ref_m here if
  you know your wind data's actual reference height/convention (e.g. a
  weather provider that documents a 10m gradient reference, or a
  pedestrian-level sensor) -- this project's own default remains an
  approximation, not a settled fact.
]]
function M.wind_uave_ratio(z_ref_m)
  z_ref_m = z_ref_m or 2.64
  local alpha = 0.27
  local h_body = 1.8
  return (1.0 / (1.0 + alpha)) * (h_body / z_ref_m) ^ alpha
end

return M
