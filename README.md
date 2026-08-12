# ThereFeel

A "feels like" temperature model that splits exposure into five distinct
physical states — shaded outdoors, direct sun outdoors, shaded indoors,
direct-sun indoors, and glasshouse (sealed or vented) — instead of
reporting one number that implicitly assumes a single fixed scenario the
way most consumer weather apps do. Every formula and constant is either a
faithful port of published, peer-reviewed physics or an explicitly
flagged approximation; nothing is a black-box curve fit.

Written in Lua 5.4, zero external dependencies (stdlib `math` only),
compiled to a standalone static binary via [luastatic](https://github.com/ers35/luastatic).
License: MPL 2.0.

## Why

Standard "feels like" products (AccuWeather RealFeel, Google Weather's
feels-like field) report a single value that conflates meaningfully
different physical situations — a person in direct sun, a person in
shade with airflow, a person indoors with or without ventilation, a
person in a glazed structure — despite these producing substantially
different physiological heat loads at identical air temperature and
humidity. ThereFeel instead asks the caller to specify which exposure
state they actually mean, and computes each one from real, cited
physics rather than a proprietary black-box formula.

The core heat-index solve is a faithful port of Lu & Romps (2022)'s
Extended Heat Index — Steadman's (1979) physiological heat-balance
model, solved directly via bisection root-finding across six
thermoregulatory regions, not the Rothfusz NWS polynomial (which
diverges by up to 10°C outside its originally fitted range — a real
problem for hot, humid climates that sit near or above that range).

See `handoff/technical_report.md` for the full model writeup and
`handoff/citations.md` for every constant's source.

## Build

Requires `liblua5.4-dev` (`apt-get install liblua5.4-dev` on
Debian/Ubuntu, or the equivalent for your platform).

```bash
lua5.4 luastatic.lua ipc_entry.lua therefeel.lua glasshouse.lua heatindex_extended.lua \
  solar_position.lua solar_gain.lua wall_fd.lua wbgt.lua rain_gain.lua \
  /usr/lib/x86_64-linux-gnu/liblua5.4.a -I/usr/include/lua5.4
```

This produces a standalone `therefeel_ipc` binary — the Lua runtime is
bundled in, so no Lua installation is needed to *run* it, only to build
it. Adjust the `liblua5.4.a`/include paths for your platform if they
differ.

## Usage

`therefeel_ipc` takes ffmpeg-style flags (`-name value`, single dash,
space-separated) and prints newline-separated `key=value` pairs to
stdout.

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

Indoor states use a 12-hour ambient/irradiance history instead of a
snapshot reading (the room's temperature lags behind outdoor conditions
via an RC thermal model):

```bash
./therefeel_ipc -location indoor -shaded false -rh 85 -worst_case_sealed_room true \
  -ambience-irr_hist "32.1:816 30.1:737 29.5:625 29.6:402 29.3:274 29.0:102 28.7:3 28.8:0 28.9:0 28.9:0 28.7:0 28.1:0"
```

- `feels_like_c` is empty and `status=hazard` when a glasshouse's
  computed room temperature exceeds a physiological hazard threshold —
  see `region`/`status` semantics below.
- `status` is one of `ok`, `hazard`, `forced`, or `error`. Exit code is
  `0` for the first three (all valid model outcomes), `1` for `error`.
- `warnings` is always present (`none` or a `;`-joined list of
  `CODE: message` entries) — every warning starts with a stable code
  token so a caller can switch on it programmatically instead of
  matching prose. Warnings go to **stdout**, not stderr, so output stays
  parseable from stdout alone.
- `wbgt_c` (Wet Bulb Globe Temperature) is a *separate* standardized
  metric, not a component of `feels_like_c` — populated only when
  `-compute_wbgt true` is passed (see below).

The full flag reference — every optional parameter, its default, and
which of the five states it applies to — lives in `CLAUDE.md`'s "CLI
contract" section; it's written for an AI coding assistant with full
session context but is otherwise a complete, accurate reference for a
human reader too.

### Library usage (Lua)

`therefeel.lua`'s `M.compute(params)` can be called directly if you're
embedding this in a Lua program rather than shelling out to the CLI —
see `examples/demo.lua` for a runnable walkthrough of all five states,
including the optional rain-cooling and WBGT extensions:

```bash
lua5.4 examples/demo.lua
```

(Run from the repo root — Lua's `require()` resolves relative to the
current working directory, not the script's own location.)

## What's implemented

- **Base heat index**: Lu & Romps (2022) Extended Heat Index (see above).
- **Direct-sun solar correction**: real ASHRAE 55 Appendix C SolarCal
  (`solar_gain.lua`) — projected-area-factor tables, ERF, ΔMRT, converted
  to an effective temperature via the real operative-temperature
  formula, not a guessed linear scaling.
- **Wind chill**: the public NWS formula, within its documented validity
  range (falls back to heat index outside it, with a warning).
- **Indoor room lag**: a first-order RC thermal model driven by a 12h
  ambient/irradiance history, or an opt-in multi-layer finite-difference
  wall model (`wall_fd.lua`, real Stephenson 1957 matrix-method physics)
  for more accurate decrement-factor behavior.
- **Glasshouse**: sealed (ACH infiltration) or passively-vented
  (stack-effect buoyancy) ASHRAE SHGC equilibrium, with a hazard
  threshold above which no feels-like value is returned by default.
- **Wet Bulb Globe Temperature** (`wbgt.lua`): outdoor variant faithfully
  ported from Liljegren et al. (2008); indoor variant via a real,
  peer-reviewed globe heat-balance; both include the EPA-454/R-99-005
  wind-height/stability-class adjustment. Returned as a separate metric
  alongside `feels_like_c`, not blended into it.
- **Rain evaporative cooling** (`rain_gain.lua`, direct-sun outdoors
  only): rain wetting exposed skin adds an evaporative-cooling pathway
  independent of sweat, weighted by wind-driven rain incidence (how much
  of a nominal rainfall rate actually hits a standing person at an
  angle) — synthesized from real, cross-validated building-physics and
  thermal-comfort literature.

Every one of these is opt-in via its own parameter set — existing
callers who don't pass the relevant flags see zero behavior change.
`CLAUDE.md` documents the exact wrong-state warning behavior for every
parameter (e.g. what happens if you pass a solar-only flag on an indoor
call).

## Validation

Every real bug in this project was caught by checking output against
real external references, never by code review alone — see `CLAUDE.md`'s
"Validation discipline" section. Reference checkpoints include Lu-Romps'
own published test cases (matched to ~1e-9), and real-world comparisons
against Google's feels-like badge and AccuWeather RealFeel for actual
Pekan, Malaysia conditions. Constants that are still guesses (not
derived) are flagged explicitly in-code rather than presented as
settled — see `CLAUDE.md`'s "Constants that are guesses, not settled"
section for the full list.

## Repository layout

- `therefeel.lua`, `heatindex_extended.lua`, `glasshouse.lua`,
  `solar_position.lua`, `solar_gain.lua`, `wall_fd.lua`, `wbgt.lua`,
  `rain_gain.lua` — source-of-truth physics modules.
- `ipc_entry.lua` — the CLI entry point built into `therefeel_ipc`.
- `examples/` — ad-hoc worked-example scripts, not a test suite (there
  is no CI, test runner, or linter configured).
- `handoff/` — the deep-dive documentation: `technical_report.md` (full
  model writeup), `citations.md` (every constant's source), `HANDOFF.md`
  (development history, what's verified vs. guessed, and the reasoning
  behind every non-obvious design decision).
- `CLAUDE.md` — the complete technical reference (architecture, full CLI
  flag/warning contract, build commands) — written for an AI coding
  assistant but accurate and complete for a human reader too.

## License

Mozilla Public License 2.0 — see `LICENSE`.
