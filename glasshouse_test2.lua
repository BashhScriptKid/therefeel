local gh = require("glasshouse")
local hi = require("heatindex_extended")

local T_outdoor = 31.3
local RH = 61
local IRR = 808.0 -- real recorded peak irradiance, Pekan 13:00

local glazing_types = {
  {name = "Clear single glazing", shgc = 0.85, U = 5.8},
  {name = "Clear double glazing", shgc = 0.75, U = 2.8},
  {name = "Standard low-E double", shgc = 0.65, U = 1.6},
  {name = "Spectrally selective low-E", shgc = 0.40, U = 1.4},
}

print(string.format("Real conditions: T_outdoor=%.1fC, RH=%d%%, irradiance=%.0fW/m2", T_outdoor, RH, IRR))
print(string.format("(sealed glasshouse, no ventilation, equilibrium/steady-state estimate)"))
print()

for _, g in ipairs(glazing_types) do
  local T_eq = gh.glasshouse_equilibrium_temp_c(IRR, T_outdoor, g.shgc, g.U, 1.0)
  local hi_c, region = hi.heatindex_c(T_eq, RH)
  print(string.format("%-30s SHGC=%.2f U=%.1f -> T_eq=%.1fC -> feels like %.1fC (region %s)",
    g.name, g.shgc, g.U, T_eq, hi_c, region))
end

print()
print("=== With shading (blinds/shade cloth, SDF=0.4) on the worst case ===")
local T_eq_shaded = gh.glasshouse_equilibrium_temp_c(IRR, T_outdoor, 0.85, 5.8, 0.4)
local hi_shaded = hi.heatindex_c(T_eq_shaded, RH)
print(string.format("Clear single glazing + shading: T_eq=%.1fC -> feels like %.1fC", T_eq_shaded, hi_shaded))
