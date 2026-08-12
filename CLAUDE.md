# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Read first

`handoff/HANDOFF.md` is the authoritative context document — full architecture,
what is verified vs. guessed, and the history of past live tasks (with their
concrete implementation steps and known failure modes/limitations). Read it
before touching physics code.
`handoff/technical_report.md` is the model writeup; `handoff/citations.md` sources
every constant and formula. This file's own "Source-of-truth vs. stale files"
section below covers file staleness.

Working name: **ThereFeel**. License MPL 2.0. Lua 5.4, zero external dependencies
(stdlib `math` only).

Note: `/home/bashh/Coding/FeelsLike` is a symlink to `/home/bashh/Documents/! Codes/FeelsLike` —
same files, not two copies.

## Build

Compiled to a standalone static ELF via `luastatic` (bundles the Lua runtime;
no Lua needed at runtime). Requires `liblua5.4-dev`.

```bash
# builds ./therefeel_ipc straight from the modular source
lua5.4 luastatic.lua ipc_entry.lua therefeel.lua glasshouse.lua heatindex_extended.lua \
  solar_position.lua solar_gain.lua wall_fd.lua wbgt.lua rain_gain.lua /usr/lib/x86_64-linux-gnu/liblua5.4.a -I/usr/include/lua5.4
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
  models), `heatindex_extended.lua`, `glasshouse.lua`, `solar_position.lua`,
  `solar_gain.lua` (ASHRAE 55 SolarCal `f_p`/ERF/ΔMRT, added 2026-08-10),
  `wall_fd.lua` (opt-in multi-layer finite-difference wall model, wired into
  `direct_indoors` via `use_wall_fd` — added 2026-08-11), `wbgt.lua` (opt-in
  Wet Bulb Globe Temperature — outdoor variant faithfully ported from
  Liljegren et al. 2008, added 2026-08-12; indoor variant added the same
  day via a real, peer-reviewed globe heat-balance, see live task #3 —
  wired into both outdoor and indoor states via `compute_wbgt`), `rain_gain.lua`
  (rain's evaporative-cooling effect on skin, direct_outdoors only — added
  2026-08-12, see live task #4).
- **`ipc_entry.lua` is the live CLI entry point**, built together with the eight
  modules above (see Build) into the `therefeel_ipc` binary. It is a normal
  `require()`-based module now, not a concatenation — there is nothing to
  hand-resync.
- **`wall_fd.lua` is wired into `direct_indoors` as an opt-in alternative**
  (`use_wall_fd=true`) alongside the default lumped model — not a
  replacement, existing callers see zero behavior change. See live task #2
  and the "Live open tasks" section below for what's still unresolved
  (a modest ~6-7% decrement-factor gap vs. CIBSE's real reference
  construction) and why it shipped opt-in anyway (the worst_case_sealed_room
  divergence between the two models, not the decrement-factor gap itself).
- `examples/*.lua` (`glasshouse_test*.lua`, `real_data_test*.lua`,
  `real_indoor_now.lua`, `wall_fd_test.lua`, `demo.lua`) are ad-hoc scratch
  scripts (worked examples), **not a test suite**. Run them from the repo
  root with `lua5.4 examples/<file>` (not from inside `examples/` — Lua's
  `require()` resolves relative to the current working directory, not the
  script's own location, so source modules must stay on the search path).
  There is no CI, no test runner, no linter configured.

## Architecture

`M.compute(params)` in `therefeel.lua` dispatches on `location`
(`"indoor"`/`"outdoor"`/`"glasshouse"`) × `shaded` into five states:

1. **shaded_outdoors** — base heat index + diffuse/reflected-only solar
   contribution (no direct-beam term — see state 2).
2. **direct_outdoors** — heat index + real ASHRAE 55 Appendix C SolarCal
   solar correction (`M.solar_correction_c`, `solar_gain.lua`'s `f_p`
   projected-area-factor table + ERF/ΔMRT, converted to an effective
   temperature increment via the real operative-temperature formula
   `t_o = A·t_a + (1-A)·t_r`). Replaced the old guessed `k_direct`/
   `k_diffuse` linear-scaling constants (2026-08-10) — see
   `handoff/HANDOFF.md` task #1 for the derivation and the direct/shaded
   weighting-inversion bug this also fixed. SHARP angle (sun's horizontal
   angle relative to body facing direction) is fixed at 0 — worst-case,
   always facing the sun — not exposed as a parameter, matching this
   project's other worst-case-leaning defaults. `solar_asw`/
   `solar_posture` are optional overrides (skin/clothing absorptivity,
   standing vs. sitting); `shaded_outdoors` omits the direct-beam term
   entirely (shade blocks it) rather than using a complementary weight —
   this is what fixes the old inversion, where a shaded person could
   compute hotter than an unshaded one near sunrise/sunset.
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
   disables infiltration. `wall_fd.lua`'s multi-layer finite-difference wall
   model (real Stephenson 1957 matrix-method physics, ~6-7% decrement-factor
   gap vs. CIBSE's real reference construction) is available via
   `params.use_wall_fd` — **DEFAULT CHANGED 2026-08-11: `use_wall_fd`
   defaults to `true` when `worst_case_sealed_room=true`, `false` otherwise**
   (pass `use_wall_fd=false` explicitly to opt back into the lumped model in
   the sealed-room case). Non-worst-case `direct_indoors` is unchanged — the
   two models agree closely there, so it still defaults to the lumped model.
   This flip follows a documented lean (`handoff/HANDOFF.md` task #2):
   wall_fd's decrement-factor physics is checked against a real CIBSE
   reference; the lumped model's worst-case behavior rests on an
   already-flagged guessed constant (`wall_time_constant_hours`) with no
   amplitude-damping mechanism at all — the root cause of the two models'
   divergence there (10-20°C+ apart across two real-data tests, including
   this project's own cited Hamamatsu reference event). Always emits
   `WALLFD_USED` (worded differently depending on whether wall_fd ran via
   the new default or an explicit request) and, when applicable,
   `WALLFD_WORSTCASE_DIVERGENCE` — check both if this path matters to a
   caller. See `wall_fd_*` params for tuning.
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

`-hide_warnings true` (any state/call, purely an output-formatting flag)
strips the human-readable message off each warning, keeping only its
stable `CODE` token — e.g. `WALLFD_USED; WBGT_NOCONVERGE` instead of the
full prose. `warnings=none` is unaffected either way, and the `warnings`
key itself is still always present — this only shortens its content,
never omits it.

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
  `WALLLAG_CUSTOMINFILTAU_IGNORED`, `WALLLAG_HILO_IGNORED`) plus
  `WALLLAG_SYNTHETIC_HISTORY_USED` (always fires when `hi_temp_c`/
  `lo_temp_c` are used in place of real `history` — see
  `M.synthetic_history_from_hilo`; not a wrong-state warning like the
  others in this group, a "you're using the fabricated fallback" one)
- `FORCEC_*` — `forceEmitC` misuse (`FORCEC_NOOP`,
  `FORCEC_WRONG_LOCATION`)
- `WINDCHILL_*` — `windchill` outcomes (`WINDCHILL_APPLIED`,
  `WINDCHILL_NOOP`, `WINDCHILL_WRONG_LOCATION`)
- `RHDERIVE_*` — `derive_indoor_rh` outcomes (`RHDERIVE_APPLIED`,
  `RHDERIVE_WRONG_STATE`)
- `SOLARGAIN_*` — `solar_asw`/`solar_posture`/`solar_svv`/
  `building_height_m`/`street_width_m`/`wind_z_ref_m`/
  `h_c_turbulence_factor`/`turbulence_intensity`/
  `turbulence_length_scale_m`/`solar_floor_reflectance` wrong-location
  warnings (`SOLARGAIN_ASW_IGNORED`, `SOLARGAIN_POSTURE_IGNORED`,
  `SOLARGAIN_SVV_IGNORED`, `SOLARGAIN_ZREF_IGNORED`,
  `SOLARGAIN_TURBULENCE_IGNORED`, `SOLARGAIN_FLOORREFLECT_IGNORED`) —
  all outdoor-only (feed the SolarCal solar correction / `h_c` wind
  conversion), ignored on indoor/glasshouse calls; plus
  `SOLARGAIN_SVV_OVERRIDE` (fires when both `solar_svv` and
  `building_height_m`/`street_width_m` are given — `solar_svv` wins,
  geometry ignored, not a wrong-state warning like the others in this
  group). `wind_z_ref_m` overrides the `h_c` formula's assumed 2.64m
  reference height (see live task #1 follow-up) — no override/conflict
  warning needed since it's a single scalar, not a two-path derivation
  like `solar_svv`. `h_c_turbulence_factor` multiplies `h_c` directly —
  a real, documented gap (turbulence intensity swings `h_c` 30-50%+)
  this project has no formula to correct itself (needs a turbulence
  length scale too, via a paywalled "equivalent wind speed" method), so
  it's a fill-in-the-blank for a caller who has the real correction
  already, not something this project computes.
  `turbulence_intensity`/`turbulence_length_scale_m` are informational
  pass-throughs only — given without `h_c_turbulence_factor`, they warn
  `TURBULENCE_DATA_UNUSED` rather than silently doing nothing.
  `solar_floor_reflectance` overrides `delta_mrt`'s ground-albedo
  default (0.2, generic urban/outdoor ground) for the ground-reflected
  solar term — e.g. fresh snow ≈0.8-0.9. No category-string mapping
  (e.g. precipitation type) is provided; the caller supplies a real
  numeric value from their own knowledge of ground conditions (v3,
  2026-08-12 — see `handoff/HANDOFF.md`'s variable-audit entry for why
  a fixed enum was deliberately rejected).
- `WALLFD_*` — `use_wall_fd` and its `wall_fd_*` tuning knobs
  (`WALLFD_WRONG_STATE_IGNORED` — same wrong-state pattern as `WALLLAG_*`)
  plus `WALLFD_USED` (always fires when `use_wall_fd=true` — not a
  misuse warning, a "you're on the less-mature alternate model, with a
  known ~6-7% decrement-factor calibration gap" notice, same treatment
  as `WALLLAG_SYNTHETIC_HISTORY_USED`), `WALLFD_CUSTOMTAU_IGNORED`
  (`custom_tau_hours` is a lumped-model-only concept, meaningless once
  `use_wall_fd=true` swaps in real thickness/material/`n_layers`), and
  `WALLFD_WORSTCASE_DIVERGENCE` (fires when `use_wall_fd` and
  `worst_case_sealed_room` are both true — root-caused 2026-08-11: the
  lumped model has no amplitude-damping mechanism and can diverge from
  wall_fd's real decrement-factor physics by ~20°C once the masking
  infiltration pull is removed — see `handoff/HANDOFF.md` task #2)
- `ACH50_*` — `ach50`/`ach50_n` (blower-door-test-driven infiltration,
  LBL/Sherman divide-by-N rule, `N` defaults to 20 — see
  `handoff/HANDOFF.md`'s "SMALLER OPEN ITEM"). `ACH50_IGNORED` — valid
  in exactly two states (indoor direct, non-shaded; glasshouse sealed),
  a genuinely cross-cutting case unlike every other wrong-state warning
  group here (all others are single-state). `ACH50_USED` (always fires
  when actually applied, states the `N` used) and `ACH50_OVERRIDE`
  (fires when `ach50` and the already-converted value —
  `custom_infiltration_tau_hours` or `glasshouse_ach` — are both given;
  the already-converted value wins)
- `WBGT_*` — `compute_wbgt`/`pressure_hpa`/`wbgt_indoor_tr_c` (Wet Bulb
  Globe Temperature, `wbgt.lua`, valid on outdoor AND indoor — see live
  task #3). `WBGT_WRONG_STATE_IGNORED` on glasshouse calls only (same
  wrong-state pattern as `WALLLAG_*`); `WBGT_PRESSURE_UNUSED` (outdoor or
  indoor, `pressure_hpa` given but `compute_wbgt` is not true, so it has
  no effect); `WBGT_NOCONVERGE` (outdoor or indoor, `compute_wbgt=true`,
  but the globe/wet-bulb solver failed to converge — `wbgt_c` is not
  populated; this is a real possible outcome, not just a defensive check,
  so callers must check for it rather than assuming the 5th return
  value/`wbgt_c` CLI field is always present when `compute_wbgt=true`).
  `wbgt_indoor_tr_c` (indoor-only — overrides the assumed mean radiant
  temperature used to derive indoor Tg; defaults to the resolved indoor
  air temp) warns `WBGT_WRONG_STATE_IGNORED` on outdoor/glasshouse calls.
  Indoor WBGT (2026-08-12) uses a real, peer-reviewed globe heat-balance
  (d'Ambrosio Alfano et al. 2022) rather than Liljegren's outdoor
  sky-radiative Tg solve — see `wbgt.lua`'s header for the full citation
  trail; some steps are MEDIUM confidence, not the same validation bar as
  the outdoor variant. `wbgt_wind_height_m`/`wbgt_dt_c`/`wbgt_urban`
  (outdoor-only — the EPA-454/R-99-005 wind-height adjustment, added
  2026-08-12; `wbgt_wind_height_m` defaults to 10m, `wbgt_dt_c` defaults
  to the dT<0/near-neutral column, `wbgt_urban` defaults to false/rural)
  each warn `WBGT_WRONG_STATE_IGNORED` on indoor/glasshouse calls. This
  session's primary-source verification (direct PDF read, not just the
  widely-copied C port) found and corrected a real transcription bug in
  that C port's nighttime stability table — see `wbgt.lua`'s header.
- `RAINGAIN_*` — `rain_rate_mmh`/`rain_effectiveness_factor`/
  `rain_wind_terminal_velocity_ms` (rain's evaporative-cooling effect on
  skin, `rain_gain.lua`, direct_outdoors only — see live task #4).
  `RAINGAIN_WRONG_STATE_IGNORED` on indoor/glasshouse/shaded=true calls
  (`rain_rate_mmh` valid only for location=outdoor, shaded=false).
  `RAINGAIN_SHADED_IGNORED` specifically for `rain_rate_mmh` on
  shaded_outdoors (an assumed umbrella/shade blocks rain the same way it
  already blocks the direct solar beam — not a wrong-state misuse, a
  deliberate "shade blocks it" architectural choice, same treatment as
  solar's shaded/direct handling). `RAINGAIN_WINDCHILL_IGNORED`
  (`rain_rate_mmh` given but `WINDCHILL_APPLIED` — rain's mechanism needs
  `heat_index_c`'s region/skin-temperature solve, which the NWS wind
  chill formula doesn't produce; cold-weather rain is a different,
  unmodeled conductive/hypothermia-risk mechanism). `RAINGAIN_SATURATED_
  IGNORED` (`rain_rate_mmh` given but region is V or VI — "evaporative
  cooling capacity exhausted" — the correction is suppressed as a
  physical-consistency safeguard: rain and sweat share the same finite
  atmospheric vapor-carrying capacity, so applying rain's effect on top
  of an already-saturated base solve would risk double-counting it; not
  a rare edge case — this project's own validated tropical use case
  routinely combines heat+humidity+rain). Rain's correction works by
  computing an equivalent DROP IN AMBIENT VAPOR PRESSURE from the extra
  evaporative flux rain provides, then re-solving `heat_index_c` at that
  adjusted humidity — deliberately NOT a raw flux/coefficient temperature
  conversion (an earlier attempt at that, by loose analogy to
  `solar_correction_c`, produced physically absurd tens-of-degrees
  swings) — see `rain_gain.lua`'s header and `therefeel.lua`'s
  `rain_adjusted_rh` doc comment for the full reasoning.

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

Flagged in-code; do not treat as derived: `wall_time_constant_hours=8`,
`wall_absorptivity=0.55`, `infiltration_time_constant_hours=4`,
`indoor_wind_factor=0.15`, and the 80/20 direct/diffuse split used only as
a stand-in when combined shortwave is all that's available. (`k_direct`/
`k_diffuse` were in this list until 2026-08-10 — replaced by the real
ASHRAE 55 SolarCal `f_p` derivation, see `solar_gain.lua`. The
wind-speed→operative-temperature weighting was a 3-bin table capped at
1.0 m/s until 2026-08-11 — replaced by a real continuous formula,
`A = h_c/(h_c+h_r)` (ASHRAE Fundamentals Ch.9 Eq.8); `h_c` is now a
real, wide-range-validated source (Abouelhamd et al. 2024, `h_c=10.25·
U_AVE^0.73`, 0.71–14.23 m/s). `wind_ms` is treated as the paper's `U_ref`
and converted to `U_AVE` via `U_AVE=0.71·wind_ms` (equivalent to
`h_c≈7.98·wind_ms^0.73`) — this ratio comes from `Z_ref≈2.64m`,
back-solved 2026-08-11 from the paper's own worked example after
directly reading the primary-source PDF confirmed `Z_ref` has no stated
numeric value anywhere in the paper (see `handoff/citations.md` for the
full verification chain, including several real-citation-wrong-paper
mixups from AI research tools along the way — resolved only by reading
the actual PDF). `h_r` is now the real temperature-dependent formula too
(`h_r=4·ε·σ·(A_r/A_D)·T̄m³`, ASHRAE Ch.9 Eq.35) — resolved 2026-08-11 via
the standard ISO 7730/ASHRAE 55 (Fanger 1970) clothing-surface-temperature
fixed-point iteration (`solar_gain.clothing_surface_temp_c`, ported from
`pythermalcomfort`'s real implementation and cross-validated against it),
which needed no core-body-temperature state — unlike the two dynamic
skin-temperature regressions (Mairiaux, Mehnert) chased and rejected
first (see `handoff/HANDOFF.md` task #1 follow-up for the full chain).
Neither `h_c` nor `h_r` has an unresolved stock-constant caveat left in
this chain. SHARP angle is still fixed at 0 — worst-case, always facing
the sun — rather than modeling actual body orientation.)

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

1. **`k_direct`/`k_diffuse` derivation: DONE (2026-08-10).** The guessed
   linear-scaling constants have been replaced by a real, faithfully-ported
   ASHRAE 55 Appendix C SolarCal `f_p` projected-area-factor derivation
   (`solar_gain.lua`, ported from the open-source `pythermalcomfort`
   package and validated against its own regression test suite to 4
   decimal places). This also fixed a real bug found along the way: at
   low sun angles, the old formula could make `shaded_outdoors` compute
   *hotter* than `direct_outdoors`, which is backwards — see
   `handoff/HANDOFF.md` task #1 for the full derivation, what's still a
   simplification (worst-case SHARP=0, the wind-weighting table capped
   at 1.0 m/s), and the personalized-body-geometry scope question (DuBois
   reference body in `heatindex_extended.lua`) that was deliberately
   *not* taken on as part of this fix.
2. **`wall_fd.lua`'s room/wall coupling: fixed, and wired into
   `therefeel.lua` as an opt-in alternative (2026-08-11).** The coupling
   itself is fixed (two independent methods, cross-validated). What
   looked like a "physically backwards layer profile" bug turned out to
   be real decrement-delay physics, confirmed against a real CIBSE
   reference and an exact closed-form analytical solution (Stephenson
   1957). **A subsequent "no homogeneous material can match CIBSE's
   decrement factor" conclusion (from an earlier pass at this task) was
   itself wrong, and retracted 2026-08-11** — traced to a missing square
   root in a scratch reference calculation (never committed as code),
   not a real physics limitation. Corrected against the actual CIBSE
   table entry (Table 3.54, "220mm solid brick, 13mm dense plaster":
   `f=0.51, lag=6.2h` — not the `f=0.42, lag=7.4h` figure originally
   cited from a secondary source, which likely conflated it with a
   different, cavity-with-plasterboard construction): this project's
   own parameters give `f≈0.48` — only ~6-7% off, not the ~3x previously
   believed. See `handoff/HANDOFF.md` task #2's "MAJOR CORRECTION" and
   "FURTHER CORRECTION" entries for the full derivation. Now wired in
   via `params.use_wall_fd = true` on `direct_indoors`, opt-in only
   (existing callers unaffected) — see the Architecture section above
   for what shipping opt-in was actually protecting against (the
   `worst_case_sealed_room` divergence between the two models, now
   root-caused but still unresolved which one to trust more), not the
   decrement-factor gap itself, which is now small enough not to have
   been the blocker.
3. **`wbgt.lua` (Wet Bulb Globe Temperature): outdoor variant implemented
   and wired in (2026-08-12); indoor variant implemented and wired in
   (2026-08-12, same day, follow-up session).** Outdoor: faithfully
   ported from Liljegren et al. (2008) via its widely-used C reference
   port, cross-checked against the primary paper and independent ports
   (R, Cython) — see `wbgt.lua`'s header for the full source trail and
   deliberate deviations. Wired into both outdoor states via
   `params.compute_wbgt = true`, returning a SEPARATE `wbgt_c` value (not
   a component of `feels_like_c`) alongside the usual return values —
   opt-in, existing callers unaffected. Indoor: a genuinely separate
   lineage — `WBGT=0.7·Tnwb+0.3·Tg` (OSHA-confirmed, ISO 7243 attribution
   medium-confidence), with Tg derived from an assumed mean radiant
   temperature (`wbgt_indoor_tr_c`, defaults to resolved indoor air temp)
   via a real, peer-reviewed globe heat-balance (d'Ambrosio Alfano,
   Dell'Isola, Ficco, Palella & Riccio 2022, *Building and Environment*
   226:109781) rather than Liljegren's outdoor sky-radiative solve — full
   citation trail (including a corroborating independent derivation from
   Elsevier's own literature-search assistant) and confidence notes in
   `wbgt.lua`'s header and `handoff/HANDOFF.md`'s LIVE OPEN TASK #3.
   Wired into both indoor states via the same `params.compute_wbgt=true`
   flag. **Wind reference height: implemented (2026-08-12, second
   follow-up session, same day).** Ported `est_wind_speed()`/
   `stab_srdt()`, the EPA-454/R-99-005 wind-height power-law adjustment
   (Sec 6.2.5) and stability classification (Sec 6.4.2, the "SRDT"
   method) previously scoped out. New optional outdoor-only params:
   `wbgt_wind_height_m` (defaults to 10m), `wbgt_dt_c` (nighttime-only,
   defaults to the near-neutral column), `wbgt_urban` (defaults to
   false/rural). The actual EPA PDF was fetched and read directly to
   verify the tables — found and corrected a real transcription bug in
   the widely-copied C reference port's nighttime stability table (its
   2.0-2.5 m/s row wrongly duplicated the <2.0 m/s row instead of using
   the EPA document's actual D/E values); see `wbgt.lua`'s header for the
   full verification.
   Also deliberately deviates from the original in two ways, both
   documented in `wbgt.lua`'s header: uses this project's own real
   `direct_wm2`/`diffuse_wm2` split for the direct-beam fraction instead
   of Liljegren's own single-reading empirical estimator (more accurate
   given better input data), and does not port Liljegren's
   clearness-index-based clamp/rescale of the solar input (this project
   already trusts real measured/forecast irradiance elsewhere, per the
   Validation discipline section above). `pressure_hpa` (optional,
   defaults to 1013.25mb standard atmosphere) is a genuinely new input
   surface this project didn't have before — flagged as an approximation
   when omitted, same treatment as other guessed constants here.
4. **`rain_gain.lua` (rain's evaporative-cooling effect on skin):
   implemented and wired in (2026-08-12, live task #4).** direct_outdoors
   only — shaded_outdoors gets no rain term at all (assumed umbrella
   blocks it, same "shade blocks it" treatment as the direct solar beam).
   Two-paper physics synthesis: Ji et al. 2026's rain-wetted-fraction
   mass-balance ODE (used at steady-state equilibrium, no history/lag
   state needed) plus Oh et al. 2020's experimentally-validated
   mist-wettedness evaporative-flux formula and combination rule. Wind-
   driven rain incidence weighting (how much of a nominal, gauge-measured
   rainfall rate actually hits a standing person, given wind drives rain
   in at an angle) reuses a real cross-validated result from two
   independent literatures — building physics' driving-rain-index
   tradition (Lacy 1965/1977, formalized as ISO 15927-3) and an
   independently-derived pedestrian kinematic result (Ehrmann & Blachowicz
   2011) — landing on the same formula. Terminal velocity uses the Atlas
   et al. (1973) diameter-dependent fit (validated against Gunn & Kinzer
   1949's real measurements) rather than a first-principles force balance
   — researched directly and rejected: a constant-drag-coefficient force
   balance doesn't reproduce real raindrop deformation effects and would
   trade one guessed constant for a different, comparably uncertain one.
   A real methodology bug was caught and fixed during implementation: an
   initial version converted rain's evaporative flux into a temperature
   correction via flux/(h_c+h_r), by loose (incorrect) analogy to
   `solar_correction_c`'s pattern — this produced physically absurd
   tens-of-degrees swings, since evaporative flux magnitudes are
   comparable to strong solar irradiance and a naive linear coefficient
   division amplifies that into nonsense. Corrected to convert rain's
   extra evaporative flux into an equivalent drop in ambient vapor
   pressure instead, then re-solve the unmodified `heat_index_c` at that
   adjusted humidity — the same "adjust an input, trust the solver"
   pattern as `derive_indoor_rh`, inherently bounded (can't push effective
   humidity below "as dry as the skin surface itself") rather than an
   unbounded linear extrapolation. A region-gated physical-consistency
   safeguard (regions V/VI get no correction) guards against double-
   counting rain's and sweat's shared, finite atmospheric evaporative
   capacity — not a rare edge case given this project's own validated
   tropical (Pekan, Malaysia) reference use case. Full citation trail,
   confidence notes, and the rejected-approach record in `rain_gain.lua`'s
   header and `handoff/HANDOFF.md`'s LIVE OPEN TASK #4.
