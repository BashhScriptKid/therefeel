Calling ThereFeel from Lua directly instead of the CLI binary. See
[[Home]] for a project overview.

```lua
local fl = require("therefeel")

local feels_like_c, state = fl.compute({
  location = "outdoor",
  shaded = false,
  temp_c = 31.3,
  rh = 61,
  wind_ms = 3.7,
  direct_wm2 = 646.4,
  diffuse_wm2 = 161.6,
  day_of_year = 221,
  hour_utc = 5,
  lat_deg = 3.4886,
  lon_deg = 103.3975,
})

print(feels_like_c, state) --> 41.564048162906  direct_outdoors
```

Run from the repo root (or anywhere `therefeel.lua` and its sibling
modules are on Lua's `package.path`) — `require()` resolves relative to
the current working directory, not the calling script's location.

## Full return signature

```lua
local feels_like_c, state, warnings, region, wbgt_c = fl.compute(params)
```

- `feels_like_c` — `nil` on `status=hazard`.
- `state` — the resolved state name, see [[Architecture]].
- `warnings` — a Lua array of `"CODE: message"` strings.
- `region` — one of `"I"`.."VI"`, `"N/A"`, or `nil`.
- `wbgt_c` — `nil` unless `compute_wbgt = true` and the solver converged.

`params` takes the same fields as the CLI's flags, without the leading
dash (`-rain_rate_mmh 10` → `rain_rate_mmh = 10`).

## Worked example

`examples/demo.lua` in the main repository walks through all five states
against the same conditions used throughout this project's own
validation:

```
lua5.4 examples/demo.lua
```

```
[shaded_outdoors] 32.0C, 78% RH -> feels like 50.6C
[direct_outdoors] 31.3C, 61% RH, 646 W/m2 direct -> feels like 41.6C
[direct_outdoors] same conditions + 10mm/h rain -> feels like 35.8C (vs 41.6C dry)
[shaded_indoors] 30.0C, 75% RH -> feels like 35.4C
[direct_indoors] (lagged room calc) 70% RH -> feels like 75.4C
```

## Other public functions

- `fl.heat_index_c(temp_c, rh)` — the base solve alone.
- `fl.sol_air_temp_c(ambient_c, irradiance_wm2)` — instantaneous
  sol-air temperature.
- `fl.lagged_room_temp_c(history, ...)` — the RC-lag room model
  standalone.

These are implementation building blocks more than a stable public API —
prefer `fl.compute()` unless you specifically need one of these.

**Related:** [[CLI-Reference]] · [[Architecture]]
