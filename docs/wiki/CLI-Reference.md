The complete flag and warning-code reference. See [[Home]] for a project
overview, [[Architecture]] for what each state means.

## Required flags, by state

| State | Required |
|---|---|
| `outdoor` (either shading) | `-shaded`, `-temp_c`, `-rh`, `-wind_ms`, `-direct_wm2`, `-diffuse_wm2`, `-day_of_year`, `-hour_utc`, `-lat_deg`, `-lon_deg` |
| `indoor -shaded true` | `-temp_c`, `-rh`, `-wind_ms` |
| `indoor -shaded false` | `-rh`, plus either `-ambience-irr_hist` (real history, preferred) or `-hi_temp_c`/`-lo_temp_c` (fabricated fallback, plus `-day_of_year`/`-hour_utc`/`-lat_deg`/`-lon_deg`) |
| `glasshouse` | `-temp_c`, `-rh`, `-glasshouse_area_m2`, `-glasshouse_volume_m3`, `-direct_wm2` (or `-irradiance_wm2`), plus vented-only geometry |

Every flag below is optional — omitting it changes nothing from before
that feature existed.

## Solar realism (`outdoor` only)

| Flag | Default | What it does |
|---|---|---|
| `-solar_asw` | `0.7` | Short-wave absorptivity (skin tone/clothing color). |
| `-solar_posture` | `standing` | `standing` or `sitting`. |
| `-solar_svv` | `1.0` (open sky) | Sky view factor for diffuse/reflected solar. |
| `-building_height_m` / `-street_width_m` | — | Alternative to `solar_svv`: street-canyon geometry (Oke 1981). |
| `-wind_z_ref_m` | `2.64m` | Reference height for the `h_c` wind-speed conversion. |
| `-h_c_turbulence_factor` | `1.0` | Multiplies `h_c` directly — fill-in-the-blank for a caller with a real turbulence correction. |
| `-turbulence_intensity` / `-turbulence_length_scale_m` | — | Informational pass-through only. |
| `-solar_floor_reflectance` | `0.2` | Ground albedo for the ground-reflected solar term. Fresh snow ≈0.8–0.9. |

## Cold weather (`outdoor` only)

| Flag | Default | What it does |
|---|---|---|
| `-windchill` | `false` | NWS wind chill instead of heat index, within its validity range (`temp_c≤10°C`, `wind_ms≥1.34m/s`). |

## Wet Bulb Globe Temperature (`outdoor` or `indoor`)

| Flag | Default | What it does |
|---|---|---|
| `-compute_wbgt` | `false` | Also compute WBGT as a separate `wbgt_c` output field. |
| `-pressure_hpa` | `1013.25` | Station pressure. |
| `-wbgt_indoor_tr_c` | resolved indoor air temp | Indoor only: assumed mean radiant temperature override. |
| `-wbgt_wind_height_m` | `10m` | Outdoor only: `wind_ms`'s measurement height. |
| `-wbgt_dt_c` | near-neutral | Outdoor only, night-only: two-level temperature difference. |
| `-wbgt_urban` | `false` | Outdoor only: terrain classification. |

## Rain evaporative cooling (`direct_outdoors` only)

| Flag | Default | What it does |
|---|---|---|
| `-rain_rate_mmh` | — (the trigger) | Nominal rainfall rate, mm/h. |
| `-rain_effectiveness_factor` | `1.0` | Rain-catching-area effectiveness correction. |
| `-rain_wind_terminal_velocity_ms` | computed | Overrides the computed raindrop terminal velocity. |

## Indoor thermal lag (`indoor -shaded false` only)

| Flag | Default | What it does |
|---|---|---|
| `-history` | — (preferred) | 12-entry `ambient:irradiance` history. |
| `-hi_temp_c` / `-lo_temp_c` | — | Fabricates an approximate history from day's high/low. |
| `-cloud_cover_percent` | `0` | Narrows the synthetic history's irradiance proxy. |
| `-worst_case_sealed_room` | `false` | Disables infiltration entirely. |
| `-custom_alpha` | `0.55` | Wall surface absorptivity override. |
| `-custom_tau_hours` | `8.0h` | Wall thermal time constant override. |
| `-custom_infiltration_tau_hours` | `4.0h` | Infiltration time constant override. |
| `-ach50` / `-ach50_n` | — / `20` | Real blower-door-test-driven infiltration conversion. |
| `-use_wall_fd` | `true` if `worst_case_sealed_room=true` | Multi-layer finite-difference wall model instead of the lumped model. |
| `-wall_fd_n_layers` | `16` | Spatial resolution for the finite-difference model. |
| `-wall_fd_thickness_m` | `0.23m` | Wall thickness. |
| `-wall_fd_concrete_fraction` / `-wall_fd_brick_fraction` | `0.15` / `0.85` | Material blend. |
| `-wall_fd_h_outside` / `-wall_fd_h_inside` | `20.0` / `8.0` | Surface film coefficients. |
| `-derive_indoor_rh` | `false` | Derive indoor RH from outdoor RH via conserved vapor pressure. |

## Glasshouse only

| Flag | Default | What it does |
|---|---|---|
| `-glasshouse_vented` | `false` (sealed) | `true` = passive ventilation. |
| `-glasshouse_area_m2` / `-glasshouse_volume_m3` | required | Envelope area / interior volume. |
| `-glasshouse_floor_area_m2` / `-glasshouse_vent_height_m` | required if vented | ASABE vent sizing. |
| `-glasshouse_shgc` / `-glasshouse_U_value` | module defaults | Glazing properties. |
| `-glasshouse_shading_factor` | `1.0` | Down to ~0.3 for heavy shading. |
| `-glasshouse_ach` | `1.0` | Sealed variant only. |
| `-forceEmitC` | `false` | Bypass the ≥60°C hazard guard. |

## Output control

| Flag | Default | What it does |
|---|---|---|
| `-hide_warnings` | `false` | Any state/call — strips the message off each warning, keeping only its stable `CODE` token. `warnings=none` and the key's presence are unaffected either way. |

## Output fields

| Field | Meaning |
|---|---|
| `feels_like_c` | The result, °C. Empty on `status=hazard`. |
| `state` | Which of the six concrete states was computed. |
| `status` | `ok`, `hazard`, `forced`, or `error`. |
| `warnings` | Always present — `none` or `;`-joined `CODE: message` entries, on stdout. |
| `region`/`region_desc` | One of Steadman's six thermoregulatory regions. |
| `wbgt_c` | Separate metric, only populated with `-compute_wbgt true`. |

Exit code `0` = `ok`/`hazard`/`forced`, `1` = `error`.

## Complete warning-code list

**GH_\*** (glasshouse): `GH_SHADED_IGNORED`, `GH_HISTORY_IGNORED`,
`GH_WORSTCASE_IGNORED`, `GH_CUSTOMALPHA_IGNORED`, `GH_CUSTOMTAU_IGNORED`,
`GH_CUSTOMINFILTAU_IGNORED` (params with no effect on glasshouse);
`GH_HAZARD_OMITTED` (room ≥60°C, `feels_like_c` withheld);
`GH_HAZARD_FORCED_OOR` (forced past the guard, `status=forced`);
`GH_HAZARD_FORCE_FAILED` (forced but the solver had no defined region,
falls back to `status=hazard`).

**WALLLAG_\*/WALLFD_\*** (indoor wall-lag model): `WALLLAG_HISTORY_IGNORED`,
`WALLLAG_WORSTCASE_IGNORED`, `WALLLAG_CUSTOMALPHA_IGNORED`,
`WALLLAG_CUSTOMTAU_IGNORED`, `WALLLAG_CUSTOMINFILTAU_IGNORED`,
`WALLLAG_HILO_IGNORED` (wrong-state); `WALLLAG_SYNTHETIC_HISTORY_USED`
(fabricated history in use); `WALLFD_WRONG_STATE_IGNORED`; `WALLFD_USED`
(the finite-difference model actually ran); `WALLFD_CUSTOMTAU_IGNORED`;
`WALLFD_WORSTCASE_DIVERGENCE` (the two wall models can diverge 10-20°C+
here — see [[Validation-and-Limitations]]).

**SOLARGAIN_\*** (outdoor-only solar params on the wrong state):
`SOLARGAIN_ASW_IGNORED`, `SOLARGAIN_POSTURE_IGNORED`,
`SOLARGAIN_SVV_IGNORED`, `SOLARGAIN_ZREF_IGNORED`,
`SOLARGAIN_TURBULENCE_IGNORED`, `SOLARGAIN_FLOORREFLECT_IGNORED`;
`SOLARGAIN_SVV_OVERRIDE` (both `solar_svv` and canyon geometry given —
`solar_svv` wins); `TURBULENCE_DATA_UNUSED` (turbulence data given
without `h_c_turbulence_factor`).

**WBGT_\***: `WBGT_WRONG_STATE_IGNORED`; `WBGT_PRESSURE_UNUSED`
(`pressure_hpa` without `compute_wbgt`); `WBGT_NOCONVERGE` (the solver
failed — `wbgt_c` not populated, a real possible outcome).

**RAINGAIN_\***: `RAINGAIN_WRONG_STATE_IGNORED`; `RAINGAIN_SHADED_IGNORED`
(umbrella blocks it on `shaded_outdoors`); `RAINGAIN_WINDCHILL_IGNORED`
(no region/skin-temperature solve to hook into under wind chill);
`RAINGAIN_SATURATED_IGNORED` (region V/VI physical-consistency
safeguard — see [[Validation-and-Limitations]]).

**ACH50_\***: `ACH50_IGNORED` (outside its two valid states); `ACH50_USED`
(states the `N` used); `ACH50_OVERRIDE` (the already-converted value
wins if both given).

**Other**: `FORCEC_NOOP`, `FORCEC_WRONG_LOCATION` (`forceEmitC`
misuse); `WINDCHILL_APPLIED`, `WINDCHILL_NOOP`, `WINDCHILL_WRONG_LOCATION`
(`windchill` outcomes); `RHDERIVE_APPLIED`, `RHDERIVE_WRONG_STATE`
(`derive_indoor_rh` outcomes).

A warning doesn't mean something went wrong — many of these are
informational on an otherwise fully successful `status=ok` call.

**Related:** [[Architecture]] · [[Library-API]]
