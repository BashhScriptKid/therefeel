# ThereFeel — Citations and Sources

This document lists every external source (paper, standard, dataset, or
software) that this project's formulas, constants, or validation checks
are actually derived from or checked against. Organized by the component
of the model each source supports. Where a source was found via web
search and the primary document could not be directly verified in full
(e.g. paywalled standards), this is noted explicitly rather than
presented as a direct citation of the primary text.

---

## Base thermoregulatory model

**Steadman, R. G. (1979).** "The assessment of sultriness. Part I: A
temperature-humidity index based on human physiology and clothing
science." *Journal of Applied Meteorology*, 18(7), 861–873.

- Original physiological heat-balance model. Defines the "walking
  person," fixed metabolic rate (180 W/m²), clothing assumptions, and
  the apparent-temperature scale later extended by Rothfusz and by Lu &
  Romps. Primary text not directly accessed in full during this
  project (behind standard academic paywalls); characterized via NWS's
  own technical summary of the paper and via Lu & Romps (2022), which
  builds directly on it and republishes its governing equations.

**Steadman, R. G. (1979).** "The assessment of sultriness. Part II:
Effects of wind, extra radiation and barometric pressure on apparent
temperature." *Journal of Applied Meteorology*, 18(7), 874–885.

- Extension of Part I to include wind and radiation effects — the
  direct precedent for this project's outdoor shaded/direct states.
  Not directly implemented from; NWS did not adopt this extension
  operationally, and this project's solar-correction term was built
  independently rather than as a port of this specific paper (see
  Section 5 of the technical report re: this being a known limitation).

**Rothfusz, L. P. (1990).** "The heat index equation (or, more than you
ever wanted to know about heat index)." NWS Technical Attachment
SR 90-23, National Weather Service Southern Region Headquarters, Fort
Worth, TX.

- Source of the 9-term biquadratic regression ("Rothfusz regression")
  used by the US NWS's operational heat index. Used in this project
  only as a comparison baseline (Section 4.1 of the technical report,
  demonstrating its divergence at high temperature) — not used as a
  production formula in the final model.

**Lu, Y.-C., and Romps, D. M. (2022).** "Extending the Heat Index."
*Journal of Applied Meteorology and Climatology*, 61(10), 1367–1383.
https://doi.org/10.1175/JAMC-D-22-0021.1

- **Primary source for this project's base heat index calculation.**
  Solves Steadman's (1979) model directly via numerical root-finding
  rather than approximating it, valid across the full physiological
  range rather than a fitted subrange. Reference implementation
  (`heatindex.py`, v1.1) obtained directly from the authors' published
  site: `https://romps.org/papers/pubdata/2020/heatindex/heatindex.py`.
  This project's `heatindex_extended.lua` is a faithful line-for-line
  port of that reference implementation, validated against the same
  file's published test cases (`test.R`) to ~1e-9–1e-12 relative error.

**Lu, Y.-C., Romps, D. M., et al. (2025 successor package).** "heatindex"
— a newer, faster/simpler-formula successor implementation, noted as
existing (via package registry search) but not used in this project;
the 2022 root-finding implementation was used instead since its
reference test cases were directly available and verified.

**DuBois, D., and DuBois, E. F. (1916).** "A formula to estimate the
approximate surface area if height and weight be known." *Archives of
Internal Medicine*, 17(6), 863–871.

- Source of the body-surface-area formula used internally by the
  Lu-Romps implementation (`Askin = 0.202 × M^0.425 × H^0.725`). Not
  independently re-verified in this project; inherited as-is from the
  ported reference implementation.

**Fryar, C. D., Kruszan-Moran, D., Gu, Q., and Ogden, C. L. (2018).**
"Mean Body Weight, Height, Waist Circumference, and Body Mass Index
Among Adults: United States, 1999–2000 Through 2015–2016." National
Health Statistics Reports, no. 122. National Center for Health
Statistics.

- Source of the fixed reference body (83.6 kg, 1.69 m) used in the
  Lu-Romps reference implementation and, by inheritance, this project.
  Explicitly noted as a US-average figure, not personalized — flagged
  as a limitation in the technical report.

**Gagge, A. P. (1972)** — cited within the Lu-Romps reference
implementation as the source of the core specific heat capacity
constant (`cpc = 3492 J/kg/K`) used in Region VI's core-temperature-rise
calculation. Not independently verified; inherited from the ported
implementation's own inline citation.

**Romps, D. M. — public commentary** (as reported via contemporaneous
science journalism, e.g. National Geographic magazine coverage of the
2022 paper) characterizing the extended model's headline example
(100°F / 65% RH → 153°F extended vs. 136°F standard NWS) and the
"cliff-edge" physiological threshold behavior of the model. Used in
this project as an external validation checkpoint (Section 4.2 of the
technical report) and as color/explanation in conversational discussion
of why the model's outputs can look surprising relative to standard
heat index expectations.

## Cold-weather model (wind chill)

**National Weather Service / Joint Action Group for Temperature Indices
(JAG/TI) (2001).** Wind chill temperature index, adopted operationally
by the US NWS and Environment Canada in 2001.
`WC = 35.74 + 0.6215T − 35.75V^0.16 + 0.4275TV^0.16` (T in °F, V in mph).

- Standard public formula, not derived independently. Used verbatim in
  `M.wind_chill_c` (`therefeel.lua`), gated to its documented validity
  range (T<=10°C/50°F, wind>=1.34 m/s/3mph — `M.config.wind_chill_max_temp_c`
  /`wind_chill_min_wind_ms`) via the opt-in `params.windchill` flag.
  Cross-checked against a real AccuWeather RealFeel reading (-5°C
  actual, 13 km/h wind, RealFeel -9°C reported) during development: the
  formula predicted -10.1°C for the same conditions, within ~1°C of the
  proprietary commercial figure. Primary text not directly accessed;
  formula and validity bounds taken from the NWS's own public
  wind-chill documentation, which is the standard secondary citation
  for this formula (the JAG/TI report itself is not freely republished).

## Indoor relative humidity derivation

**Conservation of absolute vapor pressure** — standard psychrometric
identity, not a novel derivation: at constant absolute moisture content
(no venting/moisture source), `RH = Pv / pvstar(T)` means relative
humidity necessarily drops as dry-bulb temperature rises, since
`pvstar(T)` (saturation vapor pressure) increases sharply with
temperature. This is the same effect behind a sealed car interior
feeling drier than the humid air outside it once sun-heated.

- Implemented as `M.conserved_rh_percent` (`therefeel.lua`), reusing
  `heatindex_extended.lua`'s own `pvstar_c` (the Clausius-Clapeyron
  saturation vapor pressure function the Lu-Romps solver already uses
  internally) rather than introducing a second vapor-pressure formula.
  Opt-in via `params.derive_indoor_rh` for `direct_indoors` and
  `glasshouse`, the two states with a computed `T_room` distinct from
  outdoor ambient. Sanity-checked against a known HVAC rule of thumb
  (~2-3% RH drop per °C near room temperature — a 1°C rise at 50% RH
  gave 47.1%, in range) and shown to correct a real overstatement bug:
  one existing worked example (`real_indoor_now.lua`) was applying an
  unadjusted outdoor RH reading to a solar-heated `T_room`, which this
  derivation corrected from feels_like_c=61.8°C to 39.8°C for the same
  inputs.

## Solar geometry

**NOAA Global Monitoring Laboratory.** "Solar Calculator" methodology
document. https://gml.noaa.gov/grad/solcalc/solareqns.PDF

- Source of the equation-of-time and solar-declination formulas used in
  `solar_position.lua`. Standard, widely-used non-iterative
  approximation, accurate to ~0.01° for civil purposes.

## Wall / building heat transfer

**ASHRAE (American Society of Heating, Refrigerating and
Air-Conditioning Engineers).** *ASHRAE Handbook — Fundamentals*,
Chapter 15 (Fenestration) — source of the Solar Heat Gain Coefficient
(SHGC) methodology (`Q = A × SHGC × I`) used in `glasshouse.lua`.
Primary standard text not directly accessed (proprietary/paywalled);
methodology and typical SHGC/U-value figures sourced via published
secondary summaries and building-energy-modeling reference material
found via web search.

**Sol-air temperature concept** — standard building-physics/HVAC-load
concept (an equivalent outdoor air temperature producing the same wall
heat gain as actual irradiance plus convection). Widely documented in
HVAC engineering references; used in `therefeel.lua`'s
`sol_air_temp_c()`. Not attributed to a single primary paper; treated
as standard field knowledge, consistent with its presence across
multiple independent building-energy references found during search.

**Air infiltration heat loss formula**
(`Q = ρ × c_air × ACH × V × ΔT / 3600`) — standard building-physics
methodology for converting air-changes-per-hour into a heat-loss rate.
Found via general building-science search results describing standard
ACH-based load calculation; not attributed to one specific primary
source, treated as standard field methodology.

**ASABE (American Society of Agricultural and Biological Engineers)**
— source of the greenhouse ventilation sizing guidance (total vent area
15–20% of floor area) used to size vents in
`glasshouse_vented_equilibrium_temp_c()`. Specific standard document
number not confirmed; guidance figure sourced via secondary
greenhouse-design reference material found via web search.

**Stack-effect (buoyancy-driven natural ventilation) formula**
(`Q = Cd × A_eff × √(2gHΔT/T)`) — standard building-ventilation physics.
Found via general building-science search results on natural
ventilation design; not attributed to one specific primary source,
treated as standard field methodology. Discharge coefficient
(`Cd ≈ 0.6`) is a commonly cited typical value for simple openings.

**Real-world sealed-enclosure reference data (car cabin interiors)** —
used to sanity-check the glasshouse equilibrium formula's plausible
magnitude range. Sources: Arizona Burn Center published figures on
vehicle interior surface temperatures (dashboard 180–200°F, dark
upholstery 160–170°F); general reporting citing car cabin air
temperature rising up to ~40°C above ambient outdoor temperature under
direct sun with closed windows. Specific primary study/report titles
not fully confirmed beyond secondary reporting found via web search.

## Body-radiation-exposure modeling (RESOLVED 2026-08-10 — see HANDOFF.md task #1)

**ASHRAE Standard 55, Appendix C** ("Procedure for Calculating Comfort
Impact of Solar Gain on Occupants") — source of the projected area
factor (`f_p`) methodology, **implemented 2026-08-10** in
`solar_gain.lua`, replacing the old guessed `k_direct`/`k_diffuse`
constants. Primary standard text is paywalled; not directly accessed.
Referenced via Wikipedia's ASHRAE 55 summary and via academic papers
citing/using the `f_p` methodology (see below).

**Kubaha, K., Fiala, D., Toftum, J., and Taki, A. H. (2004).** "Human
projected area factors for detailed direct and diffuse solar radiation
analysis." *International Journal of Biometeorology*, 49(2), 113–129.

- Source of the finding that projected-area-factor models validated
  against real measured data outperform simpler cylinder approximations
  (cylinder model correlation r=0.74 vs. ellipsoid model r=0.85 against
  measured skin temperature, citing the Jendritzky 1990 cylinder
  formula for comparison). Used in this project to explicitly reject a
  proposed cylinder-body shortcut in favor of pursuing the
  ASHRAE/pythermalcomfort path instead. Primary text accessed only via
  abstract/excerpt found through web search, not read in full.

**`pythermalcomfort`** (open-source Python package, MIT-licensed,
`github.com/CenterForTheBuiltEnvironment/pythermalcomfort`) — implements
ASHRAE 55's SolarCal/PMV/SET methodology, including `f_p`, in accessible
open-source code. **Used twice in this project**: as the source for
`solar_gain.lua`'s `f_p` table (2026-08-10) and for
`solar_gain.clothing_surface_temp_c`'s Fanger/ISO 7730 iteration
(2026-08-11, fetched directly via `curl`/GitHub's raw-content API — see
the operative-temperature-weighting section above).

**Oke, T. R. (1981).** "Canyon geometry and the nocturnal urban heat
island: comparison of scale model and field observations." *Journal of
Climatology*, 1(3), 237–254.

- Source of `solar_gain.sky_view_factor(building_height_m,
  street_width_m)` (added 2026-08-11): the foundational urban-climate
  formula for sky view factor at street level, midblock, in a symmetric
  street canyon (`psi_sky = cos(atan(2H/W))`). Intended to give a real
  value for `delta_mrt`'s `f_svv` param instead of the unconditional
  `1.0` (fully open sky) default — confirmed a real, substantial gap
  (SVF ~0.45 at H/W=1, ~0.24 at H/W=2, ~0.16 at H/W=3 for real dense
  urban canyon geometries) that the project's `shaded` state doesn't
  cover, since `shaded` is a binary gate on the direct beam only while
  `f_svv` affects diffuse/reflected exposure independently. **Wired into
  `therefeel.lua`'s `compute()` (2026-08-11)** via `params.solar_svv`
  (direct override) or `params.building_height_m`/`params.street_width_m`
  (derived through this function) — see `CLAUDE.md`'s CLI contract
  section for the `SOLARGAIN_SVV_*` warning codes.

## Operative-temperature wind weighting (h_c and h_r both resolved — see HANDOFF.md)

**ASHRAE Handbook — Fundamentals, Chapter 9 ("Thermal Comfort").**
Primary source, accessed via `handbook.ashrae.org` (not paywalled at the
chapter-excerpt level reached). Source of:
- Eq. 8: operative temperature `t_o = (t̄r·h_r + t_a·h_c)/(h_c+h_r)`,
  i.e. `A = h_c/(h_c+h_r)` in this project's notation — real physical
  derivation, not curve-fit, replacing the old 3-bin `A` table in
  `solar_correction_c` (see `HANDOFF.md` task #1 follow-up).
- Table 6: convective heat transfer coefficient `h_c` as a function of
  air speed and posture (Seppänen et al. 1972 for the standing-person
  row; Mitchell 1974 for the seated row, not used — posture mismatch).
  **Not the `h_c` source actually implemented** — see Abouelhamd et al.
  below, chosen instead for its wider validated wind range. Kept here
  as the fallback/cross-check candidate.
- Eq. 35 (simplified form): radiative heat transfer coefficient
  `h_r = 4·ε·σ·(A_r/A_D)·T̄m³` — **this is the form actually implemented**
  (2026-08-11), not the stock indoor constant (`0.83 Btu/h·ft²·°F` ≈
  4.71 W/m²K) it was flagged-as-using earlier. `A_r/A_D` = 0.73
  (standing) / 0.70 (sitting) per Fanger (1970). `T̄m` needs `t_cl`
  (clothed surface temperature) — see the Fanger/ISO 7730 entry below
  for how that's now solved for.

**Abouelhamd, I. M. S., Kuga, K., and Ito, K. (2024).** "Convective heat
transfer and drag coefficients of human body in multiple crowd densities
and configurations in semi-outdoor scenarios." *Building and
Environment*, 265, 111983. doi:10.1016/j.buildenv.2024.111983.

- **`h_c` source actually implemented.** CFD study of a standing human
  in semi-outdoor conditions; single-human formula
  `h_c = 10.25·U_AVE^0.73 W/m²K`, validated across 20 wind velocities,
  0.71–14.23 m/s — covers this project's real outdoor wind data (unlike
  every other candidate found). `U_AVE` is a body-averaged wind speed
  (ground→1.8m) via a power-law profile `u=U_ref·(y/Z_ref)^0.27`
  (exponent from Meng & Hibi 1998, *J. Wind Engineering* (JAWE) 76,
  55–64 — a recognized urban-boundary-layer wind-tunnel benchmark).
  Accessed via a paywall-bypass reading-assistant tool (ScienceDirect),
  cross-checked with multiple targeted queries — not the primary PDF
  directly.
- **`Z_ref` is never stated in either the 2024 paper or (as far as
  queryable) the 1998 source it cites — and confidence in the earlier
  "assume 10m" inference is now downgraded (2026-08-11), not confirmed.**
  Checked AIJ's own formal wind-profile convention (AIJ Recommendations
  for Loads on Buildings) — the same organization whose terrain-category
  framework this α=0.27 exponent sits closest to (between category C's
  0.22 and D's 0.30). That convention does NOT reference 10m: it defines
  power-law profiles against a *gradient height* `Zg` of 300–550m
  depending on terrain category (`U(z)/U(Zg) = (z/Zg)^α`). If Meng &
  Hibi's wind-tunnel profile follows this building-code-style
  gradient-height convention rather than a simple 10m meteorological
  one, `Z_ref` could plausibly be ~450–500m, not 10m — a much larger,
  more consequential error in plugging Open-Meteo's 10m `wind_ms`
  directly into `h_c = 10.25·U_AVE^0.73` than previously stated. No
  source found resolves which convention Meng & Hibi's specific setup
  actually used. **Downgraded from "well-supported by convention" to
  "a real, unresolved two-way ambiguity."**

  **Further follow-up (2026-08-11, same day) via a second AI research
  tool (Gemini) — confidence in `Z_ref=10m` should skew lower still, not
  be replaced with a new number.** Independently corroborated (matched
  against a separate web search, not just trusted as stated): Meng &
  Hibi's *original* benchmark (also standardized as AIJ CFD Validation
  Case A) explicitly uses `Z_ref = H` (building height — 0.16m model /
  80m full-scale), with `U_ref` measured at building height, not 10m.
  This is a real, independently-checked fact, not an inference. A first
  research pass separately claimed Abouelhamd's group "defaults to
  Z_ref=10m" for domains without a tall building — pressed on this via a
  direct follow-up, the tool retracted it: no citable statement in the
  paper supports it, and it was inference dressed as fact. A second
  attempt tried to back-solve `Z_ref` from the paper's own worked
  example (`U_ref=1.0 → U_AVE=0.71` "at 0.8m"), arriving at `Z_ref≈2.65m`
  — explicitly concluding `Z_ref` is "definitely not 10m." **But the
  same response then self-contradicted**, restating the old 10m-based
  ratio (`U_AVE=0.4956·U_10m`) as its final practical recommendation
  despite just having disproven the number it depends on. The `2.65m`
  estimate itself is also shaky — built on an ambiguous secondhand
  phrase ("0.71 at 0.8m") from an earlier paywall-bypass tool's summary,
  not primary text, and the tool offered two different readings of that
  phrase giving two different `Z_ref` estimates (2.65m vs. 2.86m) that
  don't agree with each other.

  **Net effect: two independent lines of evidence (the AIJ gradient-height
  convention, and this back-solved estimate) both suggest `Z_ref` is
  well below 10m if it isn't ~10m at all — but neither produces a
  trustworthy replacement value.**

  **RESOLVED (2026-08-11), by reading the actual primary-source PDF
  directly.** Obtained the real paper (verified via `pdfinfo`: title
  "Convective heat transfer and drag coefficients of human body in
  multiple crowd densities and configurations in semi-outdoor scenarios,"
  Building and Environment 265 (2024) 111983, matching the target DOI
  exactly — not an AI intermediary's summary). `pdftotext`-extracted the
  real text around Eq. 3: `Z_ref` is stated only symbolically
  (`u=U_ref·(y/Z_ref)^0.27`), never assigned a numeric value anywhere in
  the paper — confirmed absent, not just unfound. The real text also
  confirms `h_c=10.25·U_AVE^0.73` takes `U_AVE` (body-averaged,
  ground-1.8m) as its input, not `U_ref` — a second, independent gap
  this project's code had, since `wind_ms` was being used directly as
  `U_AVE` with no conversion. Real worked example found in the primary
  text: `U_ref=1.0 m/s → U_AVE=0.71 m/s` (confirmed to exactly match the
  paper's own stated minimum of its 20-value tested velocity range,
  0.71-14.23 m/s, ruling out a transcription error). Back-solving the
  paper's own integration formula for `Z_ref` from this pair gives
  `Z_ref≈2.64m`. **Implemented**: `wind_ms` treated as `U_ref`,
  converted via `U_AVE=0.71·wind_ms` before the `h_c` formula —
  equivalent to `h_c≈7.98·wind_ms^0.73`, not the previous
  `10.25·wind_ms^0.73`. See `HANDOFF.md`'s "RESOLVED and IMPLEMENTED"
  entry for the full verification chain and its caveats (rests on one
  worked-example data point; assumes `wind_ms≈U_ref`). **Made
  overridable** via `params.wind_z_ref_m`/`solar_gain.wind_uave_ratio`
  (2026-08-11) since `Z_ref=2.64m` is a flagged approximation, not a
  settled fact — a caller with a better-known reference height/
  convention can supply it directly instead of inheriting the default.

**Mairiaux, P., Malchaire, J., and Candas, V. (1987).** "Prediction of
mean skin temperature in warm environments." *European Journal of
Applied Physiology*, 56, 686–692.

- Real published regression for mean skin temperature (`Ta` validity
  23–50°C, matches this project's outdoor range) — investigated as a
  `t_cl` proxy for the `h_r` formula above. **Not adopted**: its `Va`
  term is only valid 0.2–0.9 m/s, narrower than real project wind data.

**Mehnert, P., et al. (2000).** "Prediction of the average skin
temperature in warm and hot environments." *European Journal of Applied
Physiology*, 82, 52–60.

- Follow-up regression, wider `Va` validity (0.1–2 m/s) but requires
  `T_re` (core body/rectal temperature) — a dynamic physiological state
  this project has no way to estimate; fixing it at a resting-normal
  value would understate heat stress during sustained exposure,
  conflicting with this project's worst-case-leaning design. **Not
  adopted.**

**Fanger, P.O. (1970).** *Thermal Comfort: Analysis and Applications in
Environmental Engineering.* Danish Technical Press. (Original source of
the clothing-surface-temperature fixed-point iteration; standardized in
ISO 7730 and ASHRAE 55.)

- **This is what actually resolved `h_r`, RESOLVED and IMPLEMENTED
  2026-08-11** — a fundamentally different category from Mairiaux/Mehnert
  above: a *steady-state* algebraic iteration for `t_cl`, not a dynamic
  skin-temperature regression, so no core-body-temperature state is
  needed at all. Sourced via `pythermalcomfort`'s real implementation
  (`pythermalcomfort/models/_pmv_ppd_optimized.py`, MIT-licensed,
  `github.com/CenterForTheBuiltEnvironment/pythermalcomfort` — the same
  already-trusted source used for `solar_gain.lua`'s `f_p` table),
  fetched directly via `curl`/GitHub's raw-content API (working around a
  stale `src/`-prefixed path via `git/trees` API discovery) since
  earlier `WebFetch` attempts at the docs page didn't surface the actual
  equations. Ported to `solar_gain.clothing_surface_temp_c`, cross-
  validated against an independent pure-Python reimplementation of the
  same source (exact match to 4 decimal places, 4 test cases) and
  against the well-known ASHRAE textbook near-neutral reference case
  (25°C/25°C/0.1m/s/1.2met/0.5clo → `t_cl=30.16°C`). Needs `met` (W/m²)
  and `clo` — this project uses the same `70 W/m²`/`0.36 clo` values
  already resolved earlier in the wind-`h_c` investigation (ASHRAE 55
  "standing, relaxed" / "walking shorts, short-sleeve shirt"), no new
  constants introduced. See `HANDOFF.md`'s "RESOLVED and IMPLEMENTED"
  entry for the full chain.

**EN 1991-1-4:2005 (Eurocode 1: Actions on structures — Wind actions).**

- Source of Equation (4.8), `qp/qm = 1+7·Iv(z)` (peak factor 3.5) —
  investigated 2026-08-11 as a way to estimate turbulence intensity from
  Open-Meteo's `wind_gusts_10m`/`wind_speed_10m` fields (see
  `HANDOFF.md`). This is a *pressure* ratio, not a velocity ratio — the
  wind-*speed* gust factor is `G_v=√(1+7·Iv)` (dynamic pressure scales
  with velocity squared), a distinction that initially produced an
  implausible sanity-check failure until corrected. Accessed only via
  secondary summaries, not the primary Eurocode text directly. Not
  actually implemented in code — the investigation concluded a real
  correction wasn't viable regardless (see `h_c_turbulence_factor`'s
  fill-in-the-blank resolution instead), so this citation documents the
  reasoning trail, not a shipped formula.

## ACH50-to-natural-ACH conversion (resolved, scoped-down — see HANDOFF.md)

**Sherman, M., and Walker, I. (2012).** "Philosophy and approaches for
airtightness requirements in the USA." LBNL-5713E, *Proceedings of the
International Airtightness Workshop*, Brussels, Belgium.

- Source of `M.ach50_to_natural_ach`'s default `N=20` (2026-08-11) —
  fetched directly via `curl` (freely hosted, `eta-publications.lbl.gov`,
  no paywall). States the classic "divide by 20" general-case rule of
  thumb (`ACH_natural = ACH50/20`) as the historical starting point for
  blower-door-based infiltration estimation, before the more
  sophisticated LBL and ASHRAE models were developed. Real N varies
  9.8–29.4 by building height, local wind shielding, and climate zone —
  this flat default is a documented simplification, not the precise
  method.

**ANSI/ASHRAE Standard 136-1993 (RA 2006).** "A Method of Determining
Air Change Rates in Detached Dwellings." Cognizant TC 4.03, Ventilation
Requirements and Infiltration.

- The real, precise method this project's `N=20` default simplifies:
  `AI = Ln·W`, where `Ln` is normalized leakage (from ANSI/ASHRAE 119,
  itself derived from ACH50, building height, and floor area) and `W`
  is a location-specific weather factor from Table 1 (per North
  American city). Accessed only as far as ANSI's own 2-page preview
  (`webstore.ansi.org`) — confirms the formula structure and
  definitions, but the preview stops at the exact page boundary before
  Table 1's actual weather-factor data. Full standard is commercially
  sold (~USD 32 at time of checking), declined as disproportionate for
  a single conversion factor. **ANSI/ASHRAE Standard 119** (normalized
  leakage `Ln`, referenced by 136 above) has the same access status —
  not independently checked further given 136 itself was already the
  blocker.

## Numerical methods (wall finite-difference model, open task)

**Explicit finite-difference method for 1D transient heat conduction**
— standard numerical-methods textbook treatment (e.g. Incropera, F. P.,
and DeWitt, D. P., *Fundamentals of Heat and Mass Transfer* — cited as
the standard reference for this exact method, not independently
verified against a specific edition/page in this project). Used as the
basis for `wall_fd.lua`'s layer-stepping logic and its stability
criterion (Fourier number ≤ 0.5 for an explicit interior-node scheme).
This module is a straightforward implementation of a textbook numerical
method, not a novel derivation; its current known bug (Section 6 of the
technical report / `HANDOFF.md` live task #2) is in the model's
room-air coupling logic, not in this underlying numerical method.

**CIBSE Guide A: Environmental Design** (CIBSE, ~2003/2005 edition —
local copy obtained 2026-08-11, primary source, not paywalled once
accessed). Source of:
- The reference decrement-factor/lag target used to validate
  `wall_fd.lua`'s periodic-steady-state response (originally cited via
  secondary web summaries as "Table 3.49, 220mm brick: f=0.42, lag=7.4h"
  — the primary text's own worked example, Appendix 3.A6 "Example 3.11,"
  gives a related but distinct case: `L=0.22m, ρ=1700, λ=0.84, c=800,
  Rsi=0.12, Rse=0.06 → U=2.3, f=0.53, lag=6.0h`).
- Appendix 3.A6's full matrix-method formula (Eqs. 3.66–3.91) for
  admittance/decrement-factor/surface-factor, the same method Stephenson
  (1957) originates and CIBSE's own tables trace back to. **Reproducing
  this exact worked example by hand (2026-08-11) surfaced a real bug in
  this project's earlier scratch derivation of the same formula**: Eq.
  3.71's `p = √(π·L²·ρc/86400·λ)` requires a square root that was
  missing from the earlier (uncommitted, scratch-only) calculation,
  which silently overestimated `p` by ~1.7x and collapsed the computed
  decrement factor to roughly a third of the correct value. This was the
  actual root cause of the previously-documented "no homogeneous
  material can jointly satisfy CIBSE's targets" conclusion in
  `HANDOFF.md` task #2 — now retracted; see `HANDOFF.md`'s "MAJOR
  CORRECTION (2026-08-11)" entry for the corrected numbers and what they
  change.
- **Table 3.54, entry 3(a), "220mm solid brick, 13mm dense plaster"** —
  the actual real-construction reference table entry (not a secondary
  summary): `U=2.14, Y=4.25, f=0.51, lag=6.2h`. This, not the earlier
  `f=0.42, lag=7.4h` figure, is the correct comparison target for this
  project's homogeneous-slab model — against it, this project's own
  calculation is only ~6-7% off, not ~12-14%. The earlier wrong figure
  most likely came from conflating this row with the very next one,
  3(b) "220mm solid brick, 50mm airspace, 12mm plasterboard"
  (`f=0.39, lag=7.1h`) — a structurally different, cavity-with-plasterboard
  construction. See `HANDOFF.md`'s "FURTHER CORRECTION (2026-08-11)".
- **Appendix 3.A7's admittance-calculation material table** — brick
  entry (source code "D", DOE-2 Program, USA): `k=0.72, ρ=1920, c=840`.
  Cross-checked against this project's own brick material
  (`k=0.8, ρ=1900, c=840`, `wall_fd.lua`) — close enough (~11% on `k`,
  ~1% on `ρ`, exact on `c`) that material-property choice isn't a
  meaningful source of the (now much smaller) residual gap.

## Weather data source

**Open-Meteo** (`https://api.open-meteo.com`) — free, no-API-key-required
weather data API, used as the source of all real (non-synthetic)
temperature, humidity, wind, and solar radiation data used in this
project's validation testing. All real-world numeric test cases cited
in the technical report's Section 4 were sourced from this API,
retrieved by the user directly (via `curl`) and provided to the model
for computation, due to this project's development sandbox not having
direct network access to the API.

## Real-world event data (validation context)

**CNN, Wikipedia (crowd-sourced, citing Met Office/national services),
UK Met Office public statements, Metcheck.** Various 2026 news/reference
sources on the May–July 2026 European and UK heatwaves, used to source
real reported temperature/humidity figures and public-health impact
data (death toll estimates, official warnings) for the UK heatwave
validation discussion in Section 4.4 of the technical report. Individual
article URLs not preserved in this document; retrievable via the
original web-search tool calls made during the project if needed.

**Reporting on Japan's 2026 summer heat events** (kokushobi
classification, heatstroke hospitalization/death statistics, indoor
death proportion) — originally sourced via web search without a
preserved specific outlet/article. Replaced 2026-08-10 with a concrete,
reproducible reference point: Hamamatsu, Japan tied the country's
all-time temperature record (41.1°C) on 2026-07-23, part of a reported
five-day streak of 40°C+ days (2026-07-21 through 2026-07-25) — real
event, multiple outlets (TechTimes, The Watchers, Japan Up Magazine).
Real hourly weather data for that day/location pulled directly from
Open-Meteo's historical archive API
(archive-api.open-meteo.com/v1/archive, no key needed, arbitrary
historical date ranges) rather than a news estimate — shows a 41.6°C
peak, consistent with the reported record. See handoff/HANDOFF.md's
validation-methodology section for the resulting real `direct_indoors`
check against this event.

## License references

**Mozilla Public License, Version 2.0.** https://www.mozilla.org/MPL/2.0/

- Chosen license for this project (per user decision during
  development). File-level copyleft: modifications to MPL-licensed
  files must be published; larger works incorporating those files
  under separate license terms are not required to be. Full license
  text not embedded in this project's files in this session; a
  standard file-header notice was added, and the full license text
  should be fetched from the canonical URL above before public
  release.

---

*Note on citation completeness: several sources above (ASHRAE
Fundamentals, ASABE ventilation guidance, sol-air temperature, air
infiltration formula, stack-effect ventilation, car-cabin reference
data) were sourced via general web search rather than direct access to
a single identifiable primary document, and are marked as such rather
than presented with false precision. Anyone building further on this
project and needing exact primary-source citations for these specific
items (e.g. for academic publication) should independently verify and
locate the precise primary references before relying on the citations
above as complete.*
