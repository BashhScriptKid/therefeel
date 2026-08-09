--[[
  solar_position.lua

  Solar zenith angle calculation from latitude, longitude, date, and local time.
  Standard NOAA solar position algorithm (simplified, non-iterative, accurate
  to within about 0.01 degrees for civil purposes -- more than sufficient here).

  Reference: NOAA Solar Calculator methodology
  https://gml.noaa.gov/grad/solcalc/solareqns.PDF
]]

local M = {}

local function deg2rad(d) return d * math.pi / 180.0 end
local function rad2deg(r) return r * 180.0 / math.pi end

--[[
  day_of_year: 1-365(366)
  hour_utc: decimal UTC hour (0-24)
  lat_deg, lon_deg: latitude/longitude in degrees (lon positive East)

  Returns: solar zenith angle in degrees (0 = sun directly overhead,
           90 = sun at horizon, >90 = sun below horizon / night)
]]
function M.zenith_angle_deg(day_of_year, hour_utc, lat_deg, lon_deg)
  local gamma = 2 * math.pi / 365 * (day_of_year - 1 + (hour_utc - 12) / 24)

  -- equation of time (minutes) and solar declination (radians)
  local eqtime = 229.18 * (0.000075 + 0.001868 * math.cos(gamma) - 0.032077 * math.sin(gamma)
    - 0.014615 * math.cos(2*gamma) - 0.040849 * math.sin(2*gamma))
  local decl = 0.006918 - 0.399912*math.cos(gamma) + 0.070257*math.sin(gamma)
    - 0.006758*math.cos(2*gamma) + 0.000907*math.sin(2*gamma)
    - 0.002697*math.cos(3*gamma) + 0.00148*math.sin(3*gamma)

  local time_offset = eqtime + 4 * lon_deg -- minutes
  local true_solar_time = hour_utc * 60 + time_offset -- minutes
  local hour_angle_deg = (true_solar_time / 4) - 180 -- degrees
  local hour_angle = deg2rad(hour_angle_deg)

  local lat = deg2rad(lat_deg)

  local cos_zenith = math.sin(lat) * math.sin(decl) + math.cos(lat) * math.cos(decl) * math.cos(hour_angle)
  cos_zenith = math.max(-1, math.min(1, cos_zenith)) -- clamp for float safety

  local zenith = rad2deg(math.acos(cos_zenith))
  return zenith, cos_zenith
end

-- Convenience: returns cos(zenith), clamped to 0 when sun is below horizon
-- (i.e. no negative contribution at night -- physically correct, since
-- there's no direct beam at all once the sun has set)
function M.cos_zenith_clamped(day_of_year, hour_utc, lat_deg, lon_deg)
  local _, cos_z = M.zenith_angle_deg(day_of_year, hour_utc, lat_deg, lon_deg)
  return math.max(0, cos_z)
end

return M
