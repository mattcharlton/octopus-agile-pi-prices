#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Install on a freshly imaged Raspberry Pi OS Bookworm or Trixie Lite system.
set -euo pipefail

usage() {
    cat <<'HELP'
Usage: bash install-v2.sh --tariff AGILE-... --region M [--auto-updates]

Run as your normal Raspberry Pi user (not root) from a cloned repository.
--auto-updates enables unattended package updates for the installed OS release.
No automatic reboots, major OS upgrades, or project source-code updates.
HELP
}

tariff=""
region=""
auto_updates=0
while (( $# )); do
    case "$1" in
        --tariff) [[ $# -ge 2 ]] || { usage; exit 2; }; tariff="$2"; shift 2 ;;
        --region) [[ $# -ge 2 ]] || { usage; exit 2; }; region="$2"; shift 2 ;;
        --auto-updates) auto_updates=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done
[[ "$tariff" =~ ^AGILE-[A-Z0-9-]+$ && "$region" =~ ^[A-HJ-NP]$ ]] || {
    echo "Specify your exact Agile tariff and region (A–H, J–N or P)." >&2
    exit 2
}
[[ $EUID -ne 0 ]] || { echo "Run as the normal Pi user, not root." >&2; exit 1; }
[[ -r /proc/device-tree/model ]] && grep -aq 'Raspberry Pi' /proc/device-tree/model || {
    echo "This installer is designed for Raspberry Pi hardware." >&2; exit 1;
}
# shellcheck disable=SC1091
source /etc/os-release
codename="${VERSION_CODENAME:-}"
case "$codename" in
    bookworm|trixie) ;;
    *) echo "Expected Raspberry Pi OS Bookworm or Trixie; found $codename." >&2; exit 1 ;;
esac
repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
user="$(id -un)"
venv="$HOME/.virtualenvs/agile-inky"
# Keep paths simple for systemd unit interpolation.
[[ "$repo" =~ ^/[a-zA-Z0-9_./-]+$ && "$venv" =~ ^/[a-zA-Z0-9_./-]+$ && "$user" =~ ^[a-zA-Z0-9_-]+$ ]] || {
    echo "Use a repository and home directory without spaces or special characters." >&2; exit 1;
}
[[ -f "$repo/agile_inky_v2.py" ]] || { echo "Missing V2 renderer." >&2; exit 1; }

# Don't silently change established installations or leave two renderers racing.
if command -v crontab >/dev/null && crontab -l 2>/dev/null | grep -E '^[[:space:]]*[^#[:space:]].*(octoprice|store_prices|agile_inky_v2|reboot\.sh|storeprices\.sh|update\.sh)'; then
    echo "Existing display cron jobs detected. Back them up and disable them first." >&2
    exit 1
fi
if sudo test -e /etc/systemd/system/agile-inky.service || sudo test -e /etc/agile-inky.env; then
    echo "An Agile Inky systemd installation already exists; edit its configuration manually." >&2
    exit 1
fi

echo "Installing dependencies for $user ($codename)..."
sudo apt-get update
sudo apt-get install -y ca-certificates python3-venv python3-pil python3-numpy \
    python3-spidev python3-dev build-essential raspi-config
mkdir -p "$(dirname "$venv")"
python3 -m venv --system-site-packages "$venv"
"$venv/bin/python3" -m pip install --prefer-binary inky font-fredoka-one
"$venv/bin/python3" -c 'import inky, PIL, font_fredoka_one'
"$venv/bin/python3" "$repo/agile_inky_v2.py" --demo high --preview /tmp/agile-inky-install-preview.png
sudo raspi-config nonint do_i2c 0
sudo raspi-config nonint do_spi 0
for group in spi i2c gpio; do
    if getent group "$group" >/dev/null; then sudo usermod -aG "$group" "$user"; fi
done

sudo tee /etc/agile-inky.env >/dev/null <<CONFIG
AGILE_TARIFF=$tariff
AGILE_REGION=$region
CONFIG

sudo tee /etc/systemd/system/agile-inky.service >/dev/null <<UNIT
[Unit]
Description=Refresh Agile Inky e-paper price display
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
User=$user
WorkingDirectory=$repo
EnvironmentFile=/etc/agile-inky.env
ExecStart=$venv/bin/python3 $repo/agile_inky_v2.py --tariff \${AGILE_TARIFF} --region \${AGILE_REGION}
TimeoutStartSec=120
UNIT

sudo tee /etc/systemd/system/agile-inky.timer >/dev/null <<'UNIT'
[Unit]
Description=Refresh Agile Inky at boot and every half hour

[Timer]
OnBootSec=45s
OnCalendar=*-*-* *:00,30:20
OnCalendar=*-*-* 16:05:00
AccuracySec=1s
Persistent=true

[Install]
WantedBy=timers.target
UNIT

sudo systemctl daemon-reload
sudo systemd-analyze verify /etc/systemd/system/agile-inky.service /etc/systemd/system/agile-inky.timer
# Enable for next boot, rather than attempt SPI access before reboot.
sudo systemctl enable agile-inky.timer

if (( auto_updates )); then
    sudo apt-get install -y unattended-upgrades
    sudo tee /etc/apt/apt.conf.d/52agile-inky-unattended >/dev/null <<APT
// Restrict this display to official repositories for the installed codename.
#clear Unattended-Upgrade::Allowed-Origins;
#clear Unattended-Upgrade::Origins-Pattern;
Unattended-Upgrade::Origins-Pattern {
    "site=raspbian.raspberrypi.com,codename=$codename";
    "site=archive.raspberrypi.com,codename=$codename";
    "origin=Debian,codename=$codename";
    "origin=Debian,codename=$codename-security";
    "origin=Debian,codename=$codename-updates";
};
Unattended-Upgrade::Automatic-Reboot "false";
APT
    sudo tee /etc/apt/apt.conf.d/52agile-inky-periodic >/dev/null <<'APT'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";
APT
    sudo systemctl enable --now apt-daily.timer apt-daily-upgrade.timer
    echo "Unattended updates enabled. Verify origins with sudo unattended-upgrade --dry-run --debug."
fi

echo "Installation complete. Reboot to initialise hardware: sudo reboot"
echo "After reboot: systemctl status agile-inky.timer"
echo "Manual refresh: sudo systemctl start agile-inky.service"
echo "Logs: journalctl -u agile-inky.service -n 30 --no-pager"
