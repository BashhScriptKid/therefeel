
-- ============================================================
-- CLI entry point: ffmpeg-style flags in, newline-separated
-- key=value (INI-style) on stdout.
--
-- Usage:
--   feelslike -location outdoor -shaded true -temp_c 31.3 -rh 61 \
--             -wind_ms 3.7 -direct_wm2 646.4 -diffuse_wm2 161.6 \
--             -day_of_year 221 -hour_utc 5 -lat_deg 3.4886 -lon_deg 103.3975
--
--   feelslike -location indoor -shaded false -rh 85 \
--             -worst_case_sealed_room true \
--             -history "32.1:816,30.1:737,29.5:625,29.6:402,29.3:274,29.0:102,28.7:3,28.8:0,28.9:0,28.9:0,28.7:0,28.1:0"
--
-- All flags are "-name value" (single dash, space-separated, ffmpeg-
-- style). Booleans take literal "true"/"false". Numbers are parsed as
-- Lua numbers. -history takes a single comma-separated string of
-- "ambient_c:irradiance_wm2" pairs, oldest first (12 entries expected
-- for direct_indoors).
--
-- Output on success: newline-separated key=value pairs, e.g.
--   feels_like_c=39.914202
--   state=direct_outdoors
--   status=ok
--
-- Output on hazard (glasshouse exceeding solver range):
--   feels_like_c=
--   state=glasshouse_sealed_HAZARD
--   status=hazard
--
-- Output on error (missing/invalid params):
--   status=error
--   error=<message>
--
-- Exit code: 0 on ok or hazard (both are valid model outputs), 1 on error.
-- ============================================================

local function parse_bool(s)
  if s == "true" then return true
  elseif s == "false" then return false
  else return nil end
end

local function parse_args(argv)
  local params = {}
  local i = 1
  while i <= #argv do
    local flag = argv[i]
    if flag:sub(1, 1) ~= "-" then
      error("expected a -flag, got: " .. tostring(flag))
    end
    local key = flag:sub(2)
    local value = argv[i + 1]
    if value == nil then
      error("flag -" .. key .. " is missing a value")
    end

    if key == "history" then
      -- "amb:irr,amb:irr,..." -> array of {ambient_c=, irradiance_wm2=}
      local history = {}
      for pair in value:gmatch("[^,]+") do
        local amb_str, irr_str = pair:match("([^:]+):([^:]+)")
        if not amb_str then
          error("malformed -history entry: " .. pair .. " (expected ambient:irradiance)")
        end
        table.insert(history, {
          ambient_c = tonumber(amb_str),
          irradiance_wm2 = tonumber(irr_str),
        })
      end
      params.history = history
    elseif key == "location" then
      params.location = value
    else
      -- try bool, then number, then fall back to raw string
      local b = parse_bool(value)
      if b ~= nil then
        params[key] = b
      else
        local n = tonumber(value)
        if n ~= nil then
          params[key] = n
        else
          params[key] = value
        end
      end
    end

    i = i + 2
  end
  return params
end

local function print_kv(key, value)
  if value == nil then
    print(key .. "=")
  elseif type(value) == "number" then
    print(key .. "=" .. string.format("%.6f", value))
  else
    print(key .. "=" .. tostring(value))
  end
end

if arg then
  local ok, params_or_err = pcall(parse_args, arg)

  if not ok then
    print_kv("status", "error")
    print_kv("error", params_or_err)
    os.exit(1)
  end

  local params = params_or_err

  local compute_ok, result_or_err, state = pcall(fl_mod.compute, params)

  if not compute_ok then
    print_kv("status", "error")
    print_kv("error", result_or_err)
    os.exit(1)
  end

  local feels_like_c = result_or_err

  print_kv("feels_like_c", feels_like_c)
  print_kv("state", state)

  if feels_like_c == nil then
    print_kv("status", "hazard")
  else
    print_kv("status", "ok")
  end

  os.exit(0)
end

return fl_mod -- the main entry point (fl_mod.compute etc.), unchanged for require() use
