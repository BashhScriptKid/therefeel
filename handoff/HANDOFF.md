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
- **2026-08-10: shaded_outdoors checked against AccuWeather's own
  RealFeel API** (the actual proprietary algorithm this project set out
  to reverse-engineer an honest equivalent of — see the top of this
  document), with an important precision caveat below. Fed `therefeel`
  AccuWeather's own reported real-time observation for Pekan
  (temp=30.3°C, RH=76%, wind=3.5m/s, night, no solar) rather than an
  independently-sourced dataset: `feels_like_c=36.57°C` vs.
  AccuWeather's `RealFeelTemperature=36.5°C` — 0.07°C difference. A
  first attempt using the *same-moment* Open-Meteo forecast as input
  (rather than AccuWeather's own observation) showed a much larger ~6°C
  gap, traced to Open-Meteo's forecast disagreeing with the real
  observed conditions at that specific 5-minute window (temp off by
  3.7°C, RH by 16 points) — not a model error, just mismatched inputs
  (confirms: always feed a reference service's own reported conditions
  when checking against that same service's output, not a third-party
  forecast for the same nominal moment).
  **Precision caveat, checked quantitatively, not assumed:** AccuWeather's
  public API only reports rounded values (temp to 0.1°C, RH to the
  nearest 1%). Perturbing `therefeel`'s inputs within those half-rounding
  bands (±0.05°C temp, ±0.5% RH) moves `feels_like_c` by up to ±0.135°C
  each; the combined worst-case rounding band spans **0.53°C**
  (36.31–36.83°C) — roughly 7-8x wider than the observed 0.07°C
  "difference." So the 0.07°C figure is NOT a meaningful precision
  result — it's well within the noise floor the reference's own rounded
  data introduces, and the true underlying agreement could be anywhere
  in that ~0.5°C band. The honest claim this checkpoint supports is
  "the model lands within AccuWeather's own data-rounding uncertainty,"
  not "matches to within 0.07°C" — don't restate the tighter, wrong
  version of this in future summaries.
- Base heat index numbers cross-checked against Lu & Romps' own
  published example (100°F/65% RH → 153°F), against real UK 2026
  heatwave Met Office humidity data (confirmed 70%+ RH, explicitly
  flagged by their Deputy Chief Forecaster as atypical), and against
  real Japan 2026 heatwave data — originally cited vaguely (kokushobi,
  90% of heatstroke deaths occurring indoors, source not preserved);
  replaced 2026-08-10 with a concrete, reproducible real event:
  Hamamatsu, Japan, 2026-07-23, which tied Japan's all-time temperature
  record (41.1°C reported; Open-Meteo's archive API shows a 41.6°C
  hourly peak for the same day/location). Real 12h hourly history
  pulled for that day and fed through `direct_indoors`: sealed
  T_room=47.6°C (feels_like_c=49.2°C), ventilated T_room=47.3°C
  (feels_like_c=48.8°C) — severe, consistent with why that real event
  was genuinely dangerous, but NOT anywhere near an unverified ~66°C
  figure an earlier, different Claude session had reportedly presented
  as a feels-like output for a comparable case. That earlier number was
  most likely `T_forcing` (the internal ASHRAE sol-air/wall-surface
  equivalent temperature used only to drive conduction into the wall —
  confirmed today to independently reach 67.6°C at this same real
  event's peak hour, which is unremarkable for a sunlit wall surface but
  was never meant to represent human-perceived "feels like") presented
  under the wrong label, further defended at the time by noting that
  the resulting indoor number exceeded outdoor and calling that
  consistent with the 90%-indoor-death statistic. That defense doesn't
  hold: the death statistic is about cumulative indoor exposure time for
  vulnerable people, not a claim that any specific model's indoor peak
  must numerically exceed its outdoor peak — matching a real statistic's
  *direction* is not validation of a specific number's *magnitude*, and
  should not be used to wave off an unchecked value. Keep the real
  Hamamatsu numbers above as the live reference for this case; treat
  any future indoor-heat-Japan check as validated against them, not
  against the earlier unreproducible figure.
- **The FD wall model (live task #2) was caught failing this same way**
  — see below, physically backwards layer profile on real oscillating
  data despite passing a controlled constant-forcing test.
- **2026-08-10: `direct_indoors`'s sealed-vs-ventilated ordering checked
  against real 12h histories from three different climates** (Miami,
  NYC, Albuquerque — humid tropical, humid continental-ish, arid
  desert), motivated by the Japan indoor-heatstroke context above.
  Result initially looked alarming (ventilated computed HOTTER than
  sealed for Miami) — the same symptom as a real bug this project
  already caught once (a synthetic cosine curve pinning "current" to
  the hottest sample). This time it's real, intentional behavior, not a
  bug: infiltration is a direction-blind pull toward *current* outdoor
  air (passive leaky-construction model, not active occupant control),
  so it can push T_room up OR down depending on whether outdoor air
  currently happens to be hotter or cooler than the room. Confirmed
  genuine (not an artifact) two ways: (1) real building-science
  precedent — night-flush cooling exists specifically because
  ventilating when it's hotter outside than in is counterproductive,
  and (2) the magnitude scales with each location's actual diurnal
  swing (Miami's small ~3°C range → ~1°C sealed/ventilated difference;
  Albuquerque's real ~12°C desert diurnal swing → ~4°C difference) —
  an artifact wouldn't be expected to scale proportionally with real
  weather like that across three independently-pulled locations.
  **Do not "fix" this into a direction-gated (always-cools) heuristic**
  — see the comment above `M.config.infiltration_time_constant_hours`
  in `therefeel.lua` for the full reasoning, including why a "smart
  ventilation" mode was considered and deliberately rejected (no single
  correct definition of "smart" — night-flush-only, thermostat-
  deadband, minimum-ACH-for-air-quality, and fixed-schedule occupant
  behavior are all real and mutually inconsistent; picking one would
  impose an opinionated behavioral assumption a caller should supply
  themselves, not have baked into the physics library).
- **New: `hi_temp_c`/`lo_temp_c` fallback for `direct_indoors`**
  (`M.synthetic_history_from_hilo`) for callers without real hourly
  data — fabricated, always warns (`WALLLAG_SYNTHETIC_HISTORY_USED`),
  optional `cloud_cover_percent` narrows it. Full reasoning/caveats in
  the function's own doc comment, not repeated here. When validating
  real events going forward, also check computed values against that
  day's actual reported hi/lo, not just hourly data, as a cheap extra
  sanity check.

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

**New external data point (2026-08-10):** AccuWeather's API exposes both
`RealFeelTemperature` (current actual sun exposure) and
`RealFeelTemperatureShade` separately — a real, publicly-documented
sun/shade split (shown on their own frontend too, not just an API
artifact), directly analogous to this project's `direct_outdoors` vs.
`shaded_outdoors`. Checked against live Riyadh midday conditions
(44.5°C, 7% RH, hazy sun, direct_radiation=262 diffuse=189 W/m² from
Open-Meteo for the same moment): AccuWeather's own sun/shade delta is
`45.6 - 43.2 = 2.4°C`; `therefeel`'s is `42.11 - 41.26 = 0.85°C` — **the
current solar correction is roughly 2.8x smaller than AccuWeather's
reported effect**, at this one data point.

**Important epistemic caveat, easy to get wrong here: AccuWeather's
RealFeel is NOT ground truth — it's a different, entirely undisclosed
black-box model, not a physical measurement.** `therefeel`'s core engine
is derived from real published physiological science (Steadman 1979,
Lu-Romps 2022); RealFeel's formula is proprietary and could be tuned
toward something other than physiological accuracy (marketing
differentiation, liability-driven conservatism, a genuinely different
methodology). A bigger delta from AccuWeather is NOT evidence it's more
correct — it's only evidence it's different, in a direction not yet
explained. Do not read this as "k_direct/k_diffuse are proven too
small" or retune constants to chase AccuWeather's number specifically.
The only thing this (and the other external checkpoints in this
document, including the existing Google-badge one) can support is a
weaker claim: "not wildly implausible next to a commercially-deployed
model" — never "confirmed correct." Once the real `f_p`-based derivation
below is done, THIS number is one more data point to sanity-check
against, on equal footing with — not superior to — this project's own
independently-derived result; if they disagree, that's a prompt to
investigate why, not a signal to prefer AccuWeather's number by default.
Caveat on top of the caveat: the *base* (shaded) values also disagreed
somewhat (`therefeel` 41.26°C vs. AccuWeather's RealFeelShade 43.2°C,
~1.9°C apart) — the delta comparison isn't a fully clean isolation of
the solar term alone. One data point, one location/season/sun angle.

**Second data point (2026-08-10, Miami, 8:17am local, clear sky, real
`direct_wm2=173`) exposed something more concrete: a real inversion bug
in the current weighting, not just an unvalidated constant.**
AccuWeather's Miami sun/shade delta was 4.1°C (`39.3-35.2`) — nearly
double Riyadh's 2.4°C despite LOWER sun angle, which prompted checking
`therefeel`'s own numbers directly rather than just comparing deltas.
Result: `therefeel`'s `direct_outdoors` (36.77°C) came out **cooler**
than `shaded_outdoors` (37.28°C) for the same real conditions — direct
sun exposure computing as cooler than shade, which is backwards.
Traced to `solar_correction_c` (`therefeel.lua:156-171`): `direct_weight
= cos_zenith` for unshaded, `direct_weight = (1 - cos_zenith)` for
shaded ("low angle sneaks under shade" per the comment). Whenever
`cos_zenith < 0.5` (sun below ~30° elevation — most of every morning and
evening, not a rare edge case), `(1-cos_zenith) > cos_zenith`, so shaded
gets weighted for MORE direct-beam radiation than unshaded. Confirmed
numerically for this exact case: `cos_zenith=0.3072`, giving shaded a
weight of `0.693` vs. direct's `0.307` — more than double.

This isn't really a separate bug from the constants-not-derived problem
above — it's the same root cause showing up more concretely. Two
different physical claims are riding on the same `cos_zenith`/
`1-cos_zenith` complement: (1) `direct_outdoors`'s own weight
*decreasing* at low sun angle, which is itself questionable — a standing
person's actual exposed area to a grazing horizontal beam is generally
*larger* than to overhead sun (more side-profile exposed), which is
exactly what a real ASHRAE 55 `f_p` table would capture properly and is
known NOT to simply track `cos(zenith)`; and (2) `shaded`'s weight
modeling a separate, legitimate effect (low-angle light sneaking under
an overhead shade structure) that happens to share the same formula and
creates the crossover. **Decision: do not patch this with a standalone
fix (e.g. clamping shaded's weight) — fold it into the real `f_p`-based
derivation below, since that fix would replace this whole weighting
scheme for both states at once rather than leaving a stopgap that gets
thrown away later.** In the meantime, be aware `direct_outdoors` can
output a cooler value than `shaded_outdoors` for the same conditions
whenever the sun is below ~30° elevation — a real, demonstrated defect
in current behavior, not just a documentation caveat.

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

**Follow-up (2026-08-11), RESOLVED (h_c), PARTIALLY BLOCKED (h_r) — NOT
YET IMPLEMENTED — wind-speed operative-temperature weighting (`A` in
`solar_correction_c`).** The 3-bin table (0.5/0.6/0.7, capped above
1.0 m/s wind — see CLAUDE.md "Constants that are guesses") turns out to
be a coarse binning of a real continuous relationship,
`A = h_c/(h_c+h_r)` (ASHRAE Fundamentals Ch.9, Eq.8).

**`h_c` (convective coefficient) — decision made, ready to implement.**
Two real candidate sources, both standing-posture-matched:

1. ASHRAE Ch.9 Table 6, "standing person in moving air" (Seppänen et al.
   1972): `h_c = 14.79·V^0.69 W/m²K` (`V≥0.152 m/s`), floor `3.97 W/m²K`
   below that. Validated range only to 1.524 m/s; smooth (not hard-capped)
   extrapolation beyond.
2. **Chosen instead:** Abouelhamd, Kuga & Ito (2024), *Building and
   Environment* — CFD study of a single standing person in a semi-outdoor
   scenario (doi:10.1016/j.buildenv.2024.111983), single-human formula
   `h_c = 10.25·U_AVE^0.73 W/m²K`, validated **0.71–14.23 m/s** (20
   velocities tested) — comfortably covers this project's real wind data
   (e.g. the documented `wind_ms=3.7` CLI example). `U_AVE` is a
   body-averaged velocity (ground→1.8m) via a power-law profile
   (`u=U_ref·(y/Z_ref)^0.27`, exponent from Meng & Hibi 1998 wind-tunnel
   data). **`Z_ref` is never stated in either paper**, implemented as
   10m in `therefeel.lua` — but confidence in that assumption was
   **downgraded 2026-08-11**, not confirmed further. Follow-up digging
   found AIJ's own formal wind-loading convention (the organization
   whose terrain categories this α=0.27 exponent sits closest to)
   defines this style of power-law profile against a *gradient height*
   of 300–550m, not 10m — a real, unresolved two-way ambiguity between
   "simple meteorological 10m reference" and "AIJ-style gradient-height
   reference," not the "well-supported by convention" claim originally
   made. If the latter convention applies, `Z_ref` could plausibly be
   ~450–500m, meaning `wind_ms` (Open-Meteo's 10m reading) would be
   plugged into `h_c=10.25·U_AVE^0.73` several multiples too small
   relative to what the formula expects — a much bigger deal than
   originally flagged. No source found resolves which convention Meng &
   Hibi's specific wind-tunnel setup used; not fixed in code, flagged
   here and in `citations.md` so the confidence claim doesn't overstate
   itself.

   **Second follow-up (2026-08-11, same day, via Gemini): confidence
   should skew lower still, not toward a replacement number.**
   Independently corroborated (checked against a separate search):
   Meng & Hibi's original benchmark (= AIJ CFD Validation Case A) really
   does use `Z_ref=H` (building height), not 10m — a real fact, not
   inference. A first pass separately claimed Abouelhamd's group
   switches to `Z_ref=10m` for domains without a tall building; pressed
   directly, that claim was retracted as unciteable inference. A second
   attempt back-solved `Z_ref≈2.65m` from the paper's own worked
   example, explicitly concluding "not 10m" — then self-contradicted by
   recommending the old 10m-based ratio anyway in the same response. The
   `2.65m` figure itself rests on an ambiguous secondhand phrase with
   two conflicting readings, so it's not a trustworthy replacement
   either. Two independent signals now point below 10m without
   resolving to anything solid — treat `Z_ref=10m` as more likely wrong
   than right, not merely unconfirmed.

   **Citation-list check (2026-08-11):** asked Gemini for its source
   links and spot-checked them directly rather than trusting the list.
   Meng & Hibi (1998) and Toja-Silva et al. (2015) both verified —
   real DOIs/records matching the stated title, authors, journal;
   Toja-Silva's paper independently confirms it validated against the
   same Meng & Hibi benchmark. **One citation (Okaze et al., cited as
   the source for `U_H=4.4-4.5 m/s`) does not check out** — real author,
   wrong journal/volume/title (claimed *Physics of Fluids* 33, 035151;
   the real 2021 Okaze paper found is in *Building and Environment*
   202, 108021, different title) — likely hallucinated or conflated.
   Doesn't change the core finding, which was already independently
   verified before this citation list existed, but a real, concrete
   example that an AI research tool's citation list needs the same
   spot-checking as its prose conclusions, not just trust because links
   are present. See `citations.md` for the full exchange. Chosen over
   the ASHRAE table for the much wider validated range and exact
   single-person (not crowd) match — that reasoning
   still holds regardless of this `Z_ref` question.

   **RESOLVED and IMPLEMENTED (2026-08-11).** Got the actual primary-source
   PDF (`Abouelhamd, Kuga & Ito 2024`, verified via `pdfinfo`/`pdftotext`
   directly against the real title/DOI, not an AI summary) and read
   Eq. 3 and its surrounding text directly. Confirmed definitively:
   `Z_ref` genuinely has no numeric value anywhere in the paper (no
   nomenclature list, no "Z_ref = X" statement) — this was a real gap in
   the published methodology, not a search failure. The paper also
   confirms `h_c = 10.25·U_AVE^0.73` uses `U_AVE` (body-averaged,
   ground-1.8m) as its actual input — a fact this project's code was
   getting wrong independent of the `Z_ref` question: `wind_ms` (a 10m
   reading) was being plugged in directly as if it already were `U_AVE`,
   with no conversion step at all, even though `U_AVE` is necessarily
   smaller than a 10m reading (the profile increases with height).
   Back-solved `Z_ref` from the paper's own real worked example
   (`U_ref=1.0 → U_AVE=0.71`, confirmed to exactly match the paper's own
   stated minimum of its 20-value test range, ruling out transcription
   error): `Z_ref≈2.64m`, giving `U_AVE/U_ref=0.71` at that height.
   **Implemented in `solar_correction_c`:** `wind_ms` is now treated as
   `U_ref`, converted via `U_AVE = 0.71*wind_ms`, then
   `h_c = 10.25·U_AVE^0.73` — equivalent to `h_c ≈ 7.98·wind_ms^0.73`
   instead of the previous `10.25·wind_ms^0.73` (~22% lower `h_c` at any
   given wind speed). Honest caveats, kept in the code comment: rests on
   a single worked-example data point (not multiple cross-validated
   pairs), and assumes `wind_ms≈U_ref` (reasonable — `U_ref` is clearly
   a reference/inlet velocity above body height, matching what a 10m
   station reading represents — but not something the paper states
   outright either).

   **Made overridable (2026-08-11, same day).** Since `Z_ref=2.64m` is
   an approximation, not a settled fact, added `params.wind_z_ref_m` and
   `solar_gain.wind_uave_ratio(z_ref_m)` so a caller who knows their
   wind data's actual reference-height convention (e.g. a provider that
   documents a real gradient height, or a pedestrian-level sensor) can
   supply it directly instead of inheriting this project's best-guess
   default. Third-party/default callers still get the flagged
   approximation; nothing changes for existing callers who don't pass
   it. Verified `wind_uave_ratio(10.0)=0.4956` exactly matches the
   figure independently computed earlier in this same investigation
   (the "if Z_ref were 10m" sanity check) — good cross-validation.

   **Verification saga worth remembering for next time an AI research
   tool is used for a literature question like this:** three different
   tools/approaches (direct paywall-bypass queries, Gemini, LeapSpace)
   all failed to answer the `Z_ref` question directly — two honestly
   (said "not found"), one by fabricating a wrong-paper citation with
   real-looking bibliographic detail (Okaze/*Physics of Fluids*, actually
   a Zhang/Ooka/Kikumoto SPOD paper), and LeapSpace independently
   misattributed real quotes from wrong papers twice (a non-isothermal
   inflow-profile paper by Chen 2024; a double-skin-façade paper by
   Škvorc & Kozmar 2023) despite appearing to have genuine institutional
   full-text access some of the time. A broader-corpus "propose a
   derivation" pass from LeapSpace also surfaced a real, well-supported
   core verdict (reject a flat 10m default, use a case-specific height)
   alongside a weakly-hedged specific-number suggestion (`24m`) that
   turned out to be attached to two different real papers across two
   separate responses — internally inconsistent, correctly not trusted.
   **What actually resolved this was reading the real PDF directly** —
   every AI-tool attempt either failed honestly or produced a real
   citation pointing at the wrong content. Worth remembering as a
   pattern, not just a one-off: for a specific, checkable, primary-source
   fact, going straight to the actual document (once locatable) beat
   every intermediary tried, including tools with claimed literature
   access.

**`h_r` (radiative coefficient) — NOT implemented, stopped at a real
data ceiling, not a literature ceiling.** ASHRAE's stock constant
(`4.71 W/m²K`) is only valid for "typical indoor temperatures"; this
project's hot outdoor range (30–50°C) is outside that. Real formula:
`h_r = 4·ε·σ·(A_r/A_D)·T̄m³` (ε=0.95, matches `solar_gain.lua`'s
`lw_abs`; `A_r/A_D`=0.73 standing). Needs `t_cl` (clothed surface temp),
which this project doesn't model (no PMV/SET submodel, deliberately).
Chased two published skin-temp regressions as `t_cl` proxies:
- Mairiaux, Malchaire & Candas (1987), *EJAP* 56:686–692 — `Ta` range
  23–50°C matches well, but `Va` only valid 0.2–0.9 m/s — narrower than
  real project wind data.
- Mehnert et al. (2000), *EJAP* — wider `Va` range (0.1–2 m/s, still
  short of real cases) but requires `T_re` (core body temperature) — a
  dynamic physiological state, not a fixable constant; pinning it at a
  resting-normal value would *understate* heat stress during sustained
  exposure, cutting against this project's worst-case-leaning stance.
Also identified: turbulence intensity swings `h_c` by 30–50% in the
pedestrian-wind literature, and Open-Meteo (this project's only weather
source) doesn't directly report it — see the "Turbulence intensity"
entry further below for the fuller investigation and its
fill-in-the-blank resolution (`h_c_turbulence_factor`).

**RESOLVED and IMPLEMENTED (2026-08-11).** Both prior `t_cl` proxies
(Mairiaux, Mehnert) failed because they were *dynamic skin-temperature
regressions* — either too narrow a wind range, or requiring a
physiological state (`T_re`) this project can't track. The actual fix
was a different category entirely: the standard **ISO 7730/ASHRAE 55
(Fanger 1970) clothing-surface-temperature fixed-point iteration** —
steady-state and algebraic, not a dynamic ODE, so no core-body-temperature
state needed at all. Found via LeapSpace (given an *open* "propose a
derivation" prompt rather than a narrow verification one — see the note
on the `Z_ref` saga above about the difference this makes), then sourced
directly from `pythermalcomfort`'s real implementation
(`_pmv_ppd_optimized.py`, fetched via `curl`/`gh api` against GitHub's
raw content, working around a redirect at the expected `src/`-prefixed
path). Ported to `solar_gain.clothing_surface_temp_c` and
cross-validated against a pure-Python reimplementation of the same
source: exact match to 4 decimal places across four test cases,
including the well-known ASHRAE textbook near-neutral case
(25°C/25°C/0.1m/s/1.2met/0.5clo → `t_cl=30.16°C`, matches the standard
reference value).

**Implemented in `solar_correction_c`:** `t_cl` solved via the real
iteration using `M.config.solar_met_wm2=70` (1.2 met, "standing,
relaxed") and `M.config.solar_clo=0.36` ("walking shorts, short-sleeve
shirt") — both already resolved earlier in this same investigation, no
new constants needed. `T̄m = mean(t_cl, t_r)` in Kelvin, then
`h_r = 4·ε·σ·(A_r/A_D)·T̄m³` — the real, temperature-dependent formula,
not the ASHRAE indoor stock constant. Verified end-to-end through both
`compute()` and the actual `ipc_entry.lua` CLI path (identical output).
This closes out both halves of the `A=h_c/(h_c+h_r)` operative-temperature
weighting with real, cited, working formulas — nothing left flagged as
an unresolved stock constant in this specific chain.

**Turbulence intensity: investigated 2026-08-11, real formula found but
genuinely not implementable, resolved as a fill-in-the-blank instead of
either forcing it or leaving it fully unaddressed.** Real pedestrian-wind
literature confirms ignoring turbulence intensity underestimates `h_c`
by ~30-50% (up to 67% in some conditions) — a real, documented gap. The
actual correction method found, an "equivalent wind speed" (`Ueq`)
concept, needs turbulence intensity AND a turbulence length scale (`L`,
"wavelength of low-frequency fluctuation") — the formula itself sits
behind a paywall, and even if found, `L` has no realistic data source
for a general caller regardless (a genuinely obscure atmospheric
quantity, unlike turbulence intensity itself which at least has a
plausible path via gust factor — Open-Meteo has `wind_gusts_10m`, and
EN 1991-1-4's `qp/qm=1+7·Iv` peak-velocity-pressure formula converts to
a wind-*speed* gust factor via `G_v=√(1+7·Iv)`, itself only an estimate
since the formula's assumed gust/mean averaging-period pairing doesn't
match what Open-Meteo's own docs state for `wind_gusts_10m` — "maximum
of the preceding hour," not a defined 3-second-gust convention). Given
`L` is the harder, compounding blocker on top of an already-uncertain
`Iv` estimate, implementing a real correction was called genuinely
non-viable, not just paywalled.

**Resolved as a fill-in-the-blank instead**, per user direction: rather
than force a guessed correction or leave the gap fully unaddressed,
`params.h_c_turbulence_factor` lets a caller who already has the real
correction (a meteorologist, civil/aircraft engineer, or a weather
provider with actual turbulence data) supply it directly, multiplying
`h_c`. `params.turbulence_intensity`/`turbulence_length_scale_m` are
accepted as informational pass-throughs — given without
`h_c_turbulence_factor`, they warn `TURBULENCE_DATA_UNUSED` explicitly
rather than silently doing nothing, so a caller who supplies raw data
without the actual multiplier finds out it had no effect. Defaults to
no correction (factor=1.0) — existing callers unaffected. Verified
through `compute()` and the actual `ipc_entry.lua` CLI path.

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
     used everywhere else. **Fixed 2026-08-11**, both by combining the
     two boundary couplings into one equation for the degenerate
     single-layer case instead of letting the second assignment
     overwrite the first. Verified: `step()` now matches the analytical
     steady-state equilibrium exactly; iterative/implicit agreement at
     `n_layers=1` improved from 6.6C to 2.35C (residual is expected —
     different numerical schemes, same as the ~0.3C gap already seen at
     `n_layers=8`).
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
   - **Resolved further, and more rigorously than the grid search
     above, using a real open primary source: Stephenson (1957), NRC
     Canada Division of Building Research Report No. 132, "Periodic
     Heat Flow in Walls and Roofs"** — freely hosted (MIT), no
     paywall; this is the actual origin of the matrix method CIBSE's
     own tables trace back to. Implemented its closed-form wall
     thermal-impedance formula (`Z_n = (R1+R2)*A_n + B_n +
     (R1*R2)*C_n`, `A_n = cosh((1+i)φ_n)` etc., `φ_n =
     sqrt(n·π·L²/(24·α))`) for a homogeneous single layer, using
     `λ_n = 1/(h2·|Z_n|)` — Stephenson's own (and CIBSE's) actual
     decrement-factor definition, based on the wall's heat-flux
     impedance, NOT the simpler surface-temperature-swing ratio used
     in the FD numeric checks above (a caveat on those: they're an
     approximation of the real definition, not identical to it).
   - **Cross-validation: the FD model's numeric periodic result
     (factor≈0.14, lag=6h) matches this exact analytical solution for
     the same homogeneous assumptions (factor=0.131, lag=6.94h)
     closely** — confirms `wall_fd.lua`'s core physics has no bug; the
     small residual is expected discretization error (8 layers vs. a
     continuous solution).
   - **Definitive result (corrected — see below): at L=0.23m, factor
     and lag CANNOT be matched simultaneously by any single homogeneous
     layer, for any material.** First pass at this only varied
     diffusivity while holding conductivity `k` fixed at this project's
     blend value, and found a ceiling of factor=0.288 — that number is
     an artifact of the fixed-k constraint, not a true impossibility
     (caught and corrected by re-deriving the α→∞ asymptote by hand:
     `Z_n → R1+R2+R_w`, not `R1+R2`, so the ceiling depends on the
     `R_w=L/k` you hold fixed). Redone as a full 2D search over BOTH
     `k` and diffusivity independently: the true achievable ceiling is
     0.695 (approaching the analytical supremum `1/(h2·(R1+R2))=0.714`
     as k→∞) — factor=0.42 IS reachable, at `k≈28 W/mK` (≈31x this
     project's blend, more like a conducting metal than any real
     masonry material). But at that `k`, lag collapses to 3.65h,
     nowhere near CIBSE's 7.4h target — pushing conductivity up to fix
     factor wrecks lag. That joint constraint (not a hard ceiling on
     factor alone) is the real, robust reason a single homogeneous
     layer can't reproduce both of CIBSE's reference numbers at once.
   - **This still changes the conclusion from the plaster check above,
     just via a more careful reason: it's not "dense plaster vs. brick"
     (correctly ruled out — too similar to matter), and it's not "factor
     is literally unreachable" (it's reachable, just not jointly with
     lag) — it's that no single bulk material can satisfy both
     constraints at once.** The likely real mechanism is different from
     what was checked: real brickwork has mortar joints between bricks,
     which measurably raises a wall's *effective* conductivity above
     either brick or mortar alone (a documented geometric/composite
     effect in masonry, distinct from "add a plaster layer") — this
     could plausibly supply the "higher effective k without destroying
     lag" combination that a uniform bulk material can't, since the
     mortar-joint effect changes effective conductivity through a
     different physical mechanism (geometric bridging) than raising the
     bulk material's own k.
   - **Tested (not just estimated), and ruled out.** Implemented the
     real parallel-path/isothermal-planes method for a brick+mortar-
     joint composite (`wall_fd.lua`'s new `M.materials.mortar` +
     new `M.parallel_path_effective_properties(mortar_joint_area_fraction)`
     — area-weighted conductivity across the brick/mortar paths,
     volume-weighted heat capacity). Real cited mortar conductivity
     (k≈0.84 W/mK) is nearly identical to brick's (k≈0.8) — confirmed
     via the Stephenson analytical formula across a realistic
     joint-fraction range (10-40% of wall face area): **factor stays at
     ~0.12 throughout, essentially unchanged from the uncorrected
     blend's 0.131** — nowhere near 0.42. Ruled out, same outcome as
     the plaster check, for the same underlying reason (the composite
     material isn't different enough from brick to matter). One small
     genuine side-finding: this also revealed the original "15%
     concrete/85% brick" blend wasn't modeling any real masonry detail
     (no real wall is literally concrete blended with brick) —
     switching to the more realistic brick+mortar composition nudges
     lag slightly closer to the CIBSE reference (7.1-7.2h vs. 6.94h
     before, target 7.4h), even though it doesn't move factor.
   - **Both concrete composite-material hypotheses (plaster, mortar
     joints) are now ruled out, tested with real numbers rather than
     assumed.** What remains unexplained is either a definitional
     mismatch in what CIBSE's admittance-method calculation includes
     beyond simple 1D periodic conduction (radiative surface exchange,
     moisture effects, etc. — behind the same paywall that stalled task
     #1), or a real physical effect not yet considered. Not a quick fix
     either way — do not keep re-guessing composite-material variants
     without a new, specific reason to expect a different result.
   - **Where this currently stands:** the model's physics
     (`wall_fd.lua`) is verified correct for what it claims to model
     (a homogeneous multi-layer slab); the remaining gap is that real
     masonry isn't homogeneous in a way this project hasn't
     represented yet (mortar-joint effective-conductivity enhancement,
     not material layering). Do not silently ship the FD model into
     `therefeel.lua` on the assumption this gap has an easy fix — it's
     been checked rigorously (grid search, then an exact closed-form
     proof) and the fix needs new physics, not a retuned constant.
   - **Follow-up (2026-08-11): cavity-wall hypothesis also checked and
     ruled out, plus one new corroborating check.** CIBSE's 220mm
     reference is confirmed (via web search) to be a genuine single-leaf
     *solid* construction (~225mm, pre-1920s UK build style), not a
     cavity wall (two brick leaves + air gap) — so there's no missing
     air-gap/convective element a homogeneous slab structurally can't
     represent; that door is closed too. Separately, cross-checked the
     wall's steady-state U-value: CIBSE states `U=2.09 W/m²K` for this
     wall; this project's own parameters (`h_outside=20`, `h_inside=8`,
     brick `k=0.8`, `L=0.22m`) imply `U=1/(1/20+0.22/0.8+1/8)≈2.22
     W/m²K` — only ~6% off. This confirms the conductivity/steady-state
     side of the model is already essentially correct, which sharpens
     (doesn't newly discover) the existing conclusion: the ~3x gap is
     specifically in the dynamic/capacitance response, not a `k` or
     surface-resistance error. **This angle is now genuinely exhausted,
     not just paused** — material composition (plaster, mortar, blend),
     surface film coefficients, and structural type (cavity vs. solid)
     have all been checked with real numbers and ruled out, on top of
     the earlier closed-form proof that no homogeneous material can
     jointly hit both CIBSE targets. What's left (CIBSE's admittance
     method possibly including something categorically outside simple
     1D conduction) sits behind the same kind of paywall that already
     stalled this thread once, with no new way in found this time —
     unlike the wind-weighting investigation, which did find one. Don't
     keep spending effort re-checking material/structure hypotheses here
     without a genuinely new angle; the CIBSE-methodology question is
     the only real thread left, and it needs primary-source access this
     session doesn't currently have.
   - **RETRACTED, same day (2026-08-11):** the "genuinely exhausted"
     verdict above, and the U-value cross-check that seemed to reinforce
     it, both rested on the same wrong `f≈0.13-0.14` figure — see the
     "MAJOR CORRECTION" entry further down this section for what was
     actually wrong (a missing square root in the reference calculation,
     found once a real copy of CIBSE Guide A became available instead of
     secondary summaries). The U-value check itself was fine (still
     true, still useful) — it was checked against the wrong companion
     number, which made an unrelated-but-correct fact look like it was
     confirming a mistaken conclusion.
   - **Unrelated bug found along the way, FIXED 2026-08-11:** `step()`'s
     auto-substep stability check only enforced the bulk Fourier number
     (`Fo <= 0.5`) for interior nodes; it didn't account for the boundary
     nodes' extra `Fo*Bi_out`/`Fo*Bi_in` terms. At very high film
     coefficients (tested `h_outside=h_inside=200`) the explicit scheme
     blew up silently (`factor=-68411151` observed) rather than erroring
     or auto-substepping further. Fixed by tightening the stability bound
     to `Fo <= min(0.5, 1/(1+Bi_out), 1/(1+Bi_in))` (or
     `1/(Bi_out+Bi_in)` for the degenerate single-layer case, which has
     both boundary terms and no interior-conduction term at all).
     Verified: the `h=200/200` case now converges sanely (25.56°C after
     24h, vs. the prior blow-up); the default `h_outside=20`/`h_inside=8`
     case is unaffected (`Fo` was already well under the tighter bound at
     those film coefficients) — same smooth monotonic profile as before.

**MAJOR CORRECTION (2026-08-11): the "no homogeneous material can jointly
satisfy CIBSE's targets" conclusion above was wrong, and traced to a real
bug in the reference calculation, not a physics limitation.** Got
access to a real copy of CIBSE Guide A (not just secondary summaries)
and found its own fully-worked example (Appendix 3.A6, "Example 3.11"):
`L=0.22m, ρ=1700, λ=0.84, c=800, Rsi=0.12, Rse=0.06 → U=2.3, f=0.53,
lag=6.0h`. Reproducing this by hand to sanity-check the Stephenson
formula against a source with known-correct answers (rather than trusting
the earlier scratch calculation) surfaced the bug: CIBSE's Eq. 3.71 for
the parameter `p` requires a **square root**
(`p = √(π·L²·ρc/86400λ)`) that was missing from whatever calculation
produced the earlier `f≈0.13-0.14` figure (confirmed by reproducing the
bug myself first — without the sqrt, `p` comes out ~1.7x too large and
`f` collapses to ~0.17 instead of the correct 0.53 for CIBSE's own
example). That earlier, wrong `f≈0.13` was never committed as code (it
was a one-off scratch calculation, not part of `wall_fd.lua`) — but it
was the sole basis for the 56-combination grid search and the closed-form
"impossibility" proof, so both of those conclusions are retracted along
with it.

**Corrected result, using the now CIBSE-verified-correct formula on this
project's actual wall parameters** (15%/85% concrete/brick blend,
`k=0.89, ρ=1960, c=846`, `h_outside=20`, `h_inside=8`):
`L=0.22m → f=0.479, lag=6.62h`; `L=0.23m → f=0.453, lag=6.94h` — **against
CIBSE's target of f=0.42, lag=7.4h, that's ~12-14% off, not ~3x.** A
completely different, far more modest gap than previously documented.

**Cross-checked against `wall_fd.lua`'s own FD simulation** (periodic
steady-state, sinusoidal forcing, run to full day-over-day convergence):
the FD model converges to this same corrected analytical value as
spatial resolution increases (`n_layers=8→0.574`, `20→0.513`,
`40→0.495`, continuum limit `0.479`) — confirming `wall_fd.lua`'s actual
finite-difference physics was never the bug either; the default
`n_layers=8` has a real but modest ~20% discretization-driven
overestimate on top of the ~12-14% analytical gap, both far smaller than
previously believed.

**Practical upshot:** the remaining `f` gap (~12-14%) is now small enough
that it's a plausible target for real refinement (material property
precision, CIBSE methodology details, or even just accepting it as
close-enough) rather than a wall requiring "new physics" to explain.

**FURTHER CORRECTION (2026-08-11, same day): the "~12-14%" figure above
was itself compared against the wrong reference number.** `f=0.42,
lag=7.4h` came from a secondary web summary, never the primary CIBSE
table. Got full local PDF access and found the actual table (Table 3.54,
entry 3a, "220mm solid brick, 13mm dense plaster" — the real construction
this project's homogeneous-slab model is meant to approximate):
`U=2.14, Y=4.25, f=0.51, lag=6.2h`. Against **this** correct number, this
project's own calculation (`f=0.479, lag=6.62h` at `L=0.22m`) is only
**~6% off on factor, ~7% off on lag** — not ~12-14%. The likely origin of
the earlier wrong figure: Table 3.54's very next entry, 3(b), "220mm
solid brick, 50mm airspace, 12mm plasterboard" (a cavity-with-plasterboard
variant, structurally different from the plain solid wall this project
models) gives `f=0.39, lag=7.1h` — much closer to the old cited number,
suggesting the secondary source conflated the two constructions. Also
cross-checked Appendix 3.A7's own admittance-calculation brick reference
(`k=0.72, ρ=1920, c=840`, DOE-2 source) against this project's brick
(`k=0.8, ρ=1900, c=840`) — close enough (~11% on `k`, exact on `c`,
~1% on `ρ`) that material choice isn't a meaningful error source either.
**Net: the decrement-factor gap this task originally set out to explain
is now within normal modeling tolerance for a simplified homogeneous-slab
approximation of a real, non-uniform brick wall — this task's core open
question is essentially resolved, not just "smaller than believed."**

This also means item 3 below (wiring `wall_fd.lua` into `compute()`) is
much closer to viable than previously stated — worth revisiting with the
user rather than treating as blocked.

3. **DONE (2026-08-11).** Wired into `therefeel.lua`'s `direct_indoors`
   state as an opt-in alternative (`params.use_wall_fd = true`), not a
   replacement — user explicitly chose the opt-in-flag pattern over full
   replacement, consistent with how every other model addition in this
   project has shipped (`windchill`, `derive_indoor_rh`, etc.). Existing
   callers see zero behavior change. Defaults `n_layers=16` (not
   `wall_fd.lua`'s own module default of 8) to shave off part of the
   discretization-driven portion of the gap found above (8→0.574,
   16≈0.53, continuum 0.479 for the default blend/thickness). New params:
   `wall_fd_n_layers`, `wall_fd_thickness_m`, `wall_fd_concrete_fraction`,
   `wall_fd_brick_fraction`, `wall_fd_h_outside`, `wall_fd_h_inside`; new
   warnings `WALLFD_USED` (always fires, informational — see
   `CLAUDE.md`), `WALLFD_CUSTOMTAU_IGNORED` (`custom_tau_hours` is a
   lumped-model-only concept), `WALLFD_WRONG_STATE_IGNORED` (same
   wrong-state pattern as `WALLLAG_*`). `custom_alpha` and
   `custom_infiltration_tau_hours`/`worst_case_sealed_room` still apply
   (same meaning in both models). Verified against real live Pekan data
   (2026-08-11 00:00–11:00 UTC, real Open-Meteo `temperature_2m`/
   `shortwave_radiation`) through both the direct `compute()` call and
   the actual `ipc_entry.lua` CLI path — both give identical
   `feels_like_c=38.264704`.
   **Real, substantial divergence found — ROOT-CAUSED (2026-08-11).** In
   the normal (non-worst-case) run, wall_fd came out ~1°C hotter than the
   lumped model (`T_room`: 30.62°C vs. 31.00°C) — modest, same direction
   as the earlier-documented "~3-5°C higher" finding, both models agree
   closely. But in `worst_case_sealed_room=true`, `T_room` diverges much
   more: lumped jumps to 37.09°C (+6.5°C from its own non-worst-case
   value), wall_fd only to 32.76°C (+1.8°C) — and because extended heat
   index is genuinely very steep in this temperature/humidity band
   (~4°C of `feels_like_c` per 1°C of actual temp at `rh=75%` in this
   range — real Lu-Romps physics, not a discontinuity at the region V/VI
   boundary, confirmed by sweeping 0.5°C steps), that ~4.3°C `T_room` gap
   amplifies into the ~20°C `feels_like_c` gap observed.
   **Cause: the lumped model's `wall_pull` term has no amplitude-damping
   mechanism of its own** — it chases the *full, undamped* sol-air
   temperature (which peaked at ~52°C in this real data) via a single
   time-constant lag (`tau=8h`), with nothing analogous to a decrement
   factor limiting how much of that peak can reach the room. In the
   default (non-worst-case) mode, this gap is masked by the faster,
   competing infiltration pull (`tau=4h`) constantly dragging `T_room`
   back toward the cooler actual outdoor air — which is why the two
   models agree well there. `worst_case_sealed_room=true` removes that
   masking pull, exposing the lumped model's structural gap fully.
   `wall_fd`, with real decrement-factor physics from actual wall
   thermal mass (verified against CIBSE earlier this session), only
   rises modestly under the same change — it's arguably the *more
   physically honest* of the two specifically in this scenario, not an
   unexplained outlier. Not a bug in either model; a real difference in
   what physics each one captures. Flagged in-code (`WALLFD_USED`'s
   warning text) and here so a caller relying on the worst-case-sealed
   path with `use_wall_fd=true` understands why the two can diverge this
   much, and which one to trust more for that specific scenario.

**A/B tested (2026-08-11) against this project's own cited reference
event: Hamamatsu, Japan, 2026-07-23, real all-time-record-tying peak
(41.6°C, real Open-Meteo archive data, 12h window ending exactly at the
04:00 UTC peak hour, real outdoor rh=23% at that hour).** This is the
same event `handoff/citations.md` already uses as the concrete
replacement for the earlier unreproducible Japan heatstroke citation, so
the divergence here has real stakes, not just an abstract number.
Reproducing the already-documented lumped-sealed figure exactly required
`derive_indoor_rh=true` (not raw outdoor `rh` — confirms that's what the
original 2026-08-10 check used, even though it wasn't stated explicitly
at the time): `lagged_room_temp_c` gives `T_room=47.61°C` (matches the
documented `47.6°C`), and with `derive_indoor_rh=true` that yields
`feels_like_c=49.22°C` (matches the documented `49.2°C` almost exactly).

Full A/B, same real data, `derive_indoor_rh=true` throughout:

| Model | Mode | T_room | feels_like_c |
|---|---|---|---|
| lumped | sealed | 47.61°C | 49.22°C |
| lumped | ventilated | 47.26°C | 48.85°C |
| wall_fd | sealed | 32.87°C | 33.64°C |
| wall_fd | ventilated | 37.72°C | 38.76°C |

**~15.6°C gap between the two models' sealed-room result, on this
project's own reference real heatwave event** — same root cause as the
Pekan case above (lumped's unclamped sol-air chase vs. wall_fd's real
decrement-factor damping), just quantified on the specific event this
project already treats as its indoor-heat-danger anchor. Also notable:
`wall_fd` shows ventilated *hotter* than sealed here (38.76°C vs.
33.64°C) — inverted from lumped's ordering, but not a bug: real,
previously-documented direction-blind-infiltration behavior (see the
`infiltration_time_constant_hours` comment block) — at this exact peak
moment outdoor air (41.6°C) is hotter than wall_fd's own damped room
temperature, so infiltration pulls the room *up*, not down. Confirms
this project's existing "ventilation isn't always cooling" finding
generalizes to the FD model too, not just the lumped one.

**RESOLVED to a documented lean (2026-08-11), following the decrement-
factor correction above.** Which model's sealed figure is more
trustworthy for real heat-safety use (e.g. "was Hamamatsu's peak
genuinely 49°C-dangerous or 34°C-dangerous indoors, sealed, that day?")
was left open right after this A/B test — but the same-day decrement-
factor correction (see "FURTHER CORRECTION" above: wall_fd's physics now
verified to ~6-7% against the real CIBSE reference construction, not the
~12-14% believed at the time this A/B test was run) changes the balance.
**wall_fd now has the better-supported physics for this specific
scenario:** its decrement-factor damping is checked against a real
external reference and close; the lumped model's `worst_case_sealed_room`
behavior rests on an already-flagged guessed constant
(`wall_time_constant_hours`, 7-27h uncertainty range) with no
amplitude-damping mechanism at all, which is precisely the structural
gap root-caused above. This doesn't mean the lumped model is "wrong"
generally (the two agree closely outside the sealed-room case) — it
means: **when a caller specifically needs `worst_case_sealed_room` and
the two models disagree, prefer wall_fd's number.**

**PROMOTED FROM LEAN TO DEFAULT (2026-08-11, same day, user-confirmed).**
`use_wall_fd` now defaults to `true` when `worst_case_sealed_room=true`
and the caller doesn't explicitly set it (still `false` — the lumped
model — otherwise; `use_wall_fd=false` still opts back into the lumped
model even in the sealed-room case). This is a real, live default-output
change for that specific combination — flagged clearly since it's an
exception to this project's usual "opt-in only, existing callers see
zero behavior change" pattern for every other model addition
(`windchill`, `derive_indoor_rh`, and `wall_fd.lua`'s own initial wiring
earlier today). The justification: `worst_case_sealed_room` is
specifically the one scenario with real, evidenced, checked reasoning to
prefer wall_fd (see above) — not a general "wall_fd is better" claim.
`WALLFD_USED`'s warning text now distinguishes "defaulted, not explicitly
requested" from "explicitly requested" so a caller relying on the old
lumped-by-default sealed-room behavior can tell why their output
changed and how to opt back out.

---

## LIVE OPEN TASK #3 — WBGT indoor variant + wind-height adjustment

**Outdoor WBGT implemented (2026-08-12)** — `wbgt.lua`, wired into
`therefeel.lua`'s outdoor states via `params.compute_wbgt=true`. Faithful
port of Liljegren, Carter, Amos & Craig (2008), "Modeling the Wet Bulb
Globe Temperature Using Standard Meteorological Measurements" (J Occup
Environ Hyg 5(10):645-655), via its widely-used C reference port
(github.com/mdljts/wbgt) — extracted and cross-checked (2026-08-12)
against the primary paper and two other independent ports (R:
anacv/HeatStress, Cython: PyWBGT). No formula/constant disagreements
found among sources. Full physics spec (every helper function, constant,
and formula) is preserved in `wbgt.lua`'s own header/comments — this
section is the *scoping and decision* record, not a duplicate of the
physics.

**Why this was tractable in one session**: the research (delegated to a
subagent that read the full 913-line C reference source) found Tg and
Tnwb are **fully independent** 1D nonlinear solves — neither depends on
the other's output, both use the same trivial damped fixed-point
(successive-substitution, 90/10 damping) iteration scheme, not
Newton/bisection. No external solver library needed; Lua stdlib `math`
(`exp`, `log`, `sqrt`, `^`, `tan`, `cos`, `acos`, `abs`) covers
everything. The genuinely large parts of the original C file —
`solarposition()` (a ~230-line standalone ephemeris) and
`est_wind_speed()`/`stab_srdt()` (an EPA stability-class wind-height
adjustment, ~150+ lines) — were both scoped OUT (see below), leaving
~150-200 lines of straightforward, uncoupled scalar physics to port.

**Four real design decisions were made explicitly (not inferred) before
implementing**, since they shape the actual API surface:

1. **Scope: outdoor only (as of the original 2026-08-12 session — INDOOR
   NOW IMPLEMENTED, same day, follow-up session; see "Indoor WBGT:
   implemented" below for the full follow-up record).** Liljegren's own
   algorithm only ever computes
   the outdoor combination (`WBGT=0.1·Tair+0.2·Tg+0.7·Tnwb`) — there is
   no `solar==0` special case in the source. A commonly-cited indoor
   formula (`WBGT=0.7·Tnwb+0.3·Tg`) exists but is a **separate lineage**
   (ISO 7243), historically paired with a physically measured globe
   thermometer reading, not Liljegren's *modeled* Tg — and Tg's own solve
   assumes atmospheric/sky radiative exchange (`emis_atm`, ground albedo
   `ALB_SFC`) that doesn't straightforwardly hold indoors (no open sky, a
   room isn't atmosphere-radiating the way this Tg formula assumes).
   **Decision (user, 2026-08-12): outdoor only for now, indoor explicitly
   deferred as its own task rather than dropped or hand-waved in.**
   Next steps if picked up: (a) source ISO 7243's indoor formula
   properly (not from a secondary citation — same discipline as the
   CIBSE table-entry correction in task #2), (b) decide what to do about
   Tg without solar/sky-view — plausible options: reuse this project's
   existing indoor room-temperature model (`lagged_room_temp_c` /
   `wall_fd.lua`) as a stand-in mean-radiant-temperature proxy for Tg
   instead of solving Liljegren's own sky-radiative Tg balance at all, or
   find whether ISO 7243 has its own simpler indoor Tg estimation. Not
   scoped further than this.
2. **`pressure_hpa`: optional, defaults to 1013.25mb (sea-level standard
   atmosphere).** The model genuinely needs station pressure (air
   density/Reynolds number/diffusivity all depend on it) and this
   project had no pressure input anywhere before this. **Decision (user,
   2026-08-12): optional with a flagged standard-atmosphere default**,
   consistent with this project's existing guessed-constant-flagging
   discipline, rather than a hard-required new input that would burden
   every caller.
3. **Direct-beam fraction (`fdir`): uses this project's own real
   `direct_wm2`/`diffuse_wm2` split**, not Liljegren's own empirical
   `normsolar`-based estimator (his Eq. 13, an empirical exponential fit
   to a single global-solar clearness index — confirmed via primary-paper
   cross-check to be genuinely Liljegren's own equation, not borrowed
   from elsewhere, so there was no discrepancy to resolve here — the
   deviation is deliberate, not a disagreement). **Decision (user,
   2026-08-12): use the real split** — more accurate than the original
   algorithm's own estimator, given this project already has better
   input data (Open-Meteo's real direct/diffuse), same reasoning as
   `solar_gain.lua`'s identical deviation from pythermalcomfort's public
   API. Correspondingly, Liljegren's own clamp/rescale of the solar
   magnitude itself (`solar = normsolar*toasolar`, a QC step against a
   possibly-uncalibrated pyranometer reading) was also NOT ported — this
   project already trusts real measured/forecast irradiance elsewhere
   (see "Validation methodology" above) rather than re-bounding it
   against a theoretical clear-sky max.
4. **Wind reference height: originally deferred (2026-08-12), IMPLEMENTED
   the same day in a second follow-up session.** Liljegren's convective-
   coefficient formulas assume wind is measured at `REF_HEIGHT=2.0m`;
   `est_wind_speed()`/`stab_srdt()` (EPA-454/R-99-005's power-law wind-
   height adjustment, Sec 6.2.5, and stability classification, Sec 6.4.2
   — the "SRDT" method, Bowen, Dewart & Chen 1983) are now ported. Note
   this project's `wind_ms` is *also* separately treated as a ~10m-ish
   reference-height reading elsewhere (the unrelated `h_c`/SolarCal
   wind-speed conversion, via `wind_z_ref_m`/`U_AVE`) — the two height
   assumptions (WBGT's implicit 2m vs. SolarCal's `Z_ref≈2.64m`) are NOT
   reconciled or shared; they're independent approximations in
   independent subsystems, and this implementation deliberately gave the
   new WBGT-specific param a distinct name (`wbgt_wind_height_m`, not
   `wind_z_ref_m`) to keep it that way.

---

**Wind reference height: implemented (2026-08-12, second follow-up
session, same day as the indoor WBGT work above).** Full record:

**Primary-source verification** (matching this project's usual "read the
actual document" discipline — see the `h_c`/`Z_ref` and CIBSE
table-entry precedents): the EPA document itself, EPA-454/R-99-005
("Meteorological Monitoring Guidance for Regulatory Modeling
Applications," Feb 2000, US EPA OAQPS), was located at
`https://www.epa.gov/sites/default/files/2020-10/documents/mmgrma_0.pdf`
via WebSearch and fetched directly (its raw text stream needed
`pdftotext -layout`, not plain `pdftotext`, to preserve table column
alignment — plain extraction silently garbled the nighttime table's
columns into an unreadable run-on, which is why the first extraction
pass looked ambiguous before this was caught).

**Table 6-2 (power-law wind exponents, urban/rural × stability class
A-F)**: verified EXACT MATCH against the C reference port's values —
urban `{0.15,0.15,0.20,0.25,0.30,0.30}`, rural
`{0.07,0.07,0.10,0.15,0.35,0.55}`. No discrepancy.

**Table 6-7 (SRDT stability classification)**: daytime portion (20
cells, 5 wind-speed bins × 4 solar bins) verified EXACT MATCH against
the C port. **Nighttime portion: a real transcription bug found in the
C port.** EPA's actual table:

| Wind (m/s) | dT<0 | dT≥0 |
|---|---|---|
| <2.0 | E | F |
| 2.0–2.5 | **D** | **E** |
| ≥2.5 | D | D |

The widely-copied C reference port's `lsrdt` matrix gives `(E,F)` for
the 2.0–2.5 m/s row — identical to the `<2.0` row — instead of the
EPA-correct `(D,E)`. This is a genuine transcription error in the
popular secondary source, not a difference in interpretation or a
rounding artifact; `wbgt.lua` implements the EPA-correct table
(`SRDT_NIGHT`), not the C port's, with the discrepancy documented in
both the constant's own comment and the file header. Same "primary
source overrides a popular secondary copy" resolution as the CIBSE
Table 3.54 correction in task #2 above.

**Design decisions (user, 2026-08-12):**
1. **`wbgt_wind_height_m`: new optional param, defaults to 10m** (not
   2.0m/no-op) — matches this project's own documented assumption about
   `wind_ms` being "typically a higher (e.g. 10m) meteorological
   reading" elsewhere in CLAUDE.md, so existing callers get the
   adjustment applied by default using that assumption rather than
   silently skipping it. Explicitly a NEW, separately-named param from
   the unrelated `wind_z_ref_m` (SolarCal's `h_c` reference height) per
   the research's own warning not to conflate the two.
2. **`wbgt_dt_c`: new optional param, defaults to the near-neutral (dT<0)
   column** when omitted, rather than the more-stable dT≥0/inversion
   column — the less-extreme assumption when this project has no
   two-level temperature measurement to supply a real value (this
   project has never had one; genuinely new data need).
3. **`wbgt_urban`: new optional param, defaults to false/rural** — no
   strong argument either way for this project's typical use case, so
   this matches a generic open-country meteorological siting assumption.

**Implementation**: strict wind-speed substitution only, applied before
`tglobe_c`/`twb_c` in `M.wbgt_outdoor_c` — no other formula changes.
Reuses the same `cza` already passed in for the daytime/nighttime split;
no dependency on Liljegren's own `solarposition()` ephemeris (confirmed
by the original research pass: `stab_srdt`'s daytime/nighttime split
uses only `cza>0`, and its solar-magnitude bins use `direct_wm2+
diffuse_wm2`, not any of `solarposition()`'s other outputs). Verified
via `wbgt.lua` standalone (no-op at `wind_height_m=2.0` reproduces the
un-adjusted case exactly; default-vs-explicit-10m match exactly; night
`dt_c=nil` vs. explicit negative `dt_c` match exactly, confirming the
default; positive `dt_c` produces a different result, confirming the
sign actually matters; urban vs. rural diverge at a non-trivial
measurement height) and via `therefeel.lua`'s `compute()` (outdoor
wiring produces different values for default-vs-explicit-2m, confirming
the adjustment actually fires by default now; indoor/glasshouse calls
with any of the three new params correctly warn `WBGT_WRONG_STATE_
IGNORED` and don't affect the result).

---

**Indoor WBGT: implemented (2026-08-12, follow-up session).**
`WBGT_indoor = 0.7·Tnwb + 0.3·Tg` (no solar term), wired into both
indoor states via the same `params.compute_wbgt=true` flag used
outdoors. Full research/decision trail:

**Formula verification.** Confirmed via OSHA's Technical Manual (Section
III, Ch.4 — a live, directly-fetched primary US-government source) and
multiple mutually-consistent secondary sources (NIOSH Pub. 2016-106,
AIHA). HIGH confidence on the formula/coefficients; MEDIUM confidence on
the specific "ISO 7243" clause attribution — ISO 7243's own text
remains paywalled (PDF preview served only binary/image streams, same
problem as ISO 7726 below), so no source read attributed the formula to
ISO 7243 by clause number, only by "it's the international standard".

**Tg-from-Tr derivation.** No physical globe thermometer exists indoors,
so Tg is derived from an assumed mean radiant temperature (Tr) via the
standard globe heat-balance (Kelvin):
`t_r = [t_g^4 + (h_cg/(EMIS_GLOBE_STD*D_GLOBE_STD^0.4))*(t_g-t_a)]^(1/4)`
— general form from Teitelbaum, Chen, Meggers, Guo, Houchois, Pantelic &
Rysanek, "Globe thermometer free convection error potentials",
*Scientific Reports* 10:2652 (2020), Eq.1-2 (`D_GLOBE_STD=0.15m`,
`EMIS_GLOBE_STD=0.95`, the 150mm ISO 7726 standard globe — a different
globe than the outdoor solve's 2in/0.0508m `D_GLOBE`). The convective
coefficient `h_cg` uses `max(natural, forced)` (ISO 7726 practice, not
assumed-pure-natural-convection) from two real, peer-reviewed,
experimentally-validated correlations: d'Ambrosio Alfano, Dell'Isola,
Ficco, Palella & Riccio, "Small globes and pocket heat stress meters for
WBGT and PHS evaluations. A critical analysis under controlled
conditions", *Building and Environment* 226:109781 (2022), Eq.7
(`h_cg=0.52/D^0.5·|t_g-t_a|^0.475`, natural) and Eq.8
(`h_cg=1.05·v_a^0.455/D^1.12`, forced) — chosen specifically because
this paper's own controlled black-enclosure experiments show the older
ISO 7726/McIntyre coefficient underestimates radiative load by several
°C at low air velocity (exactly this project's typical indoor case),
while Eq.7/8 bring the mean error to near-zero across the paper's tested
conditions. The paper itself and the user provided the actual PDF
(institutional ScienceDirect access) after a research subagent flagged
it as the best available candidate — this is the same "read the actual
primary source, don't trust a secondary summary" discipline used
elsewhere in this project (the `Z_ref` back-solve, the CIBSE table-entry
correction).

**CONFIDENCE NOTE — the one real gap in this chain**: Eq.7/8 themselves
are HIGH confidence (peer-reviewed, experimentally validated, PDF read
directly). Substituting them into the Teitelbaum et al. general form
above is MEDIUM confidence — no single source was found stating this
exact combination. Two independent reasoning chains converged on it: (a)
this project's own inference from the two papers' matching physical
quantities (both are "convective coefficient for a globe thermometer",
same units, same role in the same class of heat-balance equation), and
(b) an independent derivation performed by Elsevier's own
literature-search AI assistant when asked to check ISO 7726 and this
author group's other papers for the explicit combined equation — it
arrived at the identical combined formula unprompted with the exact
combination described. Two independently-reasoned agreements are
corroborating, not equivalent to finding one source that states it
outright — flagged accordingly in `wbgt.lua`'s own header. ISO 7726
itself (which would presumably state this combination explicitly, since
it's the standard both papers build on) remains unreadable — same
binary-PDF-preview problem as ISO 7243.

**Design decisions (user, 2026-08-12):**
1. **Mean radiant temperature (Tr) source: "Both"** — defaults to the
   resolved indoor air temp (walls/furniture assumed in rough
   equilibrium, this project's usual worst-case-leaning default absent
   better data) AND accepts an optional override, `wbgt_indoor_tr_c`, for
   a caller with a real measured/modeled surface temperature — same
   shape as `solar_svv`/`wind_z_ref_m`.
2. **Tg derivation method: real formula, not the `Tg≈Tr` low-velocity
   approximation** originally proposed as a fallback — superseded once
   the d'Ambrosio Alfano et al. 2022 coefficients were found and
   confirmed via the PDF read + Elsevier-assistant cross-check above.
3. **Scope: both indoor states** (shaded_indoors AND direct_indoors),
   despite their different data shapes. shaded_indoors: Tr defaults to
   `params.temp_c`, air velocity = `wind_ms * indoor_wind_factor` (reuses
   the existing indoor wind-relief plumbing). direct_indoors: Tr defaults
   to the modeled `T_room` (lagged single-node or `wall_fd`, whichever
   the caller's `use_wall_fd` resolution picked), air velocity = 0.0
   (natural convection only — this state has no `wind_ms` input at all,
   by design, since it models a sealed/lagged room with no direct
   airflow parameter).

**Indoor natural wet bulb (Tnwb)**: reuses `wbgt.lua`'s existing
`twb_c()` with `rad=false` (plain psychrometric wet bulb, no radiative
term) rather than researching a new indoor-specific radiative wet-bulb
correction — `twb_c`'s existing `rad=true` path is built around outdoor
sky/ground-reflectance assumptions (`emis_atm`, `ALB_SFC`) that don't
apply indoors, and no ISO 7243 indoor-specific wet-bulb radiative
formula was found during this session's research. This is a real,
flagged simplification (indoor Tnwb ignores any radiant asymmetry the
wick itself would sense from a nearby heat source, say), not a
researched-and-rejected alternative.

**Not re-litigated from the original scoping**: `pressure_hpa` and the
fdir/wind-reference-height items above are unchanged — indoor WBGT reuses
the same `pressure_hpa` param (now valid for both outdoor and indoor)
and has no solar/fdir concept at all (no solar term in the indoor
formula).

**Verification performed**: no external reference dataset was available
in-session (unlike the Lu-Romps/Google-feels-like/CIBSE checkpoints
elsewhere in this file), so verification was limited to physical
plausibility checks against known WBGT behavior patterns, run directly
against `wbgt.lua`:
- hot/sunny (35°C, 50%RH, 2m/s wind, 800/100 W/m² direct/diffuse, high
  sun): `wbgt_c≈32.9°C` — in the real-world "extreme caution/black flag"
  WBGT range for these conditions, plausible.
- night (25°C, 70%RH, 1.5m/s, no solar): `wbgt_c≈21.9°C` — below Tair as
  expected (wet-bulb depression, no solar load), plausible.
- cool/overcast (15°C, 80%RH, 3m/s, low solar): `wbgt_c≈14.6°C` — close
  to Tair, plausible for cool/humid/low-solar conditions.
- hot/dry/windy (40°C, 20%RH, 5m/s, 900/50 W/m²): `wbgt_c≈29.8°C` — LOWER
  than the hot/sunny case above despite higher air temp, driven by much
  lower RH and higher wind (more evaporative cooling) — this is the
  correct qualitative WBGT behavior (humidity-dominated, not
  temperature-dominated) and a real sanity check that the humidity/wind
  terms are doing something, not just the solar/globe term.
**This is NOT equivalent to the Lu-Romps/CIBSE-style validation this
project otherwise insists on** (no real external WBGT reference reading
was matched against). If a real reference case becomes available (e.g. a
published WBGT worked example, or a real weather-station/OSHA calculator
comparison), re-run it against `wbgt_outdoor_c` and record the result
here — this task should not be considered fully validated until that
happens, only "physically sane and internally consistent."

**Indoor WBGT verification performed** (same caveat as above — physical
plausibility only, no external reference dataset): via `therefeel.lua`'s
`compute()`, not `wbgt.lua` standalone (so this exercises the real
per-state wiring, not just the formula in isolation):
- shaded_indoors (30°C, 60%RH, wind_ms=0.5 → indoor air velocity≈0.075
  m/s): `wbgt_c≈25.6°C` — below Tair as expected (wet-bulb depression,
  no solar/high-globe load), plausible.
- shaded_indoors, same inputs but `wbgt_indoor_tr_c=45` (hot
  surfaces/nearby radiant source): `wbgt_c≈30.1°C` — correctly higher
  than the 25.6°C default-Tr case, confirming the Tr override actually
  moves Tg/WBGT and isn't a no-op.
- direct_indoors, worst_case_sealed_room=true, RH=70%, a real-shaped 12h
  history: `feels_like_c≈59.4°C`, `wbgt_c≈30.9°C` — WBGT correctly much
  lower than the Lu-Romps heat-index-based `feels_like_c`, consistent
  with WBGT being a humidity/radiant-weighted metric rather than the
  same physics as `feels_like_c`; not a bug, a genuine difference in
  what the two numbers represent (documented at the top of `wbgt.lua`).
- glasshouse with `compute_wbgt=true` given: correctly ignored
  (`wbgt_c=nil`, `WBGT_WRONG_STATE_IGNORED` fires) — confirms the
  wrong-state check actually fires for glasshouse's early-return code
  path, not just the outdoor/indoor shared path (glasshouse returns
  before reaching the later shared warning block, so its own copy of
  these three warnings lives earlier in `compute()` — a real subtlety
  caught only by testing, not by reading the diff).

---

## SMALLER OPEN ITEM — ACH50-to-natural-ACH conversion

**RESOLVED and IMPLEMENTED (2026-08-11), scoped down from the original
plan.** User initially chose the full climate/height/shielding-dependent
N-table over a single default (a real AskUserQuestion decision, not
inferred). That table's actual primary sources — **ASHRAE Standard
136** (`AI = Ln·W`, a normalized-leakage term from a second standard,
ASHRAE 119, times a location-specific weather factor `W` from a
per-North-American-city table) and the **ASHRAE Handbook of
Fundamentals** — turned out to be genuinely inaccessible: two real LBL/
Sherman papers fetched directly (`curl`, no paywall) confirmed the
formula structure but not the table data; the actual ASHRAE 136 preview
PDF (ANSI webstore) got as far as the page *right before* Table 1 and
stopped there by the preview's own design; the full standard costs
real money the user reasonably declined to spend for one conversion
factor. Same "real standard exists, only reachable through paid
institutional access" pattern as CIBSE/AIJ earlier — genuinely
exhausted, not abandoned early.

**Fell back to the single-default `N=20`** — still a real, citable
value (Sherman, M. and Walker, I. (2012), "Philosophy and approaches
for airtightness requirements in the USA," LBNL-5713E — fetched
directly, confirms this exact "divide by 20" general-case rule of
thumb), not a from-scratch guess, just a documented simplification of
the real `Ln·W` method (flagged clearly in the code comment and here —
real N varies 9.8–29.4 by height/shielding/climate).

**Implemented:** `M.ach50_to_natural_ach(ach50, n)` (`therefeel.lua`).
New params `ach50`/`ach50_n`, valid in exactly two states — indoor
direct (non-shaded) and glasshouse sealed — a genuinely new
cross-cutting case unlike every other param in this codebase (all
others are valid in exactly one state), handled with its own dedicated
wrong-state check rather than reusing the existing single-state warning
groups. For indoor: converts to `custom_infiltration_tau_hours` via
`tau=1/ACH_natural`. For glasshouse: used directly as `glasshouse_ach`.
Explicit already-converted values win if both given (`ACH50_OVERRIDE`);
`ACH50_USED` always fires when actually applied, stating the `N` used
and that it's the simplified method. Verified all six real combinations
(indoor direct alone, indoor conflict, glasshouse sealed, glasshouse
vented ignored, outdoor ignored, indoor+shaded ignored) through
`compute()`, plus the actual `ipc_entry.lua` CLI path (matches exactly).

---

## PLANNED FOR v3 — variable audit against Windy.com (2026-08-12)

User went through Windy.com's full variable list checking for anything
this project might be missing. Recorded here rather than acted on
immediately, split by what's actually worth building vs. what's already
covered or genuinely out of scope.

**Real, worth implementing:**

1. **Snow ground albedo via `floor_reflectance`: DONE (2026-08-12).**
   `solar_gain.delta_mrt` already accepted a `floor_reflectance` param
   (default 0.2, generic urban/outdoor ground — see the Oke/sky-view-factor
   era of this session) but it was never threaded through `therefeel.lua`'s
   `compute()`. Fresh snow has albedo ~0.8–0.9 — a large, real
   difference in ground-reflected solar radiation that this project
   previously couldn't represent at all. **Design finalized (2026-08-12):
   no separate `precipitation_type` param/enum.** Only `snow` vs.
   everything else would functionally matter for a fixed-category
   mapping, which is over-scoped API surface for a binary decision —
   and even within "it's snowing," how much ground is actually covered
   (fresh powder vs. a wintry mix melting into slush) is a real,
   continuous judgment call this project has no way to make on a
   caller's behalf regardless of what category label a weather provider
   attaches. So: just `params.solar_floor_reflectance`, a direct numeric
   override, same shape as `solar_svv`/`wind_z_ref_m`/
   `h_c_turbulence_factor`, default 0.2 unchanged for existing callers —
   the caller decides the real value (full snow ≈0.8-0.9, partial/wintry
   mix somewhere lower, e.g. ~0.4-0.5) using their own knowledge of
   actual ground conditions, not a category string this project would
   have to translate. **Implemented 2026-08-12:** threaded through
   `M.solar_correction_c` → `M.outdoors_c` → `compute()` (all three
   outdoor call sites: plain, windchill-applicable, windchill-noop) as
   `params.solar_floor_reflectance`, outdoor-only, warns
   `SOLARGAIN_FLOORREFLECT_IGNORED` on indoor/glasshouse calls (same
   pattern as `solar_svv`/`wind_z_ref_m`). Verified end-to-end: at
   temp_c=0/direct_wm2=500/diffuse_wm2=150/sun-up conditions,
   `feels_like_c` moved 7.06°C (default 0.2) → 11.10°C (0.85, full
   snow) — the wiring has real effect, not just param plumbing.
2. **WBGT (Wet Bulb Globe Temperature) as a second output value: outdoor
   AND indoor variants both DONE (2026-08-12) — see LIVE OPEN TASK #3.**
   Not a physics improvement to `feels_like_c` (the underlying Lu-Romps
   vapor-pressure physics is already more direct/accurate than what
   WBGT uses internally) but a real, separate, standardized metric that
   OSHA/military/sports heat-safety guidelines specifically require by
   name — some of this project's civil-engineer-facing audience may
   need *that* number for compliance regardless of `feels_like_c`'s
   quality. Full scope research (`wbgt.lua`'s header + LIVE OPEN TASK #3
   have the details) found the real formula requires two independent,
   uncoupled damped-fixed-point energy-balance solves (natural wet bulb
   `Tnwb`, black globe `Tg`), faithfully ported from Liljegren et al.
   (2008) via its widely-cited C reference port, cross-checked against
   the primary paper and two other independent ports (R, Cython). Wired
   into `therefeel.lua`'s outdoor states via `params.compute_wbgt=true`,
   returning `wbgt_c` as a genuinely separate 5th return value (not
   folded into `feels_like_c`). Verified against physically-sensible
   test cases (hot/sunny, night, cool/overcast, hot/dry/windy — see LIVE
   OPEN TASK #3 for the actual numbers and reasoning about why they're
   plausible).

**Real, but a genuinely bigger undertaking — not scoped for a quick
session:**

3. **Rain's evaporative-cooling effect on skin: DONE (2026-08-12, fourth
   follow-up session) — see LIVE OPEN TASK #4.** Not a missing parameter,
   a missing *mechanism* — wet skin from rain cools via evaporation
   independent of sweat, and nothing in the model represented this before
   this session.
   Precipitation type (see item 1) doubles as the trigger signal for this
   mechanism (`rain_rate_mmh`).

   **Research record** (background for the implementation in LIVE OPEN
   TASK #4 below). Two real, peer-reviewed papers were found and
   read in full (PDFs supplied by the user via institutional access,
   same pattern as the indoor-WBGT citation chase), and are genuinely
   complementary rather than competing:

   - **Ji, Zhang, Ouyang, Cao & Tian (2026), "Hypothermia risk assessment
     for a mountain marathon in extreme weather using a simplified
     thermoregulation model," *International Journal of Thermal
     Sciences* 221:110471.** A cold-weather hypothermia model (built in
     response to the 2021 Baiyin Mountain Marathon disaster, 21 deaths)
     that treats rain-wetted skin as a mass-balance-driven coverage
     fraction: `drs/dt = (ṁ_rain − ṁ_evap)/(ρ_w·h_w·A)` (their Eq. 12),
     with convective heat transfer split `(1−rs)` dry-skin-to-air vs.
     `rs` wet-skin-to-rainwater (Eqs. 11, 13). This is a real, citable
     structural precedent for "how do you track skin wetness over time
     from rainfall rate vs. evaporation rate" — the piece missing from
     everything else found in this research thread. **Real gap found**:
     the paper never gives a numeric value, formula, or citation for
     `h_sw` (skin-rainwater convective coefficient) or `h_w` (rainwater
     film thickness) — both appear only as symbols, no parameter table
     beyond body-layer physical properties. The paper's own conclusion
     admits this directly: *"the model does not account for complex
     wetting dynamics or vapor resistance, so the model simulation
     results can only be regarded as a first-order approximation."*
     Also: this paper's heat loss is framed entirely as *convective* loss
     to cold rainwater (`T_w` near 0°C in their scenario) — no explicit
     *evaporative* flux term from the rain film exists in their main
     energy balance; `ṁ_evap` only governs how fast `rs` decays, not a
     heat-loss term itself. Consistent with their cold-weather framing
     (conduction into near-freezing rainwater dominates over
     evaporation there) but means this paper alone doesn't hand
     ThereFeel a hot-weather evaporative-enhancement term.

   - **Oh, Ooka, Nakano, Kikumoto, Ogawa & Choi (2020), "Development of
     physiological human model considering mist wettedness for
     mist-spraying environments," *Building and Environment*
     180:106706.** A genuinely on-point, experimentally-validated
     (65 human subjects, real skin-temperature measurements against
     modified 2-node/3-node Gagge-family models) precedent: mist
     droplets (~10μm) landing on skin are treated as an *additional*
     evaporative surface, `E_mist`, competing with sweat for skin area.
     **This closes the two real gaps left after the previous research
     round**:
     1. **Combination rule for two independent wetness sources,
        confirmed real** (previously only a plausible-but-uncited
        guess): their Eq. 34, `A_mist/A_D = (1−ω_sk)·ω_mist` — mist only
        wets the fraction of skin sweat hasn't already claimed. Expanded
        into total effective wetted area this is algebraically identical
        to `w_total = ω_sk + (1−ω_sk)·ω_mist`, i.e. exactly the
        "union of independent probabilities" form `1−(1−a)(1−b)`
        hypothesized (not cited) in the prior research round — now a
        real citation.
     2. **The Lewis-relation route confirmed from a primary peer-reviewed
        nomenclature table**, not just software: `LR = coefficient of
        Lewis relation (16.5 kPa⁻¹)`, used as `h_e = LR·h_c` inside
        `E_mist = η_mist·(1−ω_sk)·ω_mist·(p*−p_a)/(1/(f_clo·h_e))` (their
        Eqs. 9, 37-38) — the same `he=LR·hc` machinery hypothesized
        against `pythermalcomfort`'s source code in the prior round, now
        validated against real experimental skin-temperature data
        (errors of 0.52°C/0.56°C for the modified 2-node/3-node models).
     **New real finding, not previously known**: an `η_mist`
     ("effectiveness area factor") term for non-uniform wetting (their
     mist source sprayed from one side only), empirically calibrated by
     best-fit to skin-temperature decay: `η_mist ≈ 0.34–0.72` (2-node) /
     `0.32–0.64` (3-node) — a real, flagged, *tuned* constant (same
     category as this project's own `indoor_wind_factor`/
     `wall_time_constant_hours`), not derivable from first principles.
     Would NOT transfer as-is to rain (falls ~uniformly from above vs.
     side-sprayed mist) — a rain implementation would need its own
     default/assumption here, flagged as unvalidated for rain
     specifically. **Quantified magnitude** (useful plausibility
     reference): at `ω_mist≈0.25`, mist wettedness contributed 40.4%
     (2-node) / 37.9% (3-node) of total body heat loss — confirms this
     mechanism is not a minor correction when active.

   **How the two papers fit together (the actual synthesis, not yet
   implemented)**: Ji et al. supplies what Oh et al. lacks (a mass-
   balance ODE for how wetted fraction evolves from rainfall rate vs.
   evaporation rate — critical because rain's large drops/high mass flux
   behave differently from mist's near-total-evaporation micro-droplets:
   at high rainfall the skin saturates, `ω_rain→1`, and excess water
   simply runs off, capped by the evaporative ceiling `E_max`, not by how
   much rain falls). Oh et al. supplies what Ji et al. lacks (the actual
   evaporative-flux formula once wetted fraction is known, validated
   `LR·h_c` machinery, and the real combination rule with sweat-driven
   wettedness `ω_sk`). Candidate pipeline, NOT yet designed or
   implemented: rainfall rate → Ji-et-al-style mass balance → `ω_rain(t)`
   → Oh-et-al-style combination with `ω_sk` → Oh-et-al-style
   `LR·h_c`-based evaporative flux term, with rain's own `η_mist`-
   equivalent (coverage-uniformity factor) as the one remaining
   unvalidated free parameter. Architecturally, this project's own
   `heat_index_c` solve (`heatindex_extended.lua`) already has a formal
   "skin wetness at saturation" concept (Region V, in-code:
   `"sweat/skin vapor pressure saturation; evaporative cooling capacity
   exhausted"`) that a rain term would need to interact with — confirmed
   by direct read of the source, not inferred.

   **Still not resolved, genuinely open**: (a) rain droplet/rainwater
   temperature has no citable simplification anywhere found (no
   "≈wet-bulb" rule or similar) — Ji et al.'s own scenario just assumes
   cold rain ≈ air temp for their cold-weather case, not obviously
   applicable to warm-rain scenarios; (b) no real-world validation
   dataset exists for a rain-adjusted heat index the way this project
   validates other features (no Lu-Romps-style published test case, no
   Google-badge-style comparison); (c) whether/how this interacts with
   Lu-Romps' Region V/VI numerical sensitivity has not been checked; (d)
   the actual derivation (turning the above pipeline into a real formula
   ThereFeel could implement) has not been attempted — this remains
   scoping, not a plan.

**Checked and confirmed already-handled or genuinely out of scope —
recorded so this doesn't get re-litigated from scratch later:**

- **Haze, overcast, sandstorm/duststorm (irradiance effects), fog** —
  already implicitly captured. This project deliberately consumes real
  measured/forecast `direct_wm2`/`diffuse_wm2` (and `rh`) rather than
  deriving irradiance from clear-sky astronomical formulas — a hazy,
  overcast, dusty, or foggy report already comes with correctly
  attenuated real irradiance and humidity values. Nothing to add.
- **Dust mass, PM2.5** — same irradiance-attenuation logic as haze
  (already covered); their other role (air quality / respiratory
  health) is a genuinely different concern from thermal comfort, out
  of scope for a feels-like index, same reasoning as UV index below.
- **UV index** — different physiological concern entirely (erythemal/
  skin-damage risk, not thermal heat load); correlates with but isn't
  a heat-transfer input. Out of scope.
- **Freezing altitude** — an upper-atmosphere vertical-profile
  variable (aviation/ski/avalanche use); this project only consumes
  surface conditions at the actual location, no vertical extrapolation
  happens anywhere. Out of scope, except as a weaker alternative to
  precipitation type (item 1) if a provider doesn't report precip type
  directly.
- **Swell** — marine/oceanographic (wave height/period), unrelated to
  any input this model uses. Out of scope.
- **"Wind accumulation" (peak gust over an unspecified period, per
  Windy)** — same category as Open-Meteo's `wind_gusts_10m`, already
  covered by `h_c_turbulence_factor`'s fill-in-the-blank design (see
  the turbulence-intensity entry above). Not a new gap. Actually a
  *weaker* candidate for that purpose than Open-Meteo's own field,
  since Windy doesn't document its averaging period at all, and that
  exact ambiguity (gust/mean averaging-period pairing) was the specific
  blocker that stalled the earlier turbulence-intensity-from-gust-factor
  investigation.

**Also planned, after v3's actual features land (not before, to avoid
rewriting it once the API surface changes again):** real user-facing
documentation. Everything written so far (`CLAUDE.md`, this file,
`citations.md`) is authored *for* an AI assistant with full session
context, not for a civil engineer or developer picking this project up
cold — there's no plain README covering what this is, how to build it,
the CLI flag reference, or example invocations. Given this project's
actual stated audience (civil engineers, per the ACH50/WBGT/
worst-case-sealed-room work), that's a real gap, not just polish, but
it belongs after v3 specifically so it documents the real final API
surface once, not twice.

---

## LIVE OPEN TASK #4 — Rain evaporative cooling: implemented (2026-08-12, fourth follow-up session)

**Full pipeline implemented and wired in.** New file `rain_gain.lua`
(the physics), plus targeted additions to `heatindex_extended.lua`
(exposing the real solved surface temperature, `Tsurf`) and `wbgt.lua`
(exposing its existing latent-heat formula for reuse). Wired into
`therefeel.lua`'s `direct_outdoors` state only via the new
`params.rain_rate_mmh` (required to trigger), `params.
rain_effectiveness_factor` (optional, default 1.0), and `params.
rain_wind_terminal_velocity_ms` (optional override) — see `CLAUDE.md`'s
`RAINGAIN_*` warnings entry and `rain_gain.lua`'s own header for the
full citation trail (Ji et al. 2026 + Oh et al. 2020's two-paper
synthesis, plus the wind-driven-rain-incidence and terminal-velocity
research recorded above). This section is the *implementation* record —
what changed from the design plan and why, plus a real methodology bug
caught and fixed along the way.

**Scope decision confirmed during implementation**: `shaded_outdoors`
gets no rain term at all (assumed umbrella/shade blocks it) — same
"shade blocks it" treatment CLAUDE.md already documents for the direct
solar beam, not a partial weighting. This sidesteps needing wind
*direction* data (relative to the shade and body) this project doesn't
have, same limitation as SHARP being fixed at 0 for solar.

**Real code changes, small and targeted (not solver redesigns):**
- `heatindex_extended.lua`'s `find_eqvar` now also returns `Tsurf` (the
  body's outermost surface temperature in the solved state — bare skin
  `Ts` in regions I/IV/V/VI, clothing surface `Tf` in regions II/III,
  core temp `Tc_const` in region VI where skin has heated to core temp).
  Threaded up through `heatindex_kelvin`/`heatindex_c` as a 3rd return
  value. Purely additive — the original verbatim-ported solve logic is
  completely untouched.
- `wbgt.lua`'s existing (already-cited, Van Wylen & Sonntag) latent-heat
  formula, previously a local `evap()` helper, exposed as
  `M.evap_j_per_kg` for reuse — same precedent as `heatindex_extended.
  lua`'s `M.pvstar_c`.
- `therefeel.lua`'s `solar_correction_c` now also returns `h_c`/`h_r`
  (previously discarded internally) so rain's correction can reuse the
  same convective/radiative coefficients rather than recomputing them.

**A real methodology bug was found and fixed during implementation, not
just a units typo — worth recording so it isn't repeated.** The design
plan's own physical-consistency section had already flagged a *related*
risk (double-counting rain's and sweat's shared evaporative capacity,
addressed via the region V/VI gate below) but the actual bug was
different and more fundamental: the first implementation converted
rain's evaporative flux (`E_rain`, routinely hundreds of W/m² — a real,
plausible magnitude for maximum evaporative capacity under wind, not
itself wrong) into a feels-like temperature correction via
`ΔT=-E_rain/(h_c+h_r)`, by loose analogy to `solar_correction_c`'s
`(1-A)*dmrt` pattern. This produced physically absurd results verified
directly (41.6°C dropping to 15.9°C for 10mm/h rain — a ~26°C swing).
Root cause: `solar_correction_c` does NOT actually do a flux/coefficient
division — it converts ERF (a flux) into ΔMRT (a real temperature
quantity) via the *nonlinear* Stefan-Boltzmann relation first, and only
*then* applies a *linear* mixing weight `(1-A)`. The rain implementation
skipped the equivalent nonlinear step and applied only the linear one
directly to a raw flux, which is only a valid approximation for small
fluxes relative to the system's heat balance — evaporative flux
routinely isn't small in this sense. **User's framing, verbatim, is the
right lesson for future work on this project**: "I just asked to copy
the idea, not the algorithm verbatim... both comes from sky but
different kind of cast" — i.e. reuse the *pattern* (convert a flux into
a real, bounded physical quantity via already-trusted physics, then
mix), not the literal formula, since different physical mechanisms need
different real-physics translations.

**The fix**: rain's evaporative flux doesn't have a radiative-temperature
analog to borrow, but it DOES compete for the same vapor-pressure-deficit
resource that relative humidity already governs in the base Lu-Romps
model. So `rain_adjusted_rh` (the actual implemented function, replacing
the originally-planned `rain_correction_c`) converts `E_rain` into an
equivalent DROP IN AMBIENT VAPOR PRESSURE, then calls the completely
unmodified `heat_index_c` a second time at that adjusted humidity — the
same "adjust an input, trust the already-validated solver" pattern this
project already uses for `derive_indoor_rh`. Algebraically clean: since
`E_rain=eta*omega_rain*LR*h_c*(p_skin-p_a)`, dividing back out gives
`dPa_equiv=eta*omega_rain*(p_skin-p_a)` — exactly the fraction of the
*original* vapor-pressure headroom rain's evaporation is using. This is
inherently bounded (`eta*omega_rain<=1`, so `dPa_equiv<=p_skin-p_a`) —
effective ambient vapor pressure can never be pushed below "as dry as
the skin surface itself," structurally preventing the overshoot the
flux/coefficient approach produced. It also self-limits near Region
V/VI saturation without needing the discrete gate to do all the work:
`(p_skin-p_a)` itself shrinks toward zero as saturation is approached.

**Physical-consistency safeguard, as planned, resolved as region-gated
(not the fuller `omega_sk_effective` derivation)**: regions V/VI get
`rh` returned unchanged (no correction at all) — rain and sweat both
evaporate into the same finite atmosphere; letting rain's flux draw
down effective RH on top of an already-saturated base solve would still
risk double-counting that shared capacity even with the self-limiting
behavior above providing some protection. Confirmed via direct testing:
a hot+humid+rain case (38°C/90%RH/10mm/h) correctly lands in region VI
and fires `RAINGAIN_SATURATED_IGNORED` rather than silently applying an
unphysical correction.

**Verification performed** (via `therefeel.lua`'s `compute()`, the real
per-state wiring, not just the physics module standalone):
- 31.3°C/61%RH/3.7m/s wind + 10mm/h rain: 41.6°C → 35.8°C (5.8°C
  cooling) — a real, moderate, physically plausible magnitude (contrast
  with the ~26°C swing the buggy first version produced).
- 30mm/h rain gives the *same* result as 10mm/h — correctly saturates
  once `omega_rain` hits its ceiling (evaporation-capacity-limited, not
  rain-supply-limited; excess water simply runs off per Ji et al.'s own
  framing).
- Same 10mm/h rain at 10m/s wind (vs. 3.7m/s): 32.9°C, cooler than the
  lower-wind case — confirms the wind-driven incidence weighting has a
  real, correctly-signed effect.
- Very light rain (0.1mm/h): 41.1°C, barely different from the 41.6°C
  no-rain baseline — proportional response, not a step function.
- `shaded=true` with the same rain: bit-for-bit identical to no-rain —
  confirms the umbrella assumption is a true no-op, not a partial
  weighting.
- Baseline (no `rain_rate_mmh` at all): bit-for-bit identical to the
  pre-this-session value — zero behavior change for existing callers,
  including with `compute_wbgt=true` alongside it.
- `WINDCHILL_APPLIED` + `rain_rate_mmh` given: rain has no effect (wind
  chill doesn't produce a region/skin-temperature solve for rain to hook
  into), correctly warns `RAINGAIN_WINDCHILL_IGNORED` rather than
  silently doing nothing.
- `location=indoor` + `rain_rate_mmh`: correctly warns
  `RAINGAIN_WRONG_STATE_IGNORED`.
- CLI path (`ipc_entry.lua`) verified end-to-end with `-rain_rate_mmh`.
- `wall_fd_test.lua`: same pre-existing, unrelated `PASS=false` as
  every other session this year — confirmed no new regression.

**Genuinely still open, not resolved by this implementation:**
- Rain droplet/rainwater temperature (`rain_temp_c`, originally planned
  as a new param) was NOT actually added — the implemented formula
  doesn't need it (it works entirely in vapor-pressure-headroom terms
  via the skin/ambient temperatures already available, not the rain
  water's own temperature). If a future refinement needs the rain
  water's actual temperature specifically (e.g. a more literal Ji-et-
  al-style convective term), this remains unsourced — no citable
  simplification was found anywhere in this research thread.
- `Tsurf_c` used for `E_rain`'s inputs is the TRUE (pre-rain) solved
  surface temperature, not re-solved self-consistently at the rain-
  adjusted equilibrium — a flagged, simpler approximation, not a full
  fixed-point solve.
- No real-world validation dataset exists for a rain-adjusted feels-like
  temperature the way this project validates other features (no
  Lu-Romps-style published test case, no weather-agency badge to compare
  against) — validation here is limited to the physical-plausibility
  checks above, same caveat as WBGT and the wind-height adjustment.
- The `A_H`/`A_v` cylinder body-geometry constants (`r≈0.16m`,
  `h≈1.7m`) are a flagged, fixed approximation, not derived from this
  project's own DuBois-reference-body physics (a different quantity,
  per the original design plan's own note).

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
