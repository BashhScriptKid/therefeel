# Handoff: ThereFeel — continuation context

Target: Claude Code. This document is the full context needed to continue
work without re-deriving anything already settled. Read in full before
touching code.

---

## What this project is

A from-scratch "feels like" temperature model, built because the person
(Bashh Dazer, Flara Research Lab) got curious what AccuWeather's RealFeel
actually computes under the hood and decided to build an honest, open
equivalent instead of accepting "it's proprietary" as an answer. Working
name: **ThereFeel**. License: **MPL 2.0** (file-level copyleft — modify the
library files, contribute back; wrappers/callers stay free to be
proprietary).

## Language / build stack

- **Lua 5.4**, zero external dependencies (pure stdlib `math` only)
- Compiled to standalone binaries via **luastatic** (bundles the Lua
  runtime + script into one static ELF executable, no Lua install needed
  at runtime). Requires `liblua5.4-dev` (headers) and `liblua5.4.a`
  (static lib) — on Debian/Ubuntu: `apt-get install liblua5.4-dev`.
  luastatic itself is a single script, pulled from
  `https://raw.githubusercontent.com/ers35/luastatic/master/luastatic.lua`.
  Build command (luastatic takes multiple `.lua` files — first is the
  entry point, the rest are bundled as `require()`-able modules):
  ```
  lua5.4 luastatic.lua ipc_entry.lua therefeel.lua glasshouse.lua heatindex_extended.lua \
    solar_position.lua /usr/lib/x86_64-linux-gnu/liblua5.4.a -I/usr/include/lua5.4
  ```
- Multi-file source (`solar_position.lua`, `heatindex_extended.lua`,
  `glasshouse.lua`, `therefeel.lua`) plus a mechanically-assembled
  single-file monolith (`therefeel_monolith.lua`, stale, see below).
  **The IPC CLI (`ipc_entry.lua` + the four modules, built into the
  `therefeel_ipc` binary) is the live target.** `ipc_entry.lua` is a
  normal `require("therefeel")`-based entry point — there used to be a
  separate hand-maintained `therefeel_ipc.lua` concatenation that the
  binary was built from instead, but it's been removed: the binary now
  builds straight from source, so there's no second copy to fall out of
  sync. An earlier demo CLI (`therefeel_cli.lua`) has been
  retired/removed as superseded.

## The five states (core architecture)

`compute(params)` dispatches on `location` (`"indoor"` | `"outdoor"` |
`"glasshouse"`) × `shaded` (`true`/`false`, not applicable to glasshouse):

1. **Shaded outdoors** — base heat index only
2. **Direct outdoors** — heat index + sun-angle-weighted direct/diffuse
   solar correction term (**this is the live open task, see below**)
3. **Shaded indoors** — heat index + attenuated wind relief
4. **Direct indoors** — heat index fed by a lagged "room temperature"
   from a first-order thermal system (wall stored heat + optional
   infiltration toward outdoor air), computed from 12h of historical
   `{ambient_c, irradiance_wm2}` data. Has a `worst_case_sealed_room`
   toggle (disables infiltration for sealed hostel/hotel worst-case vs.
   normally-ventilated house). **The wall model itself is also a live
   open task, see below.**
5. **Glasshouse** — separate module (`glasshouse.lua`), sealed
   (ACH-based infiltration) or vented (real stack-effect/buoyancy
   ventilation formula, ASABE-standard vent sizing) variants, with a
   hazard threshold (60°C) since equilibrium temps can exceed anything
   the physiological solver can meaningfully evaluate.

## Core physics — what's verified vs. what's a guess

**Verified, high confidence (do not re-derive, just reuse):**

- Base heat index = **Lu & Romps (2022) Extended Heat Index**, ported
  faithfully from their actual published Python source
  (`heatindex_extended.lua`) — solves Steadman's (1979) physiological
  heat-balance model via bisection root-finding across six
  thermoregulatory regions (I–VI). NOT the old Rothfusz NWS polynomial
  (tried first, found to diverge badly — up to 10°C error — above
  ~38°C, a real problem for tropical/Malaysia use).
  **Validated to ~1e-9 relative error against all 6 of Lu-Romps' own
  published reference test cases** (see technical report /
  citations doc for the actual numbers).
  Region I–VI classification only applies to the feels-like/heat-index
  output, never to raw air temperature.
- Solar position (`solar_position.lua`) — real NOAA solar zenith angle
  algorithm, non-iterative, sanity-checked against known Pekan/Malaysia
  sun geometry (solar noon ~13.0–13.1 local time, correct seasonal
  behavior between spring/summer test cases).
- Glasshouse equilibrium formula — real ASHRAE SHGC heat-balance
  methodology (`Q_in = A×SHGC×I`, balanced against `Q_out` = conduction
  + infiltration), validated in shape against real published car-cabin
  interior temperature data and real greenhouse behavior.
- Stack-effect ventilation — real buoyancy-driven formula
  (`Q = Cd×A_eff×√(2gHΔT/T)`), ASABE-standard vent-area guidance
  (15–20% of floor area).

**Known approximations/guesses, explicitly flagged in code comments, NOT
yet properly derived — do not treat these as settled:**

- `k_direct = 0.09`, `k_diffuse = 0.03` (outdoor solar correction
  weights) — **live open task #1**, see below.
- `wall_time_constant_hours` (τ, default 8h, in the OLD lumped model) —
  derivation suggested a physically-plausible 7–27h range depending on
  boundary assumptions, picked 8h as "more plausible," never
  empirically calibrated. **Live open task #2 (the FD wall model) is
  meant to eventually replace this entirely**, not just re-tune it.
- `wall_absorptivity` (α, default 0.55) — mid-tone paint assumption,
  user-overridable via `custom_alpha`.
- `infiltration_time_constant_hours` (default 4h) — guessed, faster
  than wall τ, never validated.
- `indoor_wind_factor` (0.15) — guessed indoor wind attenuation
  fraction.
- Direct/diffuse radiation split — model expects real
  `direct_radiation`/`diffuse_radiation` from Open-Meteo; an 80/20
  split was used as a stand-in when only combined `shortwave_radiation`
  was available in test data.

## Validation methodology used throughout (important — keep doing this)

Every real bug caught in this project was caught by **checking outputs
against real external references**, not by code review alone:

- Rothfusz polynomial blowup — caught by testing at real
  Malaysia-relevant temperatures.
- A 10x wind-damping scaling bug in the solar correction rewrite —
  caught by comparing before/after numbers.
- A synthetic-test-data artifact (ventilated room showing hotter than
  sealed) — caught by noticing it was physically backwards, traced to
  a symmetric cosine curve accidentally pinning "current" to the
  hottest synthetic sample.
- Direct-outdoors state landed within ~1°C of Google's real feels-like
  badge for the same real Pekan, Malaysia conditions — used as external
  validation.
- Base heat index numbers cross-checked against Lu & Romps' own
  published example (100°F/65% RH → 153°F) and against real Japan 2026
  heatwave disaster reporting (kokushobi, 90% of heatstroke deaths
  occurring indoors) and real UK 2026 heatwave Met Office humidity data
  (confirmed 70%+ RH, explicitly flagged by their Deputy Chief
  Forecaster as atypical) — numbers matched the severity implied by
  real death tolls.
- **The FD wall model (live task #2) was caught failing this same way**
  — see below, physically backwards layer profile on real oscillating
  data despite passing a controlled constant-forcing test.

**Whenever possible, get real data (Open-Meteo `hourly` API, actual
weather station output) rather than synthetic/invented test data** —
synthetic data has caused real bugs in this project specifically
because it's easy to accidentally construct an unrealistic edge case.

## Data source

**Open-Meteo** (`api.open-meteo.com/v1/forecast`), no API key needed.
Relevant fields: `temperature_2m`, `relative_humidity_2m`,
`wind_speed_10m` (km/h, needs ÷3.6 for m/s), `direct_radiation`,
`diffuse_radiation`, `shortwave_radiation` (combined fallback). Use
`hourly=` + `past_days=1` for historical lookback needed by the
indoor-direct lag model.

Note: the sandbox this project was built in did NOT have network access
to Open-Meteo (blocked both by domain allowlist and by their robots.txt
via a URL-fetch tool) — all real data used in that environment was
pasted in by the user after they ran curl themselves. **Check whether
Claude Code's environment has fewer such restrictions** — if it does,
prefer pulling real data directly over asking the user to paste it.

## Input validation design philosophy (established, keep consistent)

Two-tier: **hard-fail vs. warn-and-continue**, decided by whether a
wrong/misplaced parameter signals a genuine misconception about which
physical mechanism applies, vs. harmless "caller passes a superset of
fields" noise:

- **Hard assert (aborts, `status=error`)**: missing genuinely-required
  numeric params (e.g. `temp_c` for outdoor).
- **Soft warning (computes real answer anyway, surfaces via a
  `warnings` field)**: passing indoor-direct-only params (`history`,
  `worst_case_sealed_room`, `custom_alpha`, `custom_tau_hours`) on the
  wrong state, or `shaded` on `glasshouse` — these indicate possible
  confusion about mechanism but don't block computation.
- **Fully silent**: glasshouse-only geometry/glazing params appearing
  on outdoor/indoor calls — treated as harmless struct-passing, not
  confusion.

CLI (`therefeel_ipc`) speaks **ffmpeg-style flags in** (`-key value`,
space-separated), **newline-separated `key=value` INI-style out** on
stdout. `-ambience-irr_hist "amb:irr amb:irr ..."` (space-separated
pairs, linked not split into two lists, to prevent index-desync between
ambient/irradiance arrays) is the flag for the 12h history array.
Output always includes `feels_like_c`, `state`, `status`
(`ok`/`hazard`/`error`), and `warnings` (always present, `"none"` or
semicolon-joined messages — deliberately not sent to stderr, so it
stays parseable from stdout alone). Exit code 0 for ok/hazard, 1 for
error.

---

## LIVE OPEN TASK #1 — k_direct / k_diffuse derivation

**Problem:** `k_direct`/`k_diffuse` in the outdoor solar correction
(`therefeel.lua`, `solar_correction_c`) are not properly derived — they
were reverse-engineered to roughly match a single real-world comparison
point (Google's feels-like badge, one location, one time), which is a
much weaker basis than everything else in the model.

**Investigated path:** the real, standard fix is **ASHRAE 55 Appendix
C's projected area factor (`f_p`)** — a solar-position- and
posture-dependent weighting of how much of a person's body area
actually catches direct beam radiation, used in the real, validated
"SolarCal" methodology for computing solar heat gain on a human body.
This is NOT a closed-form formula — it's a **lookup table** (tabulated
by solar altitude, SHARP angle [sun's horizontal angle relative to body
front], and posture), described in ASHRAE Standard 55's Section C4
computer program.

**A cylinder-body approximation was considered and explicitly
rejected**: real published research (an ellipsoid-vs-cylinder
comparison study, Jendritzky 1990 cylinder formula) found cylinder
models correlate worse against real measured skin temperature (r=0.74)
than ellipsoid models (r=0.85) — so a hand-derived cylinder
projected-area formula would be a known-inferior shortcut compared to
using the real ASHRAE table or a validated ellipsoid model.

**Where it stalled:** the actual ASHRAE 55 standard text (with the real
`f_p` table/computer program) is paywalled and wasn't fully accessible
via web search snippets — transcribing a lookup table from fragmentary
search results was judged too risky (real risk of transcription error
in something meant to be physiologically accurate). The identified best
path forward: **`pythermalcomfort`**, an open-source Python package
explicitly implementing ASHRAE 55's SolarCal/PMV/SET calculations
including `f_p` — this is real, accessible, already-validated code that
could be either (a) called directly from a small Python shim, or
(b) have its `f_p` table/logic ported faithfully into Lua the same way
Lu-Romps' `heatindex.py` was ported into `heatindex_extended.lua`
earlier in this project.

**Also relevant, not yet incorporated:** DuBois body surface area
formula is already used inside `heatindex_extended.lua`
(`Askin = 0.202 × Mmass^0.425 × Hheight^0.725`) with a fixed
US-average reference body (83.6kg, 1.69m) — hardcoded, not
user-adjustable. A more complete fix would let a real height/mass (or
BMI as a weaker proxy) feed both the base heat index's `Askin` AND a
properly-derived `f_p`-based solar term, rather than fixing only the
solar term in isolation. This is a bigger, more invasive change than
originally scoped — **decide with the user whether the current session
is "just fix k_direct/k_diffuse" or "properly personalize body geometry
throughout"** before starting.

**Concrete next steps, in order:**

1. Check if `pythermalcomfort` is pip-installable and inspectable in
   the Claude Code environment (`pip install pythermalcomfort`, then
   find its `f_p`/SolarCal source).
2. Either shim out to it directly, or port its real `f_p` calculation
   logic into Lua following the same faithful-port-then-validate
   methodology used for `heatindex_extended.lua` (get real reference
   test values, verify the port matches them before trusting it).
3. Replace the flat `k_direct`/`k_diffuse` linear scaling in
   `solar_correction_c` with a proper `f_p`-weighted term.
4. Decide whether to also thread through real body height/mass
   (replacing DuBois's fixed reference body) — bigger scope, confirm
   with user first.
5. Re-validate the whole outdoor-direct state against the same real
   references used before (Google's badge, real Pekan/UK/Japan data)
   to confirm the more rigorous version doesn't regress the numbers
   that were already checked good.

---

## LIVE OPEN TASK #2 — multi-layer finite-difference wall model

**Motivation:** the user suggested a "sliding window attention"-style
locality structure could apply to wall-air heat transfer — i.e. instead
of one lumped RC node (single τ) approximating the whole wall, discretize
the wall into N layers where each layer only exchanges heat with its
immediate neighbors per timestep. This is a legitimate, well-established
numerical method (explicit finite-difference transient conduction — see
citations doc), not a novel idea; the SWA framing was just a good
intuition pump for *why* locality-based neighbor exchange is physically
correct (real walls have an internal temperature gradient, not one
uniform node).

**Update (2026-08-10): the SWA analogy checks out structurally, not just
as an intuition pump.** In SWA, each token attends only to its local
window per layer, and long-range dependency only emerges by stacking
layers — the receptive field grows with depth, not within one layer.
`step()`'s interior-layer case is the literal physical version: each
layer exchanges heat only with its immediate left/right neighbor per
timestep (explicitly commented "no direct interaction with layers
further away in one step" — `wall_fd.lua:155-159`), and heat from the
outer face only reaches the inner face after enough timesteps compound,
one hop at a time. The Fourier-number stability limit (`Fo <= 0.5`) that
`step()` enforces is exactly a bounded-propagation-speed-per-step
constraint — the same role a fixed window size plays in SWA. This
isn't just a naming coincidence: the decrement delay confirmed against
CIBSE below (heat taking several real hours to reach the inner layer) is
that bounded-propagation-per-step behavior showing up as real physics —
something a single lumped RC node has no mechanism to produce at all,
since it has no locality to propagate heat through in the first place.
The multi-layer/local-exchange *structure* is validated; what's still
uncalibrated is the physical parameters governing how fast that
propagation happens (see decrement-factor mismatch below), not whether
windowed/local exchange was the right structural idea.

**What was built:** `wall_fd.lua` — a working module with:

- `blended_diffusivity(concrete_fraction, brick_fraction)` — same
  material blend logic as the original τ derivation, reused correctly.
  Sanity-checked: reproduces the exact diffusivity value derived
  earlier in the project (5.4×10⁻⁷ m²/s for 15%/85% concrete/brick).
- `new_wall(thickness_m, n_layers, ...)` — sets up N discretized layers.
- `step(wall, T_outside_forcing, T_inside, dt_seconds, h_outside,
  h_inside)` — advances one timestep using explicit finite-difference,
  with automatic stability-safe sub-stepping (enforces Fourier number
  ≤ 0.5, the standard stability criterion for this scheme — computed
  dt needed ~5 substeps per simulated hour for the tested wall
  geometry).
- `simulate_room_temp_c(history, wall_params)` — intended drop-in
  replacement for `therefeel.lua`'s `lagged_room_temp_c`.

**VERIFIED WORKING (in isolation):** a controlled test — constant 60°C
outside forcing, constant 25°C inside boundary, run for 24 simulated
hours — produced a correctly-ordered, smooth, monotonic temperature
gradient (outermost layer ~55.5°C, innermost ~35.6°C, decreasing
smoothly in between). This confirms `step()`'s core physics and the
stability auto-substepping are correct.

**UPDATE (2026-08-10): the "broken" profile was a misdiagnosis, not a
coupling bug — see `wall_fd_test.lua`.** The original observation stands
(running `simulate_room_temp_c` on real oscillating Pekan data produces a
non-monotonic layer profile — a mid-wall peak rather than strictly
decreasing outermost-to-innermost), but the suspected root cause below
turned out not to be it.

**What was actually tested:** two independently-implemented coupling
fixes were built — (a) `simulate_room_temp_c`, rewritten to solve
wall+room via fixed-point iteration each hour (snapshot the wall, retry
`step()` with an updated `T_room` guess until both converge) instead of
using last hour's `T_room` as a fixed boundary, and (b)
`simulate_room_temp_c_implicit`, a genuinely simultaneous backward-Euler
solve (room folded in as one more node in the wall's tridiagonal system,
solved directly via Thomas algorithm — no iteration, unconditionally
stable). Both were run against a **live** Open-Meteo pull for Pekan
(2026-08-10 11:00–23:00, not the stale baked-in 08-08/09 dataset), not
just the original dataset.

**Result: the coupling fix barely moved the numbers.** On the original
stale (2026-08-08/09) dataset, old sequential-coupling `T_room` (32.09°C)
vs. new iterative (32.02°C) vs. new implicit (32.16°C) are all within
0.15°C of each other, with near-identical layer-profile shapes. On the
live 2026-08-10 pull, new iterative (31.08°C) and new implicit (31.40°C)
again agree to 0.3°C and again both show the same mid-wall-peak,
non-monotonic shape. Three different couplings (sequential, iterative,
implicit), same non-monotonic shape, in both datasets — the coupling
method isn't what's producing the shape. (Separately, the *old lumped
single-node* model gives a notably different number on the live
data — 26.34°C — but that's a different model entirely, not a coupling
variant of the FD model; see open item #2 below.)

**Actual explanation: real decrement delay / thermal lag**, a
well-established building-physics phenomenon (heat absorbed at the
sun-facing surface during peak solar hours takes time to diffuse inward;
by evening the outer layer has already relaxed toward the now-cooler
night air while inner layers are still carrying the afternoon's heat, so
an inner layer can legitimately be hotter than the outer one at a given
snapshot). Checked quantitatively: this project's wall (230mm,
15%/85% concrete/brick blend, `alpha_diff ≈ 5.4×10⁻⁷ m²/s`) produces a
~5-hour lag between the live data's outdoor sol-air peak (14:00) and the
innermost layer's peak (19:00), tracked hour-by-hour with a pinned room
temperature to isolate the wall's own dynamics from the room-coupling
question. CIBSE Table 3.49 gives **7.4 hours** as the reference decrement
lag for a comparable 220mm solid brick wall — same order of magnitude
and right direction; the gap is plausibly explained by this wall's
concrete/brick blend and surface film coefficients differing from
CIBSE's reference construction. This is strong evidence the "backwards"
profile was correct physics being misread as a bug, not an artifact of
loose room/wall coupling.

**What's still open, now that the profile question is resolved:**

1. The room/wall coupling fix (either `simulate_room_temp_c` or
   `simulate_room_temp_c_implicit`) is still worth keeping — it's more
   physically correct than the original sequential version even though
   it wasn't the fix for the profile shape, and having two independent
   methods agree to 0.3°C is good cross-validation that both are
   implemented correctly.
2. **Final `T_room` still diverges meaningfully from the old lumped-tau
   model** — ~3–5°C higher across both real-data runs tried so far (old
   dataset and live pull alike). Dug into this further:
   - Ruled out the room-pickup damping constant (`* 0.5` in
     `simulate_room_temp_c`'s `wall_pull`) as the cause — setting it to
     `1.0` (no extra damping) made the gap *larger*, not smaller, so
     that pre-existing guessed constant isn't the driver.
   - Ruled out `n_layers=1` as a clean isolation test — it hits a real
     (separate, minor) edge-case bug: `step()`'s `if i==1 then ...
     elseif i==n_layers then ...` branching means a 1-layer wall never
     reaches the innermost-layer branch, so the room-side exchange
     silently uses a plain, un-scaled conduction term instead of the
     `h_inside`-weighted one. `simulate_room_temp_c_implicit` has an
     analogous bug at `n=1` (the outermost row's coefficients get
     overwritten by the innermost-row formula in the same loop, losing
     the `T_forcing` coupling). Neither affects the `n_layers=8` default
     used everywhere else, but both should be fixed before anyone
     relies on a low-layer-count configuration.
   - **Checked the wall's periodic-steady-state decrement lag/factor
     against real CIBSE reference values** (Table 3.49, 220mm solid
     brick: lag 7.4h, factor 0.42) by tiling a real full 24h live
     Open-Meteo Pekan profile for 8 days until the model converged
     (confirmed converged: 0.0000°C day-over-day change). Result: lag
     6h (reasonably close, ~19% off) but **decrement factor 0.14 — the
     model damps the inner-surface temperature swing to roughly 1/3 of
     what a comparable real wall would show**, even though the *timing*
     of the lag is about right. This means the gap vs. the lumped model
     is NOT simply "FD correctly retains more evening heat than an
     under-calibrated τ=8h" (the working theory before this check) —
     because a *correctly*-damped wall should swing further in both
     directions (hotter at peak, cooler at trough) than this model
     currently does, which could push the late-window room comparison
     either way, not necessarily toward the FD model being right.
   - **Net: the model's constants (`h_outside=20`, `h_inside=8`, and/or
     the 15%/85% concrete/brick diffusivity blend) produce a wall with
     roughly correct phase lag but ~3x too much amplitude damping
     relative to a real reference wall.** This is a genuine calibration
     gap, not just an "unvalidated guess" caveat — it's now measured
     against a real external reference and found off by a specific,
     quantified amount.
   - **Isolated further: this is NOT a simple constant-tuning problem.**
     A grid search over thickness (0.05–0.28m) × diffusivity (0.3x–5x
     the blend value), 56 combinations, cannot get close to matching
     BOTH CIBSE targets (factor 0.42, lag 7.4h) at once — every
     combination trades lag against factor in the same direction (more
     diffusive/thinner = shorter lag AND higher factor, and vice versa),
     and the best achievable fit anywhere in that space is factor=0.13
     (vs. the 0.42 target) even when lag is tuned close to right
     (7h vs. 7.4h). h_outside/h_inside sensitivity checked too (20/8,
     40/8, 20/20, 60/20) — factor stayed in the 0.09-0.17 range
     throughout, nowhere near 0.42.
   - **Checked and mostly ruled out: multi-material layering (brick core
     + plaster finish).** Confirmed the real construction behind CIBSE's
     220mm reference is specifically "220mm brick + 13mm **dense**
     plaster" (found via web search, matches CIBSE Guide A Table 3.49's
     own description). Pulled real, legitimately-open material
     properties for both from the EnergyPlus `ASHRAE_2005_HOF_Materials`
     dataset (sourced from ASHRAE Handbook of Fundamentals 2005, Ch. 25,
     Table 4, redistributed under EnergyPlus's open-source license —
     cross-validates this project's existing brick entry: ASHRAE's
     1920kg/m³ fired clay brick is k=0.895, c=790, close to
     `M.materials.brick`'s k=0.8, c=840 already in `wall_fd.lua`).
     ASHRAE's dense (cement/sand) plaster R-value entries imply
     k≈0.77 W/mK; combined with a cement-mortar density/specific-heat
     proxy (~2000kg/m³, ~880 J/kgK, the closest legitimately-sourced
     capacitance data found), that works out to
     `alpha_diff ≈ 4.4×10⁻⁷ m²/s` — barely different from brick's own
     `≈5.0×10⁻⁷` or this model's current blend (`5.4×10⁻⁷`). A thin
     13mm skin this close to brick's own properties would NOT
     meaningfully change the wall's periodic response. **This
     specifically rules out "dense" plaster as the explanation** (a
     lightweight gypsum plaster, k≈0.23 W/mK, WOULD be dramatically
     different — but CIBSE's reference explicitly used dense plaster,
     not lightweight, so that doesn't apply here). The earlier framing
     of this as "obviously needs multi-material layering" was pattern-
     matching (composite ≠ homogeneous, therefore that must be the fix)
     without checking the specific numbers first — checking them
     weakened rather than confirmed the theory.
   - **Where this currently stands: genuinely unresolved**, and the
     next lever (whatever CIBSE's admittance-method calculation actually
     does beyond simple 1D periodic conduction — e.g. radiative surface
     exchange terms, or a differently-defined decrement factor) is back
     behind the same CIBSE Guide A paywall that stalled task #1's `f_p`
     table. Do not silently ship the FD model into `therefeel.lua` on
     the assumption this gap has an easy fix — it's been checked more
     than once and hasn't yielded one yet.
   - **Unrelated bug found along the way:** `step()`'s auto-substep
     stability check only enforces the bulk Fourier number (`Fo <= 0.5`)
     for interior nodes; it doesn't account for the boundary nodes'
     extra `Fo*Bi_out`/`Fo*Bi_in` terms. At very high film coefficients
     (tested `h_outside=h_inside=200`) the explicit scheme blows up
     silently (`factor=-68411151` observed) rather than erroring or
     auto-substepping further. Doesn't affect the current
     `h_outside=20`/`h_inside=8` defaults, but should be fixed (extend
     the stability check to include the boundary Biot terms) before
     anyone parameterizes those film coefficients higher.
3. Only after resolving #2, consider wiring this into `therefeel.lua`'s
   `compute()` as either a replacement for or an alternative mode
   alongside the existing lumped model — same caution as before, do not
   ship as a silent replacement without validating the discrepancy.

---

## Style / continuity notes

The user (Bashh) prefers rigor over speed — repeatedly pushed back when
shortcuts were taken (synthetic test data, unvalidated constants,
cylinder-as-lazy-shortcut) and wants real derivations or explicit "this
is a guess, here's why" framing, never silent hand-waving presented as
authoritative. Comments in the code should keep citing real sources
(paper names, standard names) wherever a formula comes from published
work, and clearly flag anything that's still a tuned/guessed constant.
Don't reproduce copyrighted standard text verbatim (ASHRAE 55 is
paywalled) — port logic/values from legitimately accessible open
implementations instead, same as was done for Lu-Romps.

See also: `technical_report.md` (full model writeup, journal-style) and
`citations.md` (full source list) in this same directory, for anything
needing a citable reference rather than a summary.
