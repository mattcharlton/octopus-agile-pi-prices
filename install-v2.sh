#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Install on a freshly imaged Raspberry Pi OS Bookworm or Trixie Lite system.
set -euo pipefail

usage() {
    cat <<'HELP'
Usage: bash install-v2.sh --tariff AGILE-... --region M [--auto-updates] [--spi-no-cs] [--resume]

Run as your normal Raspberry Pi user (not root) from a cloned repository.
--auto-updates enables unattended package updates for the installed OS release.
--spi-no-cs releases GPIO8 for Inky on dedicated SPI displays (requires reboot).
--resume repairs interrupted package setup, backs up and rebuilds this installation.
No automatic reboots, major OS upgrades, or project source-code updates.
HELP
}

tariff=""
region=""
auto_updates=0
spi_no_cs=0
resume=0
while (( $# )); do
    case "$1" in
        --tariff) [[ $# -ge 2 ]] || { usage; exit 2; }; tariff="$2"; shift 2 ;;
        --region) [[ $# -ge 2 ]] || { usage; exit 2; }; region="$2"; shift 2 ;;
        --auto-updates) auto_updates=1; shift ;;
        --spi-no-cs) spi_no_cs=1; shift ;;
        --resume|--force) resume=1; shift ;;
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
if sudo test -e /etc/systemd/system/agile-inky.service || sudo test -e /etc/agile-inky.env || sudo test -e /etc/systemd/system/agile-inky.timer; then
    if (( ! resume )); then
        echo "An Agile Inky systemd installation already exists; use --resume to repair it." >&2
        exit 1
    fi
fi

# Install configuration atomically so a disconnected session cannot truncate it.
write_config() {
    local target="$1" temp
    temp="$(sudo mktemp "${target}.tmp.XXXXXXXX")"
    if ! sudo tee "$temp" >/dev/null; then
        sudo rm -f -- "$temp"
        return 1
    fi
    sudo chmod 0644 "$temp"
    sudo mv -f -- "$temp" "$target"
}

if (( resume )); then
    backup_dir="$(sudo mktemp -d /var/backups/agile-inky-resume.XXXXXXXX)"
    for file in /etc/agile-inky.env /etc/systemd/system/agile-inky.service \
        /etc/systemd/system/agile-inky.timer /etc/apt/apt.conf.d/52agile-inky-unattended \
        /etc/apt/apt.conf.d/52agile-inky-periodic; do
        if sudo test -e "$file"; then sudo cp -p -- "$file" "$backup_dir/"; fi
    done
    echo "Recovery configuration backup: $backup_dir"
    for unit in agile-inky.timer agile-inky.service; do
        if [[ "$(systemctl show "$unit" --property=LoadState --value)" != "not-found" ]]; then
            sudo systemctl stop "$unit"
        fi
    done
    echo "Finishing interrupted package transactions..."
    sudo dpkg --configure -a
    sudo apt-get -f install -y
fi

echo "Installing dependencies for $user ($codename)..."
sudo apt-get update
sudo apt-get install -y ca-certificates python3-venv python3-pil python3-numpy \
    python3-spidev python3-dev build-essential raspi-config
mkdir -p "$(dirname "$venv")"
if (( resume )) && [[ -e "$venv" ]]; then
    venv_backup="$venv.resume-$(date +%Y%m%d-%H%M%S)"
    mv -- "$venv" "$venv_backup"
    echo "Previous Python environment preserved at $venv_backup"
fi
python3 -m venv --system-site-packages "$venv"
"$venv/bin/python3" -m pip install --prefer-binary inky font-fredoka-one
"$venv/bin/python3" -c 'import inky, PIL, font_fredoka_one'
"$venv/bin/python3" "$repo/agile_inky_v2.py" --demo high --preview /tmp/agile-inky-install-preview.png
sudo raspi-config nonint do_i2c 0
sudo raspi-config nonint do_spi 0
if (( spi_no_cs )); then
    boot_config=/boot/firmware/config.txt
    sudo test -f "$boot_config" || { echo "Missing $boot_config" >&2; exit 1; }
    # Only skip if the overlay is already in an unconditional config section.
    if ! sudo awk '
        BEGIN { all=1; found=0 }
        /^[[:space:]]*\[/ { all=($0 ~ /^[[:space:]]*\[all\][[:space:]]*$/) }
        all && /^[[:space:]]*dtoverlay=spi0-0cs[[:space:]]*(#.*)?$/ { found=1 }
        END { exit !found }
    ' "$boot_config"; then
        backup="$boot_config.agile-inky-$(date +%Y%m%d-%H%M%S).bak"
        sudo cp -p -- "$boot_config" "$backup"
        printf '\n[all]\n# Allow Inky to control its own SPI chip select.\ndtoverlay=spi0-0cs\n' | sudo tee -a "$boot_config" >/dev/null
        echo "SPI chip-select overlay added; backup: $backup"
    fi
fi
for group in spi i2c gpio; do
    if getent group "$group" >/dev/null; then sudo usermod -aG "$group" "$user"; fi
done

write_config /etc/agile-inky.env <<CONFIG
AGILE_TARIFF=$tariff
AGILE_REGION=$region
CONFIG

write_config /etc/systemd/system/agile-inky.service <<UNIT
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

write_config /etc/systemd/system/agile-inky.timer <<'UNIT'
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
    write_config /etc/apt/apt.conf.d/52agile-inky-unattended <<APT
// Restrict this display to official repositories for the installed codename.
#clear Unattended-Upgrade::Allowed-Origins;
#clear Unattended-Upgrade::Origins-Pattern;
Unattended-Upgrade::Origins-Pattern {
    "site=raspbian.raspberrypi.com,codename=$codename";
    "origin=Raspbian,codename=$codename";
    "site=archive.raspberrypi.com,codename=$codename";
    "origin=Debian,codename=$codename";
    "origin=Debian,codename=$codename-security";
    "origin=Debian,codename=$codename-updates";
};
Unattended-Upgrade::Automatic-Reboot "false";
APT
    write_config /etc/apt/apt.conf.d/52agile-inky-periodic <<'APT'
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
