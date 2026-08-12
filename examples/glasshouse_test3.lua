local gh = require("glasshouse")
local hi = require("heatindex_extended")

local T_outdoor = 31.3
local RH = 61
local IRR = 808.0

local glazing_types = {
  {name = "Clear single glazing, no shade", shgc = 0.85, U = 5.8, sdf = 1.0},
  {name = "Clear double glazing, no shade", shgc = 0.75, U = 2.8, sdf = 1.0},
  {name = "Standard low-E double, no shade", shgc = 0.65, U = 1.6, sdf = 1.0},
  {name = "Spectrally selective low-E, no shade", shgc = 0.40, U = 1.4, sdf = 1.0},
  {name = "Clear single glazing + shading (SDF=0.4)", shgc = 0.85, U = 5.8, sdf = 0.4},
}

print(string.format("Real conditions: T_outdoor=%.1fC, RH=%d%%, irradiance=%.0fW/m2 (Pekan, real 13:00 peak)", T_outdoor, RH, IRR))
print("(sealed glasshouse, equilibrium/steady-state estimate)")
print()

for _, g in ipairs(glazing_types) do
  local T_eq = gh.glasshouse_equilibrium_temp_c(IRR, T_outdoor, g.shgc, g.U, g.sdf)

  if gh.is_hazardous(T_eq) then
    print(string.format("%-42s T_eq=%.1fC -> HAZARD (exceeds physiological model range, not a comfort question anymore)", g.name, T_eq))
  else
    local hi_c, region = hi.heatindex_c(T_eq, RH)
    print(string.format("%-42s T_eq=%.1fC -> feels like %.1fC (region %s)", g.name, T_eq, hi_c, region))
  end
end
