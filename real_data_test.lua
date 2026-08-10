local fl = require("therefeel")
local hi = require("heatindex_extended")

-- Real Open-Meteo data, Pekan Pahang, 2026-08-09
local time = {"00:00","01:00","02:00","03:00","04:00","05:00","06:00","07:00","08:00","09:00","10:00","11:00","12:00","13:00","14:00","15:00","16:00","17:00","18:00","19:00","20:00","21:00","22:00","23:00"}
local temp_c = {28.7,28.1,27.7,27.5,27.3,27.0,26.5,26.3,26.9,28.0,29.5,30.7,31.6,31.3,29.4,29.6,29.3,30.2,29.9,28.6,24.7,23.9,23.6,24.3}
local rh     = {77,77,77,76,75,76,77,79,78,73,67,63,59,61,73,78,75,67,67,75,97,99,99,97}
local wind_kmh = {12.6,13.1,11.9,11.8,11.9,12.3,13.8,12.3,13.1,12.9,14.3,15.4,14.5,13.2,14.1,13.1,15.7,9.4,8.5,8.8,10.6,15.8,6.1,2.7}
local irr    = {0.0,0.0,0.0,0.0,0.0,0.0,0.0,0.0,47.0,228.0,455.0,656.0,795.0,808.0,758.0,724.0,652.0,519.0,270.0,84.0,3.0,0.0,0.0,0.0}

local function kmh_to_ms(k) return k / 3.6 end

-- index for 14:00 (hour 15 in 1-indexed lua array, since array starts at 00:00 = index 1)
local IDX_2PM = 15 -- time[15] = "14:00"
print("Sanity check hour label at index 15:", time[IDX_2PM])
print()

-- === Current conditions AT 2pm ===
local T_now = temp_c[IDX_2PM]
local RH_now = rh[IDX_2PM]
local WIND_now = kmh_to_ms(wind_kmh[IDX_2PM])
local IRR_now = irr[IDX_2PM]

print(string.format("2pm conditions: T=%.1fC RH=%d%% wind=%.1fm/s irr=%.0fW/m2", T_now, RH_now, WIND_now, IRR_now))
print()

-- Rough solar noon for Pekan (near-equatorial, minimal seasonal shift)
local SOLAR_NOON = 13.1
local hour_2pm = 14.0
print(string.format("Solar state check: |14:00 - %.1f| = %.1fh -> %s",
  SOLAR_NOON, math.abs(hour_2pm - SOLAR_NOON), fl.solar_state(hour_2pm, SOLAR_NOON)))
print()

-- === State 1: shaded outdoors (force it to see base heat index at these real conditions) ===
local hi_c, region = hi.heatindex_c(T_now, RH_now)
print(string.format("Base heat index (real 2pm data): %.1fC (region %s)", hi_c, region))
print()

-- === State 2: direct outdoors (actual state per solar_state calc) ===
local fl_out, s_out = fl.compute({
  temp_c = T_now, rh = RH_now, wind_ms = WIND_now, irradiance_wm2 = IRR_now,
  hour_of_day = hour_2pm, solar_noon_hour = SOLAR_NOON,
  location = "outdoor",
})
print(string.format("[%s] real 2pm outdoor -> feels like %.1fC", s_out, fl_out))

-- === State 3: shaded indoors ===
local fl_in_shaded, s_in_shaded = fl.compute({
  temp_c = T_now, rh = RH_now, wind_ms = WIND_now, irradiance_wm2 = IRR_now,
  hour_of_day = SOLAR_NOON, solar_noon_hour = SOLAR_NOON, -- force shaded for comparison
  location = "indoor",
})
print(string.format("[%s] (forced shade window, for comparison) -> feels like %.1fC", s_in_shaded, fl_in_shaded))
print()

-- === State 4: direct indoors, using REAL 12h history leading up to 2pm ===
-- 2pm is index 15. 12h lookback = indices 3 (02:00) through 15 (14:00), inclusive = 13 points
-- but let's do exactly 12 hourly steps: 03:00 (idx4) through 14:00 (idx15)
local history = {}
local start_idx = IDX_2PM - 11 -- 03:00
for i = 0, 11 do
  local idx = start_idx + i
  history[i+1] = { ambient_c = temp_c[idx], irradiance_wm2 = irr[idx] }
end

print("History window used for direct_indoors lag calc:")
for i, h in ipairs(history) do
  print(string.format("  %s: T=%.1fC irr=%.0fW/m2", time[start_idx + i - 1], h.ambient_c, h.irradiance_wm2))
end
print()

local T_room = fl.lagged_room_temp_c(history)
local T_sol_air_now = fl.sol_air_temp_c(T_now, IRR_now)
print(string.format("Lagged T_room at 2pm: %.2fC", T_room))
print(string.format("Instantaneous sol-air temp at 2pm: %.2fC", T_sol_air_now))
print()

local fl_in_direct, s_in_direct = fl.compute({
  temp_c = T_now, rh = RH_now, wind_ms = 0, irradiance_wm2 = IRR_now,
  hour_of_day = 9.0, solar_noon_hour = SOLAR_NOON, -- force outside +/-3h window -> "direct"
  location = "indoor",
  history = history,
})
print(string.format("[%s] real 2pm indoor (direct, actual history) -> feels like %.1fC", s_in_direct, fl_in_direct))
