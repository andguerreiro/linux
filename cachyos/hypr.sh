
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

if [[ ! -f "$INPUT" ]]; then
    echo "ERRO: inputs.lua não encontrado: $INPUT"
    exit 1
fi

if [[ ! -f "$BINDS" ]]; then
    echo "ERRO: binds.lua não encontrado: $BINDS"
    exit 1
fi

# Backup dos arquivos originais
backup "$INPUT"
backup "$BINDS"

# Right Alt = Compose Key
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

    if count != 1:
        raise SystemExit("ERRO: não consegui atualizar kb_options.")

else:
    pattern = r'(^[ \t]*accel_profile[ \t]*=[ \t]*"flat",?[ \t]*$)'

    content, count = re.subn(
        pattern,
        r'\1\n        kb_options = "compose:ralt",',
        content,
        count=1,
        flags=re.MULTILINE
    )

    if count != 1:
        raise SystemExit(
            "ERRO: não encontrei accel_profile para inserir kb_options."
        )

with open(path, "w", encoding="utf-8") as f:
    f.write(content)

print("Right Alt configurado como Compose Key.")
PY

# Volume em passos de 1%
python - "$BINDS" <<'PY'
import sys

path = sys.argv[1]

with open(path, encoding="utf-8") as f:
    content = f.read()

for direction in ("up", "down"):
    old = f'"volume-{direction}"'
    new = f'"volume-{direction} 1"'

    if new not in content:
        if old not in content:
            raise SystemExit(
                f"ERRO: não encontrei o comando {old}."
            )

        content = content.replace(old, new)

with open(path, "w", encoding="utf-8") as f:
    f.write(content)

print("Volume configurado em passos de 1%.")
PY

echo "==> Reloading Hyprland"

if command -v hyprctl >/dev/null &&
   pgrep -u "$USER" -x Hyprland >/dev/null; then

    hyprctl reload

    echo
    echo "==> XKB configuration:"
    hyprctl getoption input:kb_options

    echo
    echo "==> Volume bindings:"
    grep -n -E 'volume-up|volume-down' "$BINDS"
else
    echo "AVISO: Hyprland não está em execução."
fi

echo
echo "==> Copying SSH public key to clipboard"

if command -v wl-copy >/dev/null 2>&1; then
    wl-copy < "$KEY.pub"
    echo "SSH public key copied to clipboard!"
else
    echo "AVISO: wl-copy não encontrado."
fi

echo
echo "==> SETUP COMPLETE"

echo
echo "==> GitHub SSH public key:"
cat "$KEY.pub"

echo
echo "==> Paste your key at:"
echo "https://github.com/settings/keys"

echo
echo "==> Backups: $BACKUP"
