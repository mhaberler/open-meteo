# Agent learnings

Human-facing layout is in `MODELLEVELS.md`. This file is the decisions and traps that are easy to undo.

## 2026-12-08 — icon-d2 hiresTemp stores qr, qs, qg on levels 63–65

- `rain_water`, `snow_water`, and `graupel_water` sit on the sibling, full levels 63–65 only, with the same logarithmic g/kg packing as `cloud_water`. Nine extra GRIB files per hour, hours 0–48, inside the existing `icon-d2-native --group hiresTemp`. There is no second cron.
- EU, global, RUC, EPS, and the 15-minute domains do not download them. The reader rejects those names with HTTP 400. A missing file on icon-d2 levels 63–65 is NaN.
- The 15-minute readers use `IconVariable` and return nil for these names, so the hourly sibling series is kept. Do not add a NaN stub on the 15-minute domain.
- The 2026-11-16 notes still hold for `wolkerl-tiles`. That job does not read these files and still uses the surface rain and snowfall rates. This binary does not serve the regular tree `/open-meteo/dwd_icon_d2`.
- `swift test --filter IconHhlTests` is the local check.

## 2026-12-07 — reported elevation walks past an empty regular reader

- `icon_d2`, `icon_eu`, and `icon_global` list the regular domain last. A missing regular tree still builds that reader, and its height is NaN. `JsonWriter` writes `elevation` when the value is finite.
- `GenericReaderMulti` and `GenericReaderMultiSameType` take `targetElevation` and `modelElevation` from the last reader whose `targetElevation` is finite, and from `reader.last` when every height is missing. `modelLat` and `modelLon` stay on `reader.last`.
- Stiwoll `icon_eu` stays at 47.125°N, 15.25°E and reports the native cell, 518 m. A later finite reader still supplies the height, so `icon_global` keeps the regular elevation. `GenericReaderMixerRaw` reads `reader.last`.
- `swift test --filter GenericReaderMultiElevationTests` is the local check.

## 2026-11-19 — retain deletes while the writer holds the lock

- Cron `15 0,6,12,18` is 50 minutes after a write that started at :25. That write holds `/wolkerl/.writer.lock` for the whole job. A retain that exits on the lock never deletes, and the tree grew to eleven runs. `--retain` deletes completed runs past the five newest without taking that lock. It still leaves `.partial`, `preview`, and the run `latest.json` names. The lock still stops a second writer.

## 2026-11-19 — gzip level 6 on eight threads

- One hour's tiles are compressed together at level 6 on eight threads inside the write thread. The class pool stays 32 processes. Those gzip threads are joined before the next fork. Do not raise the eight to 32 beside the class pool, and do not leave a thread alive across `fork`.

## 2026-11-19 — detail-stage means keep the prefix sum

- From run `2026111821` the tile write grew from about 2800 s to about 7500 s. The added hour is the per-level reduction. Max and genus use a block window and match the old result. The mean stays a prefix sum of the decoded plane: a direct sum of `code/255` sits one ulp on the other side of a half step, and `np.round` then stores the other code.
- Stage 2 is not stage 1 averaged again. Stage-2 point `J = 1` is source `[2, 6)`. The stage-1 windows beside it are `[1, 5)`.

## 2026-11-18 — detail stages come from the encoded tiles

- Detailstufen 1, 2 and 3 are the encoded stage-0 field, reduced, then encoded again. Averaging the floats before that encode does not match the browser. `b` is averaged in physical units. Genus 0 is a clear cell and counts in the mode. `weather_code` and haze kind take the max after missing codes are dropped.
- `index.json` `lods` has keys `"1"`, `"2"` and `"3"`, each with `grid` and `tile` only. Paths are `L1`, `L2` and `L3`. Stage 0 paths stay where they are. A run already on disk has no `lods`.

## 2026-11-18 — tiles after every ICON-D2 init

- Cron is `25 2,5,8,11,14,17,20,23` with `--region full --every-run`. Native model-level starts at :53 and surface at :59 on hours 1, 4, 7, 10, 13, 16, 19 and 22. :25 is after the later of those. Without `--every-run` the program still skips 03/09/15/21.
- Retention stays `15 0,6,12,18` and `--retain 5`. Five completed runs is about 15 hours at this cadence. Retain does not take the writer lock. A second writer still exits when the lock is held.

## 2026-11-18 — class column is Numba, gzip starts after the fork

- The class diagnosis has two copies. `classes.py` is the reference. `classes_numba.py` is what the job calls: one full hour matched in all twelve blocks. It reads half-level `wind_w`, not the averaged vertical tile.
- The gzip thread for the previous hour starts only after that hour's `Pool()` exists, and it is joined before the next `Pool()`. A thread alive across `fork` is the failure. Numba is compiled in the parent before the first fork, with `NUMBA_NUM_THREADS=1` and no `prange`.

## 2026-11-18 — /wolkerl keeps five completed runs

- `publish` used to delete every completed run except the one just renamed and the one `latest.json` had named. That left two run directories. It now leaves completed runs in place and still removes a leftover `.partial`.
- Retention is `wolkerl-tiles --out /wolkerl --retain 5`, cron `15 0,6,12,18`. It keeps the five newest `YYYYMMDDHH` directories and the run `latest.json` names. It does not touch `.partial` or `preview`. It deletes the older runs even when a writer holds `/wolkerl/.writer.lock`.

## 2026-11-17 — full ICON-D2 grid, every second run

- `wolkerl-tiles` writes the regular grid to `/wolkerl`: lat0 43.18, lon0 −3.94, 0.02°, 746×1215, 12×20 tiles. `--region alps` remains for a crop. There is no second Alps tree. The installed cron writes every init; see the 2026-11-18 schedule note. Without `--every-run` the program still skips 03/09/15/21.
- 129458 of 906390 regular points have no native cell within 4 km. They stay missing: clouds `f = 0` and `b = 0`, surface and static use the missing codes. Do not fill them from a farther cell. Wind stays 0; that layer has no missing code.
- The job snapshots one field at a time under `<run>.partial/scratch` and writes one hour at a time. Holding every hour in RAM does not fit this machine. Calibration and `regional_floor` still run on the whole grid, not per tile. The scratch is removed before `publish`.
- If either `meta.json` init changes during the snapshot, delete the partial and leave `latest.json`. After the snapshot matches, a later ingest must not discard the run. `latest.json` changes only in `publish`.
- A full run is about 3 hours. On the Alps crop the 12Z run was 1823 s: read 76 s, diagnosis 1258 s, gzip 489 s. The read is the native files and does not scale. Diagnosis and gzip scale with the 5.68× point count.
- Horizontal wind is int8, step 0.5 through code 80, then four times coarser (`knee` 80, `steep` 4), top 134 m/s. `vertical` is kind 6: w on the full level is the mean of half levels N and N+1, and level 65 uses `wind_w_level66`. Its step is 0.1 with the same knee, top 26.8 m/s. The class diagnosis still reads the half level, not that mean.

## 2026-11-16 — visibility, haze, and cloud classes are Python

- `wolkerl-tiles` transcribes 3DWx `7a914187a9570ef701e22af809daa82e667b6230` and meteokit `53f1f1455d6e577d33519db65540fb3da797e45c`. `index.json` names both under `diagnostics`. The cron does not call Node. A later change in `cloudtype.js` or the visibility diagnosis is copied into Python, and those two strings move with it.
- Native files have no `VIS`. The job fills the existing visibility block and writes `"visibility": "computed"`. A column that does not reach above 540 m stays 65535. There is no native `rain_water`, `snow_water`, or `graupel_water`, so the diagnosis uses the surface rain and snowfall rates.
- `haze` is kind 5. Relative humidity is over water from QV and capped at 100 %. Heights are written only when the class is FG or BR and `hazeLayer` returns a layer.
- `classes` is kind 7, twelve blocks, level 0 at the bottom. `wind_w_levelN` is W on half level N. The regional floor is the lowest finite orography within 10 km; a missing cell does not wipe its neighbours. Fractions are rounded after a float32 store, the same way `buildClassVolume` reads them back.
- The diluted equilibrium level uses the average buoyancy of the step, `(buoy_prev + buoy2) / 2 * dz`, the same test as meteokit `buoyAvg2`. The buoyancy at the top of the step alone leaves that level too high, and shower columns come out Cu where the pinned code says Sc.

## 2026-11-16 — 3DWx surface block 3 is snowfall_height

- `wolkerl-tiles` writes nine surface blocks. `snowfall_height` is the third, i16 metres MSL, missing −32768. It is `SNOWLMT` from `dwd_icon_d2_native/snowfall_height`. The om series steps by 10 m. A column that never reaches the wet-bulb threshold is the missing code. `snow_height` is the last block, snow depth on the ground from `snow_depth`, i16 with a 1 cm step.
- Native files have `specific_humidity` on full levels 1–65 and `wind_w` on half levels 1–66. `wind_w_levelN` is W on half level N, the upper interface of full level N. Full level N sits between half levels N and N+1; half level 66 is the surface. It is not averaged onto the full level.
- Native files do not have `rain_water`, `snow_water`, or `graupel_water`. The regular tree `/open-meteo/dwd_icon_d2` stores those three on full levels 63–65 only (`qr`, `qs`, `qg`, g/kg). `rain` on the native surface tree is `rain_gsp`. There is no native `VIS`.

## 2026-10-28 — model orography is part of the surface download

- `--group heidiVars`, `heidiSurface`, and realm `"heidi"` are gone. ArgumentParser rejects `--group heidiVars`.
- The installed parent job is `--group surface`. It writes parent `latest.json`. `model_elevation` and `surface_pressure_model` are in `surface`, `all`, and `surfaceAndPressure` when `countEnsembleMember == 1`. `ensembleOmitted` drops both when the count is greater than 1, so the `HSURF_raw` copy does not run on an ensemble.
- `surface_pressure_model` stores the previous run, same as `pressure_msl`. It is still not elevation-correctable.
- Two writers with realm nil still overwrite `latest.json` and the spatial file. Do not add a second parent surface job on the same run.
- `icon-native --group surface` regrids onto `dwd_icon` unless the command passes `--skip-regridding`. The documented global line passes it. `model_elevation` is copied to the parent writer only.
- The test D2 log is `icon-d2_surface.log`. The chart row is `icon-d2-next/surface`. Production lat-lon crons still run `heidiVars` on the other binary. Do not point those lines at this binary until it is the one installed there.

## 2026-10-16 — native ICON model levels on `redo-modellevels`

Branch is a port onto `upstream-1.7.0` native grids (`65c6a804`). Do not rebase `modellevel-cand`. The live oracle is HTTP `https://open-meteo.wetterheidi.de`, which is ahead of local `modellevel-cand` tip `cbb1d375`. That host is regular lat-lon, so temperatures at the same lat/lon will not match a native server. Heights should, within 1 m.

### Placement the user settled

- No third domain. Parent native domain holds the surface download, pressure levels, `hhl.om`, masked HSURF, and `HSURF_raw`. The existing `_native_model_level` sibling holds both the 80/120/180 m fields and the full column.
- `--group modelLevel` keeps its 1.7.0 meaning: surface variables whose DWD category is `model-level` (u/v/t at 80, 120, 180 m). Store them. The user cancelled the idea of serving those names as a read of levels `N−2`/`N−3`/`N−4` and dropping the second store.
- Realm `"heidi"` is gone. Two writers with realm nil still overwrite `latest.json` and the spatial file.
- Sibling realm for `modelLevel` stays nil, so the file is `latest.json`. `VariableGroup.realm` returns `"model-level"` for that group and is passed only to the parent writer. Pass `siblingRealm` (`"hires-temp"` for `hiresTemp`, otherwise nil) to the sibling writer. Two writers with realm nil overwrite `latest.json` and the spatial file.
- Cron targets the parent (`icon-d2-native`, `icon-eu-native`, `icon-native`). The sibling CLI name rejects anything but `--group modelLevel` (`DownloadIconCommand`, the `modelLevelParent` guard).
- `--max-forecast-hour` is an optional `Int` and keeps a step when `leadHours <=` the value, so 24 includes hour 24. Only the global cron lines pass it (`24`). Do not put `144` on EU. Uncapped lengths come from `getDownloadForecastSteps`: EU 120 h on 00/06/12/18 and 30 h on the side runs, global 120 h on 06/18 and 180 h on 00/12.
- Diverted variables (`IconModelLevelVariable(rawValue:)` matches both the 80/120/180 names and `<var>_levelN`) go to the sibling and must return before the remapper. Copying them into regular `dwd_icon` was rejected. No column on EPS or `icon-d2-native-15min`.
- `finalise()` writes nothing when a writer has zero handles, so an empty parent writer during a sibling-only group is safe.
- `--update-meta` is gone. Upstream `#2241` writes `static/meta.json` for every time-series convert with `writeUpdateJson`, so a `hiresTemp` run no longer needs a flag to pass the old surface-variable allow-list. `static/meta.json` is still separate from `data_spatial/latest_*.json`. Realm does not replace it.
- `convert` ignores its domain argument and groups handles by `handle.domain`. `hiresTemp` handles are the sibling, so that job advances the sibling meta. The surface download advances the parent. A pressure-only ensemble download sets `writeUpdateJson` false so it does not replace the surface run's meta. `data_end_time` is exclusive: start of the last timestep plus `dtSeconds`. Deployed crons must drop `--update-meta`; ArgumentParser rejects the unknown flag.
- Download deadline stays hard-coded: 2 h for D2, 5 h otherwise. The user dropped `--connections-per-host`, `--deadline-hours`, and putting the Curl URL on retry logs.

### Reader

- There is no `IconReader.swift` on 1.7.0. Reads go through `GenericReader` and `VariableHourlyDeriver`.
- `DerivedMapping` closures are synchronous. The HHL read is async, so height cannot be a deriver closure. Derivation is in `IconModelLevelReader.get()`.
- An overload of `makeDerivedHourly` on `IconNativeDomain` is not called through `any GenericDomain`. The intercept is in `DomainReaderMapping.Source.makeReader`, comparing the metatype to `IconModelLevelVariable.self`.
- `GenericReaderCached` wraps `GenericReader` only. `VariableHourlyDeriver` accepts any `GenericReaderProtocol`, so the model-level reader is passed in directly.
- A missing time-series file reads back as NaN, it does not throw. `GenericReaderMulti` walks readers from last to first and stops when the series has no NaN. The sibling is listed after the parent, so a finite sibling series wins.
- `getDeriverMap` for `temperature_80m` / `120m` / `180m` aliases to 100/150/200 m for every reader. The stored files are used only when `Reader.MixingVar.self == IconModelLevelVariable.self`. Wind 80/120/180 m already prefers `wind_u_component_80m` when that raw name exists. The parent `IconSurfaceVariable` has those names, so the parent attempts the read, gets NaN, and the sibling fills it.
- `HeightVariableRespresentable` formats raw values as `<name>_<metres>m`. `<var>_levelN` needs `ForecastHeightVariable.modelLevel` and `init?(rawValue:)` / `rawValue` on the struct itself. A protocol-extension default stays the witness if the type only adds the method in an extension.
- Full-level height ASL is the mean of half levels `N` and `N+1` (`hs[fullLevel - 1]` and `hs[fullLevel]`). Half-level count is `N+1`.
- `hhl.om` is `[ny, nx, nHalf]`, level last. Native grids have `ny = 1` and `nx = pointCount`. Compression is `.pfor_delta2d` (32-bit). Global tops near 75 km overflow int16. Download HHL with v1 `getGribUrl` (`("HHL", "model-level", level)`), not the old v0 CDO path from `fix-timeouts`.
- Only `--group hiresTemp` with a sibling downloads HHL. DWD v1 EPS feeds have HHL only on the lowest levels (icon-eps 99–121, icon-eu-eps 72–75, icon-d2-eps 56–66), and Curl retries a 404 until the deadline. `writeOmFile(file:)` traps on an existing file, so `hhl.om` and `HSURF_raw` are checked again just before writing.
- AGL heights subtract the last HHL half level (HSURF), not `reader.modelElevation`, which is −999 masked and NaN off-grid.
- Out-of-range levels throw `IconModelLevelError` with `1...N` in the description. The wetterheidi host returns that sentence as plain text with HTTP 200, and its domain string is `icon-d2-15min`. Lock the range. Leave the domain string as whatever `IconNativeDomain` raw value the server actually is.
- `wind_w` uses `.metrePerSecondNotUnitConverted`, so `windspeed_unit` does not touch it. Default wind speed for the other wind fields is km/h.
- Specific humidity, cloud water, and cloud ice set `omFileCompression` to `.pfor_delta2d_int16_logarithmic`. `compression(or:)` keeps a caller-supplied compression when the variable is still the default int16, because GloFas passes logarithmic for a whole `convert()` call.
- JSON/CSV/XLSX use `SiUnit.apiSignificantDigits` (5 for `.gramPerKilogram`). `json.loads` drops a trailing zero, so a regression against the host has to look at the raw JSON (`7.50550`), not the parsed float.
- FlatBuffers has `undefined = 0` and no model-level field. Every `_levelN` name maps to `.undefined`, including `temperature_level65`; `altitude: level` made it read as 65 m. `surface_pressure_model` and `model_elevation` are also `.undefined`. JSON and CSV are the API.
- `pressure_levelN` uses logarithmic int16 with scalefactor 10000. Linear 0.1 hPa stored global upper levels as 0.

### Surface and static files

- `model_elevation` and `surface_pressure_model` belong to deterministic `surface`, `all`, and `surfaceAndPressure`. `ensembleOmitted` keeps them off ensemble lists. `getVarAndLevel` returning nil still skips unpublished fields such as `VIS`.
- `cloud_base` is DWD `CEILING`, EU and D2 only. Global `clc` levels below `cloudCoverMinimumModelLevel` (39 global, 1 otherwise) are skipped for every hour inside `skipHour`.
- `model_elevation` returns nil from `getVarAndLevel` and is written each hour from `HSURF_raw`. `surface_pressure_model` is `PS` in hPa. On EPS domains the early switch hits `default: return nil` before the main mapping, which keeps it from downloading `PS` a second time under `pressure_msl`.
- `convertSurfaceElevation` returns when the masked file and `HSURF_raw` already exist. It does not delete them. The `FR_LAKE` mask applies only after those files are removed, on the parent and the remapped `dwd_icon` copy.
- The mask is `DownloadIconCommand.maskOpenSea`. Open sea is −999 when `FR_LAND + FR_LAKE < 0.5`. Exactly 0.5 keeps HSURF. `IconLakeElevationTests` covers that without GRIB. On a live lake, `elevation` equals `model_elevation` and `height_agl` of the lowest full level is about 10 m. Elevation 0 with a raw HSURF near 580 m would be the mask. A native nearest cell tens of metres off the lat-lon cell or off DEM90 is a different grid point, not a failed mask (Starnberger See 47.86N 11.29E: native 614 m, wetterheidi 584 m, DEM90 637 m).
- `DEM_DOWNSCALING` defaults to on. `false` makes an omitted `elevation` store `.nan` and skip DEM90, terrain matching, and the lapse in `GenericReader.scale`. The query call site passes `nil` when the parameter is omitted. A default argument of `.nan` is `Optional.some`, so it does not take that path. An explicit numeric `elevation=` still corrects. The switch is process-wide.

### Build and tests

- `swift build` inside the sandbox fails reading `.git/hooks` in `.build/checkouts` (EROFS, code 30). Rebuild with permissions that disable the sandbox.
- `swift test --filter 'IconHhlTests|SiUnitTests|IconLakeElevationTests'` is the local check. `scripts/icon_model_level_regression.py` is the host check. `--host` and `--model icon_d2=dwd_icon_d2_native` point it at a native server. HHL fixtures in tests are `ny = 1`.
- `#expect(optionalFloat == (22000 + 19402) / 2)` fails although the arithmetic is exact: against `Float?` the literal expression is not typed as `Float`. Write the expected value as `Float(20701)`.
- Compare a native server to wetterheidi with `cell_selection=nearest`, `start_date`/`end_date` (those reject `forecast_days`), and `windspeed_unit=ms`. Local model name is `dwd_icon_d2_native`; the oracle is `icon_d2`. Pin `elevation=` for a tight temperature check. wetterheidi parses `model_elevation` and `_levelN` on `/v1/dwd-icon`. `snowfall_convective_water_equivalent` is not a `VariableHourly` case; one unknown name makes the whole hourly list HTTP 400. This host sets `DEM_DOWNSCALING=false`, so the returned elevation is the model cell.
- The ingest chart tails a log from the end when the file already exists at startup, because backfill has read it. A log created after startup, such as `/open-meteo-next/log/icon-d2_surface.log`, has to be read from the first byte or that finished run never becomes a bar.
- A missing native domain currently answers HTTP 500 `Something went wrong.`, not a clean missing-domain error. The 2026-10-16 note that EU and D2 had both finished was early: only `dwd_icon_d2_native` and its sibling were on disk, both meta files on the 21:00 UTC run. Do not treat one finished log as both domains.
