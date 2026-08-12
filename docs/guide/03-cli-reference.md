← [Back to index](README.md) | [← Previous: 02 — Architecture](02-architecture.md)

# 03 — CLI Reference

All flags are `-name value` (single dash, space-separated). Booleans are
literal `true`/`false`. This page groups flags by what they're for; the
line-by-line reference (every flag, its default, and which exact state it
applies to) lives in [`../../CLAUDE.md`](../../CLAUDE.md)'s "CLI contract"
section — this page is oriented instead.

## Required flags, by state

| State | Required |
|---|---|
| `outdoor` (either shading) | `-shaded`, `-temp_c`, `-rh`, `-wind_ms`, `-direct_wm2`, `-diffuse_wm2`, `-day_of_year`, `-hour_utc`, `-lat_deg`, `-lon_deg` |
| `indoor -shaded true` | `-temp_c`, `-rh`, `-wind_ms` |
| `indoor -shaded false` | `-rh`, plus either `-ambience-irr_hist` (real history, preferred) or `-hi_temp_c`/`-lo_temp_c` (a fabricated fallback, warned as such) |
| `glasshouse` | `-temp_c`, `-rh`, `-glasshouse_area_m2`, `-glasshouse_volume_m3`, `-direct_wm2` (or `-irradiance_wm2`), plus vented-only or sealed-only geometry flags |

## Optional feature flags

Every optional flag is opt-in — omit it and behavior is unchanged from
before that feature existed. Grouped by what they turn on:

- **Solar realism** (`direct_outdoors`/`shaded_outdoors`):
  `-solar_asw`, `-solar_posture`, `-solar_svv` (or
  `-building_height_m`/`-street_width_m`), `-wind_z_ref_m`,
  `-h_c_turbulence_factor`, `-solar_floor_reflectance` (snow/ground
  albedo).
- **Cold weather** (`outdoor`): `-windchill true`.
- **Indoor thermal lag** (`indoor -shaded false`):
  `-worst_case_sealed_room`, `-use_wall_fd`, `-custom_alpha`,
  `-custom_tau_hours`, `-ach50`/`-ach50_n`, `-derive_indoor_rh`.
- **Wet Bulb Globe Temperature** (`outdoor` or `indoor`):
  `-compute_wbgt true` (adds the separate `wbgt_c` output field),
  `-pressure_hpa`, `-wbgt_indoor_tr_c` (indoor only),
  `-wbgt_wind_height_m`/`-wbgt_dt_c`/`-wbgt_urban` (outdoor only).
- **Rain** (`direct_outdoors` only): `-rain_rate_mmh` (the trigger),
  `-rain_effectiveness_factor`, `-rain_wind_terminal_velocity_ms`.
- **Glasshouse hazard override**: `-forceEmitC true`.

Passing a feature flag on a state it doesn't apply to never silently
does nothing — it always produces a warning explaining why (see below).

## Output fields

| Field | Meaning |
|---|---|
| `feels_like_c` | The result, °C. Empty on `status=hazard`. |
| `state` | Which of the six concrete states was computed. |
| `status` | `ok`, `hazard`, `forced`, or `error`. |
| `warnings` | Always present. `none`, or `;`-joined `CODE: message` entries. Always on stdout. |
| `region`/`region_desc` | One of Steadman's six thermoregulatory regions from the base heat-index solve. Empty on hazard/error/forced-failure, or when wind chill was used instead (wind chill doesn't produce a region). |
| `wbgt_c` | Wet Bulb Globe Temperature — a separate metric, only populated with `-compute_wbgt true`. |

`status=hazard` means a glasshouse's computed room temperature exceeded a
physiological hazard threshold (60°C) — `feels_like_c` is intentionally
withheld rather than extrapolating the model outside its validated range.
`-forceEmitC true` bypasses that guard and attempts a value anyway,
reporting `status=forced` to mark it as outside the solver's normal
range.

## The warning-code system

Every warning is `CODE: message`, where `CODE` is a stable, namespaced
token you can switch on programmatically instead of matching prose. The
namespace tells you which subsystem it's about:

| Prefix | Subsystem |
|---|---|
| `GH_*` | Glasshouse param-ignored/hazard warnings |
| `WALLLAG_*` / `WALLFD_*` | Indoor-direct wall-lag model warnings |
| `FORCEC_*` | `-forceEmitC` misuse |
| `WINDCHILL_*` | Wind chill applied/skipped |
| `RHDERIVE_*` | `-derive_indoor_rh` outcomes |
| `SOLARGAIN_*` | Solar-realism param wrong-state warnings |
| `WBGT_*` | WBGT param outcomes/non-convergence |
| `RAINGAIN_*` | Rain-cooling param outcomes/suppression |

Two examples worth knowing before you hit them:

- A warning doesn't mean something went wrong — `WALLFD_USED`,
  `RAINGAIN_SATURATED_IGNORED`, and similar are informational: "here's
  which internal model actually ran" or "here's why a value you asked
  for was suppressed on physical-consistency grounds," on an otherwise
  completely successful `status=ok` call.
- `*_NOCONVERGE` warnings (e.g. `WBGT_NOCONVERGE`) mean a numeric solver
  genuinely failed to converge for those inputs — a real possible
  outcome, not just defensive boilerplate. Check for these before
  assuming a value like `wbgt_c` is populated whenever you requested it.

Full enumeration of every code is in
[`../../CLAUDE.md`](../../CLAUDE.md)'s CLI contract section.

---
**Next:** [04 — Library API](04-library-api.md) — using ThereFeel from
Lua directly instead of the CLI.
