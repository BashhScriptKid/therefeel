Where every part of the model actually comes from. See [[Home]] for a
project overview. Full detail (every constant, confidence levels, access
notes) lives in `handoff/citations.md` in the main repository.

## Base heat index

**Steadman, R. G. (1979)**, "The assessment of sultriness" (Parts I &
II, *Journal of Applied Meteorology* 18(7)) is the original physiological
heat-balance model. The US NWS's operational heat index (the "Rothfusz
regression") approximates it but diverges by up to 10°C outside its
fitted range. **Lu, Y.-C. and Romps, D. M. (2022)**, "Extending the Heat
Index," *Journal of Applied Meteorology and Climatology* 61(10):1367–1383,
solves Steadman's model directly via bisection instead. ThereFeel's
`heatindex_extended.lua` is a faithful port of the authors' own published
reference implementation, matched to ~1e-9.

## Solar exposure

**ASHRAE Standard 55, Appendix C**'s projected-area-factor (`f_p`)
methodology, sourced via the open-source
[`pythermalcomfort`](https://github.com/CenterForTheBuiltEnvironment/pythermalcomfort)
package since the standard itself is paywalled. Sky-view-factor support
comes from **Oke, T. R. (1981)**, *Journal of Climatology* 1(3):237–254.
An earlier version used guessed linear scaling constants instead;
replacing them also fixed a bug where a shaded person could compute
hotter than an unshaded one at low sun angles.

## Wind chill

The public NWS formula, within its documented validity range
(`temp_c ≤ 10°C`, `wind_ms ≥ 1.34 m/s`).

## Indoor thermal lag

The default model is a first-order RC circuit using the standard
"sol-air temperature" building-physics concept. The opt-in
finite-difference alternative traces back to **Stephenson (1957)**, NRC
Canada Division of Building Research Report No. 132 — the actual matrix
method CIBSE's own wall tables derive from, verified against a real
CIBSE reference construction to within ~6-7%.

## Glasshouse

**ASHRAE Handbook — Fundamentals**'s Solar Heat Gain Coefficient (SHGC)
methodology.

## Wet Bulb Globe Temperature

Outdoor: **Liljegren, J. C. et al. (2008)**, *Journal of Occupational and
Environmental Hygiene* 5(10):645–655. Wind-height correction: **EPA-454/
R-99-005** (Feb 2000) — verified directly against the actual EPA PDF,
which surfaced a transcription bug in a widely-copied secondary port.
Indoor: **d'Ambrosio Alfano, F. R. et al. (2022)**, *Building and
Environment* 226:109781 — a separate lineage since no physical globe
thermometer exists indoors. Returned as a separate metric, not folded
into `feels_like_c`.

## Rain evaporative cooling

Synthesizes **Ji, T. et al. (2026)**, *International Journal of Thermal
Sciences* 221:110471 (a rain-wetted-fraction mass balance) with **Oh, W.
et al. (2020)**, *Building and Environment* 180:106706 (a validated
evaporative-flux formula and real combination rule for two independent
wetness sources, confirmed against 65 human subjects). Wind-driven rain
incidence reuses a cross-validated result from two independent
literatures — the building-physics "driving rain index" tradition
(**Lacy, R. E. 1965/1977**, formalized as ISO 15927-3) and an
independently-derived pedestrian kinematic result (**Ehrmann, S. and
Blachowicz, T. 2011**, *European Journal of Physics* 32:355–361) — landing
on the same formula. Terminal velocity uses **Atlas, D. et al. (1973)**'s
fit to **Gunn, R. and Kinzer, G. D. (1949)**'s measured data.

A real methodology bug was caught mid-implementation: an early version
converted rain's evaporative flux into a feels-like correction the same
way the solar correction converts radiant flux, producing physically
absurd tens-of-degrees swings. The fix converts rain's flux into an
equivalent drop in ambient vapor pressure instead, then re-solves the
unmodified base heat index at that adjusted humidity. See
[[Validation-and-Limitations]] for what that implies about confidence
here specifically.

**Related:** [[Architecture]] · [[Validation-and-Limitations]]
