← [Back to index](README.md)

# 01 — Getting Started

## Build

Requires `liblua5.4-dev` (`apt-get install liblua5.4-dev` on
Debian/Ubuntu, or the equivalent for your platform) — needed to *build*
the binary, not to run it.

```bash
lua5.4 luastatic.lua ipc_entry.lua therefeel.lua glasshouse.lua heatindex_extended.lua \
  solar_position.lua solar_gain.lua wall_fd.lua wbgt.lua rain_gain.lua \
  /usr/lib/x86_64-linux-gnu/liblua5.4.a -I/usr/include/lua5.4
```

[luastatic](https://github.com/ers35/luastatic) accepts multiple `.lua`
files: the first (`ipc_entry.lua`) is the entry point, the rest are
bundled as `require()`-able modules. It links the Lua runtime directly
into the output binary (`therefeel_ipc`), so nothing further needs to be
installed to *run* it — only to build it. Adjust the
`liblua5.4.a`/`-I` paths if your distribution puts them somewhere else.

## Your first call

Outdoor states need real solar geometry inputs (`day_of_year`, `hour_utc`,
`lat_deg`, `lon_deg`) plus measured irradiance
(`direct_wm2`/`diffuse_wm2`) — this project deliberately consumes real
measured/forecast irradiance rather than deriving it from a clear-sky
model, so a hazy or overcast day is represented correctly for free (see
[05 — Physics & Citations](05-physics-and-citations.md)).

```bash
./therefeel_ipc -location outdoor -shaded false \
  -temp_c 31.3 -rh 61 -wind_ms 3.7 \
  -direct_wm2 646.4 -diffuse_wm2 161.6 \
  -day_of_year 221 -hour_utc 5 -lat_deg 3.4886 -lon_deg 103.3975
```

```
feels_like_c=41.564048
state=direct_outdoors
status=ok
warnings=none
region=IV
region_desc=unclothed-equivalent exposure needed to maintain equilibrium
wbgt_c=
```

- `feels_like_c` — the answer, in °C.
- `state` — which of the five states was actually computed
  (`shaded_outdoors`, `direct_outdoors`, `shaded_indoors`,
  `direct_indoors`, `glasshouse_sealed`, `glasshouse_vented`).
- `status` — `ok`, `hazard`, `forced`, or `error` (see below).
- `warnings` — always present; `none` or a `;`-joined list of
  `CODE: message` entries. Goes to **stdout**, not stderr, so the whole
  output stays parseable from stdout alone.
- `region`/`region_desc` — one of Steadman's six thermoregulatory
  regions from the underlying heat-index solve (see
  [02 — Architecture](02-architecture.md)).
- `wbgt_c` — a *separate* standardized metric (Wet Bulb Globe
  Temperature), empty unless you pass `-compute_wbgt true`. Not a
  component of `feels_like_c`.

## Indoor states use a history, not a snapshot

Indoor-direct exposure is driven by a room's thermal lag, not the raw
outdoor reading — pass a 12-hour `ambient:irradiance` history instead of
instantaneous conditions:

```bash
./therefeel_ipc -location indoor -shaded false -rh 85 -worst_case_sealed_room true \
  -ambience-irr_hist "32.1:816 30.1:737 29.5:625 29.6:402 29.3:274 29.0:102 28.7:3 28.8:0 28.9:0 28.9:0 28.7:0 28.1:0"
```

```
feels_like_c=68.639251
state=direct_indoors
status=ok
warnings=WALLFD_USED: worst_case_sealed_room defaults to the multi-layer finite-difference wall model now (not explicitly requested) -- pass use_wall_fd=false to opt back into the lumped single-node model; known ~6-7% decrement-factor gap vs. its CIBSE reference target; WALLFD_WORSTCASE_DIVERGENCE: worst_case_sealed_room removes the lumped model's masking infiltration pull, exposing that it has no amplitude-damping mechanism (unlike wall_fd's real decrement-factor physics) -- the two models can diverge by 10-20C+ here depending on conditions
region=V
region_desc=sweat/skin vapor pressure saturation; evaporative cooling capacity exhausted
wbgt_c=
```

`-ambience-irr_hist` is one space-separated string of
`ambient_c:irradiance_wm2` pairs, oldest first, 12 expected — paired
rather than passed as two parallel lists so index desync is structurally
impossible.

Note the two warnings here aren't errors — `warnings` is populated on a
perfectly successful `status=ok` call whenever a parameter combination is
worth flagging (here: which of two internal wall models actually ran,
and that they can diverge significantly under this specific option).
Always worth reading, never a sign something went wrong by itself.

## Errors

Missing a genuinely required input fails loudly rather than guessing:

```bash
./therefeel_ipc -location outdoor -shaded false
```

```
status=error
error=./therefeel.lua:1172: outdoor requires numeric temp_c
warnings=none
```

Exit code is `0` for `ok`/`hazard`/`forced` (all are valid model
outcomes), `1` for `error`.

---
**Next:** [02 — Architecture](02-architecture.md) — how `M.compute`
decides which of the five states applies, and what each one actually
computes.
