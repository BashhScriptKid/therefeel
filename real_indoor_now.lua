local fl = require("therefeel")
local hi = require("heatindex_extended")

-- Full time/temp/irradiance arrays from the real Open-Meteo pull (Aug 8-9 relevant slice)
local time = {
  "2026-08-08T13:00","2026-08-08T14:00","2026-08-08T15:00","2026-08-08T16:00",
  "2026-08-08T17:00","2026-08-08T18:00","2026-08-08T19:00","2026-08-08T20:00",
  "2026-08-08T21:00","2026-08-08T22:00","2026-08-08T23:00",
  "2026-08-09T00:00","2026-08-09T01:00"
}
local temp_c = {32.2,32.1,30.1,29.5,29.6,29.3,29.0,28.7,28.8,28.9,28.9,28.7,28.1}
local irr    = {786.0,816.0,737.0,625.0,402.0,274.0,102.0,3.0,0.0,0.0,0.0,0.0,0.0}

-- "Now" = 2026-08-09 01:06 local -> use the 01:00 sample as current instant
local NOW_IDX = 13 -- "2026-08-09T01:00"
print("Current time (real): 2026-08-09 01:06 MYT")
print(string.format("Using sample: %s, T=%.1fC, irr=%.1fW/m2", time[NOW_IDX], temp_c[NOW_IDX], irr[NOW_IDX]))
print()

-- Build 12h history ending at NOW_IDX (indices NOW_IDX-11 through NOW_IDX)
local history = {}
for i = 0, 11 do
  local idx = NOW_IDX - 11 + i
  history[i+1] = { ambient_c = temp_c[idx], irradiance_wm2 = irr[idx] }
end

print("12h history window (03:00 Aug8 -> 01:00 Aug9)... wait, let me show it:")
for i, h in ipairs(history) do
  print(string.format("  %s: T=%.1fC irr=%.0fW/m2", time[NOW_IDX-11+i-1], h.ambient_c, h.irradiance_wm2))
end
print()

-- We don't have real RH for this pull (only temp + shortwave were requested).
-- Use a reasonable overnight RH estimate for Pekan (humidity typically rises at night) -- FLAGGED.
local RH_estimate = 85 -- overnight tropical humidity, approximate, not pulled from API

local T_room = fl.lagged_room_temp_c(history)
local T_sol_air_now = fl.sol_air_temp_c(temp_c[NOW_IDX], irr[NOW_IDX])
print(string.format("Lagged T_room at 01:00: %.2fC", T_room))
print(string.format("Instantaneous sol-air temp at 01:00 (irr=0, so = ambient): %.2fC", T_sol_air_now))
print()

-- RH_estimate above is an OUTDOOR estimate, not a real indoor reading --
-- derive_indoor_rh=true tells compute() to treat it as such and conserve
-- absolute vapor pressure into the solar-heated T_room above, rather than
-- applying the outdoor RH unchanged to a much hotter room (see
-- handoff/citations.md, "Indoor relative humidity derivation").
local fl_indoor_direct, s_indoor = fl.compute({
  rh = RH_estimate, wind_ms = 0,
  direct_wm2 = 0, diffuse_wm2 = 0, -- unused by direct_indoors_c directly, kept for signature consistency
  day_of_year = 221, hour_utc = (1 - 8), lat_deg = 3.4886, lon_deg = 103.3975,
  location = "indoor", shaded = false,
  history = history,
  derive_indoor_rh = true,
})
print(string.format("[%s] 01:00 real conditions (outdoor RH estimated at %d%%) -> feels like %.1fC", s_indoor, RH_estimate, fl_indoor_direct))
print()

-- Compare against shaded_indoors and base heat index at the same instant, for context
local base_hi = hi.heatindex_c(temp_c[NOW_IDX], RH_estimate)
print(string.format("For comparison, base heat index at same T/RH: %.1fC", base_hi))
print(string.format("For comparison, raw air temp: %.1fC", temp_c[NOW_IDX]))
