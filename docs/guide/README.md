# ThereFeel — Documentation

ThereFeel is a "feels like" temperature model that splits exposure into
five distinct physical states, rather than reporting the single number
most consumer weather apps default to:

1. **Shaded outdoors** — heat index plus diffuse/reflected-only solar.
2. **Direct outdoors** — heat index plus a real ASHRAE 55 SolarCal solar
   correction, with wind chill as a cold-weather alternative.
3. **Shaded indoors** — heat index plus attenuated ambient wind.
4. **Direct indoors** — heat index driven by a lagged room temperature
   (a thermal model, not the raw outdoor reading), for rooms taking on
   solar heat through walls/windows.
5. **Glasshouse** — a sealed- or vented-room equilibrium temperature
   model, with a hazard guard for genuinely dangerous conditions.

The reasoning: a person standing in direct sun, a person in shade with a
breeze, and a person in a sealed glazed room at the same air temperature
and humidity experience meaningfully different heat loads. Collapsing
that into one number throws away exactly the information a caller
usually needs. Every formula here is either a faithful port of published,
peer-reviewed physics, or an approximation explicitly flagged as such —
nothing is a proprietary curve fit.

This directory is written to be read start-to-front by a human (or an AI
told to "read the docs"), each page linking to what comes next. If you
want the GitHub-wiki-formatted version of the same content instead, see
[`../wiki/`](../wiki/Home.md).

## Where to start

| Page | What's in it |
|---|---|
| [01 — Getting Started](01-getting-started.md) | Build the CLI, make your first call, read the output. |
| [02 — Architecture](02-architecture.md) | The five states, how `M.compute` dispatches between them, the module map. |
| [03 — CLI Reference](03-cli-reference.md) | Flags per state, output fields, the warning-code system. |
| [04 — Library API](04-library-api.md) | Calling ThereFeel directly from Lua instead of the CLI. |
| [05 — Physics & Citations](05-physics-and-citations.md) | Where every formula actually comes from. |
| [06 — Validation & Limitations](06-validation-and-limitations.md) | What's been checked against real data vs. what's still a flagged guess. |

## The short version

```bash
lua5.4 luastatic.lua ipc_entry.lua therefeel.lua glasshouse.lua heatindex_extended.lua \
  solar_position.lua solar_gain.lua wall_fd.lua wbgt.lua rain_gain.lua \
  /usr/lib/x86_64-linux-gnu/liblua5.4.a -I/usr/include/lua5.4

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

Full walkthrough: [01 — Getting Started](01-getting-started.md).

## Project facts

- Language: Lua 5.4, zero external dependencies (stdlib `math` only).
- Compiled to a standalone binary via [luastatic](https://github.com/ers35/luastatic) — no Lua install needed to *run* it.
- License: [Mozilla Public License 2.0](../../LICENSE).
- No CI, test runner, or linter — `examples/` holds ad-hoc worked examples,
  not an automated test suite (see [`../../CLAUDE.md`](../../CLAUDE.md)).
