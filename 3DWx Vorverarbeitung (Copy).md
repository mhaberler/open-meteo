# 3DWx: Vorverarbeitung auf dem Datenserver

Stand: 2026-11-06, Version 1 des Formats (Entwurf).

## Worum es geht

3DWx zeigt ICON-D2-Wolken als 3D-Volumen im Browser. Bisher holt der Browser für ein kleines Gebiet alle Felder über `/v1/forecast` und rechnet selbst. Das sind sechs POST-Abfragen je Stunde, 10–25 s Ladezeit und damit keine Chance auf ganz ICON-D2.

Der Job soll nach jedem eingelesenen Lauf für jede Vorhersagestunde **kleine Binärkacheln** schreiben, die ein Webserver statisch ausliefert. Der Browser lädt nur die Kacheln, die er braucht.

Der Job rechnet wenig: pro Stunde zwei abgeleitete Felder, der Rest wird nur umkodiert. Die vertikale Umrechnung und die ganze Darstellung bleiben im Browser.

Eine lauffähige Referenzimplementierung liegt in \[`tools/preprocess_reference.py`\](../tools/preprocess_reference.py) (Python + numpy). Sie ist maßgeblich, wenn dieses Dokument und der Code auseinanderlaufen. Ihre Ergebnisse stimmen für die getestete Stunde mit dem Browser-Prototyp überein (siehe „Prüfen“).

## Überblick

Nach jedem fertig eingelesenen ICON-D2-Lauf:

1. Für jede Vorhersagestunde die Eingangsfelder lesen (alle Punkte, Level 7–65).
2. Die Kondensat-Quote der Stunde kalibrieren (zwei Zahlen).
3. Daraus `f` und `b` je Punkt und Level berechnen.
4. `f` und `b` (Inhalt `clouds`), `u` und `v` (Inhalt `wind`) sowie die Bodenfelder (Inhalt `surface`) kodieren und je Inhalt in eigene Kacheln schreiben.
5. Einmal je Lauf die statischen Kacheln schreiben (Orographie, Level-Höhen).
6. `index.json` schreiben, zuletzt `latest.json` atomar ersetzen.
7. Ältere Läufe löschen.

Jeder Inhalt ist eine eigene Datei. Ein späterer Inhalt ist dadurch nur noch eine weitere Rechenfunktion, Kacheln, Veröffentlichung und Aufbewahrung bleiben gleich. Der Browser lädt nur, was gerade eingeschaltet ist.

## Eingangsfelder

Level 7–65 (59 Level, oberstes etwa 11,9 km über Grund). Namen wie in der Open-Meteo-Abfrage, jeweils `<name>_level<N>`:

| Feld | Name | Einheit | ICON | Wie oft |
| --- | --- | --- | --- | --- |
| Bedeckungsgrad | `cloud_cover` | % | CLC | je Stunde |
| Wolkenwasser | `cloud_water` | g/kg | QC | je Stunde |
| Wolkeneis | `cloud_ice` | g/kg | QI | je Stunde |
| Temperatur | `temperature` | °C | T | je Stunde |
| Wind Ost | `wind_u_component` | m/s | U | je Stunde |
| Wind Nord | `wind_v_component` | m/s | V | je Stunde |
| Luftdruck | `pressure` | hPa | P | je Stunde, s. u. |
| Höhe über Modellgrund | `height_agl` | m | aus HHL | einmal je Lauf |
| Modellorographie | `elevation` der Antwort | m | HSURF | einmal je Lauf |

Bodenfelder für den Inhalt `surface`, je Stunde, unverändert durchgereicht (Modellwerte auf Modellhöhe):

| Feld | Name | Einheit |
| --- | --- | --- |
| Niederschlag | `precipitation` | mm je Stunde |
| Schneefall | `snowfall` | cm je Stunde |
| Wettercode | `weather_code` | WMO-Code |
| Sichtweite | `visibility` | m |
| Temperatur 2 m | `temperature_2m` | °C |
| Taupunkt 2 m | `dew_point_2m` | °C |
| CAPE | `cape` | J/kg |

Zum Druck: Er ändert sich über einen Tag um weniger als 0,1 %. Der Prototyp und der Referenzcode laden ihn nur einmal je Lauf. Ist er auf dem Server ohnehin je Stunde greifbar, nimm den der jeweiligen Stunde.

Punkte: das reguläre ICON-D2-Gitter, 1215 × 746 Punkte, 0,02°, Ursprung 43,18° N / −3,94° O.

## Berechnung

`f` und `b` beschreiben eine Wolke: `f` ist der Wolkenanteil (0…1), `b` die Extinktion **in** der Wolke relativ zu β_ref = 0,03 /m.

Hilfsgrößen, mit T in °C, p in hPa, Mengen in g/kg:

```
wl(T)  = clamp((T + 38) / 38, 0, 1)                 Anteil flüssig
ew(T)  = 6,112 · exp(17,62·T / (243,12 + T))        hPa
ei(T)  = 6,112 · exp(22,46·T / (272,62 + T))        hPa
e      = wl·ew + (1 − wl)·ei
qsat   = 1000 · 0,622 · e / max(p − 0,378·e, 1)     g/kg
rho    = p · 100 / (287,05 · (T + 273,15))          kg/m³
beta(qc, qi, rho) = rho · (0,15·qc + 0,05·qi)       1/m
```

### Schritt 1: Kalibrierung je Stunde

ICON meldet oft Bedeckung, auch bei 100 % Feuchte, ohne gitterskaliges QC/QI. Das sind subskalige Wolken, deren Wasser nur in `tot_qc_dia`/`tot_qi_dia` läge, und die sind beim DWD nicht frei verfügbar. Deshalb wird das Kondensat dieser Zellen als Anteil r von q_sat geschätzt. r wird je Stunde an den Zellen gemessen, die echtes Kondensat haben.

Über **alle** Punkte und Level der Stunde, mit f = cloud_cover/100 und q = max(qc,0) + max(qi,0):

- Stichprobe: f ≥ 0,5 und q ≥ 0,001 g/kg und T gültig
- r = q / f / qsat
- getrennt: Wasser, wenn qc ≥ qi, sonst Eis
- r_wasser, r_eis = Median der jeweiligen Gruppe (Element an Position `n/2` der sortierten Werte), begrenzt auf \[0,003; 0,3\]
- bei weniger als 30 Stichproben: 0,03

Die beiden Werte und die Stichprobenzahlen kommen in `index.json`. Sie steuern nichts im Browser, sondern werden nur angezeigt.

### Schritt 2: f und b je Punkt und Level

```
f = max(cloud_cover, 0) / 100

wenn f = 0:              b = 0
sonst wenn qc+qi ≥ 0,001:   (Kondensat vorhanden)
    k    = 1 / max(f, 0,1)
    β    = beta(qc·k, qi·k, rho)
    b    = β / 0,03
sonst:                      (Bedeckung ohne Kondensat)
    q    = (wl·r_wasser + (1 − wl)·r_eis) · qsat
    β    = beta(q·wl, q·(1 − wl), rho)
    b    = β / 0,03
```

Fehlende Werte: cloud_cover, qc und qi zählen als 0. Fehlt T, nimmt der Referenzcode 15 °C. Das sollte auf dem Server nicht vorkommen.

## Kacheln

- 64 × 64 Punkte, Schrittweite 63: Nachbarkacheln teilen sich eine Randreihe, der Browser kann so ohne Nachbarkachel interpolieren.
- Kachel `(ty, tx)` umfasst die Gitterindizes `j = ty·63 … min(ty·63 + 63, nlat − 1)` (j = 0 im Süden) und `i = tx·63 … min(tx·63 + 63, nlon − 1)` (i = 0 im Westen).
- Für ICON-D2 ergibt das 20 × 12 = 240 Kacheln. Randkacheln dürfen kleiner sein, ihre Größe steht im Dateikopf.

## Dateiformat

Alles little endian. Jede Datei beginnt mit 16 Byte Kopf:

| Byte | Typ | Inhalt |
| --- | --- | --- |
| 0–3 | ASCII | `3DWX` |
| 4–5 | u16 | Version = 1 |
| 6–7 | u16 | Art: 1 = `clouds`, 2 = statisch, 3 = `wind`, 4 = `surface` |
| 8–9 | u16 | nx |
| 10–11 | u16 | ny |
| 12–13 | u16 | nlev (59), bei `surface` die Anzahl der Blöcke (7) |
| 14–15 | u16 | reserviert, 0 |

Array-Reihenfolge: Level von **unten nach oben** (Index 0 = ICON-Level 65, Index 58 = Level 7), Breite von Süd nach Nord, Länge von West nach Ost. Die Länge läuft am schnellsten: `index = (l · ny + j) · nx + i`.

\*\*`clouds`\*\* (Art 1): nach dem Kopf zwei Blöcke mit je `nlev · ny · nx` Byte:

| Block | Typ | Kodierung |
| --- | --- | --- |
| f | u8 | `round(clamp(f, 0, 1) · 255)` |
| b | u8 | `round(255 · ln(1 + b/0,02) / ln(1 + 32/0,02))`, b vorher auf \[0, 32\] begrenzt |

\*\*`wind`\*\* (Art 3): nach dem Kopf zwei Blöcke mit je `nlev · ny · nx` Byte:

| Block | Typ | Kodierung |
| --- | --- | --- |
| u | i8 | `clamp(round(u / 0,5), −127, 127)`, Schritt 0,5 m/s |
| v | i8 | wie u |

Über 63,5 m/s wird der Wind gekappt. Das betrifft nur Cirrus im Jetstream und stört die Darstellung nicht.

\*\*`surface`\*\* (Art 4): nach dem Kopf sieben Blöcke mit je `ny · nx` Werten zu 16 Bit, also je `2 · ny · nx` Byte, in dieser Reihenfolge:

| Block | Typ | Wert = Code · | Fehlwert |
| --- | --- | --- | --- |
| `precipitation` | u16 | 0,01 mm | 65535 |
| `snowfall` | u16 | 0,01 cm | 65535 |
| `weather_code` | u16 | 1 | 65535 |
| `visibility` | u16 | 10 m | 65535 |
| `temperature_2m` | i16 | 0,01 °C | −32768 |
| `dew_point_2m` | i16 | 0,01 °C | −32768 |
| `cape` | u16 | 1 J/kg | 65535 |

Die Sichtweite reicht so bis 655 km.

**Statische Datei** (Art 2): nach dem Kopf

| Block | Typ | Größe |
| --- | --- | --- |
| Orographie | i16, m, gerundet | `ny · nx` Werte |
| height_agl | u16, m, gerundet | `nlev · ny · nx` Werte |

## Verzeichnisse

```
<basis>/latest.json                         {"run": "2026110615", "index": "2026110615/index.json"}
<basis>/<RUN>/index.json                    Metadaten des Laufs
<basis>/<RUN>/static/<ty>_<tx>.bin          statische Kacheln
<basis>/<RUN>/<VALID>/clouds/<ty>_<tx>.bin  Stundenkacheln, je Inhalt ein Unterordner
<basis>/<RUN>/<VALID>/wind/<ty>_<tx>.bin
<basis>/<RUN>/<VALID>/surface/<ty>_<tx>.bin
```

`RUN` und `VALID` sind `JJJJMMTTHH` in UTC (Laufbeginn bzw. Gültigkeitszeit).

`index.json` (Beispiel gekürzt, das vollständige Schema schreibt der Referenzcode):

```
{
  "version": 1,
  "model": "icon_d2",
  "run_init": 1793977200,
  "grid": {"lat0": 43.18, "lon0": -3.94, "dlat": 0.02, "dlon": 0.02, "nlat": 746, "nlon": 1215},
  "levels": [65, 64, "…", 7],
  "tile": {"size": 64, "stride": 63, "nty": 12, "ntx": 20},
  "layers": {"clouds": {"…": "…"}, "wind": {"…": "…"}, "surface": {"…": "…"}},
  "hours": [
    {"valid": 1794135600, "dir": "2026110811",
     "calib": {"water": 0.022, "ice": 0.03, "nWater": 1739, "nIce": 0}}
  ]
}
```

**Veröffentlichung:** Erst alle Kacheln und `index.json` schreiben, zuletzt `latest.json` per Umbenennen ersetzen. Clients sehen so nie einen halben Lauf.

**Aufbewahrung:** den aktuellen und den vorherigen Lauf behalten. Ein Browser, der gerade noch den alten Lauf zeigt, soll nicht ins Leere greifen.

## Auslieferung

- Statisch über HTTPS, gern im vorhandenen Caddy.
- CORS offen wie bei `/v1/forecast` (`Access-Control-Allow-Origin`).
- Komprimiert ausliefern. Der Referenzcode legt `.gz` daneben, Caddy kann das mit `file_server { precompressed gzip }`. On-the-fly-Komprimierung geht auch.
- `Cache-Control`: lange und `immutable` für alles unter `<RUN>/`, `no-cache` für `latest.json`.

## Größen und Rechenzeit

**Gemessen** an zwei echten Stunden im Testgebiet, größere Kachel mit 64 × 41 Punkten, gzip -9:

| Inhalt | roh | gzip, lockere Bewölkung (So 08.11. 11 UTC) | gzip, dichte Bewölkung (Sa 07.11. 11 UTC) |
| --- | --- | --- | --- |
| `clouds` | 302 KB | 33 KB | 104 KB |
| `wind` | 302 KB | 51 KB | 57 KB |
| `surface` | 36 KB | 10 KB | 9 KB |

Rechnen und Schreiben dauerte für das Testgebiet (81 × 41 Punkte, ein Kern, Python + numpy, die Stunde mit dichter Bewölkung) 0,16 s.

**Hochgerechnet**, nicht gemessen, also nur als Größenordnung:

|  | geschätzt |
| --- | --- |
| alle Inhalte einer Stunde, Kachel 64 × 64 | etwa 150–270 KB gzip |
| ein Lauf, ganz ICON-D2 (240 Kacheln × 49 Stunden) | etwa 2–3 GB gzip, Wetterlage entscheidet |
| davon `surface` | etwa 200 MB |
| statische Kacheln je Lauf | etwa 65 MB gzip |
| Rechenzeit ganz ICON-D2 | etwa 1 min je Stunde auf einem Kern, also rund 36 min je Lauf auf einem Kern oder 9 min auf vier |

Die Rechenzeit gilt ohne das Einlesen der Felder. Dazu kommt die Rohform, falls neben `.gz` auch `.bin` liegen bleiben soll (etwa die vier- bis siebenfache Größe). Reicht die Komprimierung beim Ausliefern, genügt eine Form.

## Ausbaustufen

**Stufe 1, jetzt:** `clouds`, `wind`, `surface` und die statischen Kacheln wie oben. Gebietsweise möglich: erst die Alpen, also die Kacheln `ty = 1…4`, `tx = 7…16` (etwa 44,4–49,5° N, 4,9–17,5° O). Das sind 40 Kacheln, etwa ein Sechstel des Speichers, bei gleichem Format und Ablauf. Danach ganz ICON-D2 mit 240 Kacheln.

**Stufe 2, später, erst wenn die Darstellung im Browser steht:** ein Inhalt `column` mit Kennzahlen je Spalte und Stunde, ebenfalls 2D:

- Nullgradgrenze und Schneefallgrenze (Feuchttemperatur)
- Obergrenze von Nebel und Dunst
- Basis, Oberrand und Art der Konvektion

Diese Werte berechnet `meteokit` heute für das GRAMET, in JavaScript. Sie sollen nicht in eine zweite Sprache übersetzt werden, weil zwei Fassungen derselben Schwellen erfahrungsgemäß auseinanderlaufen. Stattdessen läuft `meteokit` selbst in Node auf dem Server. Das braucht Node und ein Auschecken von `meteokit`.

Zum Aufwand gibt es erst eine Messung an einer ruhigen Novemberspalte, auf einem Kern und ganz ICON-D2 hochgerechnet: etwa 0,8 h je Lauf für die Parcel-Rechnung. An einem Gewittertag kann es deutlich mehr sein. Die Details folgen, sobald klar ist, welche Teile gebraucht werden. Für Stufe 1 ist nichts davon nötig.

**Später:** gröbere Detailstufen für Übersichten, damit der Browser beim weiten Herauszoomen nicht alle Kacheln laden muss.

## Prüfen

```
python3 tools/preprocess_reference.py --demo /tmp/3dwx-out --hour 2026-11-08T11:00
```

Das holt die Felder eines kleinen Gebiets über die API, rechnet und schreibt die Dateien nach `/tmp/3dwx-out`. Eigene Ausgaben lassen sich damit vergleichen, solange derselbe Lauf und dasselbe Gebiet verwendet werden und die Kalibrierung nur über dieses Gebiet läuft. Kodierte Werte dürfen wegen der Rundung um ±1 abweichen.

Die Referenz für Lauf 2026110615, Stunde 2026110811, kalibriert nur über das Testgebiet: Wasser 2,2 % aus 1739 Zellen, Eis Standardwert 3 %. Dasselbe zeigt der Browser-Prototyp. Über die ganze Domäne ergeben sich andere Werte.

## Offene Fragen an Michael

1. **Basis-URL und Pfad:** Unter welcher Adresse sollen die Dateien liegen? Vorschlag: `https://open-meteo.wetterheidi.de/3dwx/icon_d2/`.
2. **Sprache:** Stufe 2 läuft ohnehin in Node. Wäre Node auf dem Server in Ordnung, und soll dann gleich der ganze Job in Node laufen? Dann schreiben wir die Referenz in JavaScript um. Python + numpy oder der Swift-Code von Open-Meteo gehen für Stufe 1 ebenso, das Format ist unabhängig davon.
3. **Auslöser:** Gibt es nach dem Einlesen eines Laufs einen Punkt, an dem der Job starten kann, oder soll er `meta.json` beobachten?
4. **Speicher:** Sind rund 2–3 GB je Lauf (zwei Läufe gleichzeitig) in Ordnung, oder starten wir mit den Alpen?
5. **Lauflänge:** Rechne ich richtig mit 49 Stunden (0–48) für jeden Lauf?
6. **Regen, Schnee, Graupel:** Gibt es QR, QS und QG auf Modellleveln, und unter welchem Namen? Das wäre für später, Stufe 1 und 2 brauchen sie nicht. Geratene Namen wie `rain_water_level40` lehnt der Server ab.

## Referenzcode

`tools/preprocess_reference.py`, Python + numpy

```
#!/usr/bin/env python3
"""
3DWx – Referenzimplementierung der serverseitigen Vorverarbeitung.

Beschreibt in ausführbarer Form, was je Modelllauf und Stunde gerechnet und
geschrieben werden muss (Spezifikation: docs/VORVERARBEITUNG.md). Die Formeln
entsprechen 1:1 dem, was der Browser-Prototyp heute selbst rechnet
(src/data.js, Quelle "Bedeckung + Wasser/Eis").

Kern ist unabhängig von der Datenquelle: alle Funktionen arbeiten auf
numpy-Arrays der Form (nlev, nlat, nlon) mit
  - Levelachse von UNTEN nach OBEN (ICON-Level 65, 64, …, 7),
  - Breitenachse von SÜD nach NORD,
  - Längenachse von WEST nach OST.
Wie die Arrays aus den eigenen Datenbeständen gelesen werden, bleibt dem
Server überlassen.

Demo/Test (holt die Felder über die Open-Meteo-API, für ein kleines Gebiet):
    python3 tools/preprocess_reference.py --demo /tmp/3dwx-out
    python3 tools/preprocess_reference.py --demo /tmp/3dwx-out --hour 2026-11-08T11:00

Nur Standardbibliothek + numpy.
"""

from __future__ import annotations

import argparse
import gzip
import json
import math
import os
import struct
import sys
import time
import urllib.parse
import urllib.request
from datetime import datetime, timezone

import numpy as np

# --------------------------------------------------------------------------
# Konstanten (müssen zu index.json "encoding" passen)
# --------------------------------------------------------------------------

LEVEL_TOP = 7            # ICON-Level 7 ≈ 11,9 km über Grund
LEVEL_BOTTOM = 65        # ICON-D2: unterstes Level (~10 m über Grund)
LEVELS = list(range(LEVEL_BOTTOM, LEVEL_TOP - 1, -1))  # unten -> oben, 59 Level

BETA_REF = 0.03          # 1/m: b = 1 entspricht dieser Extinktion
Q_RESOLVED = 1e-3        # g/kg: ab hier gilt das Kondensat als "aufgelöst"
RATIO_DEFAULT = 0.03     # Kondensat-Quote, wenn eine Stunde zu wenig Stichproben hat
RATIO_MIN, RATIO_MAX = 0.003, 0.3
MIN_SAMPLES = 30

# b-Kodierung (logarithmisch, uint8): b = B0 * (exp(code/255 * ln(1 + BMAX/B0)) - 1)
B0 = 0.02
BMAX = 32.0
# Wind-Kodierung (int8): Wert * WIND_STEP = m/s
WIND_STEP = 0.5

TILE = 64                # Punkte je Kachelkante
STRIDE = 63              # Kacheln überlappen um 1 Punkt (gemeinsame Randreihe)

MAGIC = b"3DWX"
VERSION = 1
KIND_CLOUDS = 1
KIND_STATIC = 2
KIND_WIND = 3
KIND_SURFACE = 4

# Inhalt "surface": 2D-Felder je Stunde, je Block ny·nx Werte zu 16 Bit.
# (Name, Open-Meteo-Variable, numpy-Typ, Skalierung: Wert = code * scale)
SURFACE_FIELDS = [
    ("precipitation", "precipitation", "<u2", 0.01),   # mm je Stunde
    ("snowfall", "snowfall", "<u2", 0.01),             # cm je Stunde
    ("weather_code", "weather_code", "<u2", 1),        # WMO-Code
    ("visibility", "visibility", "<u2", 10),           # m
    ("temperature_2m", "temperature_2m", "<i2", 0.01), # °C
    ("dew_point_2m", "dew_point_2m", "<i2", 0.01),     # °C
    ("cape", "cape", "<u2", 1),                        # J/kg
]
MISSING_U16 = 65535
MISSING_I16 = -32768


# --------------------------------------------------------------------------
# Physik (wie src/data.js)
# --------------------------------------------------------------------------

def liquid_fraction(t_c):
    """Anteil flüssiger Phase: 1 ab 0 °C, 0 unter −38 °C, linear dazwischen."""
    return np.clip((t_c + 38.0) / 38.0, 0.0, 1.0)


def qsat(t_c, p_hpa, wl):
    """Sättigungs-spezifische Feuchte (g/kg), über Wasser/Eis nach Phase geblendet."""
    ew = 6.112 * np.exp(17.62 * t_c / (243.12 + t_c))
    ei = 6.112 * np.exp(22.46 * t_c / (272.62 + t_c))
    e = wl * ew + (1.0 - wl) * ei
    return 1000.0 * 0.622 * e / np.maximum(p_hpa - 0.378 * e, 1.0)


def air_density(p_hpa, t_c):
    """Luftdichte (kg/m³)."""
    return p_hpa * 100.0 / (287.05 * (t_c + 273.15))


def extinction(qc, qi, rho):
    """β (1/m) aus Wolkenwasser/-eis (g/kg): β ≈ 1,5·LWC/(ρw·r_eff), r_eff 10 µm / 30 µm."""
    return rho * (0.15 * np.maximum(qc, 0.0) + 0.05 * np.maximum(qi, 0.0))


def _js_median(a):
    """Median wie im Prototyp: sortiert, Element an Position len//2."""
    s = np.sort(a)
    return float(s[len(s) // 2])


def calibrate(cc, qc, qi, t_c, p_hpa):
    """
    Kondensat-Quote r = Kondensat in der Wolke / q_sat, je Stunde gemessen an den
    Zellen mit aufgelöstem Kondensat (Bedeckung ≥ 50 %), getrennt nach
    überwiegend Wasser / überwiegend Eis.
    """
    f = cc / 100.0
    q = np.maximum(qc, 0.0) + np.maximum(qi, 0.0)
    ok = (f >= 0.5) & (q >= Q_RESOLVED) & np.isfinite(t_c)
    qs = qsat(t_c, p_hpa, liquid_fraction(t_c))
    ratio = np.where(ok, q / np.maximum(f, 1e-6) / qs, np.nan)
    water = ratio[ok & (np.maximum(qc, 0) >= np.maximum(qi, 0))]
    ice = ratio[ok & (np.maximum(qc, 0) < np.maximum(qi, 0))]

    def pick(a):
        if len(a) < MIN_SAMPLES:
            return RATIO_DEFAULT
        return min(RATIO_MAX, max(RATIO_MIN, _js_median(a)))

    return {"water": pick(water), "ice": pick(ice), "nWater": int(len(water)), "nIce": int(len(ice))}


def cloud_fields(cc, qc, qi, t_c, p_hpa, cal):
    """
    f = Wolkenanteil (0…1), b = Extinktion in der Wolke / BETA_REF.
    Zellen mit aufgelöstem Kondensat: Gittermittel -> Wert in der Wolke.
    Zellen mit Bedeckung, aber ohne Kondensat (subskalig): aus q_sat geschätzt.
    """
    f = np.maximum(np.nan_to_num(cc, nan=0.0), 0.0) / 100.0
    t = np.where(np.isfinite(t_c), t_c, 15.0)
    qc0 = np.maximum(np.nan_to_num(qc, nan=0.0), 0.0)
    qi0 = np.maximum(np.nan_to_num(qi, nan=0.0), 0.0)
    rho = air_density(p_hpa, t)

    k = 1.0 / np.maximum(f, 0.1)
    beta_res = extinction(qc0 * k, qi0 * k, rho)

    wl = liquid_fraction(t)
    q_est = (wl * cal["water"] + (1.0 - wl) * cal["ice"]) * qsat(t, p_hpa, wl)
    beta_est = extinction(q_est * wl, q_est * (1.0 - wl), rho)

    beta = np.where(qc0 + qi0 >= Q_RESOLVED, beta_res, beta_est)
    b = np.where(f > 0, beta / BETA_REF, 0.0)
    return f, b


# --------------------------------------------------------------------------
# Kodierung und Dateien
# --------------------------------------------------------------------------

def encode_f(f):
    return np.round(np.clip(f, 0.0, 1.0) * 255.0).astype(np.uint8)


def encode_b(b):
    code = 255.0 * np.log1p(np.clip(b, 0.0, BMAX) / B0) / math.log1p(BMAX / B0)
    return np.round(code).astype(np.uint8)


def decode_b(code):
    return B0 * np.expm1(code.astype(np.float64) / 255.0 * math.log1p(BMAX / B0))


def encode_wind(w):
    return np.clip(np.round(np.nan_to_num(w, nan=0.0) / WIND_STEP), -127, 127).astype(np.int8)


def header(kind, nx, ny, nlev):
    # 16 Byte, little endian: Magic, Version, Art, nx, ny, nlev, reserviert
    return MAGIC + struct.pack("<HHHHHH", VERSION, kind, nx, ny, nlev, 0)


def _join(head, *arrays):
    return head + b"".join(np.ascontiguousarray(a).tobytes() for a in arrays)


def clouds_tile_bytes(f, b):
    """Arrays (nlev, ny, nx) -> Kopf + f | b, je nlev·ny·nx Byte."""
    nlev, ny, nx = f.shape
    return _join(header(KIND_CLOUDS, nx, ny, nlev), encode_f(f), encode_b(b))


def wind_tile_bytes(u, v):
    """Arrays (nlev, ny, nx) -> Kopf + u | v, je nlev·ny·nx Byte."""
    nlev, ny, nx = u.shape
    return _join(header(KIND_WIND, nx, ny, nlev), encode_wind(u), encode_wind(v))


def encode_surface(values, dtype, scale):
    """2D-Feld in 16 Bit; fehlende Werte werden zum Fehlwert des Typs."""
    lo, hi, miss = (0, 65534, MISSING_U16) if dtype == "<u2" else (-32767, 32767, MISSING_I16)
    code = np.round(np.nan_to_num(values, nan=0.0) / scale)
    code = np.where(np.isfinite(values), np.clip(code, lo, hi), miss)
    return code.astype(dtype)


def surface_tile_bytes(surface, j0, j1, i0, i1):
    """surface: {Name: (nlat, nlon)} -> Kopf (nlev = Anzahl Blöcke) + Blöcke in SURFACE_FIELDS-Reihenfolge."""
    blocks = [encode_surface(surface[n][j0:j1, i0:i1], t, sc) for n, _, t, sc in SURFACE_FIELDS]
    ny, nx = blocks[0].shape
    return _join(header(KIND_SURFACE, nx, ny, len(blocks)), *blocks)


def static_tile_bytes(orog, hagl):
    """Kachel: Kopf + Orographie int16 (ny, nx) | height_agl uint16 (nlev, ny, nx), Meter."""
    nlev, ny, nx = hagl.shape
    o = np.round(orog).astype("<i2")
    h = np.round(np.clip(hagl, 0, 65535)).astype("<u2")
    return header(KIND_STATIC, nx, ny, nlev) + o.tobytes() + h.tobytes()


def tile_ranges(n):
    """Kachelanfänge entlang einer Achse mit n Punkten (Kachel = TILE Punkte, Abstand STRIDE)."""
    starts = list(range(0, max(n - 1, 1), STRIDE))
    return [(s, min(s + TILE, n)) for s in starts]


def write_file(path, data):
    """Unkomprimiert plus .gz daneben (für vorkomprimierte Auslieferung)."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + ".tmp"
    with open(tmp, "wb") as fh:
        fh.write(data)
    os.replace(tmp, path)
    gz = gzip.compress(data, compresslevel=9)
    with open(path + ".gz.tmp", "wb") as fh:
        fh.write(gz)
    os.replace(path + ".gz.tmp", path + ".gz")
    return len(data), len(gz)


def stamp(unix):
    return datetime.fromtimestamp(unix, timezone.utc).strftime("%Y%m%d%H")


def write_run(out_dir, run_init, grid, static, hours):
    """
    Schreibt einen kompletten Lauf.
      static: {"orog": (nlat, nlon), "hagl": (nlev, nlat, nlon)}
      hours:  Liste von {"valid": unix, "cc","qc","qi","t","u","v": (nlev, nlat, nlon),
                         "surface": {Name: (nlat, nlon)}}
      grid:   {"lat0","lon0","dlat","dlon","nlat","nlon"} des geschriebenen Gebiets
    "p" (hPa, (nlev, nlat, nlon)) gehört zu static, weil es über den Lauf
    praktisch konstant ist; stündlich wäre genauer, s. Doku.
    """
    run = stamp(run_init)
    run_dir = os.path.join(out_dir, run)
    jt = tile_ranges(grid["nlat"])
    it = tile_ranges(grid["nlon"])
    sizes = {"raw": 0, "gz": 0, "files": 0}

    def put(path, data):
        r, g = write_file(path, data)
        sizes["raw"] += r
        sizes["gz"] += g
        sizes["files"] += 1

    for ty, (j0, j1) in enumerate(jt):
        for tx, (i0, i1) in enumerate(it):
            put(os.path.join(run_dir, "static", f"{ty}_{tx}.bin"),
                static_tile_bytes(static["orog"][j0:j1, i0:i1], static["hagl"][:, j0:j1, i0:i1]))

    hour_meta = []
    for h in hours:
        cal = calibrate(h["cc"], h["qc"], h["qi"], h["t"], static["p"])
        f, b = cloud_fields(h["cc"], h["qc"], h["qi"], h["t"], static["p"], cal)
        hdir = os.path.join(run_dir, stamp(h["valid"]))
        for ty, (j0, j1) in enumerate(jt):
            for tx, (i0, i1) in enumerate(it):
                sl = (slice(None), slice(j0, j1), slice(i0, i1))
                put(os.path.join(hdir, "clouds", f"{ty}_{tx}.bin"), clouds_tile_bytes(f[sl], b[sl]))
                put(os.path.join(hdir, "wind", f"{ty}_{tx}.bin"), wind_tile_bytes(h["u"][sl], h["v"][sl]))
                put(os.path.join(hdir, "surface", f"{ty}_{tx}.bin"), surface_tile_bytes(h["surface"], j0, j1, i0, i1))
        hour_meta.append({"valid": int(h["valid"]), "dir": stamp(h["valid"]), "calib": cal})

    index = {
        "version": VERSION,
        "model": "icon_d2",
        "run_init": int(run_init),
        "generated": int(time.time()),
        "grid": grid,
        "levels": LEVELS,
        "tile": {"size": TILE, "stride": STRIDE, "nty": len(jt), "ntx": len(it)},
        "order": "level (unten->oben), lat (Süd->Nord), lon (West->Ost); lon läuft am schnellsten",
        "header_bytes": 16,
        "layers": {
            "clouds": {"kind": KIND_CLOUDS, "blocks": ["f", "b"], "type": "u8",
                       "b0": B0, "bmax": BMAX, "beta_ref": BETA_REF},
            "wind": {"kind": KIND_WIND, "blocks": ["u", "v"], "type": "i8", "step": WIND_STEP},
            "surface": {"kind": KIND_SURFACE, "dims": "2d",
                        "blocks": [{"name": n, "type": t, "scale": sc} for n, _, t, sc in SURFACE_FIELDS],
                        "missing": {"<u2": MISSING_U16, "<i2": MISSING_I16}},
        },
        "static": {"kind": KIND_STATIC, "blocks": ["orog <i2 m", "height_agl <u2 m"]},
        "hours": hour_meta,
    }
    with open(os.path.join(run_dir, "index.json.tmp"), "w") as fh:
        json.dump(index, fh, ensure_ascii=False, indent=1)
    os.replace(os.path.join(run_dir, "index.json.tmp"), os.path.join(run_dir, "index.json"))
    # latest.json zuletzt und atomar: Clients sehen nie einen halb geschriebenen Lauf.
    with open(os.path.join(out_dir, "latest.json.tmp"), "w") as fh:
        json.dump({"run": run, "index": f"{run}/index.json"}, fh)
    os.replace(os.path.join(out_dir, "latest.json.tmp"), os.path.join(out_dir, "latest.json"))
    return sizes, index


# --------------------------------------------------------------------------
# Demo: Felder über die Open-Meteo-API holen (statt aus den eigenen Daten)
# --------------------------------------------------------------------------

API = "https://open-meteo.wetterheidi.de"
DEMO_BBOX = {"west": 10.7, "east": 12.3, "south": 47.2, "north": 48.0}  # wie src/config.js


def _post(lats, lons, var, hour_iso, extra=None):
    hourly = ",".join(f"{var}_level{l}" for l in LEVELS)
    params = {
        "latitude": ",".join(lats), "longitude": ",".join(lons), "hourly": hourly,
        "models": "icon_d2", "cell_selection": "nearest",
        "start_hour": hour_iso, "end_hour": hour_iso, **(extra or {}),
    }
    req = urllib.request.Request(f"{API}/v1/forecast", data=urllib.parse.urlencode(params).encode(),
                                 headers={"Accept-Encoding": "gzip"})
    raw = urllib.request.urlopen(req, timeout=180).read()
    try:
        raw = gzip.decompress(raw)
    except OSError:
        pass
    return json.loads(raw)


def _post_surface(lats, lons, hour_iso):
    params = {
        "latitude": ",".join(lats), "longitude": ",".join(lons),
        "hourly": ",".join(v for _, v, _, _ in SURFACE_FIELDS),
        "models": "icon_d2", "cell_selection": "nearest",
        "start_hour": hour_iso, "end_hour": hour_iso,
    }
    req = urllib.request.Request(f"{API}/v1/forecast", data=urllib.parse.urlencode(params).encode(),
                                 headers={"Accept-Encoding": "gzip"})
    raw = urllib.request.urlopen(req, timeout=180).read()
    try:
        raw = gzip.decompress(raw)
    except OSError:
        pass
    return json.loads(raw)


def _cube(arr, var, nlat, nlon):
    out = np.full((len(LEVELS), nlat, nlon), np.nan)
    for k, pt in enumerate(arr):
        j, i = divmod(k, nlon)
        for l_idx, l in enumerate(LEVELS):
            v = pt["hourly"].get(f"{var}_level{l}", [None])[0]
            if v is not None:
                out[l_idx, j, i] = v
    return out


def demo(out_dir, hour_iso):
    d = 0.02
    nlon = round((DEMO_BBOX["east"] - DEMO_BBOX["west"]) / d) + 1
    nlat = round((DEMO_BBOX["north"] - DEMO_BBOX["south"]) / d) + 1
    lats, lons = [], []
    for j in range(nlat):
        for i in range(nlon):
            lats.append(f"{DEMO_BBOX['south'] + j * d:.2f}")
            lons.append(f"{DEMO_BBOX['west'] + i * d:.2f}")
    meta = json.load(urllib.request.urlopen(f"{API}/data/dwd_icon_d2/static/meta.json", timeout=30))
    run_init = meta["last_run_initialisation_time"]
    if hour_iso is None:
        now = int(time.time()) // 3600 * 3600
        hour_iso = datetime.fromtimestamp(now, timezone.utc).strftime("%Y-%m-%dT%H:00")
    valid = int(datetime.strptime(hour_iso, "%Y-%m-%dT%H:%M").replace(tzinfo=timezone.utc).timestamp())
    print(f"Lauf {stamp(run_init)}, Stunde {hour_iso}, Gebiet {nlon}×{nlat} Punkte × {len(LEVELS)} Level", file=sys.stderr)

    t0 = time.time()
    a_h = _post(lats, lons, "height_agl", hour_iso)
    a_p = _post(lats, lons, "pressure", hour_iso)
    fields = {}
    for key, var, extra in [("cc", "cloud_cover", None), ("qc", "cloud_water", None), ("qi", "cloud_ice", None),
                            ("t", "temperature", None), ("u", "wind_u_component", {"wind_speed_unit": "ms"}),
                            ("v", "wind_v_component", {"wind_speed_unit": "ms"})]:
        fields[key] = _cube(_post(lats, lons, var, hour_iso, extra), var, nlat, nlon)
    a_s = _post_surface(lats, lons, hour_iso)
    surface = {}
    for n, v, _, _ in SURFACE_FIELDS:
        vals = [pt["hourly"].get(v, [None])[0] for pt in a_s]
        surface[n] = np.array([np.nan if x is None else x for x in vals], dtype=float).reshape(nlat, nlon)
    print(f"Abruf {time.time() - t0:.1f} s", file=sys.stderr)

    static = {
        "orog": np.array([pt["elevation"] for pt in a_h]).reshape(nlat, nlon),
        "hagl": _cube(a_h, "height_agl", nlat, nlon),
        "p": _cube(a_p, "pressure", nlat, nlon),
    }
    grid = {"lat0": DEMO_BBOX["south"], "lon0": DEMO_BBOX["west"], "dlat": d, "dlon": d, "nlat": nlat, "nlon": nlon}
    t1 = time.time()
    sizes, index = write_run(out_dir, run_init, grid, static, [{"valid": valid, "surface": surface, **fields}])
    print(f"Rechnen + Schreiben {time.time() - t1:.2f} s", file=sys.stderr)

    # Rundreise-Prüfung der b-Kodierung
    cal = index["hours"][0]["calib"]
    _, b = cloud_fields(fields["cc"], fields["qc"], fields["qi"], fields["t"], static["p"], cal)
    m = (b > 0.05) & (b < BMAX)
    rel = np.abs(decode_b(encode_b(b[m])) - b[m]) / b[m]
    def size_of(layer):
        base = os.path.join(out_dir, stamp(run_init), stamp(valid), layer)
        names = [x for x in os.listdir(base) if x.endswith(".bin")]
        return {x: [os.path.getsize(os.path.join(base, x)), os.path.getsize(os.path.join(base, x + ".gz"))] for x in names}

    # Rundreise-Prüfung einer surface-Datei
    with open(os.path.join(out_dir, stamp(run_init), stamp(valid), "surface", "0_0.bin"), "rb") as fh:
        raw = fh.read()
    magic, (ver, kind, nx, ny, nb, _) = raw[:4], struct.unpack("<HHHHHH", raw[4:16])
    blk = np.frombuffer(raw, "<u2", ny * nx, 16 + 3 * 2 * ny * nx).astype(float) * 10  # Sichtweite
    assert magic == MAGIC and kind == KIND_SURFACE and nb == len(SURFACE_FIELDS)
    vis_err = float(np.abs(blk - surface["visibility"][:ny, :nx].ravel()).max())

    print(json.dumps({
        "kalibrierung": cal,
        "groessen_bytes_roh_gz": {l: size_of(l) for l in ("clouds", "wind", "surface")},
        "sicht_rundreise_max_fehler_m": vis_err,
        "dateien": sizes["files"], "roh_kb": round(sizes["raw"] / 1024), "gzip_kb": round(sizes["gz"] / 1024),
        "b_kodierung_max_rel_fehler": round(float(rel.max()), 4) if m.any() else None,
        "ausgabe": os.path.abspath(out_dir),
    }, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--demo", metavar="AUSGABE", help="Demo: Felder über die API holen und Kacheln schreiben")
    ap.add_argument("--hour", help="Gültigkeitszeit UTC, z. B. 2026-11-08T11:00 (Standard: aktuelle Stunde)")
    args = ap.parse_args()
    if not args.demo:
        ap.print_help()
        sys.exit(1)
    demo(args.demo, args.hour)
```