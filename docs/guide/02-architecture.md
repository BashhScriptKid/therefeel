← [Back to index](README.md)

# 02 — Architecture

## Dispatch

`M.compute(params)` in `therefeel.lua` is the single entry point. It
dispatches on `params.location` (`"outdoor"` / `"indoor"` / `"glasshouse"`)
crossed with `params.shaded` (for outdoor/indoor) or `params.
glasshouse_vented` (for glasshouse) into six concrete states:

| `location` | `shaded` | State |
|---|---|---|
| `outdoor` | `true` | `shaded_outdoors` |
| `outdoor` | `false` | `direct_outdoors` |
| `indoor` | `true` | `shaded_indoors` |
| `indoor` | `false` | `direct_indoors` |
| `glasshouse` | — | `glasshouse_sealed` or `glasshouse_vented` (via `glasshouse_vented`) |

Every state ultimately produces `feels_like_c` from
`heatindex_extended.lua`'s base heat-index solve, with each state adding
its own physics on top (or replacing it entirely, for the glasshouse
equilibrium and wind-chill cases).

## The base solve

`heatindex_extended.lua` is a faithful Lua port of Lu & Romps (2022)'s
Extended Heat Index — Steadman's (1979) physiological heat-balance model,
solved directly via bisection root-finding across **six thermoregulatory
regions** (`I` through `VI`), not the NWS Rothfusz polynomial (which
diverges by up to 10°C outside its originally fitted range). Every
outdoor/indoor state calls into this solve; the CLI's `region`/
`region_desc` output fields report which of the six regions the solved
state landed in.

## The five states

**1. Shaded outdoors** — base heat index plus a diffuse/reflected-only
solar contribution. No direct-beam term at all — an unshaded person
can't compute *cooler* than a shaded one near sunrise/sunset the way an
earlier, since-fixed version of this model briefly could.

**2. Direct outdoors** — base heat index plus a real ASHRAE 55 Appendix C
SolarCal correction (`solar_gain.lua`): a projected-area-factor table,
ERF, and ΔMRT, converted to an effective temperature via the real
operative-temperature formula, not a guessed linear direct/diffuse
weighting. `-windchill true` swaps in the public NWS wind chill formula
instead, within its documented validity range (falls back to heat index,
with a warning, outside it). `-rain_rate_mmh` adds rain's
evaporative-cooling effect on skin here only — see
[05 — Physics & Citations](05-physics-and-citations.md).

**3. Shaded indoors** — base heat index plus attenuated ambient wind (a
small fraction of outdoor wind actually reaches indoor air).

**4. Direct indoors** — base heat index driven by a **lagged room
temperature**, not the raw outdoor reading. Two interchangeable models
compute this lag: a first-order RC thermal model (the default), or an
opt-in multi-layer finite-difference wall model (`wall_fd.lua`, real
Stephenson 1957 matrix-method physics) via `-use_wall_fd true` — the
latter is now the default specifically when `-worst_case_sealed_room
true` is also set, since the simpler model has no amplitude-damping
mechanism for that combination.

**5. Glasshouse** — not a variant of the indoor states; a genuinely
separate equilibrium-temperature model (`glasshouse.lua`). Sealed rooms
use ACH infiltration; vented rooms use stack-effect buoyancy. Both solve
an ASHRAE SHGC (solar heat gain coefficient) equilibrium. A hazard
threshold (60°C room temperature) gates whether `feels_like_c` is even
attempted by default — see `status=hazard`/`-forceEmitC` in
[03 — CLI Reference](03-cli-reference.md).

## Module map

| File | What it does |
|---|---|
| `therefeel.lua` | The state machine — dispatch, orchestration, all outdoor/indoor logic |
| `heatindex_extended.lua` | Lu & Romps Extended Heat Index — the base solve every outdoor/indoor state calls |
| `glasshouse.lua` | Sealed/vented glasshouse equilibrium temperature |
| `solar_position.lua` | Sun altitude/azimuth from date, time, latitude, longitude |
| `solar_gain.lua` | ASHRAE 55 SolarCal — projected-area factors, ERF, ΔMRT, clothing-surface temperature |
| `wall_fd.lua` | Opt-in multi-layer finite-difference wall model for `direct_indoors` |
| `wbgt.lua` | Wet Bulb Globe Temperature — outdoor and indoor variants, returned as a separate metric |
| `rain_gain.lua` | Rain's evaporative-cooling effect on skin, `direct_outdoors` only |
| `ipc_entry.lua` | The CLI entry point — parses flags, calls `M.compute`, prints `key=value` output |

Every module beyond the base solve is **opt-in**: a caller who doesn't
pass the relevant parameters sees zero behavior change, and passing a
parameter on the wrong state produces a warning (never a silent no-op) —
see [03 — CLI Reference](03-cli-reference.md).

---
**Next:** [03 — CLI Reference](03-cli-reference.md) — the full flag and
warning-code system.
