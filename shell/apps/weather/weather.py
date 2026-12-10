#!/usr/bin/env python3
"""weather.py - current weather for the Ultimit top bar (stdlib only).

Usage: weather.py [--cache FILE]
Prints one JSON line: {"ok": true, "place", "temp", "feels", "code", "day", "humidity", "wind",
"precip", "hi", "lo", "rainChance", "ts"}  (temperatures in C, wind in km/h, precip in mm), or
{"ok": false, "error": "..."} - never raises. The last good result is kept in --cache so the bar has
a figure at login and while offline.

Location: ULTIMIT_WEATHER_LOCATION="lat,lon,Name" if set, else a rough IP lookup (ipwho.is, city
level, cached for a day). Forecast data: Open-Meteo (no key). Nothing else is sent.
"""
import json
import os
import sys
import time
import urllib.parse
import urllib.request

UA = "Ultimit/0.1"
TIMEOUT = 8
GEO_TTL = 24 * 3600


def get(url):
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=TIMEOUT) as r:
        return json.loads(r.read(1 << 20).decode("utf-8", "replace"))


def clean(s):
    return "".join(c for c in str(s) if c.isprintable())[:40]


def locate(cache):
    env = os.environ.get("ULTIMIT_WEATHER_LOCATION", "")
    if env:
        parts = env.split(",", 2)
        try:
            return float(parts[0]), float(parts[1]), clean(parts[2]) if len(parts) > 2 else ""
        except (ValueError, IndexError):
            pass
    g = cache.get("geo")
    if g and time.time() - g.get("ts", 0) < GEO_TTL:
        return g["lat"], g["lon"], g["name"]
    d = get("https://ipwho.is/?fields=success,latitude,longitude,city")
    if not d.get("success"):
        raise RuntimeError("location lookup failed")
    lat, lon, name = float(d["latitude"]), float(d["longitude"]), clean(d.get("city", ""))
    cache["geo"] = {"lat": lat, "lon": lon, "name": name, "ts": time.time()}
    return lat, lon, name


def main():
    path = ""
    if "--cache" in sys.argv:
        path = sys.argv[sys.argv.index("--cache") + 1]
    cache = {}
    try:
        with open(path) as f:
            cache = json.load(f)
    except Exception:
        pass
    try:
        lat, lon, name = locate(cache)
        q = urllib.parse.urlencode({
            "latitude": lat, "longitude": lon, "timezone": "auto", "forecast_days": 1,
            "current": "temperature_2m,apparent_temperature,relative_humidity_2m,precipitation,weather_code,wind_speed_10m,is_day",
            "daily": "temperature_2m_max,temperature_2m_min,precipitation_probability_max",
        })
        d = get("https://api.open-meteo.com/v1/forecast?" + q)
        c, dl = d["current"], d.get("daily", {})
        out = {
            "ok": True, "place": name, "temp": c["temperature_2m"], "feels": c["apparent_temperature"],
            "code": int(c["weather_code"]), "day": bool(c["is_day"]), "humidity": c["relative_humidity_2m"],
            "wind": c["wind_speed_10m"], "precip": c["precipitation"],
            "hi": (dl.get("temperature_2m_max") or [None])[0], "lo": (dl.get("temperature_2m_min") or [None])[0],
            "rainChance": (dl.get("precipitation_probability_max") or [None])[0], "ts": int(time.time()),
        }
        cache["last"] = out
    except Exception as e:  # noqa: BLE001 - this helper must never raise
        out = cache.get("last")
        if out:
            out = dict(out, stale=True)
        else:
            out = {"ok": False, "error": clean(e)}
    if path:
        try:
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "w") as f:
                json.dump(cache, f)
        except Exception:
            pass
    print(json.dumps(out))


main()
