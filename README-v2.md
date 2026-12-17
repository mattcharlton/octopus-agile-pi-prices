# Agile Inky V2

A standalone rolling 24-hour Octopus Agile electricity price display for Raspberry Pi and Pimoroni Inky pHAT. This is an optional addition to the original [pufferfish-tech project](https://github.com/pufferfish-tech/octopus-agile-pi-prices), not a replacement for its existing scripts. Thank you to the original author and contributors whose project made these displays possible.

## What changed?

- Current price, next three half-hour prices and cheapest known slot in the next 24 hours, in p/kWh including VAT.
- A rolling 48-slot graph with automatic vertical scaling: high prices no longer overflow the chart, and negative prices extend below zero.
- Published prices only: gaps remain blank, not artificially zero.
- Direct requests to Octopus's public API with a timeout, atomic local JSON cache and overlapping-run protection.
- A status line showing the last successful data fetch and number of available slots.
- UTC slot alignment with UK local times on screen, including daylight-saving changes.
- Preview and synthetic demo modes to test the layout without hardware.

## Before and after

Real photos of the original software and V2 running in my kitchen.

| Original | V2 |
| --- | --- |
| ![Original graph rendering incorrectly](docs/inky-before.jpg) | ![V2 running on the physical Inky pHAT](docs/inky-v2-kitchen.jpg) |

## Display examples

These are **synthetic demonstration rates**, not today's prices. Preview font rendering can vary with installed fonts.

| High prices | Negative prices |
| --- | --- |
| ![High price demo](docs/v2-high.png) | ![Negative price demo](docs/v2-negative.png) |
| **Partial forecast** | **No rates available** |
| ![Partial data demo](docs/v2-partial.png) | ![No data demo](docs/v2-empty.png) |

## Installation

Tested on a Raspberry Pi Zero 2 W running Raspberry Pi OS Bookworm, Python 3.11 and a black Inky pHAT (SSD1608). The 212×104 and 250×122 layouts have also been exercised using software previews. Other hardware is not yet verified. The original Display-o-Tron script is unaffected.

Follow [Pimoroni's Inky setup instructions](https://github.com/pimoroni/inky) to install the driver, enable the necessary hardware interfaces and set up its Python environment. The existing Pimoroni virtual environment is used in these examples; change the path if yours differs.

```sh
git clone https://github.com/mattcharlton/octopus-agile-pi-prices.git
cd octopus-agile-pi-prices
~/.virtualenvs/pimoroni/bin/python3 -m pip install Pillow font-fredoka-one
```

Check your exact Agile product code and regional suffix against your Octopus account. The defaults (AGILE-24-10-01, M/Yorkshire) are examples matching my installation, not a universal tariff.

```sh
~/.virtualenvs/pimoroni/bin/python3 agile_inky_v2.py --tariff AGILE-24-10-01 --region M
```

No account API key is needed for these public unit rates. The display does not fetch private consumption, standing charges or account data.

## Migrating an existing display

Back up your existing installation and cron configuration first. You can copy just `agile_inky_v2.py` into the existing project folder and test it manually. No database migration is needed; the old SQLite database and scripts may remain untouched.

Once it works, use `crontab -e` to disable the old price-fetch and display-render jobs. Otherwise the original renderer can overwrite the V2 screen.

Example for user `pi`, with the example tariff shown above (adjust username, path, product code and region):

```cron
@reboot sleep 30; /home/pi/.virtualenvs/pimoroni/bin/python3 /home/pi/octopus-agile-pi-prices/agile_inky_v2.py --tariff AGILE-24-10-01 --region M >> /home/pi/agile.log 2>&1
*/30 * * * * sleep 20; /home/pi/.virtualenvs/pimoroni/bin/python3 /home/pi/octopus-agile-pi-prices/agile_inky_v2.py --tariff AGILE-24-10-01 --region M >> /home/pi/agile.log 2>&1
5 16 * * * /home/pi/.virtualenvs/pimoroni/bin/python3 /home/pi/octopus-agile-pi-prices/agile_inky_v2.py --tariff AGILE-24-10-01 --region M >> /home/pi/agile.log 2>&1
```

The extra afternoon refresh is for newly published rates; if publication is delayed the half-hourly jobs will try again. Ensure the Pi's clock and local timezone are correct. Rotate the log periodically if keeping it long-term.

## Understanding the status

- **DATA:** successful fetch, all 48 slots known (including any valid matching cached slots).
- **PARTIAL:** successful fetch, but some slots are still missing.
- **CACHED:** fetch or cache-write error, current rate available from retained data.
- **NO RATE:** no known rate for the current slot. A future known rate may still be displayed.

The stamp is the last successful data fetch, not a guarantee that every displayed future rate has been published today. A disconnected or powered-off e-ink display can retain its last image indefinitely; check the timestamp before relying on it. The cheapest shown is only among known slots within the window and includes the current slot.

## Preview and test

```sh
python3 -m pip install Pillow
python3 agile_inky_v2.py --demo high --size 212x104 --preview high.png
python3 agile_inky_v2.py --demo negative --size 250x122 --preview negative.png
python3 -m unittest discover -s tests -v
```

Run the preview commands in a suitable Python environment with Pillow installed. Demo mode cannot update the physical display. V2 uses Python 3.9+ and POSIX file locking.

## Licence

Original project and V2 are distributed under the existing Apache-2.0 licence. See [LICENSE](LICENSE).
