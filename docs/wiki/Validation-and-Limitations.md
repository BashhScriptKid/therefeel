What's actually been checked against real external data vs. what's a
flagged guess. See [[Home]] for a project overview. The guiding rule:
every real bug in this project was caught by checking output against
real external references, never by code review alone.

## Checked against real external data

- Base heat index matched to Lu & Romps' own six published test cases to
  ~1e-9.
- `direct_outdoors` lands within ~1°C of Google Weather's feels-like
  badge for real Pekan, Malaysia conditions.
- `wall_fd.lua`'s decrement-factor physics matched against a real CIBSE
  reference construction to within ~6-7%.
- The EPA wind-height adjustment was verified against the actual EPA
  PDF, surfacing and fixing a transcription bug in a widely-copied
  secondary port.

## Explicitly flagged as a guess

`wall_time_constant_hours=8`, `wall_absorptivity=0.55`,
`infiltration_time_constant_hours=4`, `indoor_wind_factor=0.15` (indoor
thermal-lag tuning), the 80/20 solar direct/diffuse fallback split,
`solar_floor_reflectance`'s 0.2 default, and `rain_gain.lua`'s cylinder
body-geometry constants — all real, named approximations, overridable by
a caller with better data, not derived physics.

## Features with no external validation dataset

Some features have no published equivalent to compare against, checked
instead only by physical plausibility (a real but weaker bar):

- **WBGT** — no published worked example was available; checked against
  known qualitative behavior instead (e.g. hot/dry/windy correctly
  computing lower WBGT than hot/humid/calm despite higher air
  temperature).
- **Rain evaporative cooling** — no major weather-agency "feels like"
  product includes a rain term to compare against at all. Checked for
  sane magnitude and monotonic behavior instead: goes to zero as
  rainfall goes to zero, saturates at heavy rain, increases with wind
  speed, and is suppressed entirely in already-saturated conditions
  (Steadman regions V/VI) to avoid double-counting cooling capacity rain
  and sweat both draw from the same finite atmosphere.

## Known scope limitations

- **Wind direction** is never modeled (solar's SHARP angle and rain's
  incidence weighting both assume worst-case/always-facing orientation).
- **Turbulence intensity**'s effect on `h_c` is a documented gap with no
  self-contained correction formula — `-h_c_turbulence_factor` exists as
  a fill-in-the-blank for a caller who already has one.
- **ACH50-to-natural-ACH conversion** uses a single-default
  simplification (`N=20`) rather than the full climate/height/shielding
  method, after the fuller method's primary sources proved genuinely
  inaccessible without paid access.
- **Rain droplet temperature** has no citable simplification anywhere
  found — the implemented formula avoids needing it.

For the currently-maintained version of this list (this page is a
snapshot), see `CLAUDE.md`'s "Constants that are guesses, not settled"
section in the main repository, and `handoff/HANDOFF.md` for the full
decision history behind each one.

**Related:** [[Physics-and-Citations]] · [[Home]]
