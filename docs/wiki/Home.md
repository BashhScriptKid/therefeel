Welcome to the ThereFeel wiki.

ThereFeel is a "feels like" temperature model that splits exposure into
five distinct physical states — shaded outdoors, direct sun outdoors,
shaded indoors, direct-sun indoors, and glasshouse (sealed or vented) —
instead of reporting one number that implicitly assumes a single fixed
scenario, the way most consumer weather apps do. A person in direct sun,
a person in shade with a breeze, and a person in a sealed glazed room at
identical air temperature and humidity experience meaningfully different
heat loads; ThereFeel asks you to say which one you mean.

Every formula is either a faithful port of published, peer-reviewed
physics, or an approximation explicitly flagged as such — see
[[Physics-and-Citations]] and [[Validation-and-Limitations]] for the
details.

Written in Lua 5.4, zero external dependencies. License: Mozilla Public
License 2.0.

## Pages

- **[[Getting-Started]]** — build the CLI, make your first call, read
  the output.
- **[[Architecture]]** — the five states, how dispatch works, the
  module map.
- **[[CLI-Reference]]** — flags, output fields, the warning-code system.
- **[[Library-API]]** — calling ThereFeel directly from Lua.
- **[[Physics-and-Citations]]** — where every formula actually comes
  from.
- **[[Validation-and-Limitations]]** — what's checked against real data
  vs. what's a flagged guess.

## Quick example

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

See [[Getting-Started]] for the build step and a full walkthrough.

If you're browsing the repo directly rather than this wiki, the
equivalent numbered/cross-linked docs live in `docs/guide/` in the main
repository.
