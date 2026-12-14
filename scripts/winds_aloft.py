#!/usr/bin/env python3
"""Winds aloft from the first native pressure-level runs.

Reads https://open-meteo.wetterheidi.de by default. Each model is asked only
for the pressure levels its download stores. wind_speed and wind_direction
are derived from the stored u and v components. geopotential_height is the
level height in metres.

    python3 scripts/winds_aloft.py
    python3 scripts/winds_aloft.py --hours 1 --lat 47.42 --lon 10.98
"""

from __future__ import annotations

import argparse
import json
import urllib.parse
import urllib.request

# Levels match IconDownloadDomains.levels and the directories now on disk.
MODELS = (
    ("dwd_icon_d2_native", (200, 250, 300, 400, 500, 600, 700, 850, 950, 975, 1000)),
    ("dwd_icon_eu_native", (50, 70, 100, 150, 200, 250, 300, 400, 500, 600, 700, 800, 850, 900, 925, 950, 1000)),
    ("dwd_icon_global_native", (30, 50, 70, 100, 150, 200, 250, 300, 400, 500, 600, 700, 800, 850, 900, 925, 950, 1000)),
)


def hourly_names(levels):
    names = []
    for level in levels:
        names.append(f"wind_speed_{level}hPa")
        names.append(f"wind_direction_{level}hPa")
        names.append(f"geopotential_height_{level}hPa")
    return names


def fetch(host, lat, lon, hours, model, levels):
    params = {
        "latitude": lat,
        "longitude": lon,
        "hourly": ",".join(hourly_names(levels)),
        "models": model,
        "forecast_hours": hours,
        "windspeed_unit": "ms",
        "cell_selection": "nearest",
    }
    url = host.rstrip("/") + "/v1/dwd-icon?" + urllib.parse.urlencode(params)
    with urllib.request.urlopen(url, timeout=60) as response:
        body = json.load(response)
    return url, body


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--host", default="https://open-meteo.wetterheidi.de")
    parser.add_argument("--lat", type=float, default=48.14)
    parser.add_argument("--lon", type=float, default=11.58)
    parser.add_argument("--hours", type=int, default=6)
    args = parser.parse_args()

    for model, levels in MODELS:
        url, body = fetch(args.host, args.lat, args.lon, args.hours, model, levels)
        hourly = body["hourly"]
        times = hourly["time"]
        print(model)
        print(f"  {body['latitude']:.5f}N {body['longitude']:.5f}E  elevation {body['elevation']} m")
        print(f"  {times[0]} .. {times[-1]}  ({len(times)} h)")
        print(f"  {url}")
        print(f"  {'hPa':>6}  {'height m':>10}  {'m/s':>8}  {'dir':>6}")
        for level in levels:
            height = hourly[f"geopotential_height_{level}hPa"][0]
            speed = hourly[f"wind_speed_{level}hPa"][0]
            direction = hourly[f"wind_direction_{level}hPa"][0]
            print(f"  {level:6d}  {height:10.0f}  {speed:8.2f}  {direction:6.0f}")
        print()


if __name__ == "__main__":
    main()
