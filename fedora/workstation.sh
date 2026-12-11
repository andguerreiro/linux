#!/usr/bin/env bash
set -euo pipefail

GIT_USER="andguerreiro"
GIT_EMAIL="andguerreiro@yahoo.com"
KEY="$HOME/.ssh/id_ed25519"

[[ $EUID -ne 0 ]] || { echo "Do not run as root; the script uses sudo when needed."; exit 1; }

echo "=== Packages ==="
sudo dnf install -y git openssh-clients

echo "=== Git & SSH ==="
git config --global user.name "$GIT_USER"
git config --global user.email "$GIT_EMAIL"
git config --global init.defaultBranch main
git config --global push.autoSetupRemote true
git config --global gpg.format ssh
git config --global user.signingkey "$KEY.pub"
git config --global commit.gpgsign true
git config --global tag.gpgsign true

install -d -m 700 "$HOME/.ssh"
[[ -f "$KEY" ]] || ssh-keygen -q -t ed25519 -C "$GIT_EMAIL" -f "$KEY" -N ""

grep -qs "Host github.com" "$HOME/.ssh/config" || cat >> "$HOME/.ssh/config" <<'EOF'
Host github.com
    IdentityFile ~/.ssh/id_ed25519
    IdentitiesOnly yes
EOF
chmod 600 "$HOME/.ssh/config"

echo "=== System tweaks ==="
sudo systemctl mask --now bluetooth.service sshd.service sshd.socket

sudo mkdir -p /etc/systemd/coredump.conf.d
printf '[Coredump]\nStorage=none\nProcessSizeMax=0\n' |
    sudo tee /etc/systemd/coredump.conf.d/disable.conf >/dev/null

sudo mkdir -p /etc/systemd/resolved.conf.d
printf '[Resolve]\nLLMNR=no\n' |
    sudo tee /etc/systemd/resolved.conf.d/no-llmnr.conf >/dev/null
sudo systemctl restart systemd-resolved

echo "=== Firewall ==="
sudo systemctl enable --now firewalld.service
sudo firewall-cmd --set-default-zone=public
sudo firewall-cmd --permanent --zone=public --remove-service=ssh
sudo firewall-cmd --reload

echo "=== GNOME ==="
gsettings set org.gnome.desktop.notifications.application:/org/gnome/desktop/notifications/application/gnome-printers-panel/ enable false
gsettings set org.gnome.settings-daemon.plugins.media-keys volume-step 1
gsettings set org.gnome.SessionManager logout-prompt false

echo "=== PipeWire ==="
mkdir -p "$HOME/.config/pipewire/pipewire.conf.d"
cat > "$HOME/.config/pipewire/pipewire.conf.d/custom-rates.conf" <<'EOF'
context.properties = {
    default.clock.allowed-rates = [ 44100 48000 96000 192000 ]
}
EOF
systemctl --user restart pipewire pipewire-pulse wireplumber || true

echo
echo "Done! Add this public key to GitHub (Settings -> SSH and GPG keys)"
echo "as BOTH an Authentication key and a Signing key:"
echo
cat "$KEY.pub"
echo
echo "Then test with: ssh -T git@github.com"
