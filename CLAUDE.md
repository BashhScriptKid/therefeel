# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Read first

`handoff/HANDOFF.md` is the authoritative context document — full architecture,
what is verified vs. guessed, and the two live open tasks (with their concrete
next steps and their known failure modes). Read it before touching physics code.
`handoff/technical_report.md` is the model writeup; `handoff/citations.md` sources
every constant and formula. `WORKSPACE_NOTES.md` covers file staleness.

Working name: **ThereFeel**. License MPL 2.0. Lua 5.4, zero external dependencies
(stdlib `math` only).

Note: `/home/bashh/Coding/FeelsLike` is a symlink to `/home/bashh/Documents/! Codes/FeelsLike` —
same files, not two copies.

## Build

Compiled to a standalone static ELF via `luastatic` (bundles the Lua runtime;
no Lua needed at runtime). Requires `liblua5.4-dev`.

```bash
# the live target — builds ./therefeel_ipc straight from the modular source
lua5.4 luastatic.lua ipc_entry.lua therefeel.lua glasshouse.lua heatindex_extended.lua \
  solar_position.lua /usr/lib/x86_64-linux-gnu/liblua5.4.a -I/usr/include/lua5.4

# regenerates the (stale) legacy monolith from the multi-file modules
./build_monolith.sh
```

`luastatic` accepts multiple `.lua` files: the first is the entry point, the rest
are bundled as `require()`-able modules keyed by filename (no `.lua`). There is no
single-file IPC build to hand-maintain anymore — `ipc_entry.lua` is a real,
self-contained entry point (`local fl_mod = require("therefeel")` at the top) and
the binary is built directly from the same four source-of-truth modules used
everywhere else. Editing `therefeel.lua` now propagates to the next build with no
separate sync step.

`*.luastatic.c` files are disposable generated build artifacts.

## Source-of-truth vs. stale files — read carefully

- **Source of truth modules:** `therefeel.lua` (state machine + outdoor/indoor
  models), `heatindex_extended.lua`, `glasshouse.lua`, `solar_position.lua`.
- **`ipc_entry.lua` is the live CLI entry point**, built together with the four
  modules above (see Build) into the `therefeel_ipc` binary. It is a normal
  `require()`-based module now, not a concatenation — there is nothing to
  hand-resync.
- **`therefeel_monolith.lua` (+ its binary) is a stale**
  historical build predating custom_alpha/custom_tau_hours and the warnings
  system. Do not build on it. (`therefeel_cli.lua`, an earlier demo CLI, has
  been retired and removed — superseded by `therefeel_ipc`.) Note:
  `build_monolith.sh`'s header-stripping currently breaks on
  `solar_position.lua`'s multi-line comment block — regenerating this file is
  known broken; do not rely on it without fixing that first.
- **`wall_fd.lua` is standalone and not integrated** anywhere — see live task #2.
- `glasshouse_test*.lua`, `real_data_test*.lua`, `real_indoor_now.lua`, `demo.lua`
  are ad-hoc scratch scripts (worked examples), **not a test suite**. Run them
  with `lua5.4 <file>`; there is no CI, no test runner, no linter configured.

## Architecture

`M.compute(params)` in `therefeel.lua` dispatches on `location`
(`"indoor"`/`"outdoor"`/`"glasshouse"`) × `shaded` into five states:

1. **shaded_outdoors** — base heat index only.
2. **direct_outdoors** — heat index + sun-angle-weighted solar correction
   (`M.solar_correction_c`, uses `solar_position.lua` cos(zenith)).
   Both outdoor states: heat index has no wind-chill term and just
   converges toward plain air temperature in cold weather (confirmed
   against a real AccuWeather RealFeel reading — see `handoff/HANDOFF.md`).
   `params.windchill = true` swaps in the public NWS wind chill formula
   instead, within its documented validity range (temp_c<=10°C,
   wind_ms>=1.34) — falls back to heat index (with a warning) outside it.
3. **shaded_indoors** — heat index + attenuated wind relief.
4. **direct_indoors** — heat index fed by a lagged room temperature from a
   first-order RC thermal model (`M.sol_air_temp_c` → `M.lagged_room_temp_c`)
   over a 12h `{ambient_c, irradiance_wm2}` history; `worst_case_sealed_room`
   disables infiltration.
5. **glasshouse** (`glasshouse.lua`) — sealed (ACH infiltration) or vented
   (stack-effect buoyancy) ASHRAE SHGC equilibrium, with a 60°C hazard threshold
   beyond which no feels-like value is returned by default (`params.forceEmitC =
   true` opts into attempting it anyway — see CLI contract below).

direct_indoors and glasshouse both compute a `T_room` that can run well above
outdoor ambient. By default `rh` is applied unchanged to that elevated
temperature, which is physically wrong at constant absolute moisture (RH
should drop as dry-bulb rises — the "hot dry car" effect) and was confirmed
overstating `feels_like_c` significantly (61.8°C → 39.8°C in one real test
case) once corrected. `params.derive_indoor_rh = true` opts into deriving
indoor RH from outdoor `rh` via `M.conserved_rh_percent` (conservation of
absolute vapor pressure, reusing `heatindex_extended.lua`'s `pvstar_c`) instead
of accepting `rh` as-is. Off by default since some callers already pass a
genuinely-measured indoor `rh` that shouldn't be overridden.

`compute` returns `feels_like_c, state, warnings, region`. Base heat index
(`heatindex_extended.lua`) is a faithful port of Lu & Romps (2022) Extended Heat
Index — bisection over Steadman's heat-balance model, regions I–VI. It is NOT the
Rothfusz NWS polynomial (that was tried and diverges ~10°C above 38°C, which
matters for the tropical use case this was built for).

## CLI contract (therefeel_ipc)

ffmpeg-style in, INI-style out. Flags are `-name value`, single dash,
space-separated; booleans are literal `true`/`false`.

```bash
./therefeel_ipc -location outdoor -shaded false -temp_c 31.3 -rh 61 -wind_ms 3.7 \
  -direct_wm2 646.4 -diffuse_wm2 161.6 -day_of_year 221 -hour_utc 5 \
  -lat_deg 3.4886 -lon_deg 103.3975

./therefeel_ipc -location indoor -shaded false -rh 85 -worst_case_sealed_room true \
  -ambience-irr_hist "32.1:816 30.1:737 29.5:625 29.6:402 29.3:274 29.0:102 28.7:3 28.8:0 28.9:0 28.9:0 28.7:0 28.1:0"
```

`-ambience-irr_hist` is one **space-separated** string of `ambient:irradiance`
pairs, oldest first (12 expected) — deliberately paired rather than two parallel
lists to make index desync impossible.

Stdout always includes `feels_like_c`, `state`, `status`
(`ok`/`hazard`/`forced`/`error`), `warnings` (always emitted, `"none"` or
`;`-joined), `region`, and `region_desc`. Warnings go to **stdout, not
stderr**, so the output stays parseable from stdout alone. Exit 0 for
ok/hazard/forced, 1 for error.

Each warning is `CODE: message` — the code is the first space-delimited
token (split on the first `": "`), namespaced by subsystem so callers can
switch on it instead of matching prose:
- `GH_*` — glasshouse param-ignored/hazard warnings (`GH_SHADED_IGNORED`,
  `GH_HISTORY_IGNORED`, `GH_WORSTCASE_IGNORED`, `GH_CUSTOMALPHA_IGNORED`,
  `GH_CUSTOMTAU_IGNORED`, `GH_CUSTOMINFILTAU_IGNORED`, `GH_HAZARD_OMITTED`,
  `GH_HAZARD_FORCED_OOR`, `GH_HAZARD_FORCE_FAILED`)
- `WALLLAG_*` — indoor-direct-only param used elsewhere
  (`WALLLAG_HISTORY_IGNORED`, `WALLLAG_WORSTCASE_IGNORED`,
  `WALLLAG_CUSTOMALPHA_IGNORED`, `WALLLAG_CUSTOMTAU_IGNORED`,
  `WALLLAG_CUSTOMINFILTAU_IGNORED`)
- `FORCEC_*` — `forceEmitC` misuse (`FORCEC_NOOP`,
  `FORCEC_WRONG_LOCATION`)
- `WINDCHILL_*` — `windchill` outcomes (`WINDCHILL_APPLIED`,
  `WINDCHILL_NOOP`, `WINDCHILL_WRONG_LOCATION`)
- `RHDERIVE_*` — `derive_indoor_rh` outcomes (`RHDERIVE_APPLIED`,
  `RHDERIVE_WRONG_STATE`)

`region` is one of Steadman's (1979) six thermoregulatory regions (`I`-`VI`,
or `N/A` for the solver's own zero-temperature edge case) from the underlying
Lu-Romps heat-index solve, with `region_desc` giving its plain-language
meaning (from `heatindex_extended.lua`'s `REGION_DESCRIPTIONS`, kept in sync
with the region descriptions in `handoff/technical_report.md`). Both are
empty on hazard, forced-failure, error, or `WINDCHILL_APPLIED` (wind chill
doesn't come from the heat-index solver, so no region applies).

`-forceEmitC true` (glasshouse only) bypasses the 60°C hazard guard and
attempts `feels_like_c` anyway. Three outcomes:
- Below the hazard threshold: the flag has no effect (`status=ok`, warned as
  ignored).
- At/above threshold, solver succeeds: `status=forced` (distinct from `ok`
  — the value is outside the solver's validated range), `feels_like_c`
  populated, `warnings` says so explicitly.
- At/above threshold, solver fails outright (no defined physiological
  region at that temperature): falls back to `status=hazard`,
  `feels_like_c` empty, `warnings` explains the solver failure. This can't
  crash the process — the forced attempt is `pcall`-wrapped.

## Validation discipline — the most important convention here

Every real bug in this project was caught by checking output against **real
external references**, never by code review alone. Synthetic test data has
actively caused bugs here (a symmetric cosine curve accidentally pinned "current"
to the hottest sample, making a vented room look hotter than a sealed one).

- Prefer pulling real data from **Open-Meteo** (`api.open-meteo.com/v1/forecast`,
  no API key): `temperature_2m`, `relative_humidity_2m`, `wind_speed_10m` (km/h,
  ÷3.6 for m/s), `direct_radiation`, `diffuse_radiation`, `shortwave_radiation`
  (combined fallback). Use `hourly=` + `past_days=1` for the indoor-direct
  lookback. The original sandbox had no network access to it; check whether this
  environment does before asking the user to paste data.
- Reference checkpoints already established: Lu-Romps' 6 published test cases
  (matched to ~1e-9), their 100°F/65%RH → 153°F example, and direct_outdoors
  landing within ~1°C of Google's feels-like badge for real Pekan, Malaysia
  conditions. Re-run these after touching the relevant model.
- Do not ship a model that only passes a controlled/constant-forcing test —
  task #2 below failed exactly that way.

## Constants that are guesses, not settled

Flagged in-code; do not treat as derived: `k_direct=0.09`, `k_diffuse=0.03`
(open task #1), `wall_time_constant_hours=8`, `wall_absorptivity=0.55`,
`infiltration_time_constant_hours=4`, `indoor_wind_factor=0.15`, and the 80/20
direct/diffuse split used only as a stand-in when combined shortwave is all that's
available.

## Input validation philosophy (keep consistent)

Two-tier, decided by whether a misplaced param signals a real misconception about
which physical mechanism applies:

- **Hard assert → `status=error`:** missing genuinely-required numerics (e.g.
  `temp_c` outdoors).
- **Soft warning → computes anyway, surfaced in `warnings`:** indoor-direct-only
  params (`history`, `worst_case_sealed_room`, `custom_alpha`, `custom_tau_hours`)
  on the wrong state; `shaded` on glasshouse.
- **Silent:** glasshouse-only geometry/glazing params on outdoor/indoor calls —
  harmless struct-passing.

## Live open tasks (details and step-by-step plans in handoff/HANDOFF.md)

1. **Derive `k_direct`/`k_diffuse` properly.** They were reverse-engineered from a
   single real-world comparison point. The identified path is ASHRAE 55 Appendix C
   projected area factor `f_p` (SolarCal), via the open-source `pythermalcomfort`
   package — either shim to it or port it the way Lu-Romps was ported. A cylinder-
   body approximation was investigated and **explicitly rejected** (correlates
   worse than ellipsoid models). Confirm scope with the user first: "just fix
   k_direct/k_diffuse" vs. "personalize body geometry throughout" (the latter
   would also replace the hardcoded DuBois reference body in
   `heatindex_extended.lua`).
2. **Fix `wall_fd.lua`'s room/wall coupling.** The finite-difference `step()`
   physics is verified in isolation (24h constant forcing → correct monotonic
   gradient), but `simulate_room_temp_c` produces a **physically inverted layer
   profile** on real oscillating Pekan data. Suspected cause: sequential/lagged
   coupling (wall stepped with the previous hour's `T_room`, room updated after)
   instead of a simultaneous/iterative solve within each hour. Do **not** wire
   this in as a replacement for the lumped model until both the controlled test
   and the real-data test pass.
