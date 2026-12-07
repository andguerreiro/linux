#!/usr/bin/env bash
set -euo pipefail

log()  { printf '\n\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[warning]\033[0m %s\n' "$*" >&2; }

[[ $EUID -ne 0 ]] || { echo "Run as a regular user (script uses sudo)." >&2; exit 1; }

log "Installing git and openssh-client"
sudo apt update
sudo apt install -y git openssh-client

log "Configuring git and ssh"

while read -r key value; do
    git config --global "$key" "$value"
done <<EOF
user.name andguerreiro
user.email andguerreiro@yahoo.com
init.defaultBranch main
gpg.format ssh
user.signingkey $HOME/.ssh/id_ed25519.pub
commit.gpgsign true
tag.gpgsign true
push.autoSetupRemote true
EOF

install -d -m 700 "$HOME/.ssh"
[[ -f "$HOME/.ssh/id_ed25519" ]] || ssh-keygen -q -t ed25519 -C "andguerreiro@yahoo.com" -f "$HOME/.ssh/id_ed25519" -N ""

grep -qs "Host github.com" "$HOME/.ssh/config" || cat >> "$HOME/.ssh/config" <<'EOF'
Host github.com
    IdentityFile ~/.ssh/id_ed25519
    IdentitiesOnly yes
EOF
chmod 600 "$HOME/.ssh/config"

warn "Add ~/.ssh/id_ed25519.pub to GitHub (Settings -> SSH and GPG keys) as both Authentication and Signing key:"
cat "$HOME/.ssh/id_ed25519.pub"

log "Done. After adding the key to GitHub, test with: ssh -T git@github.com"
