← [Back to index](README.md) | [← Previous: 03 — CLI Reference](03-cli-reference.md)

# 04 — Library API

If you're embedding ThereFeel in a Lua program rather than shelling out
to `therefeel_ipc`, call `M.compute(params)` directly:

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

Run this from the repo root (or anywhere `therefeel.lua` and its sibling
modules are on Lua's `package.path`) — `require()` resolves relative to
the current working directory, not the calling script's own location.

## Full return signature

```lua
local feels_like_c, state, warnings, region, wbgt_c = fl.compute(params)
```

- `feels_like_c` — `nil` on `status=hazard`.
- `state` — the resolved state name (see
  [02 — Architecture](02-architecture.md)).
- `warnings` — a Lua array of `"CODE: message"` strings (empty table if
  none) — the CLI's `warnings` output field is just this, semicolon-joined.
- `region` — one of `"I"`.."VI"`, `"N/A"`, or `nil` (see
  [03 — CLI Reference](03-cli-reference.md)).
- `wbgt_c` — `nil` unless `params.compute_wbgt = true` and the solver
  converged.

`params` takes exactly the same fields as the CLI's flags, without the
leading dash (e.g. `-rain_rate_mmh 10` becomes `rain_rate_mmh = 10`).

## Worked example

`examples/demo.lua` walks through all five states against the same
Pekan, Malaysia-ish conditions used throughout this project's own
validation, including the rain-cooling and WBGT extensions:

```bash
lua5.4 examples/demo.lua
```

```
therefeel.lua demo -- Pekan, Pahang-ish conditions
------------------------------------------------------------
[shaded_outdoors] 32.0C, 78% RH -> feels like 50.6C
[direct_outdoors] 31.3C, 61% RH, 646 W/m2 direct -> feels like 41.6C
[direct_outdoors] same conditions + 10mm/h rain -> feels like 35.8C (vs 41.6C dry)
[shaded_indoors] 30.0C, 75% RH -> feels like 35.4C
[direct_indoors] (lagged room calc) 70% RH -> feels like 75.4C
------------------------------------------------------------
Raw lagged room temp for state 4:
  T_room = 39.07C (vs instantaneous sol-air = 57.75C)
  (room lags well behind the instantaneous sol-air spike, as expected)
```

Open `examples/demo.lua` alongside this output — each block is a
self-contained `fl.compute({...})` call you can copy and modify.

## Other public functions

A few lower-level functions are exposed directly for callers who want a
specific piece rather than the full `compute()` pipeline — used by
`examples/demo.lua`'s final section above:

- `fl.heat_index_c(temp_c, rh)` — the base Lu-Romps solve alone, no
  state-specific corrections.
- `fl.sol_air_temp_c(ambient_c, irradiance_wm2)` — instantaneous
  sol-air temperature (what a wall surface "sees," before thermal lag).
- `fl.lagged_room_temp_c(history, ...)` — the RC-lag room-temperature
  model standalone, given a 12-entry history table.

These are implementation building blocks more than a stable public API —
if you're not sure whether to use one directly, prefer `fl.compute()`.

---
**Next:** [05 — Physics & Citations](05-physics-and-citations.md) — where
every formula actually comes from.
