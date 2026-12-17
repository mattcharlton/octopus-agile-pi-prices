#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# V2 by Matt Charlton; inspired by pufferfish-tech/octopus-agile-pi-prices.
"""Standalone rolling Agile price display for Pimoroni Inky pHATs."""
import argparse
import datetime as dt
import fcntl
import json
import math
import os
from pathlib import Path
import sys
import tempfile
from urllib.parse import urlencode
from urllib.request import urlopen
from zoneinfo import ZoneInfo

UTC = dt.timezone.utc
UK = ZoneInfo("Europe/London")
SLOT = dt.timedelta(minutes=30)
ROOT = Path(__file__).resolve().parent
DEFAULT_TARIFF = "AGILE-24-10-01"


def parse_time(value):
    if not isinstance(value, str):
        raise ValueError("Rate timestamp must be a string")
    value = dt.datetime.fromisoformat(value.replace("Z", "+00:00"))
    if value.tzinfo is None:
        raise ValueError("Rate timestamp lacks timezone")
    return value.astimezone(UTC)


def floor_slot(now):
    now = now.astimezone(UTC)
    return now.replace(minute=now.minute // 30 * 30, second=0, microsecond=0)


def validate(rows):
    out = {}
    for row in rows:
        start = parse_time(row["valid_from"])
        end = parse_time(row["valid_to"])
        price = float(row["value_inc_vat"])
        if not math.isfinite(price) or start != floor_slot(start) or end - start != SLOT:
            raise ValueError("Invalid half-hour rate")
        out[start] = price
    return out


def encode_rates(rates):
    return [{"valid_from": t.isoformat(), "valid_to": (t + SLOT).isoformat(),
             "value_inc_vat": p} for t, p in sorted(rates.items())]


def fetch_rates(tariff, region, start):
    # Allow a bounded request, including the presently active half-hour.
    code = f"E-1R-{tariff}-{region}"
    url = (f"https://api.octopus.energy/v1/products/{tariff}/"
           f"electricity-tariffs/{code}/standard-unit-rates/?")
    params = urlencode({"period_from": start.isoformat(),
                        "period_to": (start + 48 * SLOT).isoformat(),
                        "page_size": 100})
    with urlopen(url + params, timeout=12) as response:
        data = json.load(response)
    if data.get("next"):
        raise ValueError("Unexpected paginated response; keeping existing cache")
    rates = validate(data["results"])
    rates = {t: p for t, p in rates.items() if start <= t < start + 48 * SLOT}
    if not rates or start not in rates:
        raise ValueError("No current rate returned")
    return rates


def read_cache(path, tariff, region):
    try:
        data = json.loads(path.read_text())
        if data["tariff"] != tariff or data["region"] != region:
            return {}, None
        return validate(data["rates"]), parse_time(data["fetched_at"])
    except (OSError, ValueError, KeyError, TypeError):
        return {}, None


def write_cache(path, rates, fetched, tariff, region):
    data = {"tariff": tariff, "region": region,
            "fetched_at": fetched.isoformat(), "rates": encode_rates(rates)}
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = None
    try:
        with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as f:
            temp = Path(f.name)
            json.dump(data, f, allow_nan=False)
            f.flush()
            os.fsync(f.fileno())
        temp.replace(path)
    finally:
        if temp is not None and temp.exists():
            temp.unlink()


def window(rates, start):
    return [rates.get(start + i * SLOT) for i in range(48)]


def scale_bounds(values):
    known = [v for v in values if v is not None]
    low = min([0.0] + known)
    high = max([10.0] + known)
    raw = (high - low) / 4
    power = 10 ** math.floor(math.log10(raw))
    step = next(m * power for m in (1, 2, 5, 10) if m * power >= raw)
    return math.floor(low / step) * step, math.ceil(high / step) * step


def render(size, values, start, fetched, status):
    from PIL import Image, ImageDraw, ImageFont
    width, height = size
    s = min(width / 212, height / 104)
    img = Image.new("P", size, 0)
    img.putpalette([255, 255, 255, 0, 0, 0] + [255, 255, 255] * 254)
    draw = ImageDraw.Draw(img)

    def px(n):
        return round(n * s)

    def font(n):
        size = max(8, px(n))
        try:
            from font_fredoka_one import FredokaOne
            return ImageFont.truetype(FredokaOne, size)
        except (ImportError, OSError):
            for candidate in ("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
                              "DejaVuSans.ttf", "/System/Library/Fonts/Supplemental/Arial.ttf"):
                try:
                    return ImageFont.truetype(candidate, size)
                except OSError:
                    pass
        return ImageFont.load_default()

    def measure(text, f):
        if hasattr(draw, "textbbox"):
            box = draw.textbbox((0, 0), text, font=f)
            return box[2] - box[0]
        return draw.textsize(text, font=f)[0]

    def label(x, y, text, n=10, limit=None):
        f = font(n)
        while limit is not None and measure(text, f) > px(limit) and n > 7:
            n -= 1
            f = font(n)
        draw.text((px(x), px(y)), text, fill=1, font=f)

    def line(x1, y1, x2, y2):
        draw.line((px(x1), px(y1), px(x2), px(y2)), fill=1)

    def rate(p):
        return "--" if p is None else f"{p:.1f}p"

    label(2, 0, "AGILE NOW", 9)
    label(1, 10, rate(values[0]), 29, 129)
    label(140, 0, "NEXT 3", 9, 70)
    for i in range(1, 4):
        local = (start + i * SLOT).astimezone(UK)
        label(140, 10 + (i - 1) * 11, f"{local:%H:%M} {rate(values[i])}", 10, 70)

    # Time-aligned 48-slot axis. Missing data is blank, not zero.
    low, high = scale_bounds(values)
    x0, x1, top, bottom = 26, 134, 44, 82
    def y(p):
        return bottom - (p - low) * (bottom - top) / (high - low)
    label(0, 39, f"{high:g}", 9, 24)
    if low < 0:
        label(0, 77, f"{low:g}", 9, 24)
        if 52 < y(0) < 71:
            label(2, y(0) - 5, "0", 8)
    else:
        label(3, 77, "0", 9)
    zero = y(0)
    line(x0, zero, x1, zero)
    for i, p in enumerate(values):
        if p is None:
            continue
        xa = px(x0 + i * (x1 - x0) / 48)
        xb = max(xa, px(x0 + (i + 1) * (x1 - x0) / 48) - 2)
        ya, yb = sorted((px(zero), px(y(p))))
        draw.rectangle((xa, ya, xb, yb), fill=1)
    label(26, 83, "now", 8)
    label(111, 83, "+24h", 8)

    future = [(p, i) for i, p in enumerate(values) if p is not None]
    label(140, 52, "CHEAPEST", 9)
    if future:
        p, i = min(future)
        label(140, 62, rate(p), 18, 70)
        when = (start + i * SLOT).astimezone(UK)
        label(140, 85, f"{when:%a %H:%M}", 10, 70)
    else:
        label(140, 65, "--", 18)

    count = len(future)
    stamp = fetched.astimezone(UK).strftime("%a %H:%M") if fetched else "never"
    label(1, 93, f"{status} {stamp}  {count}/48", 9, 210)
    return img


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tariff", default=DEFAULT_TARIFF)
    parser.add_argument("--region", default="M")
    parser.add_argument("--preview", type=Path, help="Save PNG without touching Inky hardware")
    parser.add_argument("--size", choices=("212x104", "250x122"), default="250x122")
    parser.add_argument("--demo", choices=("normal", "high", "negative", "partial", "empty"))
    parser.add_argument("--cache", type=Path, default=ROOT / "agile-v2-cache.json")
    args = parser.parse_args()
    if args.demo and not args.preview:
        parser.error("--demo requires --preview; synthetic rates must not reach the real display")
    now = dt.datetime.now(UTC)
    start = floor_slot(now)
    if args.demo:
        scenarios = {
            "normal": [24 + i % 14 for i in range(48)],
            "high": [29 + i % 12 for i in range(16)] + [99.8] * 10 + [float(i) for i in range(26, 48)],
            "negative": [-12.4, -8, -1, 0, 5, 10, 100] + [24.0] * 41,
            "partial": [23 + i % 20 for i in range(16)] + [None] * 32,
            "empty": [None] * 48,
        }
        img = render(tuple(map(int, args.size.split("x"))), scenarios[args.demo],
                     start, now, "DEMO")
        img.save(args.preview)
        return
    args.cache.parent.mkdir(parents=True, exist_ok=True)
    with open(str(args.cache) + ".lock", "a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            print("Another run is active; skipping")
            return
        rates, fetched = read_cache(args.cache, args.tariff, args.region)
        status = "CACHED"
        try:
            incoming = fetch_rates(args.tariff, args.region, start)
            rates.update(incoming)
            fetched = dt.datetime.now(UTC)
            rates = {t: p for t, p in rates.items() if t >= start - SLOT}
            write_cache(args.cache, rates, fetched, args.tariff, args.region)
            status = "DATA"
        except Exception as error:
            print(f"Fetch/cache error: {error}", file=sys.stderr)
        # If a request crossed a half-hour boundary, select the actual current slot.
        start = floor_slot(dt.datetime.now(UTC))
        values = window(rates, start)
        if values[0] is None:
            status = "NO RATE"
        elif status != "DATA":
            status = "CACHED"
        elif any(p is None for p in values):
            status = "PARTIAL"
        if args.preview:
            img = render(tuple(map(int, args.size.split("x"))), values, start, fetched, status)
            img.save(args.preview)
        else:
            from inky.auto import auto
            display = auto(ask_user=False, verbose=True)
            img = render((display.WIDTH, display.HEIGHT), values, start, fetched, status)
            # Match the original Inky indexed-image convention (white=0, black=1).
            if (display.WHITE, display.BLACK) != (0, 1):
                from PIL import Image
                mapped = Image.new("P", img.size)
                mapped.putdata([display.BLACK if i else display.WHITE for i in img.getdata()])
                img = mapped
            display.set_border(display.WHITE)
            display.set_image(img)
            display.show()
        print(f"{status}: {sum(p is not None for p in values)}/48, current={values[0]}")


if __name__ == "__main__":
    main()
