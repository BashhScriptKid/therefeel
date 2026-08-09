local gh = require("glasshouse")
local hi = require("heatindex_extended")

-- Real Pekan data, peak hour (13:00, 808 W/m2, real recorded conditions)
local T_outdoor = 31.3
local RH = 61
local IRR = 808.0 -- W/m2, real recorded shortwave radiation

-- Glasshouse scale: essentially all envelope is glazing.
-- Small glasshouse example: 3m x 3m x 2.2m, mostly glass walls + roof
local GLASS_AREA = 3*2.2*4 + 3*3  -- 4 walls + roof, ignoring floor = ~35.4 m^2
local ROOM_VOLUME = 3*3*2.2       -- = 19.8 m^3

print(string.format("Glasshouse envelope area: %.1f m^2", GLASS_AREA))
print(string.format("Room volume: %.1f m^3", ROOM_VOLUME))
print()

-- Try a few glazing qualities
local glazing_types = {
  {name = "Clear single glazing", shgc = 0.85},
  {name = "Clear double glazing", shgc = 0.75},
  {name = "Standard low-E", shgc = 0.65},
  {name = "Spectrally selective low-E", shgc = 0.40},
}

for _, g in ipairs(glazing_types) do
  local Q = gh.window_heat_gain_w(IRR, GLASS_AREA, g.shgc, 1.0)
  local rise_rate = gh.temp_rise_rate_c_per_hour(Q, ROOM_VOLUME)

  print(string.format("=== %s (SHGC=%.2f) ===", g.name, g.shgc))
  print(string.format("  Heat gain: %.0f W", Q))
  print(string.format("  Temp rise rate: %.1f C/hour (if no heat loss at all)", rise_rate))

  -- After 1 hour of continuous peak sun, naive (no-loss) room temp:
  local T_after_1h = T_outdoor + rise_rate
  local hi_after_1h = hi.heatindex_c(T_after_1h, RH)
  print(string.format("  Naive room temp after 1h peak sun: %.1fC -> feels like %.1fC", T_after_1h, hi_after_1h))
  print()
end
