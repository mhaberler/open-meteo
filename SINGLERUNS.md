# Single runs (`&run=`)

A single-run query returns one model run as it was issued, from its initialisation time to the end of its forecast. The normal forecast stitches the newest runs together instead. Add `run=YYYY-MM-DDTHH:MM` to `/v1/forecast`. Requests to `open-meteo.wetterheidi.de` are allowed to pass `run`. The public `api.open-meteo.com` style hosts reject it.

## Server setup

The download jobs write per-run files only when `DATA_RUN_DIRECTORY` is set. The API reads them from the same place. On this host both use `/open-meteo/data_run/`. The variable is at the top of `/etc/cron.d/openmeteo-api` and in `/etc/default/openmeteo-api.env` (see `docs/cronjobs.md`). It has been set since 18 Dec 2026, 20:21 UTC. Runs from before that are not available.

Layout: `/open-meteo/data_run/<domain>/YYYY/MM/DD/HHMMZ/<variable>.om`, plus `meta.json` in each run directory and `<domain>/latest.json`.

A run is written when the run hour is divisible by 3 and the domain is deterministic. That covers every ICON-D2, ICON-EU and global run. EPS domains are never written. Each cron group (surface, pressure levels, model levels) adds its own variables to the same run directory. The model-level jobs keep every `*_levelN` variable.

Retention is 2 days: a cron job at minute 25 deletes files older than 48 h. Measured after the first runs: one global run is about 110 GB (model levels about 100 GB), one EU 120 h run about 20 GB (6 GB for a 30 h run), and one D2 run about 7 GB. The ingest chart on vpsmon shows the time each job spends writing per-run files (the single-run segment) and the size of `data_run`.

## Behaviour to expect

- **A run that is not on the server** returns `{"error": true, "reason": "The requested model run is not available. Model: …"}`. This covers runs that were never written, runs older than 2 days, and init hours not divisible by 3.
- **A run that is partly ingested** is accepted as soon as its first job has written it. Fields from jobs that have not run yet come back as all `null`. Example: at 06:41 UTC on 19 Dec, EU 03Z had pressure levels (`temperature_500hPa` filled), but `temperature_2m` and the model-level winds were still `null`. The surface and model-level jobs had not run yet. The cron lag behind the init time is about 2 h for D2, about 4 h for EU and about 8 h for global.
- **ICON-D2** reads three domains for one run: the main domain, `_model_level` and `_15min`. The run must exist in all three. An error can name the 15-minute domain even when you did not ask for 15-minute data.
- **The response covers the run's own horizon.** It starts at the init time. With `forecast_hours=180` it ends at the run's last step, and later hours are `null`: D2 is 49 h, EU 121 h (31 h for the 03/09/15/21Z runs), global 121 h.

## Example: wind near 5,500 m for every available run

Model-level fields are named `<var>_levelN`. Level 1 is the model top and the highest number is the lowest level: D2 has 65, EU 74, global 120. `height_levelN` is the level's height above sea level, taken from the model's static height file, so it does not change with time. Neither query below interpolates. Each takes the level just above and the level just below the target height and reports both, with their heights.

For Graz (47.07 N, 15.44 E) and 5,500 m:

| Model | Level above | Level below |
|---|---|---|
| ICON-D2 | 27, 5,642 m | 28, 5,383 m |
| ICON-EU | 46, 5,787 m | 47, 5,497 m |
| ICON global | 93, 5,521 m | 94, 5,234 m |

Both scripts work in the same way:
1. One query without `run` for `height_level1 … height_levelN`, to pick the two levels.
2. One query per candidate run: every 3 hours, going back 60 hours from the newest init hour. Runs that are not available are skipped. Runs with no data yet are reported as still ingesting. Hours past the end of each run are dropped.

Both write the same CSV:

```
model,run,level_above,height_above_m,level_below,height_below_m,time,temperature_2m,wind_speed_above,wind_direction_above,wind_speed_below,wind_direction_below
dwd_icon_d2_native,2026-12-19T03:00Z,27,5642.0,28,5382.5,2026-12-19T03:00,4.0,18.42,229,18.52,230
```

Wind speed is in m/s unless you change the unit. Directions are in degrees, the direction the wind comes from.

### Python (`scripts/single_runs_point.py`)

Standard library only.

```sh
python3 scripts/single_runs_point.py --lat 47.07 --lon 15.44 --csv runs.csv
```

| Option | Default |
|---|---|
| `--height` | 5500 (m above sea level) |
| `--models` | `dwd_icon_d2_native,dwd_icon_eu_native,dwd_icon_global_native` |
| `--unit` | `ms` (or `kmh`, `kn`, `mph`) |
| `--base-url` | `https://open-meteo.wetterheidi.de` |
| `--show` | 3 (hours printed per run) |

Output on 19 Dec 2026, 06:42 UTC, with `--show 1`:

```
dwd_icon_d2_native: level 27 at 5642 m (above), level 28 at 5382 m (below)
  run 2026-12-19T03Z  49 h  2026-12-19T03:00 .. 2026-12-21T03:00
    2026-12-19T03:00  T2m   4.0  above 18.42 ms 229°  below 18.52 ms 230°
  run 2026-12-19T00Z  49 h  2026-12-19T00:00 .. 2026-12-21T00:00
    2026-12-19T00:00  T2m   5.4  above  16.4 ms 230°  below 16.96 ms 232°
  run 2026-12-18T21Z  49 h  2026-12-18T21:00 .. 2026-12-20T21:00
    2026-12-18T21:00  T2m   5.5  above 13.44 ms 226°  below 13.59 ms 228°

dwd_icon_eu_native: level 46 at 5787 m (above), level 47 at 5497 m (below)
  run 2026-12-19T03Z  still ingesting: none of the fields are on the server yet
  run 2026-12-19T00Z  121 h  2026-12-19T00:00 .. 2026-12-24T00:00
    2026-12-19T00:00  T2m   4.6  above 19.12 ms 222°  below 19.41 ms 222°
  run 2026-12-18T21Z  31 h  2026-12-18T21:00 .. 2026-12-20T03:00
    2026-12-18T21:00  T2m   4.5  above 14.52 ms 222°  below  13.6 ms 218°
  run 2026-12-18T18Z  121 h  2026-12-18T18:00 .. 2026-12-23T18:00
    2026-12-18T18:00  T2m   4.0  above 15.58 ms 228°  below 15.23 ms 228°

dwd_icon_global_native: level 93 at 5521 m (above), level 94 at 5234 m (below)
  run 2026-12-18T18Z  121 h  2026-12-18T18:00 .. 2026-12-23T18:00
    2026-12-18T18:00  T2m   4.0  above  14.5 ms 226°  below 14.52 ms 228°
```

A run that is partly ingested gets an extra line, `still ingesting, missing: <fields>`, and its CSV rows have those columns empty.

### curl (`scripts/single_runs_point.sh`)

Needs bash, curl, jq and GNU `date` (on macOS, use `gdate`). Settings come from environment variables. The CSV goes to stdout and progress to stderr.

```sh
LAT=47.07 LON=15.44 HEIGHT=5500 scripts/single_runs_point.sh > runs.csv
```

| Variable | Default |
|---|---|
| `BASE` | `https://open-meteo.wetterheidi.de` |
| `LAT`, `LON` | 47.07, 15.44 |
| `HEIGHT` | 5500 |
| `UNIT` | `ms` |
| `MODELS` | `"dwd_icon_d2_native:65 dwd_icon_eu_native:74 dwd_icon_global_native:120"` (model:levels) |

On 19 Dec 2026 at 06:45 UTC it produced the same 541 rows as the Python script. The only difference is that heights print as `5642.00`.

The two requests it makes, for one model and one run:

```sh
BASE=https://open-meteo.wetterheidi.de

# 1. Level heights (static, no run). Pick the level above and below 5500 m.
curl -s "$BASE/v1/forecast?latitude=47.07&longitude=15.44&models=dwd_icon_d2_native&forecast_hours=1&hourly=$(seq -f 'height_level%g' 1 65 | paste -sd,)" |
  jq -r --argjson h 5500 '
    [.hourly | to_entries[] | select(.key | startswith("height_level"))
     | {l: (.key | ltrimstr("height_level") | tonumber), z: .value[0]}] as $all
    | ($all | map(select(.z >= $h)) | max_by(.l)) as $up
    | ($all | map(select(.z <  $h)) | min_by(.l)) as $down
    | "above: level \($up.l) at \($up.z) m, below: level \($down.l) at \($down.z) m"'

# 2. One run: 2 m temperature and wind on levels 27 and 28.
curl -s "$BASE/v1/forecast?latitude=47.07&longitude=15.44&models=dwd_icon_d2_native&run=2026-12-19T03:00&forecast_hours=180&wind_speed_unit=ms&hourly=temperature_2m,wind_speed_level27,wind_direction_level27,wind_speed_level28,wind_direction_level28"
```

The script:

```bash
#!/usr/bin/env bash
# Every ICON native single run for one point: 2 m temperature, and wind on the
# model level just above and just below HEIGHT m ASL (no interpolation). CSV on stdout.
set -euo pipefail

BASE=${BASE:-https://open-meteo.wetterheidi.de}
LAT=${LAT:-47.07}
LON=${LON:-15.44}
HEIGHT=${HEIGHT:-5500}
UNIT=${UNIT:-ms}
MODELS=${MODELS:-"dwd_icon_d2_native:65 dwd_icon_eu_native:74 dwd_icon_global_native:120"}

echo "model,run,level_above,height_above_m,level_below,height_below_m,time,temperature_2m,wind_speed_above,wind_direction_above,wind_speed_below,wind_direction_below"

latest=$(( $(date -u +%s) / 10800 * 10800 ))   # newest 3-hourly init time

for entry in $MODELS; do
  model=${entry%%:*} levels=${entry##*:}

  # 1. Level heights are static: one ordinary query, no run.
  hourly=$(seq -f 'height_level%g' 1 "$levels" | paste -sd,)
  read -r up z_up down z_down < <(
    curl -sf "$BASE/v1/forecast?latitude=$LAT&longitude=$LON&models=$model&hourly=$hourly&forecast_hours=1" |
    jq -r --argjson h "$HEIGHT" '
      [.hourly | to_entries[] | select(.key | startswith("height_level"))
       | {l: (.key | ltrimstr("height_level") | tonumber), z: .value[0]}] as $all
      | ($all | map(select(.z >= $h)) | max_by(.l)) as $up
      | ($all | map(select(.z <  $h)) | min_by(.l)) as $down
      | [$up.l, $up.z, $down.l, $down.z] | @tsv')
  echo "$model: level $up at $z_up m (above), level $down at $z_down m (below)" >&2

  # 2. Try every 3-hourly run of the last 60 h; the server keeps 2 days.
  for i in $(seq 0 20); do
    run=$(date -u -d "@$(( latest - i * 10800 ))" +%Y-%m-%dT%H:%M)
    vars="temperature_2m,wind_speed_level$up,wind_direction_level$up,wind_speed_level$down,wind_direction_level$down"
    resp=$(curl -s "$BASE/v1/forecast?latitude=$LAT&longitude=$LON&models=$model&hourly=$vars&run=$run&forecast_hours=180&wind_speed_unit=$UNIT")
    if jq -e '.error' >/dev/null <<<"$resp"; then
      reason=$(jq -r .reason <<<"$resp")
      case $reason in *"not available"*) ;; *) echo "  $run: $reason" >&2 ;; esac
      continue
    fi
    rows=$(jq -r --arg m "$model" --arg run "${run}Z" --arg up "$up" --arg zu "$z_up" --arg dn "$down" --arg zd "$z_down" '
      .hourly as $h | range(0; $h.time | length) as $i
      | [$h.temperature_2m[$i],
         $h["wind_speed_level" + $up][$i], $h["wind_direction_level" + $up][$i],
         $h["wind_speed_level" + $dn][$i], $h["wind_direction_level" + $dn][$i]] as $v
      | select(any($v[]; . != null))          # drop padding past the end of the run
      | [$m, $run, $up, $zu, $dn, $zd, $h.time[$i]] + $v
      | map(if . == null then "" else tostring end) | join(",")' <<<"$resp")
    if [ -z "$rows" ]; then
      echo "  run ${run}Z: still ingesting, no fields on the server yet" >&2
      continue
    fi
    echo "  run ${run}Z: $(wc -l <<<"$rows") h" >&2
    echo "$rows"
  done
done
```
