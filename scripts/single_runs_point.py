#!/usr/bin/env python3
"""List every ICON native single run on the server for one point.

For each available run: 2 m temperature, and wind on the model level just
above and just below a target height (metres above sea level). There is no
interpolation: the two levels are reported as they are, with their heights.

Usage:
    single_runs_point.py --lat 47.07 --lon 15.44
    single_runs_point.py --lat 47.07 --lon 15.44 --height 5500 --csv runs.csv

Only the standard library is used.
"""

from __future__ import annotations

import argparse
import csv
import json
import sys
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timedelta, timezone

DEFAULT_BASE = "https://open-meteo.wetterheidi.de"

# Model -> number of full model levels (1 = top, N = lowest).
MODELS = {
    "dwd_icon_d2_native": 65,
    "dwd_icon_eu_native": 74,
    "dwd_icon_global_native": 120,
}

# Per-run data is written for runs at hours divisible by 3 and kept for 2 days.
RUN_STEP_HOURS = 3
LOOKBACK_HOURS = 60


def get(base: str, params: dict) -> dict:
    url = f"{base}/v1/forecast?{urllib.parse.urlencode(params)}"
    try:
        with urllib.request.urlopen(url, timeout=60) as response:
            return json.load(response)
    except urllib.error.HTTPError as error:
        body = error.read().decode(errors="replace")
        try:
            return json.loads(body)
        except json.JSONDecodeError:
            raise RuntimeError(f"HTTP {error.code} for {url}: {body[:200]}") from None


def bracketing_levels(base: str, model: str, levels: int, lat: float, lon: float, height: float) -> tuple[dict, dict]:
    """Model levels just above and just below ``height`` m ASL at this point.

    Level heights come from the model's static height file, so a normal
    one-hour query (no ``run``) is enough.
    """
    names = [f"height_level{n}" for n in range(1, levels + 1)]
    data = get(base, {"latitude": lat, "longitude": lon, "models": model, "hourly": ",".join(names), "forecast_hours": 1})
    if "hourly" not in data:
        raise RuntimeError(f"{model}: {data.get('reason', data)}")
    heights = {n: data["hourly"][f"height_level{n}"][0] for n in range(1, levels + 1)}
    above = [n for n, h in heights.items() if h is not None and h >= height]
    below = [n for n, h in heights.items() if h is not None and h < height]
    if not above or not below:
        raise RuntimeError(f"{model}: {height} m is outside the model column at this point")
    # Levels count down from the top, so the lowest level above has the highest number.
    up, down = max(above), min(below)
    return {"level": up, "height": heights[up]}, {"level": down, "height": heights[down]}


def candidate_runs(now: datetime) -> list[datetime]:
    latest = now.replace(minute=0, second=0, microsecond=0)
    latest -= timedelta(hours=latest.hour % RUN_STEP_HOURS)
    count = LOOKBACK_HOURS // RUN_STEP_HOURS + 1
    return [latest - timedelta(hours=RUN_STEP_HOURS * i) for i in range(count)]


def fetch_run(base: str, model: str, run: datetime, lat: float, lon: float, up: dict, down: dict, unit: str) -> dict | None:
    """One run's time series, or None if the server does not have that run."""
    hourly = ["temperature_2m"]
    for level in (up["level"], down["level"]):
        hourly += [f"wind_speed_level{level}", f"wind_direction_level{level}"]
    data = get(
        base,
        {
            "latitude": lat,
            "longitude": lon,
            "models": model,
            "hourly": ",".join(hourly),
            "run": run.strftime("%Y-%m-%dT%H:%M"),
            "forecast_hours": 180,
            "wind_speed_unit": unit,
        },
    )
    if data.get("error"):
        if "not available" in data.get("reason", ""):
            return None
        raise RuntimeError(f"{model} run {run:%Y-%m-%dT%H}Z: {data.get('reason')}")
    h = data["hourly"]
    # A run becomes visible once its first job (often pressure levels) has written
    # it; fields from jobs that have not run yet come back as all nulls.
    missing = [name for name in hourly if all(v is None for v in h[name])]
    rows = []
    for i, time in enumerate(h["time"]):
        values = [h[name][i] for name in hourly]
        if all(v is None for v in values):
            continue  # padding past the end of this run
        rows.append(
            {
                "time": time,
                "temperature_2m": h["temperature_2m"][i],
                "wind_speed_above": h[f"wind_speed_level{up['level']}"][i],
                "wind_direction_above": h[f"wind_direction_level{up['level']}"][i],
                "wind_speed_below": h[f"wind_speed_level{down['level']}"][i],
                "wind_direction_below": h[f"wind_direction_level{down['level']}"][i],
            }
        )
    return {"elevation": data.get("elevation"), "rows": rows, "missing": missing}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--lat", type=float, required=True)
    parser.add_argument("--lon", type=float, required=True)
    parser.add_argument("--height", type=float, default=5500, help="target height, m above sea level (default 5500)")
    parser.add_argument("--models", default=",".join(MODELS), help="comma-separated, default: all ICON native")
    parser.add_argument("--unit", default="ms", choices=["ms", "kmh", "kn", "mph"], help="wind speed unit (default ms)")
    parser.add_argument("--base-url", default=DEFAULT_BASE)
    parser.add_argument("--csv", help="write every row to this CSV file")
    parser.add_argument("--show", type=int, default=3, help="hours printed per run (default 3)")
    args = parser.parse_args()

    base = args.base_url.rstrip("/")
    runs = candidate_runs(datetime.now(timezone.utc))
    out: list[dict] = []
    for model in args.models.split(","):
        up, down = bracketing_levels(base, model, MODELS[model], args.lat, args.lon, args.height)
        print(
            f"\n{model}: level {up['level']} at {up['height']:.0f} m (above), "
            f"level {down['level']} at {down['height']:.0f} m (below)"
        )
        found = 0
        for run in runs:
            result = fetch_run(base, model, run, args.lat, args.lon, up, down, args.unit)
            if result is None:
                continue
            rows = result["rows"]
            if not rows:
                print(f"  run {run:%Y-%m-%dT%H}Z  still ingesting: none of the fields are on the server yet")
                continue
            found += 1
            print(f"  run {run:%Y-%m-%dT%H}Z  {len(rows)} h  {rows[0]['time']} .. {rows[-1]['time']}")
            if result["missing"]:
                print(f"    still ingesting, missing: {', '.join(result['missing'])}")
            for row in rows[: args.show]:
                cell = {key: "-" if value is None else value for key, value in row.items()}
                print(
                    f"    {cell['time']}  T2m {cell['temperature_2m']:>5}  "
                    f"above {cell['wind_speed_above']:>5} {args.unit} {cell['wind_direction_above']:>3}°  "
                    f"below {cell['wind_speed_below']:>5} {args.unit} {cell['wind_direction_below']:>3}°"
                )
            for row in rows:
                out.append(
                    {
                        "model": model,
                        "run": f"{run:%Y-%m-%dT%H:%M}Z",
                        "level_above": up["level"],
                        "height_above_m": up["height"],
                        "level_below": down["level"],
                        "height_below_m": down["height"],
                        **row,
                    }
                )
        if not found:
            print("  no single runs on the server")

    if args.csv:
        with open(args.csv, "w", newline="") as handle:
            writer = csv.DictWriter(handle, fieldnames=list(out[0]) if out else ["model"])
            writer.writeheader()
            writer.writerows(out)
        print(f"\n{len(out)} rows -> {args.csv}", file=sys.stderr)


if __name__ == "__main__":
    main()
