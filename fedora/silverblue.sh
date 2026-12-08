#!/usr/bin/env bash
set -Eeuo pipefail

# Configuration Variables
GIT_USER="andguerreiro"
GIT_EMAIL="andguerreiro@yahoo.com"
KEY_PATH="$HOME/.ssh/id_ed25519"

echo "=== 1. Checking Git & OpenSSH (already in Silverblue base) ==="
command -v git >/dev/null || { echo "git não encontrado; rode: rpm-ostree install git"; exit 1; }
command -v ssh-keygen >/dev/null || { echo "ssh-keygen não encontrado; rode: rpm-ostree install openssh-clients"; exit 1; }

echo -e "\n=== 2. Configuring Git & SSH ==="
while read -r key value; do
    git config --global "$key" "$value"
done <<EOF
user.name $GIT_USER
user.email $GIT_EMAIL
init.defaultBranch main
gpg.format ssh
user.signingkey $KEY_PATH.pub
commit.gpgsign true
tag.gpgsign true
push.autoSetupRemote true
EOF

install -d -m 700 "$HOME/.ssh"
[[ -f "$KEY_PATH" ]] || ssh-keygen -q -t ed25519 -C "$GIT_EMAIL" -f "$KEY_PATH" -N ""

grep -qs "Host github.com" "$HOME/.ssh/config" || cat >> "$HOME/.ssh/config" <<'EOF'
Host github.com
    IdentityFile ~/.ssh/id_ed25519
    IdentitiesOnly yes
EOF
chmod 600 "$HOME/.ssh/config"

echo -e "\n=== 3. Setting up Keychron UDEV Rules ==="
sudo tee /etc/udev/rules.d/99-keychron-webhid.rules > /dev/null <<'EOF'
KERNEL=="hidraw*", SUBSYSTEM=="hidraw", ATTRS{idVendor}=="3434", MODE="0660", TAG+="uaccess"
EOF

echo -e "\n=== 4. Flatpak Chromium & System Tweaks ==="
flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
flatpak install -y flathub org.chromium.Chromium

sudo systemctl disable --now bluetooth.service || true
sudo systemctl mask bluetooth.service || true
sudo systemctl disable --now sshd.service || true
sudo systemctl mask sshd.service || true
sudo systemctl mask systemd-coredump.socket || true
sudo systemctl mask systemd-coredump@.service || true

echo -e "\n=== 5. Applying GNOME Settings ==="
gsettings set org.gnome.settings-daemon.plugins.media-keys volume-step 1
gsettings set org.gnome.SessionManager logout-prompt false

echo -e "\n=== 6. Configuring PipeWire Sample Rates ==="
mkdir -p ~/.config/pipewire/pipewire.conf.d/
cat > ~/.config/pipewire/pipewire.conf.d/custom-rates.conf <<'EOF'
context.properties = {
    default.clock.allowed-rates = [ 44100 48000 96000 192000 ]
}
EOF

sudo udevadm control --reload-rules
sudo udevadm trigger
systemctl --user restart pipewire pipewire-pulse wireplumber || true

echo -e "\n=============================================================="
echo " SETUP COMPLETE!"
echo " Add the public key below to GitHub (Settings -> SSH and GPG keys)"
echo " as BOTH an Authentication key and a Signing key:"
echo "=============================================================="
cat "$KEY_PATH.pub"
echo "=============================================================="
echo "After adding the key, test with: ssh -T git@github.com"
echo "Se o teclado Keychron não for detectado, reconecte-o ou reinicie para aplicar as regras udev."
