#!/usr/bin/env bash
set -euo pipefail

echo "=== Configuring Keychron UDEV Rules ==="

sudo tee /etc/udev/rules.d/99-keychron.rules > /dev/null <<'EOF'
ACTION=="add", SUBSYSTEM=="hidraw", ATTRS{idVendor}=="3434", MODE="0666", GROUP="wheel"
ACTION=="add", SUBSYSTEM=="usb", ATTRS{idVendor}=="3434", MODE="0666", GROUP="wheel"
EOF

sudo udevadm control --reload-rules
sudo udevadm trigger

echo "Keychron UDEV rules configured successfully."
