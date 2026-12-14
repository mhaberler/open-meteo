#!/bin/sh
# Winds aloft from the first native pressure-level runs on open-meteo.wetterheidi.de.
# Each model is asked only for the pressure levels that download stores.
# wind_speed and wind_direction are derived from the stored u and v.
# geopotential_height is the level height in metres.

set -eu
host="${HOST:-https://open-meteo.wetterheidi.de}"
lat="${LAT:-48.14}"
lon="${LON:-11.58}"
hours="${HOURS:-6}"

query() {
  model="$1"
  hourly="$2"
  curl -fsS -G "$host/v1/dwd-icon" \
    --data-urlencode "latitude=$lat" \
    --data-urlencode "longitude=$lon" \
    --data-urlencode "hourly=$hourly" \
    --data-urlencode "models=$model" \
    --data-urlencode "forecast_hours=$hours" \
    --data-urlencode "windspeed_unit=ms" \
    --data-urlencode "cell_selection=nearest"
  printf '\n'
}

# icon-d2: 200 250 300 400 500 600 700 850 950 975 1000
query dwd_icon_d2_native \
  "wind_speed_200hPa,wind_direction_200hPa,geopotential_height_200hPa,wind_speed_250hPa,wind_direction_250hPa,geopotential_height_250hPa,wind_speed_300hPa,wind_direction_300hPa,geopotential_height_300hPa,wind_speed_400hPa,wind_direction_400hPa,geopotential_height_400hPa,wind_speed_500hPa,wind_direction_500hPa,geopotential_height_500hPa,wind_speed_600hPa,wind_direction_600hPa,geopotential_height_600hPa,wind_speed_700hPa,wind_direction_700hPa,geopotential_height_700hPa,wind_speed_850hPa,wind_direction_850hPa,geopotential_height_850hPa,wind_speed_950hPa,wind_direction_950hPa,geopotential_height_950hPa,wind_speed_975hPa,wind_direction_975hPa,geopotential_height_975hPa,wind_speed_1000hPa,wind_direction_1000hPa,geopotential_height_1000hPa"

# icon-eu: 50 70 100 150 200 250 300 400 500 600 700 800 850 900 925 950 1000
query dwd_icon_eu_native \
  "wind_speed_50hPa,wind_direction_50hPa,geopotential_height_50hPa,wind_speed_70hPa,wind_direction_70hPa,geopotential_height_70hPa,wind_speed_100hPa,wind_direction_100hPa,geopotential_height_100hPa,wind_speed_150hPa,wind_direction_150hPa,geopotential_height_150hPa,wind_speed_200hPa,wind_direction_200hPa,geopotential_height_200hPa,wind_speed_250hPa,wind_direction_250hPa,geopotential_height_250hPa,wind_speed_300hPa,wind_direction_300hPa,geopotential_height_300hPa,wind_speed_400hPa,wind_direction_400hPa,geopotential_height_400hPa,wind_speed_500hPa,wind_direction_500hPa,geopotential_height_500hPa,wind_speed_600hPa,wind_direction_600hPa,geopotential_height_600hPa,wind_speed_700hPa,wind_direction_700hPa,geopotential_height_700hPa,wind_speed_800hPa,wind_direction_800hPa,geopotential_height_800hPa,wind_speed_850hPa,wind_direction_850hPa,geopotential_height_850hPa,wind_speed_900hPa,wind_direction_900hPa,geopotential_height_900hPa,wind_speed_925hPa,wind_direction_925hPa,geopotential_height_925hPa,wind_speed_950hPa,wind_direction_950hPa,geopotential_height_950hPa,wind_speed_1000hPa,wind_direction_1000hPa,geopotential_height_1000hPa"

# icon global: 30 50 70 100 150 200 250 300 400 500 600 700 800 850 900 925 950 1000
query dwd_icon_global_native \
  "wind_speed_30hPa,wind_direction_30hPa,geopotential_height_30hPa,wind_speed_50hPa,wind_direction_50hPa,geopotential_height_50hPa,wind_speed_70hPa,wind_direction_70hPa,geopotential_height_70hPa,wind_speed_100hPa,wind_direction_100hPa,geopotential_height_100hPa,wind_speed_150hPa,wind_direction_150hPa,geopotential_height_150hPa,wind_speed_200hPa,wind_direction_200hPa,geopotential_height_200hPa,wind_speed_250hPa,wind_direction_250hPa,geopotential_height_250hPa,wind_speed_300hPa,wind_direction_300hPa,geopotential_height_300hPa,wind_speed_400hPa,wind_direction_400hPa,geopotential_height_400hPa,wind_speed_500hPa,wind_direction_500hPa,geopotential_height_500hPa,wind_speed_600hPa,wind_direction_600hPa,geopotential_height_600hPa,wind_speed_700hPa,wind_direction_700hPa,geopotential_height_700hPa,wind_speed_800hPa,wind_direction_800hPa,geopotential_height_800hPa,wind_speed_850hPa,wind_direction_850hPa,geopotential_height_850hPa,wind_speed_900hPa,wind_direction_900hPa,geopotential_height_900hPa,wind_speed_925hPa,wind_direction_925hPa,geopotential_height_925hPa,wind_speed_950hPa,wind_direction_950hPa,geopotential_height_950hPa,wind_speed_1000hPa,wind_direction_1000hPa,geopotential_height_1000hPa"
