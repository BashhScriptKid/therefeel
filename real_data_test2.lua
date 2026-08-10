local fl = require("therefeel")
local hi = require("heatindex_extended")
local sp = require("solar_position")

-- Real Open-Meteo data, Pekan Pahang, 2026-08-09 (same dataset as before)
local time = {"00:00","01:00","02:00","03:00","04:00","05:00","06:00","07:00","08:00","09:00","10:00","11:00","12:00","13:00","14:00","15:00","16:00","17:00","18:00","19:00","20:00","21:00","22:00","23:00"}
local temp_c = {28.7,28.1,27.7,27.5,27.3,27.0,26.5,26.3,26.9,28.0,29.5,30.7,31.6,31.3,29.4,29.6,29.3,30.2,29.9,28.6,24.7,23.9,23.6,24.3}
local rh     = {77,77,77,76,75,76,77,79,78,73,67,63,59,61,73,78,75,67,67,75,97,99,99,97}
local wind_kmh = {12.6,13.1,11.9,11.8,11.9,12.3,13.8,12.3,13.1,12.9,14.3,15.4,14.5,13.2,14.1,13.1,15.7,9.4,8.5,8.8,10.6,15.8,6.1,2.7}
local shortwave = {0.0,0.0,0.0,0.0,0.0,0.0,0.0,0.0,47.0,228.0,455.0,656.0,795.0,808.0,758.0,724.0,652.0,519.0,270.0,84.0,3.0,0.0,0.0,0.0}

local function kmh_to_ms(k) return k / 3.6 end

-- NOTE: we do NOT have real direct_radiation/diffuse_radiation from Open-Meteo yet
-- (that field was not in the original pull). As an EXPLICIT APPROXIMATION ONLY,
-- splitting shortwave ~80/20 direct/diffuse for clear-ish tropical midday conditions
-- (this ratio is a rough placeholder, not derived -- real data should replace this
-- the moment direct_radiation/diffuse_radiation are actually pulled)
local function approx_split(sw)
  return sw * 0.80, sw * 0.20 -- direct, diffuse
end

local LAT, LON = 3.4886, 103.3975
local DAY_OF_YEAR = 221 -- Aug 9, non-leap year

local IDX_PEAK = 14 -- 13:00, the real peak-irradiance hour from the data
local IDX_2PM = 15  -- 14:00

print("=== Recalculated with sun-angle-weighted solar term ===")
print("(direct/diffuse split is APPROXIMATED 80/20 pending real Open-Meteo fields)")
print()

for _, label_idx in ipairs({{ "12:00 (hottest raw temp)", 13 }, { "13:00 (peak irradiance)", 14 }, { "14:00", 15 }}) do
  local label, idx = label_idx[1], label_idx[2]
  local T = temp_c[idx]
  local RH = rh[idx]
  local WIND = kmh_to_ms(wind_kmh[idx])
  local SW = shortwave[idx]
  local DIRECT, DIFFUSE = approx_split(SW)

  local local_hour = idx - 1 -- since index 1 = 00:00
  local utc_hour = local_hour - 8
  if utc_hour < 0 then utc_hour = utc_hour + 24 end
  local cos_z = sp.cos_zenith_clamped(DAY_OF_YEAR, utc_hour, LAT, LON)

  -- direct outdoors (shaded=false)
  local fl_direct, s_direct = fl.compute({
    temp_c = T, rh = RH, wind_ms = WIND,
    direct_wm2 = DIRECT, diffuse_wm2 = DIFFUSE,
    day_of_year = DAY_OF_YEAR, hour_utc = utc_hour, lat_deg = LAT, lon_deg = LON,
    location = "outdoor", shaded = false,
  })

  -- shaded outdoors (shaded=true) -- same instant, different exposure assumption
  local fl_shaded, s_shaded = fl.compute({
    temp_c = T, rh = RH, wind_ms = WIND,
    direct_wm2 = DIRECT, diffuse_wm2 = DIFFUSE,
    day_of_year = DAY_OF_YEAR, hour_utc = utc_hour, lat_deg = LAT, lon_deg = LON,
    location = "outdoor", shaded = true,
  })

  print(string.format("%s: T=%.1fC RH=%d%% wind=%.1fm/s cos(zenith)=%.3f", label, T, RH, WIND, cos_z))
  print(string.format("  [%s] -> %.1fC   [%s] -> %.1fC   (delta: %.1fC)",
    s_direct, fl_direct, s_shaded, fl_shaded, fl_direct - fl_shaded))
  print()
end
