← [Back to index](README.md) | [← Previous: 05 — Physics & Citations](05-physics-and-citations.md)

# 06 — Validation & Limitations

The guiding rule for this project: every real bug in it was caught by
checking output against real external references, never by code review
alone. This page is an honest accounting of what's been checked and what
hasn't — a formula being *cited* is not the same claim as a formula being
*validated*.

## What's been checked against real external data

- **The base heat index** is matched against Lu & Romps' own six
  published test cases to ~1e-9, plus their 100°F/65%RH → 153°F worked
  example.
- **`direct_outdoors`** lands within ~1°C of Google Weather's feels-like
  badge for real Pekan, Malaysia conditions — the project's standing
  real-world reference point, re-run after any change to the relevant
  model.
- **`wall_fd.lua`**'s decrement-factor physics is checked against a real
  CIBSE reference construction (220mm solid brick + 13mm dense plaster)
  to within ~6-7%.
- **The EPA wind-height adjustment** was verified against the actual EPA
  PDF directly, not just a widely-copied secondary port — which
  surfaced and fixed a real transcription bug in that port's nighttime
  stability table.

## What's explicitly flagged as a guess, not derived

A handful of constants are real, named approximations rather than
derived physics — flagged in-code and here rather than presented as
settled:

- `wall_time_constant_hours = 8`, `wall_absorptivity = 0.55`,
  `infiltration_time_constant_hours = 4`, `indoor_wind_factor = 0.15`
  (the lumped indoor thermal-lag model's tuning constants).
- The 80/20 direct/diffuse solar split, used only as a stand-in when a
  caller has combined shortwave irradiance but not the direct/diffuse
  breakdown separately.
- `solar_floor_reflectance`'s 0.2 default (generic urban/outdoor ground
  albedo) and `rain_gain.lua`'s cylinder body-geometry constants
  (`r≈0.16m`, `h≈1.7m`, an average-adult approximation) — both
  overridable by a caller with better data.

Two formulas that used to be on this list have since been replaced by
real derivations: the old guessed linear solar direct/diffuse weighting
(replaced by ASHRAE 55's real `f_p` methodology), and a 3-bin
wind-speed lookup table capped at 1.0 m/s (replaced by a continuous
operative-temperature formula, `A = h_c/(h_c+h_r)`, with `h_c` itself now
a real, wide-range-validated correlation).

## Features without an external validation dataset — physical plausibility only

Some features have no equivalent of the Lu-Romps test cases or the
Google-badge comparison to check against, because no such reference
exists publicly for them. These are validated only by internal physical
plausibility (does the output move the right direction and by a sane
magnitude as inputs change), which is a real but weaker bar than the
checks above:

- **WBGT** (both variants) — no published WBGT worked example or
  weather-station comparison was available; checked instead against
  known qualitative WBGT behavior (e.g. a hot/dry/windy case correctly
  computing *lower* WBGT than a hot/humid/calm case, despite higher air
  temperature — confirming the humidity/wind terms are actually doing
  something).
- **Rain evaporative cooling** — no major weather-agency "feels like"
  product includes a rain term at all to compare against (confirmed
  during research — not a gap this project is failing to find an answer
  to, an area nobody else has published a reference for either). Checked
  instead for sane magnitude and monotonic behavior: cooling effect goes
  to zero as rainfall goes to zero, saturates at heavy rain rather than
  growing unboundedly, increases with wind speed, and is suppressed
  entirely in already-saturated heat+humidity conditions (Steadman
  regions V/VI) rather than risking double-counting cooling capacity
  rain and sweat both draw from the same finite atmosphere.

## Known scope limitations

- **Wind direction** is never modeled — solar's "SHARP" angle and rain's
  wind-driven incidence both assume worst-case/always-facing
  orientation, since this project has no directional wind input and a
  real person's orientation changes constantly in practice anyway.
- **Turbulence intensity**'s effect on convective heat transfer
  (`h_c`) is a real, documented gap this project has no formula to
  correct itself — real pedestrian-wind literature shows ignoring it can
  underestimate `h_c` by 30-50%+, but the correction method found needs
  data (a turbulence length scale) with no realistic source for a
  general caller. `-h_c_turbulence_factor` exists as a fill-in-the-blank
  for a caller who already has the real correction.
- **ACH50-to-natural-ACH infiltration conversion** uses a documented
  single-default simplification (`N=20`, a real citable rule of thumb)
  rather than the full climate/height/shielding-dependent method, after
  the primary sources for the fuller method turned out to be genuinely
  inaccessible without paid institutional access.
- **Rain droplet/rainwater temperature** has no citable simplification
  anywhere in the literature found during research — the implemented
  formula works around this by not actually needing it (it operates in
  vapor-pressure-headroom terms using the skin/ambient temperatures
  already available).

The above is the complete list of flagged, undecided constants as of this
writing. For the *decision history* behind each one — what was tried,
what was rejected, and why — see
[`../../handoff/HANDOFF.md`](../../handoff/HANDOFF.md), which documents
the full reasoning trail (this page gives you the destination, that one
gives you the journey).

---
**Back to:** [README](README.md)
