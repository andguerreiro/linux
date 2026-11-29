
#!/usr/bin/env bash
set -Eeuo pipefail

GIT_USER="andguerreiro"
GIT_EMAIL="andguerreiro@yahoo.com"
KEY="$HOME/.ssh/id_ed25519"
HYPR="$HOME/.config/hypr"
BACKUP="$HYPR/backups/$(date +%Y%m%d-%H%M%S)"

backup() {
    [[ -f "$1" ]] || return 0
    mkdir -p "$BACKUP"
    cp -a "$1" "$BACKUP/"
}

echo "==> Installing packages"
sudo pacman -S --needed --noconfirm git openssh python

echo "==> Configuring Git and SSH"
git config --global user.name "$GIT_USER"
git config --global user.email "$GIT_EMAIL"
git config --global init.defaultBranch main

mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"

if [[ ! -f "$KEY" ]]; then
    ssh-keygen -t ed25519 -C "$GIT_EMAIL" -f "$KEY" -N ""
fi

eval "$(ssh-agent -s)" >/dev/null
ssh-add "$KEY"

touch "$HOME/.ssh/config"
chmod 600 "$HOME/.ssh/config"

if ! grep -qE '^[[:space:]]*Host[[:space:]]+github\.com([[:space:]]|$)' "$HOME/.ssh/config"; then
    cat >> "$HOME/.ssh/config" <<EOF

Host github.com
    HostName github.com
    User git
    IdentityFile $KEY
    IdentitiesOnly yes
EOF
fi

echo "==> Configuring Keychron"
sudo tee /etc/udev/rules.d/99-keychron.rules >/dev/null <<'EOF'
ACTION=="add", SUBSYSTEM=="hidraw", ATTRS{idVendor}=="3434", MODE="0666", GROUP="wheel"
ACTION=="add", SUBSYSTEM=="usb", ATTRS{idVendor}=="3434", MODE="0666", GROUP="wheel"
EOF

sudo tee /etc/udev/rules.d/90-keychron-link.rules >/dev/null <<'EOF'
ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="3434", ATTR{idProduct}=="d030", TEST=="power/control", ATTR{power/control}="on"
EOF

sudo udevadm control --reload-rules
sudo udevadm trigger

echo "==> Configuring PipeWire"
mkdir -p "$HOME/.config/pipewire/pipewire.conf.d"

cat > "$HOME/.config/pipewire/pipewire.conf.d/custom-rates.conf" <<'EOF'
context.properties = {
    default.clock.allowed-rates = [ 44100 48000 96000 192000 ]
}
EOF

systemctl --user restart pipewire pipewire-pulse wireplumber || true

echo "==> Configuring Hyprland"

INPUT="$HYPR/config/inputs.lua"
BINDS="$HYPR/config/binds.lua"

if [[ -f "$INPUT" ]] && grep -q 'xkb {' "$INPUT"; then
    if ! grep -q 'compose:ralt' "$INPUT"; then
        backup "$INPUT"
        sed -i '/xkb {/a\            options = "compose:ralt"' "$INPUT"
    fi
fi

if [[ -f "$BINDS" ]] && grep -q 'noctalia msg volume-' "$BINDS"; then
    if ! grep -q 'noctalia msg volume-up 1' "$BINDS"; then
        backup "$BINDS"
        sed -i \
            -e 's/noctalia msg volume-up/noctalia msg volume-up 1/g' \
            -e 's/noctalia msg volume-down/noctalia msg volume-down 1/g' \
            "$BINDS"
    fi
fi

if command -v hyprctl >/dev/null && pgrep -u "$USER" -x Hyprland >/dev/null; then
    hyprctl reload
fi

echo
echo "==> SETUP COMPLETE"
echo "==> GitHub SSH public key:"
cat "$KEY.pub"
echo
echo "==> Add key: https://github.com/settings/keys"
echo "==> Backups: $BACKUP"
