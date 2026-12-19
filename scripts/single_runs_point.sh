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
