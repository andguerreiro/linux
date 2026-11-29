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

# Right Alt = Compose Key
if [[ -f "$INPUT" ]]; then
    if ! grep -q 'kb_options.*compose:ralt' "$INPUT"; then
        backup "$INPUT"

        python - "$INPUT" <<'PY'
import re
import sys

path = sys.argv[1]

with open(path, encoding="utf-8") as f:
    content = f.read()

if re.search(r'\bkb_options\s*=', content):
    content, count = re.subn(
        r'(\bkb_options\s*=\s*)("[^"]*"|\'[^\']*\')',
        r'\1"compose:ralt"',
        content,
        count=1
    )

    if count == 0:
        raise SystemExit(
            "ERRO: kb_options existe em formato não reconhecido."
        )
else:
    match = re.search(r'\binput\s*=\s*\{', content)

    if not match:
        raise SystemExit("ERRO: bloco input não encontrado.")

    pos = match.end()

    content = (
        content[:pos]
        + '\n        kb_options = "compose:ralt",'
        + content[pos:]
    )

with open(path, "w", encoding="utf-8") as f:
    f.write(content)
PY
    fi
else
    echo "AVISO: $INPUT não encontrado."
fi

# Volume em passos de 1%
if [[ -f "$BINDS" ]]; then
    if ! grep -q 'volume-up 1' "$BINDS" ||
       ! grep -q 'volume-down 1' "$BINDS"; then

        backup "$BINDS"

        python - "$BINDS" <<'PY'
import re
import sys

path = sys.argv[1]

with open(path, encoding="utf-8") as f:
    content = f.read()

for direction in ("up", "down"):
    pattern = rf'("volume-{direction})(?=")'

    content, count = re.subn(
        pattern,
        rf'\1 1',
        content
    )

    if count == 0 and f'"volume-{direction} 1"' not in content:
        raise SystemExit(
            f"ERRO: comando volume-{direction} não encontrado."
        )

with open(path, "w", encoding="utf-8") as f:
    f.write(content)
PY
    fi
else
    echo "AVISO: $BINDS não encontrado."
fi

echo "==> Reloading Hyprland"

if command -v hyprctl >/dev/null &&
   pgrep -u "$USER" -x Hyprland >/dev/null; then
    hyprctl reload
fi

echo
echo "==> SETUP COMPLETE"
echo
echo "==> GitHub SSH public key:"
cat "$KEY.pub"

echo
echo "==> Add key: https://github.com/settings/keys"
echo "==> Backups: $BACKUP"
