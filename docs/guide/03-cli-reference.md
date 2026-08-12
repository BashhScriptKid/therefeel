← [Back to index](README.md) | [← Previous: 02 — Architecture](02-architecture.md)

# 03 — CLI Reference

All flags are `-name value` (single dash, space-separated). Booleans are
literal `true`/`false`. This page is the complete flag and warning-code
reference — everything the CLI accepts, grouped by what it's for.

## Required flags, by state

| State | Required |
|---|---|
| `outdoor` (either shading) | `-shaded`, `-temp_c`, `-rh`, `-wind_ms`, `-direct_wm2`, `-diffuse_wm2`, `-day_of_year`, `-hour_utc`, `-lat_deg`, `-lon_deg` |
| `indoor -shaded true` | `-temp_c`, `-rh`, `-wind_ms` |
| `indoor -shaded false` | `-rh`, plus either `-ambience-irr_hist` (real history, preferred) or `-hi_temp_c`/`-lo_temp_c` (fabricated fallback, plus `-day_of_year`/`-hour_utc`/`-lat_deg`/`-lon_deg`) |
| `glasshouse` | `-temp_c`, `-rh`, `-glasshouse_area_m2`, `-glasshouse_volume_m3`, `-direct_wm2` (or `-irradiance_wm2`), plus `-glasshouse_floor_area_m2`/`-glasshouse_vent_height_m` if `-glasshouse_vented true` |

Every flag below is optional — omitting it changes nothing from before
that feature existed. All defaults and applicable states are exactly as
implemented in `therefeel.lua`.

## Solar realism (`outdoor` only)

| Flag | Default | What it does |
|---|---|---|
| `-solar_asw` | `0.7` | Short-wave absorptivity (skin tone/clothing color — darker absorbs more). |
| `-solar_posture` | `standing` | `standing` or `sitting`; affects the `f_p` projected-area-factor table. |
| `-solar_svv` | `1.0` (open sky) | Sky view factor for diffuse/reflected solar, independent of `shaded`. |
| `-building_height_m` / `-street_width_m` | — | Alternative to `solar_svv`: real street-canyon geometry (Oke 1981), converted internally. Ignored if `solar_svv` is also given. |
| `-wind_z_ref_m` | `2.64m` | Reference height for the `h_c` wind-speed conversion (back-solved from Abouelhamd et al. 2024's worked example — see [05](05-physics-and-citations.md)). |
| `-h_c_turbulence_factor` | `1.0` (no correction) | Multiplies `h_c` directly — a fill-in-the-blank for a caller who already has a real turbulence correction (this project has no formula to derive it, see [06](06-validation-and-limitations.md)). |
| `-turbulence_intensity` / `-turbulence_length_scale_m` | — | Informational only — can't be turned into a correction without `h_c_turbulence_factor` also being supplied (warns `TURBULENCE_DATA_UNUSED` if given alone). |
| `-solar_floor_reflectance` | `0.2` | Ground albedo for the ground-reflected solar term. Fresh snow ≈0.8–0.9. |

## Cold weather (`outdoor` only)

| Flag | Default | What it does |
|---|---|---|
| `-windchill` | `false` | Use the public NWS wind chill formula instead of heat index, within its documented validity range (`temp_c≤10°C`, `wind_ms≥1.34m/s`). Falls back to heat index (warned) outside that range. |

## Wet Bulb Globe Temperature (`outdoor` or `indoor`)

| Flag | Default | What it does |
|---|---|---|
| `-compute_wbgt` | `false` | Also compute WBGT as a separate `wbgt_c` output field. Not valid on `glasshouse`. |
| `-pressure_hpa` | `1013.25` (sea-level standard) | Station pressure, feeds air-density/Reynolds-number terms. |
| `-wbgt_indoor_tr_c` | resolved indoor air temp | Indoor only: overrides the assumed mean radiant temperature used to derive indoor globe temperature. |
| `-wbgt_wind_height_m` | `10m` | Outdoor only: height `wind_ms` was measured at — feeds the EPA-454/R-99-005 power-law wind-height adjustment. |
| `-wbgt_dt_c` | near-neutral column | Outdoor only, nighttime-only: two-level vertical temperature difference, picks the EPA stability table's column. |
| `-wbgt_urban` | `false` (rural) | Outdoor only: terrain classification for the wind-height power-law exponent table. |

Can fail to converge for some inputs — check `warnings` for
`WBGT_NOCONVERGE` rather than assuming `wbgt_c` is always populated when
requested.

## Rain evaporative cooling (`direct_outdoors` only)

| Flag | Default | What it does |
|---|---|---|
| `-rain_rate_mmh` | — (the trigger) | Nominal (gauge, vertical) rainfall rate, mm/h. Omitted = no rain effect at all. |
| `-rain_effectiveness_factor` | `1.0` | Caller-suppliable correction for rain-catching-area effectiveness (flagged unvalidated-for-rain — see [06](06-validation-and-limitations.md)). |
| `-rain_wind_terminal_velocity_ms` | computed (Atlas et al. 1973 fit) | Overrides the computed raindrop terminal velocity. |

`shaded_outdoors` gets no rain term at all (an assumed umbrella blocks
it, warns `RAINGAIN_SHADED_IGNORED`). Suppressed in Steadman regions
V/VI (warns `RAINGAIN_SATURATED_IGNORED`) and when `WINDCHILL_APPLIED`
(warns `RAINGAIN_WINDCHILL_IGNORED`) — see
[05](05-physics-and-citations.md).

## Indoor thermal lag (`indoor -shaded false` only)

| Flag | Default | What it does |
|---|---|---|
| `-history` | — (preferred) | 12-entry `ambient:irradiance` history — see `-ambience-irr_hist` above. |
| `-hi_temp_c` / `-lo_temp_c` | — | Alternative to `-history`: day's forecast high/low, fabricates an approximate history. Requires `-day_of_year`/`-hour_utc`/`-lat_deg`/`-lon_deg` too. Always warns `WALLLAG_SYNTHETIC_HISTORY_USED`. |
| `-cloud_cover_percent` | `0` (clear sky) | Only with `-hi_temp_c`/`-lo_temp_c`: narrows the synthetic history's irradiance proxy. |
| `-worst_case_sealed_room` | `false` | Disables infiltration entirely, for a fully sealed room. |
| `-custom_alpha` | `0.55` (mid-tone paint) | Wall surface absorptivity override. |
| `-custom_tau_hours` | `8.0h` | Wall thermal time constant override (unvalidated guess within a derived 7–27h range). |
| `-custom_infiltration_tau_hours` | `4.0h` | Infiltration time constant override (unvalidated guess). No effect if `worst_case_sealed_room=true`. |
| `-ach50` | — | Real blower-door-test result (ACH at 50 Pa), converted via the LBL/Sherman divide-by-N rule. Alternative to `custom_infiltration_tau_hours`. |
| `-ach50_n` | `20` | Overrides the divide-by-N factor for `-ach50`. |
| `-use_wall_fd` | `true` if `worst_case_sealed_room=true`, else `false` | Use the multi-layer finite-difference wall model (Stephenson 1957) instead of the lumped single-node model. Always warns `WALLFD_USED`. |
| `-wall_fd_n_layers` | `16` | Spatial resolution for the finite-difference model. |
| `-wall_fd_thickness_m` | `0.23m` | Wall thickness for the finite-difference model. |
| `-wall_fd_concrete_fraction` / `-wall_fd_brick_fraction` | `0.15` / `0.85` | Material blend for the finite-difference model. |
| `-wall_fd_h_outside` / `-wall_fd_h_inside` | `20.0` / `8.0` W/m²K | Surface film coefficients for the finite-difference model. |
| `-derive_indoor_rh` | `false` | Treat `rh` as *outdoor* humidity and derive indoor RH via conservation of absolute vapor pressure (RH drops as the room heats above outdoor temp). |

`-ach50`/`-ach50_n`/`-derive_indoor_rh` also apply to `glasshouse`
(sealed variant) — see below.

## Glasshouse only

| Flag | Default | What it does |
|---|---|---|
| `-glasshouse_vented` | `false` (sealed, worst case) | `true` = passive stack-effect ventilation. |
| `-glasshouse_area_m2` | required | Total glazed envelope area. |
| `-glasshouse_volume_m3` | required | Interior air volume. |
| `-glasshouse_floor_area_m2` | required if vented | Floor area, for ASABE vent sizing. |
| `-glasshouse_vent_height_m` | required if vented | Inlet-outlet rise. |
| `-glasshouse_shgc` | module default | Solar Heat Gain Coefficient, 0–1. |
| `-glasshouse_U_value` | module default | Glazing U-value, W/m²K. |
| `-glasshouse_shading_factor` | `1.0` (no shading) | Down to ~0.3 for heavy shading. |
| `-glasshouse_ach` | `1.0` | Sealed variant only: air changes/hour. |
| `-forceEmitC` | `false` | Bypass the ≥60°C hazard guard and attempt `feels_like_c` anyway. May still fail outright if the solver has no defined physiological region at that temperature (falls back to `status=hazard`). |

## Output control

| Flag | Default | What it does |
|---|---|---|
| `-hide_warnings` | `false` | Any state/call — strips the human-readable message off each warning, keeping only its stable `CODE` token (e.g. `WALLFD_USED; WBGT_NOCONVERGE` instead of the full prose). `warnings=none` is unaffected either way, and the `warnings` key itself is still always present — this only shortens its content, never omits it. |

## Output fields

| Field | Meaning |
|---|---|
| `feels_like_c` | The result, °C. Empty on `status=hazard`. |
| `state` | Which of the six concrete states was computed. |
| `status` | `ok`, `hazard`, `forced`, or `error`. |
| `warnings` | Always present; `none` or a `;`-joined list of `CODE: message` entries. Always on stdout, never stderr. |
| `region`/`region_desc` | One of Steadman's six thermoregulatory regions from the base heat-index solve. Empty on hazard/error/forced-failure, or when `WINDCHILL_APPLIED` (wind chill doesn't come from the heat-index solver). |
| `wbgt_c` | A *separate* metric, only populated with `-compute_wbgt true` and a converged solve. |

Exit code is `0` for `ok`/`hazard`/`forced` (all valid model outcomes),
`1` for `error`.

## The complete warning-code list

Every warning is `CODE: message`, namespaced by subsystem.

<details>
<summary><strong>GH_* — glasshouse param-ignored/hazard warnings</strong></summary>

| Code | Meaning |
|---|---|
| `GH_SHADED_IGNORED` | `shaded` has no effect for glasshouse — use `glasshouse_shading_factor`. |
| `GH_HISTORY_IGNORED` | `history` is indoor-direct-only. |
| `GH_WORSTCASE_IGNORED` | `worst_case_sealed_room` has no effect — use `glasshouse_vented=false`. |
| `GH_CUSTOMALPHA_IGNORED` | `custom_alpha` has no effect — use `glasshouse_shgc`. |
| `GH_CUSTOMTAU_IGNORED` | `custom_tau_hours` has no effect — glazing has negligible thermal mass. |
| `GH_CUSTOMINFILTAU_IGNORED` | `custom_infiltration_tau_hours` has no effect — use `glasshouse_ach`. |
| `GH_HAZARD_OMITTED` | Room temp ≥60°C; `feels_like_c` withheld (`status=hazard`). |
| `GH_HAZARD_FORCED_OOR` | `forceEmitC` bypassed the guard; value is outside the solver's validated range (`status=forced`). |
| `GH_HAZARD_FORCE_FAILED` | `forceEmitC` was set, but the solver had no defined region at that temperature — fell back to `status=hazard`. |

</details>

<details>
<summary><strong>WALLLAG_*/WALLFD_* — indoor wall-lag model</strong></summary>

| Code | Meaning |
|---|---|
| `WALLLAG_HISTORY_IGNORED` | `history` is indoor-direct-only; ignored elsewhere. |
| `WALLLAG_WORSTCASE_IGNORED` | `worst_case_sealed_room` is indoor-direct-only. |
| `WALLLAG_CUSTOMALPHA_IGNORED` / `WALLLAG_CUSTOMTAU_IGNORED` / `WALLLAG_CUSTOMINFILTAU_IGNORED` | Same wrong-state pattern for the lumped-model tuning params. |
| `WALLLAG_HILO_IGNORED` | `hi_temp_c`/`lo_temp_c` is indoor-direct-only. |
| `WALLLAG_SYNTHETIC_HISTORY_USED` | The fabricated hi/lo-based history was used instead of a real one — not a wrong-state warning, a "you're on the fallback" notice. |
| `WALLFD_WRONG_STATE_IGNORED` | `use_wall_fd`/`wall_fd_*` params given outside indoor-direct. |
| `WALLFD_USED` | Always fires when the finite-difference model actually ran (whether by default or explicit request). |
| `WALLFD_CUSTOMTAU_IGNORED` | `custom_tau_hours` is a lumped-model-only concept, meaningless once `use_wall_fd=true`. |
| `WALLFD_WORSTCASE_DIVERGENCE` | `use_wall_fd` + `worst_case_sealed_room` both true — the two models can diverge 10-20°C+ here (see [06](06-validation-and-limitations.md)). |

</details>

<details>
<summary><strong>SOLARGAIN_* — solar-realism wrong-state warnings (outdoor-only params)</strong></summary>

| Code | Meaning |
|---|---|
| `SOLARGAIN_ASW_IGNORED` / `SOLARGAIN_POSTURE_IGNORED` / `SOLARGAIN_SVV_IGNORED` / `SOLARGAIN_ZREF_IGNORED` / `SOLARGAIN_TURBULENCE_IGNORED` / `SOLARGAIN_FLOORREFLECT_IGNORED` | The corresponding param given on a non-outdoor call. |
| `SOLARGAIN_SVV_OVERRIDE` | Both `solar_svv` and `building_height_m`/`street_width_m` given — `solar_svv` wins. |
| `TURBULENCE_DATA_UNUSED` | `turbulence_intensity`/`turbulence_length_scale_m` given without `h_c_turbulence_factor` — can't be turned into a correction alone. |

</details>

<details>
<summary><strong>WBGT_* — Wet Bulb Globe Temperature outcomes</strong></summary>

| Code | Meaning |
|---|---|
| `WBGT_WRONG_STATE_IGNORED` | A WBGT param given on glasshouse, or an outdoor-only WBGT param given on indoor (and vice versa). |
| `WBGT_PRESSURE_UNUSED` | `pressure_hpa` given but `compute_wbgt` isn't true. |
| `WBGT_NOCONVERGE` | The globe/wet-bulb solver failed to converge — `wbgt_c` is not populated. A real possible outcome, not just defensive boilerplate. |

</details>

<details>
<summary><strong>RAINGAIN_* — rain-cooling outcomes</strong></summary>

| Code | Meaning |
|---|---|
| `RAINGAIN_WRONG_STATE_IGNORED` | A rain param given on indoor/glasshouse/`shaded=true`. |
| `RAINGAIN_SHADED_IGNORED` | `rain_rate_mmh` given on `shaded_outdoors` — an assumed umbrella blocks it, same treatment as the direct solar beam. |
| `RAINGAIN_WINDCHILL_IGNORED` | `rain_rate_mmh` given but `WINDCHILL_APPLIED` — wind chill doesn't produce a region/skin-temperature solve for rain to hook into. |
| `RAINGAIN_SATURATED_IGNORED` | `rain_rate_mmh` given but region is V or VI — suppressed as a physical-consistency safeguard (see [06](06-validation-and-limitations.md)). |

</details>

<details>
<summary><strong>ACH50_* — blower-door-test infiltration conversion</strong></summary>

| Code | Meaning |
|---|---|
| `ACH50_IGNORED` | `ach50`/`ach50_n` given outside the two valid states (indoor-direct non-worst-case, or glasshouse sealed). |
| `ACH50_USED` | Always fires when actually applied — states the `N` used. |
| `ACH50_OVERRIDE` | Both `ach50` and the already-converted value given — the already-converted value wins. |

</details>

<details>
<summary><strong>FORCEC_* / WINDCHILL_* / RHDERIVE_*</strong></summary>

| Code | Meaning |
|---|---|
| `FORCEC_NOOP` | `forceEmitC` given but the room is already below the hazard threshold — no effect. |
| `FORCEC_WRONG_LOCATION` | `forceEmitC` given outside glasshouse. |
| `WINDCHILL_APPLIED` | Wind chill was used instead of heat index. |
| `WINDCHILL_NOOP` | `windchill` requested but outside its validity range — computed via heat index instead. |
| `WINDCHILL_WRONG_LOCATION` | `windchill` given outside outdoor. |
| `RHDERIVE_APPLIED` | Indoor RH was derived from outdoor RH via conserved vapor pressure. |
| `RHDERIVE_WRONG_STATE` | `derive_indoor_rh` given outside its valid states. |

</details>

A warning doesn't mean something went wrong — many of the codes above
(`WALLFD_USED`, `RAINGAIN_SATURATED_IGNORED`, `ACH50_USED`, etc.) are
informational on an otherwise completely successful `status=ok` call.

---
**Next:** [04 — Library API](04-library-api.md) — using ThereFeel from
Lua directly instead of the CLI.
