← [Back to index](README.md) | [← Previous: 04 — Library API](04-library-api.md)

# 05 — Physics & Citations

This page traces where every part of the model actually comes from. Full
detail (every constant, every source, with confidence levels and access
notes) lives in [`../../handoff/citations.md`](../../handoff/citations.md);
this page is the readable version.

## The base heat index

The foundation is **Steadman, R. G. (1979)**, "The assessment of
sultriness" (Parts I & II, *Journal of Applied Meteorology* 18(7)) — a
physiological heat-balance model of a reference "walking person" with
fixed metabolic rate and clothing assumptions. The US National Weather
Service's operational heat index (the "Rothfusz regression," a 9-term
biquadratic fit) approximates this model but diverges by up to 10°C
outside the temperature/humidity range it was fitted to — a real problem
for hot, humid climates that sit near or above that range.

**Lu, Y.-C. and Romps, D. M. (2022)**, "Extending the Heat Index,"
*Journal of Applied Meteorology and Climatology* 61(10):1367–1383
([DOI](https://doi.org/10.1175/JAMC-D-22-0021.1)), solves Steadman's
model directly via bisection root-finding across the full physiological
range instead of fitting a polynomial to it. `heatindex_extended.lua` is
a faithful port of the authors' own published reference implementation
(`heatindex.py`), matched against their own test cases to ~1e-9.

## Solar exposure

`direct_outdoors`'s solar correction is **ASHRAE Standard 55, Appendix
C** ("Procedure for Calculating Comfort Impact of Solar Gain on
Occupants") — a projected-area-factor (`f_p`) methodology that
determines what fraction of a standing or sitting person's body receives
direct-beam radiation as a function of the sun's position, converted to
an effective radiant temperature via a real Stefan-Boltzmann relation.
The standard text itself is paywalled; `solar_gain.lua`'s implementation
is sourced from the open-source
[`pythermalcomfort`](https://github.com/CenterForTheBuiltEnvironment/pythermalcomfort)
package, which implements the same standard in accessible code.
`solar_gain.sky_view_factor` (for the optional `-solar_svv`/street-canyon
flags) comes from **Oke, T. R. (1981)**, "Canyon geometry and the
nocturnal urban heat island," *Journal of Climatology* 1(3):237–254 — the
foundational urban-climate formula for how much sky a street-level
observer can actually see. Sun position itself (`solar_position.lua`)
uses NOAA's Global Monitoring Laboratory's standard solar-calculator
equations.

An earlier version of this project used guessed linear direct/diffuse
scaling constants instead of the real `f_p` methodology; replacing them
also fixed a real bug where, at low sun angles, a *shaded* person could
compute *hotter* than an unshaded one — physically backwards.

## Wind chill

`-windchill true` uses the public NWS wind chill formula directly,
within its documented validity range (`temp_c ≤ 10°C`, `wind_ms ≥ 1.34
m/s`) — outside that range it falls back to the heat index instead of
extrapolating a formula outside where it's been validated.

## Indoor thermal lag

The default indoor room-lag model is a first-order RC thermal circuit
driven by a 12-hour ambient/irradiance history, using the standard
building-physics "sol-air temperature" concept (an equivalent outdoor
temperature that would produce the same wall heat gain as actual
irradiance plus convection).

The opt-in alternative (`-use_wall_fd true`, and the default specifically
under `-worst_case_sealed_room true`) is a real multi-layer
finite-difference wall model. Its closed-form thermal-impedance solution
traces back to **Stephenson (1957)**, NRC Canada Division of Building
Research Report No. 132, "Periodic Heat Flow in Walls and Roofs" — the
actual matrix method that CIBSE's own published wall tables derive from,
verified in this project against a real CIBSE reference construction
(220mm solid brick + 13mm dense plaster: `f=0.51`, lag=6.2h) to within
~6-7%.

## Glasshouse

Sealed and vented glasshouse states both solve an equilibrium temperature
from **ASHRAE Handbook — Fundamentals**'s Solar Heat Gain Coefficient
(SHGC) methodology (`Q = A × SHGC × I`), the standard way HVAC/building
engineering represents how much solar energy actually enters through
glazing.

## Wet Bulb Globe Temperature

Outdoor WBGT is a faithful port of **Liljegren, J. C., Carter, R. A.,
Amos, D. E. and Craig, S. J. (2008)**, "Modeling the Wet Bulb Globe
Temperature Using Standard Meteorological Measurements," *Journal of
Occupational and Environmental Hygiene* 5(10):645–655 — two independent
1D nonlinear energy-balance solves (black-globe temperature and natural
wet-bulb temperature), each solved via damped fixed-point iteration.
Wind measured at a height other than Liljegren's assumed 2.0m reference
is corrected via **EPA-454/R-99-005** ("Meteorological Monitoring
Guidance for Regulatory Modeling Applications," Feb 2000), a real power-
law wind-height extrapolation plus stability classification — verified
directly against the actual EPA PDF, which surfaced and corrected a
transcription bug in a widely-copied secondary C port's nighttime
stability table.

Indoor WBGT is a genuinely separate lineage — `WBGT = 0.7·Tnwb + 0.3·Tg`
(OSHA-confirmed) — with the globe temperature derived from an assumed
mean radiant temperature via a real heat-balance from **d'Ambrosio
Alfano, F. R., Dell'Isola, M., Ficco, G., Palella, B. I. and Riccio, G.
(2022)**, "Small globes and pocket heat stress meters for WBGT and PHS
evaluations," *Building and Environment* 226:109781, since no physical
globe thermometer exists indoors to measure it directly.

WBGT is returned as a **separate** metric alongside `feels_like_c`, not
folded into it — the underlying Lu-Romps physics is already more direct,
but OSHA/military/sports heat-safety guidance requires this specific,
standardized number by name.

## Rain evaporative cooling

Rain wetting exposed skin adds an evaporative-cooling pathway independent
of sweat. This is a synthesis of two real papers plus a wind-incidence
correction, none of which alone covers a standing person in warm-weather
rain:

- **Ji, T., Zhang, Y., Ouyang, W., Cao, L. and Tian, X. (2026)**,
  "Hypothermia risk assessment for a mountain marathon in extreme
  weather using a simplified thermoregulation model," *International
  Journal of Thermal Sciences* 221:110471 — supplies the rain-wetted-
  fraction concept (a mass balance between rain arriving and water
  evaporating), used here at steady-state equilibrium.
- **Oh, W., Ooka, R., Nakano, J., Kikumoto, H., Ogawa, O. and Choi, W.
  (2020)**, "Development of physiological human model considering mist
  wettedness for mist-spraying environments," *Building and Environment*
  180:106706 — supplies the validated evaporative-flux formula (via the
  Lewis relation) and, critically, a real combination rule for two
  independent wetness sources (sweat and externally-applied water),
  experimentally confirmed against 65 human subjects' real skin-
  temperature measurements.
- **Wind-driven rain incidence** — how much of a nominal, rain-gauge
  vertical rainfall rate actually hits a standing person, given wind
  drives rain in at an angle — reuses a real, cross-validated result
  from two independent literatures landing on the same formula: the
  building-physics "driving rain index" tradition (**Lacy, R. E.
  (1965/1977)**, formalized as ISO 15927-3) and an independently-derived
  pedestrian kinematic result (**Ehrmann, S. and Blachowicz, T. (2011)**,
  "Walking or running in the rain — a simple derivation of a general
  solution," *European Journal of Physics* 32:355–361). Raindrop
  terminal velocity uses **Atlas, D., Srivastava, R. C. and Sekhon, R. S.
  (1973)**'s fit to **Gunn, R. and Kinzer, G. D. (1949)**'s real measured
  terminal velocities, fed by a representative drop diameter from
  **Marshall, J. S. and Palmer, W. M. (1948)**'s raindrop-size
  distribution.

A real methodology bug was caught and fixed while implementing this: an
early version converted rain's evaporative flux into a feels-like
correction the same way the solar correction converts radiant flux —
which produced physically absurd tens-of-degrees swings, since
evaporative flux routinely reaches magnitudes comparable to strong solar
irradiance and the two mechanisms don't share the same conversion
physics. The fix converts rain's extra evaporative flux into an
equivalent drop in ambient vapor pressure instead, then re-solves the
unmodified base heat index at that adjusted humidity — see
[06 — Validation & Limitations](06-validation-and-limitations.md) for
what that implies about confidence in this feature specifically.

Rain applies to `direct_outdoors` only — `shaded_outdoors` is treated as
fully sheltered by an assumed overhead umbrella, the same treatment the
solar correction already gives the direct beam.

---
**Next:** [06 — Validation & Limitations](06-validation-and-limitations.md)
— what's actually been checked against real data.
