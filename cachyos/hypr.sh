
#!/usr/bin/env bash
set -Eeuo pipefail

# ============================================================
# CachyOS + Hyprland + Noctalia Setup
# Adapted from Niri setup script
# ============================================================

GIT_USER="andguerreiro"
GIT_EMAIL="andguerreiro@yahoo.com"
KEY_PATH="$HOME/.ssh/id_ed25519"

HYPR_CONFIG="$HOME/.config/hypr"
INPUT_CONFIG="$HYPR_CONFIG/config/inputs.lua"
KEYBINDS_CONFIG="$HYPR_CONFIG/config/binds.lua"

BACKUP_DIR="$HOME/.config/hypr/backups/$(date +%Y%m%d-%H%M%S)"

echo "============================================================"
echo " CachyOS Hyprland Setup"
echo "============================================================"

backup_file() {
    local file="$1"

    if [[ -f "$file" ]]; then
        mkdir -p "$BACKUP_DIR"
        cp -a "$file" "$BACKUP_DIR/"
        echo ">>> Backup: $file"
    fi
}

# ------------------------------------------------------------
# 1. Install packages
# ------------------------------------------------------------

echo -e "\n=== 1. Installing Packages ==="

sudo pacman -S --needed --noconfirm \
    git openssh python

# ------------------------------------------------------------
# 2. Git and SSH
# ------------------------------------------------------------

echo -e "\n=== 2. Configuring Git & SSH ==="

git config --global user.name "$GIT_USER"
git config --global user.email "$GIT_EMAIL"
git config --global init.defaultBranch main

mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"

if [[ ! -f "$KEY_PATH" ]]; then
    echo ">>> Generating SSH key..."
    ssh-keygen -t ed25519 \
        -C "$GIT_EMAIL" \
        -f "$KEY_PATH" \
        -N ""
else
    echo ">>> Existing SSH key preserved."
fi

eval "$(ssh-agent -s)" >/dev/null
ssh-add "$KEY_PATH"

SSH_CONFIG="$HOME/.ssh/config"
touch "$SSH_CONFIG"
chmod 600 "$SSH_CONFIG"

if ! grep -qE '^[[:space:]]*Host[[:space:]]+github\.com([[:space:]]|$)' "$SSH_CONFIG"; then
    cat >> "$SSH_CONFIG" <<EOF

Host github.com
    HostName github.com
    User git
    IdentityFile $KEY_PATH
    IdentitiesOnly yes
EOF
fi

# ------------------------------------------------------------
# 3. Keychron UDEV rules
# ------------------------------------------------------------

echo -e "\n=== 3. Configuring Keychron UDEV Rules ==="

sudo tee /etc/udev/rules.d/99-keychron.rules >/dev/null <<'EOF'
ACTION=="add", SUBSYSTEM=="hidraw", ATTRS{idVendor}=="3434", MODE="0666", GROUP="wheel"
ACTION=="add", SUBSYSTEM=="usb", ATTRS{idVendor}=="3434", MODE="0666", GROUP="wheel"
EOF

sudo tee /etc/udev/rules.d/90-keychron-link.rules >/dev/null <<'EOF'
ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="3434", ATTR{idProduct}=="d030", TEST=="power/control", ATTR{power/control}="on"
EOF

sudo udevadm control --reload-rules
sudo udevadm trigger

# ------------------------------------------------------------
# 4. PipeWire sample rates
# ------------------------------------------------------------

echo -e "\n=== 4. Configuring PipeWire Sample Rates ==="

PIPEWIRE_DIR="$HOME/.config/pipewire/pipewire.conf.d"

mkdir -p "$PIPEWIRE_DIR"

cat > "$PIPEWIRE_DIR/custom-rates.conf" <<'EOF'
context.properties = {
    default.clock.allowed-rates = [ 44100 48000 96000 192000 ]
}
EOF

systemctl --user restart pipewire pipewire-pulse wireplumber || true

# ------------------------------------------------------------
# 5. Hyprland input configuration
# ------------------------------------------------------------

echo -e "\n=== 5. Configuring Hyprland Inputs ==="

if [[ -f "$INPUT_CONFIG" ]]; then

    if grep -q 'options "compose:ralt"' "$INPUT_CONFIG"; then
        echo ">>> Compose Key already configured."
    elif grep -q 'xkb {' "$INPUT_CONFIG"; then
        backup_file "$INPUT_CONFIG"

        sed -i '/xkb {/a\            options = "compose:ralt"' "$INPUT_CONFIG"

        echo ">>> Compose Key configured."
    else
        echo ">>> No xkb block found; input file left unchanged."
    fi

else
    echo ">>> Input configuration not found; skipped."
fi

# ------------------------------------------------------------
# 6. Noctalia volume increments
# ------------------------------------------------------------

echo -e "\n=== 6. Configuring Noctalia Volume Steps ==="

if [[ -f "$KEYBINDS_CONFIG" ]]; then

    if grep -q 'noctalia msg volume-up' "$KEYBINDS_CONFIG"; then
        backup_file "$KEYBINDS_CONFIG"

        sed -i \
            -e 's/noctalia msg volume-up\([[:space:]]*")/noctalia msg volume-up 1\1/g' \
            -e 's/noctalia msg volume-down\([[:space:]]*")/noctalia msg volume-down 1\1/g' \
            "$KEYBINDS_CONFIG"

        echo ">>> Noctalia volume commands checked."
    fi

else
    echo ">>> Keybinds file not found; skipped."
fi

# ------------------------------------------------------------
# 7. Reload Hyprland
# ------------------------------------------------------------

echo -e "\n=== 7. Reloading Hyprland ==="

if command -v hyprctl >/dev/null 2>&1 &&
   pgrep -u "$USER" -x Hyprland >/dev/null 2>&1; then

    if hyprctl reload; then
        echo ">>> Hyprland reloaded."
    else
        echo ">>> Reload failed. Check your configuration."
    fi
else
    echo ">>> Hyprland not running; reload skipped."
fi

# ------------------------------------------------------------
# 8. Completion
# ------------------------------------------------------------

echo
echo "============================================================"
echo " SETUP COMPLETE!"
echo "============================================================"

echo
echo "Your public SSH key:"
echo "------------------------------------------------------------"

if [[ -f "$KEY_PATH.pub" ]]; then
    cat "$KEY_PATH.pub"
fi

echo
echo "============================================================"
echo " Add this public key to GitHub:"
echo " https://github.com/settings/keys"
echo "============================================================"

echo
echo "Backup directory:"
echo "$BACKUP_DIR"

echo
echo "Some changes may require logging out or rebooting."

