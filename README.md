# Octopus Agile Pi Prices — Inky V2

A little Raspberry Pi and Pimoroni Inky pHAT display that tells you what electricity costs right now, what it will cost over the next three half-hour slots, and when the cheapest known slot is in the next 24 hours.

![Agile Inky V2 running on a real Inky pHAT in my kitchen](docs/inky-v2-kitchen.jpg)

## What's new in V2?

- Rolling 24-hour forecast with 48 half-hour slots.
- Automatically scaled graph, including unusually high and negative electricity prices.
- Direct public Octopus API requests, with local JSON caching and protection against overlapping jobs.
- Clear indications of missing or cached data and when rates were last fetched.
- Preview and demo modes for testing without physical hardware.

## Get started

- [Download the latest release](https://github.com/mattcharlton/octopus-agile-pi-prices/releases/latest)
- [Installation, migration and troubleshooting guide](README-v2.md)
- [The story behind V2](https://mattcharlton.co.uk/posts/agile-inky-v2/)
- [Legacy Inky and Display-o-Tron instructions](README-legacy.md)

Tested on a Raspberry Pi Zero 2 W with Raspberry Pi OS Bookworm and a monochrome Inky pHAT. Software previews for 212×104 and 250×122 displays are included.

## Before and after

| Original | V2 |
| --- | --- |
| ![Original graph rendering incorrectly](docs/inky-before.jpg) | ![Updated display with the rolling forecast](docs/inky-v2-kitchen.jpg) |

## Credits and licence

This fork is maintained by Matt Charlton. It builds on the original [octopus-agile-pi-prices project by pufferfish-tech](https://github.com/pufferfish-tech/octopus-agile-pi-prices) and its contributors. The original renderers remain in the repository and the Apache-2.0 licence is unchanged.

See [LICENSE](LICENSE).
