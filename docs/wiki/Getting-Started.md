How to build ThereFeel and make your first call. See [[Home]] for a
project overview if you landed here directly.

## Build

Requires `liblua5.4-dev` to build (not to run — the output binary bundles
the Lua runtime).

```bash
lua5.4 luastatic.lua ipc_entry.lua therefeel.lua glasshouse.lua heatindex_extended.lua \
  solar_position.lua solar_gain.lua wall_fd.lua wbgt.lua rain_gain.lua \
  /usr/lib/x86_64-linux-gnu/liblua5.4.a -I/usr/include/lua5.4
```

Adjust the `liblua5.4.a`/`-I` paths if your distribution places them
elsewhere. This produces a standalone `therefeel_ipc` binary via
[luastatic](https://github.com/ers35/luastatic) — nothing further needs
to be installed to run it.

## Outdoor example

Outdoor states need real solar geometry (`day_of_year`, `hour_utc`,
`lat_deg`, `lon_deg`) plus measured irradiance
(`direct_wm2`/`diffuse_wm2`) — ThereFeel deliberately consumes real
measured/forecast irradiance rather than deriving it from a clear-sky
model, so overcast/hazy days are represented correctly automatically.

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

`region`/`region_desc` come from the underlying Steadman heat-index
solve — see [[Architecture]].

## Indoor example

Indoor-direct exposure is driven by a room's thermal lag, not a
snapshot reading — pass a 12-hour `ambient:irradiance` history:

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

Warnings on an otherwise-successful `status=ok` call aren't errors — see
[[CLI-Reference]] for the full warning-code system.

## Errors

```bash
./therefeel_ipc -location outdoor -shaded false
```

```
status=error
error=./therefeel.lua:1172: outdoor requires numeric temp_c
warnings=none
```

Exit code `0` covers `ok`/`hazard`/`forced` (all valid model outcomes);
`1` is `error`.

**Next:** [[Architecture]] for how the five states are chosen and what
each one computes.
