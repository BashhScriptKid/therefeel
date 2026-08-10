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

## Body-radiation-exposure modeling (open task, not yet implemented)

**ASHRAE Standard 55, Appendix C** ("Procedure for Calculating Comfort
Impact of Solar Gain on Occupants") — source of the projected area
factor (`f_p`) methodology, identified as the correct path for deriving
this project's currently-unvalidated `k_direct`/`k_diffuse` constants.
Primary standard text is paywalled; not directly accessed. Referenced
via Wikipedia's ASHRAE 55 summary and via academic papers citing/using
the `f_p` methodology (see below). **Not yet implemented in this
project** — see `HANDOFF.md`.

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

**`pythermalcomfort`** (open-source Python package) — identified as
implementing ASHRAE 55's SolarCal/PMV/SET methodology, including `f_p`,
in accessible open-source code. Not yet inspected or used in this
project; identified as the recommended concrete next step in
`HANDOFF.md` for implementing the `f_p`-based solar correction properly.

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
