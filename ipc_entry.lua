
-- ============================================================
-- CLI entry point: ffmpeg-style flags in, newline-separated
-- key=value (INI-style) on stdout.
--
-- Usage:
--   therefeel -location outdoor -shaded true -temp_c 31.3 -rh 61 \
--             -wind_ms 3.7 -direct_wm2 646.4 -diffuse_wm2 161.6 \
--             -day_of_year 221 -hour_utc 5 -lat_deg 3.4886 -lon_deg 103.3975
--
--   therefeel -location indoor -shaded false -rh 85 \
--             -worst_case_sealed_room true \
--             -ambience-irr_hist "32.1:816 30.1:737 29.5:625 29.6:402 29.3:274 29.0:102 28.7:3 28.8:0 28.9:0 28.9:0 28.7:0 28.1:0"
--
-- All flags are "-name value" (single dash, space-separated, ffmpeg-
-- style). Booleans take literal "true"/"false". Numbers are parsed as
-- Lua numbers. -ambience-irr_hist takes a single SPACE-separated string
-- of "ambient_c:irradiance_wm2" pairs, oldest first (12 entries expected
-- for direct_indoors). Ambient and irradiance are kept linked per-hour
-- rather than passed as two separate flat lists, so the pairing can't
-- silently desync (wrong count, misaligned order) between the two.
--
-- Output on success: newline-separated key=value pairs, e.g.
--   feels_like_c=39.914202
--   state=direct_outdoors
--   status=ok
--
-- wbgt_c (Wet Bulb Globe Temperature) is a SEPARATE metric from
-- feels_like_c, only populated when -compute_wbgt true is passed
-- (location=outdoor only) -- see therefeel.lua's compute_wbgt doc
-- comment. Empty when not requested, or when the solver fails to
-- converge (check warnings for WBGT_NOCONVERGE).
--
-- -hide_warnings true strips the human-readable message off each
-- warning, printing only its stable CODE token (still ";"-joined) --
-- e.g. "WALLFD_USED; WBGT_NOCONVERGE" instead of the full prose. Applies
-- to any call; "warnings=none" is unaffected either way. The warnings
-- key itself is still always present -- this only shortens its content,
-- never omits it.
--
-- Output on hazard (glasshouse room temperature at/above the 60C
-- hazard threshold -- see glasshouse.HAZARD_THRESHOLD_C):
--   feels_like_c=
--   state=glasshouse_sealed_HAZARD
--   status=hazard
--
-- Output on a forced hazard value (glasshouse only: pass
-- -forceEmitC true to bypass the hazard guard and attempt
-- feels_like_c anyway -- may still fail outright if the solver has
-- no defined region at that temperature, in which case this falls
-- back to the hazard output above instead):
--   feels_like_c=172.498345
--   state=glasshouse_sealed_HAZARD
--   status=forced
--   warnings=GH_HAZARD_FORCED_OOR: feels_like_c=172.498345 forced past hazard threshold ...
--
-- Output on error (missing/invalid params):
--   status=error
--   error=<message>
--
-- Exit code: 0 on ok, hazard, or forced (all are valid model outputs), 1 on error.
-- ============================================================

local fl_mod = require("therefeel")
local heatindex_ext = require("heatindex_extended")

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

    if key == "ambience-irr_hist" then
      -- "amb:irr amb:irr ..." (space-separated) -> array of {ambient_c=, irradiance_wm2=}
      local history = {}
      for pair in value:gmatch("%S+") do
        local amb_str, irr_str = pair:match("([^:]+):([^:]+)")
        if not amb_str then
          error("malformed -ambience-irr_hist entry: " .. pair .. " (expected ambient:irradiance)")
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

  local compute_ok, result_or_err, state, warnings, region, wbgt_c = pcall(fl_mod.compute, params)

  if not compute_ok then
    print_kv("status", "error")
    print_kv("error", result_or_err)
    print_kv("warnings", "none")
    os.exit(1)
  end

  local feels_like_c = result_or_err

  print_kv("feels_like_c", feels_like_c)
  print_kv("state", state)

  if feels_like_c == nil then
    print_kv("status", "hazard")
  elseif state:find("_HAZARD") then
    -- feels_like_c was populated only because params.forceEmitC bypassed
    -- the hazard guard -- distinct from a genuine "ok", since the value
    -- is outside the solver's validated range (see the warning for why).
    print_kv("status", "forced")
  else
    print_kv("status", "ok")
  end

  -- warnings: always present as a key so a caller can rely on its
  -- existence rather than needing to check for it. "none" when empty,
  -- otherwise a semicolon-joined list (semicolon, not newline, since
  -- this whole output format is one-value-per-line -- a warning message
  -- containing a literal newline would break the KV parsing downstream)
  --
  -- -hide_warnings true strips the prose, keeping just the stable CODE
  -- token from each "CODE: message" entry -- still machine-switchable,
  -- just quiet. "none" is unaffected either way (there's no prose to
  -- strip from an empty list). Applies to any call, any state -- purely
  -- an output-formatting flag, not a physics param, so it needs no
  -- wrong-state warning of its own.
  if warnings and #warnings > 0 then
    if params.hide_warnings then
      local codes = {}
      for _, w in ipairs(warnings) do
        table.insert(codes, w:match("^([^:]+):") or w)
      end
      print_kv("warnings", table.concat(codes, "; "))
    else
      print_kv("warnings", table.concat(warnings, "; "))
    end
  else
    print_kv("warnings", "none")
  end

  -- region: one of Steadman's six thermoregulatory regions ("I".."VI", or
  -- "N/A" for the solver's own zero-temperature edge case) from the
  -- underlying heat-index solve. Empty on hazard, since the solver was
  -- never run -- same convention as feels_like_c.
  print_kv("region", region)
  print_kv("region_desc", region and heatindex_ext.REGION_DESCRIPTIONS[region])

  -- wbgt_c: only populated when -compute_wbgt true was passed (outdoor
  -- only) and the solver converged; empty otherwise (check warnings for
  -- WBGT_NOCONVERGE to distinguish "not requested" from "solver failed").
  print_kv("wbgt_c", wbgt_c)

  os.exit(0)
end
