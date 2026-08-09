local fl = require("feelslike")

local function line() print(string.rep("-", 60)) end

print("feelslike.lua demo — Pekan, Pahang-ish conditions")
line()

-- Rough Pekan solar noon (near-equatorial, so this barely shifts
-- seasonally — good enough for v0.1 without solving solar geometry)
local SOLAR_NOON = 13.1 -- ~1:06pm local (MYT is UTC+8, offset from true noon)

-- --- 1. Shaded outdoors (e.g. noon-ish, peak sun window -> shade default) ---
local fl1, state1 = fl.compute({
  temp_c = 32.0,
  rh = 78,
  wind_ms = 2.5,
  irradiance_wm2 = 150, -- low, mostly diffuse under shade
  hour_of_day = SOLAR_NOON, -- dead center of the shade window
  solar_noon_hour = SOLAR_NOON,
  location = "outdoor",
})
print(string.format("[%s] %.1fC, %d%% RH -> feels like %.1fC", state1, 32.0, 78, fl1))

-- --- 2. Direct outdoors (e.g. 8am, outside the +/-3h shade window) ---
local fl2, state2 = fl.compute({
  temp_c = 29.0,
  rh = 82,
  wind_ms = 1.5,
  irradiance_wm2 = 500, -- rising morning sun, not yet peak, but "direct" by clock rule
  hour_of_day = 8.0,
  solar_noon_hour = SOLAR_NOON,
  location = "outdoor",
})
print(string.format("[%s] %.1fC, %d%% RH, %d W/m2 -> feels like %.1fC", state2, 29.0, 82, 500, fl2))

-- --- 3. Shaded indoors (e.g. noon-ish, decent airflow, hostel room) ---
local fl3, state3 = fl.compute({
  temp_c = 30.0,
  rh = 75,
  wind_ms = 3.0, -- ambient wind; gets attenuated indoors by config factor
  irradiance_wm2 = 0, -- unused in this state
  hour_of_day = SOLAR_NOON,
  solar_noon_hour = SOLAR_NOON,
  location = "indoor",
})
print(string.format("[%s] %.1fC, %d%% RH -> feels like %.1fC", state3, 30.0, 75, fl3))

-- --- 4. Direct indoors (e.g. 1pm, badly oriented room, wall's been soaking sun) ---
-- Build a 12-hour synthetic history: irradiance ramps up through the morning,
-- peaks near solar noon, ambient temp rises through the day.
local history = {}
for h = 1, 12 do
  local hour = SOLAR_NOON - 12 + h -- 12 hours leading up to "now" (1pm)
  local hours_from_noon = math.abs(hour - SOLAR_NOON)
  -- crude synthetic irradiance curve: 0 at night, peaks near solar noon
  local irr = math.max(0, 900 * math.cos(hours_from_noon / 6 * math.pi / 2))
  local amb = 26 + 7 * math.max(0, math.cos(hours_from_noon / 8 * math.pi / 2)) -- diurnal swing
  history[h] = { ambient_c = amb, irradiance_wm2 = irr }
end

local fl4, state4 = fl.compute({
  temp_c = 33.5, -- unused directly in this state, room temp comes from history
  rh = 70,
  wind_ms = 0,
  irradiance_wm2 = 850,
  hour_of_day = 8.0, -- outside the +/-3h shade window -> direct
  solar_noon_hour = SOLAR_NOON,
  location = "indoor",
  history = history,
})
print(string.format("[%s] (lagged room calc) 70%% RH -> feels like %.1fC", state4, fl4))

line()
print("Raw lagged room temp for state 4:")
print(string.format("  T_room = %.2fC (vs instantaneous sol-air = %.2fC)",
  fl.lagged_room_temp_c(history),
  fl.sol_air_temp_c(33.5, 850)))
print("  (room lags well behind the instantaneous sol-air spike, as expected)")
