How ThereFeel decides which physics to run, and what each state
computes. See [[Home]] for a project overview.

## Dispatch

`M.compute(params)` in `therefeel.lua` is the single entry point. It
dispatches on `location` (`outdoor`/`indoor`/`glasshouse`) crossed with
`shaded` (outdoor/indoor) or `glasshouse_vented` (glasshouse) into six
concrete states:

| `location` | `shaded` | State |
|---|---|---|
| `outdoor` | `true` | `shaded_outdoors` |
| `outdoor` | `false` | `direct_outdoors` |
| `indoor` | `true` | `shaded_indoors` |
| `indoor` | `false` | `direct_indoors` |
| `glasshouse` | — | `glasshouse_sealed` / `glasshouse_vented` |

Every outdoor/indoor state calls into the same base heat-index solve
(`heatindex_extended.lua`, a faithful port of Lu & Romps (2022)'s
Extended Heat Index — see [[Physics-and-Citations]]) and adds
state-specific physics on top.

## The five states

1. **Shaded outdoors** — heat index plus diffuse/reflected-only solar.
   No direct-beam term at all.
2. **Direct outdoors** — heat index plus a real ASHRAE 55 SolarCal
   correction. `-windchill true` swaps in the NWS wind chill formula for
   cold conditions. `-rain_rate_mmh` adds rain's evaporative-cooling
   effect here only.
3. **Shaded indoors** — heat index plus attenuated ambient wind.
4. **Direct indoors** — heat index driven by a **lagged room
   temperature** (an RC thermal model, or an opt-in multi-layer
   finite-difference wall model via `-use_wall_fd true`), not the raw
   outdoor reading.
5. **Glasshouse** — a genuinely separate equilibrium-temperature model
   (sealed via ACH infiltration, vented via stack-effect buoyancy), with
   a 60°C hazard threshold that withholds `feels_like_c` by default.

## Module map

| File | What it does |
|---|---|
| `therefeel.lua` | State machine, dispatch, orchestration |
| `heatindex_extended.lua` | Base Lu-Romps heat-index solve |
| `glasshouse.lua` | Sealed/vented glasshouse equilibrium |
| `solar_position.lua` | Sun position from date/time/lat/lon |
| `solar_gain.lua` | ASHRAE 55 SolarCal solar correction |
| `wall_fd.lua` | Opt-in finite-difference wall model |
| `wbgt.lua` | Wet Bulb Globe Temperature, outdoor + indoor |
| `rain_gain.lua` | Rain's evaporative-cooling effect on skin |
| `ipc_entry.lua` | CLI entry point |

Every module beyond the base solve is opt-in — a caller who doesn't pass
the relevant parameters sees zero behavior change, and a parameter
passed on the wrong state always produces a warning, never a silent
no-op. See [[CLI-Reference]].

**Related:** [[Getting-Started]] · [[Physics-and-Citations]]
