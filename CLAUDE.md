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
# the live target — builds ./feelslike_ipc from feelslike_ipc.lua
lua5.4 luastatic.lua feelslike_ipc.lua /usr/lib/x86_64-linux-gnu/liblua5.4.a -I/usr/include/lua5.4

# regenerates the (stale) legacy monolith from the multi-file modules
./build_monolith.sh
```

`*.luastatic.c` files are disposable generated build artifacts.

## Source-of-truth vs. stale files — read carefully

- **Source of truth modules:** `feelslike.lua` (state machine + outdoor/indoor
  models), `heatindex_extended.lua`, `glasshouse.lua`, `solar_position.lua`.
- **`feelslike_ipc.lua` is the live single-file build** and what the shipped
  `feelslike_ipc` binary comes from. It is a **manually-maintained** concatenation
  of the modules + `ipc_entry.lua`, **not auto-generated**. Editing `feelslike.lua`
  does NOT propagate — you must re-sync `feelslike_ipc.lua` by hand (or adapt
  `build_monolith.sh` for the IPC entry point). A change that only lands in one
  of the two is a bug.
- **`feelslike_monolith.lua` / `feelslike_cli.lua` (+ their binaries) are stale**
  historical builds predating custom_alpha/custom_tau_hours and the warnings
  system. Do not build on them.
- **`wall_fd.lua` is standalone and not integrated** anywhere — see live task #2.
- `glasshouse_test*.lua`, `real_data_test*.lua`, `real_indoor_now.lua`, `demo.lua`
  are ad-hoc scratch scripts (worked examples), **not a test suite**. Run them
  with `lua5.4 <file>`; there is no CI, no test runner, no linter configured.

## Architecture

`M.compute(params)` in `feelslike.lua` dispatches on `location`
(`"indoor"`/`"outdoor"`/`"glasshouse"`) × `shaded` into five states:

1. **shaded_outdoors** — base heat index only.
2. **direct_outdoors** — heat index + sun-angle-weighted solar correction
   (`M.solar_correction_c`, uses `solar_position.lua` cos(zenith)).
3. **shaded_indoors** — heat index + attenuated wind relief.
4. **direct_indoors** — heat index fed by a lagged room temperature from a
   first-order RC thermal model (`M.sol_air_temp_c` → `M.lagged_room_temp_c`)
   over a 12h `{ambient_c, irradiance_wm2}` history; `worst_case_sealed_room`
   disables infiltration.
5. **glasshouse** (`glasshouse.lua`) — sealed (ACH infiltration) or vented
   (stack-effect buoyancy) ASHRAE SHGC equilibrium, with a 60°C hazard threshold
   beyond which no feels-like value is returned.

`compute` returns `feels_like_c, state, warnings`. Base heat index
(`heatindex_extended.lua`) is a faithful port of Lu & Romps (2022) Extended Heat
Index — bisection over Steadman's heat-balance model, regions I–VI. It is NOT the
Rothfusz NWS polynomial (that was tried and diverges ~10°C above 38°C, which
matters for the tropical use case this was built for).

## CLI contract (feelslike_ipc)

ffmpeg-style in, INI-style out. Flags are `-name value`, single dash,
space-separated; booleans are literal `true`/`false`.

```bash
./feelslike_ipc -location outdoor -shaded false -temp_c 31.3 -rh 61 -wind_ms 3.7 \
  -direct_wm2 646.4 -diffuse_wm2 161.6 -day_of_year 221 -hour_utc 5 \
  -lat_deg 3.4886 -lon_deg 103.3975

./feelslike_ipc -location indoor -shaded false -rh 85 -worst_case_sealed_room true \
  -ambience-irr_hist "32.1:816 30.1:737 29.5:625 29.6:402 29.3:274 29.0:102 28.7:3 28.8:0 28.9:0 28.9:0 28.7:0 28.1:0"
```

`-ambience-irr_hist` is one **space-separated** string of `ambient:irradiance`
pairs, oldest first (12 expected) — deliberately paired rather than two parallel
lists to make index desync impossible. (`ipc_entry.lua` in the repo still shows an
older comma-separated `-history` spelling; `feelslike_ipc.lua` is the live one.)

Stdout always includes `feels_like_c`, `state`, `status` (`ok`/`hazard`/`error`),
and `warnings` (always emitted, `"none"` or `;`-joined). Warnings go to **stdout,
not stderr**, so the output stays parseable from stdout alone. Exit 0 for
ok/hazard, 1 for error.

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
