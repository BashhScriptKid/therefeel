Flags, output fields, and the warning-code system. See [[Home]] for a
project overview, [[Architecture]] for what each state means. The
line-by-line reference (every flag, default, and exact applicable state)
lives in `CLAUDE.md` in the main repository — this page is oriented, not
exhaustive.

## Required flags, by state

| State | Required |
|---|---|
| `outdoor` (either shading) | `-shaded`, `-temp_c`, `-rh`, `-wind_ms`, `-direct_wm2`, `-diffuse_wm2`, `-day_of_year`, `-hour_utc`, `-lat_deg`, `-lon_deg` |
| `indoor -shaded true` | `-temp_c`, `-rh`, `-wind_ms` |
| `indoor -shaded false` | `-rh`, plus `-ambience-irr_hist` (preferred) or `-hi_temp_c`/`-lo_temp_c` (fabricated fallback, warned) |
| `glasshouse` | `-temp_c`, `-rh`, `-glasshouse_area_m2`, `-glasshouse_volume_m3`, `-direct_wm2` (or `-irradiance_wm2`), plus vented/sealed-specific geometry |

## Optional feature flags

All opt-in — omitting them changes nothing:

- **Solar realism**: `-solar_asw`, `-solar_posture`, `-solar_svv` (or
  `-building_height_m`/`-street_width_m`), `-wind_z_ref_m`,
  `-h_c_turbulence_factor`, `-solar_floor_reflectance`.
- **Cold weather**: `-windchill true`.
- **Indoor lag tuning**: `-worst_case_sealed_room`, `-use_wall_fd`,
  `-custom_alpha`, `-custom_tau_hours`, `-ach50`/`-ach50_n`,
  `-derive_indoor_rh`.
- **WBGT**: `-compute_wbgt true`, `-pressure_hpa`, `-wbgt_indoor_tr_c`
  (indoor), `-wbgt_wind_height_m`/`-wbgt_dt_c`/`-wbgt_urban` (outdoor).
- **Rain** (`direct_outdoors` only): `-rain_rate_mmh`,
  `-rain_effectiveness_factor`, `-rain_wind_terminal_velocity_ms`.
- **Glasshouse hazard override**: `-forceEmitC true`.

## Output fields

| Field | Meaning |
|---|---|
| `feels_like_c` | The result, °C. Empty on `status=hazard`. |
| `state` | Which of the six concrete states was computed. |
| `status` | `ok`, `hazard`, `forced`, or `error`. |
| `warnings` | Always present — `none` or `;`-joined `CODE: message` entries, on stdout. |
| `region`/`region_desc` | One of Steadman's six thermoregulatory regions. |
| `wbgt_c` | Separate metric, only populated with `-compute_wbgt true`. |

`status=hazard` means a glasshouse's room temperature exceeded the 60°C
hazard threshold; `feels_like_c` is intentionally withheld.
`-forceEmitC true` overrides that, reporting `status=forced`.

## Warning codes

Every warning is `CODE: message`, namespaced by subsystem so you can
switch on the code instead of matching prose:

| Prefix | Subsystem |
|---|---|
| `GH_*` | Glasshouse param-ignored/hazard warnings |
| `WALLLAG_*` / `WALLFD_*` | Indoor wall-lag model |
| `FORCEC_*` | `-forceEmitC` misuse |
| `WINDCHILL_*` | Wind chill applied/skipped |
| `RHDERIVE_*` | `-derive_indoor_rh` outcomes |
| `SOLARGAIN_*` | Solar-realism wrong-state warnings |
| `WBGT_*` | WBGT outcomes/non-convergence |
| `RAINGAIN_*` | Rain-cooling outcomes/suppression |

A warning doesn't mean something went wrong — many (`WALLFD_USED`,
`RAINGAIN_SATURATED_IGNORED`, etc.) are informational on an otherwise
fully successful `status=ok` call. `*_NOCONVERGE` warnings mean a numeric
solver genuinely failed for those inputs — check for these before
assuming a value like `wbgt_c` is populated whenever requested.

**Related:** [[Architecture]] · [[Library-API]]
