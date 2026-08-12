-- Library-API demo (as opposed to the CLI, see ipc_entry.lua/README.md) --
-- shows M.compute() called directly from Lua for Pekan, Pahang-ish
-- conditions across each of the five states. Run from the repo root:
--   lua5.4 examples/demo.lua

local fl = require("therefeel")

local function line() print(string.rep("-", 60)) end

print("therefeel.lua demo -- Pekan, Pahang-ish conditions")
line()

-- Pekan, Malaysia: near-equatorial, so solar geometry barely shifts
-- seasonally. day_of_year/hour_utc/lat_deg/lon_deg feed real solar
-- position + SolarCal physics (solar_position.lua/solar_gain.lua) --
-- no clock-based "shade window" heuristic; shaded is a direct choice.
local DAY_OF_YEAR = 221   -- ~Aug 9
local LAT, LON = 3.4886, 103.3975

-- --- 1. Shaded outdoors (diffuse/reflected solar only, no direct beam) ---
local fl1, state1 = fl.compute({
  location = "outdoor",
  shaded = true,
  temp_c = 32.0,
  rh = 78,
  wind_ms = 2.5,
  direct_wm2 = 0,
  diffuse_wm2 = 150,
  day_of_year = DAY_OF_YEAR,
  hour_utc = 5, -- ~1pm local (MYT = UTC+8)
  lat_deg = LAT,
  lon_deg = LON,
})
print(string.format("[%s] %.1fC, %d%% RH -> feels like %.1fC", state1, 32.0, 78, fl1))

-- --- 2. Direct outdoors (real ASHRAE 55 SolarCal solar correction) ---
local fl2, state2 = fl.compute({
  location = "outdoor",
  shaded = false,
  temp_c = 31.3,
  rh = 61,
  wind_ms = 3.7,
  direct_wm2 = 646.4,
  diffuse_wm2 = 161.6,
  day_of_year = DAY_OF_YEAR,
  hour_utc = 5,
  lat_deg = LAT,
  lon_deg = LON,
})
print(string.format("[%s] %.1fC, %d%% RH, 646 W/m2 direct -> feels like %.1fC", state2, 31.3, 61, fl2))

-- --- 2b. Same conditions, but raining (rain_gain.lua's evaporative cooling) ---
local fl2b = fl.compute({
  location = "outdoor",
  shaded = false,
  temp_c = 31.3,
  rh = 61,
  wind_ms = 3.7,
  direct_wm2 = 646.4,
  diffuse_wm2 = 161.6,
  day_of_year = DAY_OF_YEAR,
  hour_utc = 5,
  lat_deg = LAT,
  lon_deg = LON,
  rain_rate_mmh = 10,
})
print(string.format("[%s] same conditions + 10mm/h rain -> feels like %.1fC (vs %.1fC dry)", state2, fl2b, fl2))

-- --- 3. Shaded indoors (attenuated ambient wind) ---
local fl3, state3 = fl.compute({
  location = "indoor",
  shaded = true,
  temp_c = 30.0,
  rh = 75,
  wind_ms = 3.0, -- ambient wind; attenuated indoors by indoor_wind_factor
})
print(string.format("[%s] %.1fC, %d%% RH -> feels like %.1fC", state3, 30.0, 75, fl3))

-- --- 4. Direct indoors (lagged room temp from a 12h ambient/irradiance history) ---
-- Synthetic diurnal curve: irradiance ramps up through the morning, peaks
-- near solar noon, ambient temp follows a diurnal swing. Real callers
-- should prefer real hourly history over this synthetic shape (see
-- CLAUDE.md's Validation discipline section -- synthetic curves have
-- caused real bugs here before).
local SOLAR_NOON = 13.1
local history = {}
for h = 1, 12 do
  local hour = SOLAR_NOON - 12 + h
  local hours_from_noon = math.abs(hour - SOLAR_NOON)
  local irr = math.max(0, 900 * math.cos(hours_from_noon / 6 * math.pi / 2))
  local amb = 26 + 7 * math.max(0, math.cos(hours_from_noon / 8 * math.pi / 2))
  history[h] = { ambient_c = amb, irradiance_wm2 = irr }
end

local fl4, state4 = fl.compute({
  location = "indoor",
  shaded = false,
  rh = 70,
  history = history,
})
print(string.format("[%s] (lagged room calc) %d%% RH -> feels like %.1fC", state4, 70, fl4))

line()
print("Raw lagged room temp for state 4:")
print(string.format("  T_room = %.2fC (vs instantaneous sol-air = %.2fC)",
  fl.lagged_room_temp_c(history),
  fl.sol_air_temp_c(history[#history].ambient_c, history[#history].irradiance_wm2)))
print("  (room lags well behind the instantaneous sol-air spike, as expected)")
