#!/usr/bin/env bash
# Arch Linux post-install: minimal Hyprland desktop
# (foot, fuzzel, waybar, firefox, micro, imv, mpv, git, python, openssh, thunar).
#
# Usage: run as a regular user (with sudo), after the first boot and with a working
# internet connection:
#   bash hypr.sh
#
# The script is idempotent: running it again will not break anything.
# Existing config files that get replaced are saved as <file>.bak.<timestamp>.

set -euo pipefail

# ---------------------------------------------------------------- options
SETUP_IWD=1   # 1 = configure iwd (built-in DHCP + systemd-resolved). 0 = leave networking alone.

# ---------------------------------------------------------------- helpers
log()  { printf '\n\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[warning]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[error]\033[0m %s\n' "$*" >&2; exit 1; }

# Write stdin to $1 (using sudo if $2 = root), keeping a backup if the file already exists.
write_file() {
    local dest="$1" as_root="${2:-user}" tmp
    tmp="$(mktemp)"
    cat > "$tmp"
    if [[ "$as_root" == "root" ]]; then
        sudo mkdir -p "$(dirname "$dest")"
        if sudo test -f "$dest" && ! sudo cmp -s "$tmp" "$dest"; then
            sudo cp -a "$dest" "$dest.bak.$(date +%Y%m%d%H%M%S)"
        fi
        sudo install -m 0644 "$tmp" "$dest"
    else
        mkdir -p "$(dirname "$dest")"
        if [[ -f "$dest" ]] && ! cmp -s "$tmp" "$dest"; then
            cp -a "$dest" "$dest.bak.$(date +%Y%m%d%H%M%S)"
        fi
        install -m 0644 "$tmp" "$dest"
    fi
    rm -f "$tmp"
}

# ---------------------------------------------------------------- checks
[[ $EUID -ne 0 ]] || die "Run this as a regular user, not root (the script uses sudo when needed)."
command -v sudo >/dev/null || die "sudo not found. Install and configure sudo first."
command -v pacman >/dev/null || die "This script is for Arch Linux (pacman not found)."
getent hosts archlinux.org >/dev/null || die "No internet/DNS. Connect first (iwctl station <wlan> connect <SSID>)."

# ---------------------------------------------------------------- packages
log "Updating the system and installing packages"

PKGS=(
    # graphical base / session
    hyprland
    xorg-xwayland
    xdg-desktop-portal-hyprland
    xdg-desktop-portal-gtk
    mesa
    vulkan-radeon
    linux-firmware
    amd-ucode

    # chosen tools
    foot
    fuzzel
    waybar
    firefox

    # file manager
    thunar
    gvfs
    tumbler

    # audio (waybar reads the volume through the pulse compatibility layer)
    pipewire
    pipewire-pulse
    wireplumber

    # networking
    iwd

    # fonts
    ttf-jetbrains-mono-nerd
    noto-fonts
    noto-fonts-emoji

    # utilities
    grim
    slurp
    wl-clipboard
    xdg-utils

    # text editor
    micro

    # development
    git
    openssh
    python

    # dark mode / GTK settings
    glib2
    gnome-themes-extra

    # image viewer and video player
    imv
    mpv

    # removable storage (USB sticks, external SSDs)
    udisks2
    udiskie
    dosfstools
    exfatprogs
    ntfs-3g

    # Android (MTP)
    libmtp
    mtpfs
)

sudo pacman -Syu --needed --noconfirm "${PKGS[@]}"

# imv as the default app for images (used by xdg-open)
imv_desktop="$(pacman -Ql imv 2>/dev/null | awk '/\/imv\.desktop$/ {print $2}')" || true
imv_desktop="${imv_desktop%%$'\n'*}"   # first line only
if [[ -n "${imv_desktop:-}" ]]; then
    for mt in image/jpeg image/png image/gif image/webp image/bmp image/svg+xml image/avif; do
        xdg-mime default "$(basename "$imv_desktop")" "$mt" || true
    done
fi

# mpv as the default app for videos (used by xdg-open)
mpv_desktop="$(pacman -Ql mpv 2>/dev/null | awk '/\/mpv\.desktop$/ {print $2}')" || true
mpv_desktop="${mpv_desktop%%$'\n'*}"   # first line only
if [[ -n "${mpv_desktop:-}" ]]; then
    for mt in video/mp4 video/x-matroska video/webm video/quicktime video/x-msvideo video/mpeg; do
        xdg-mime default "$(basename "$mpv_desktop")" "$mt" || true
    done
fi

# ---------------------------------------------------------------- Git & SSH
log "Configuring Git & SSH"

GIT_USER="andguerreiro"
GIT_EMAIL="andguerreiro@yahoo.com"
KEY_PATH="$HOME/.ssh/id_ed25519"

git config --global user.name "$GIT_USER"
git config --global user.email "$GIT_EMAIL"
git config --global init.defaultBranch main

mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"

if [[ ! -f "$KEY_PATH" ]]; then
    log "Generating SSH key..."
    ssh-keygen -t ed25519 -C "$GIT_EMAIL" -f "$KEY_PATH" -N ""
else
    log "SSH key already exists at $KEY_PATH, reusing it."
fi

eval "$(ssh-agent -s)" >/dev/null
ssh-add "$KEY_PATH" 2>/dev/null || true

SSH_CONFIG="$HOME/.ssh/config"
if ! grep -q "Host github.com" "$SSH_CONFIG" 2>/dev/null; then
    cat >> "$SSH_CONFIG" <<EOF_SSH
Host github.com
    HostName github.com
    User git
    IdentityFile $KEY_PATH
    IdentitiesOnly yes
EOF_SSH
fi
chmod 600 "$SSH_CONFIG"

# ---------------------------------------------------------------- Dark mode
log "Applying dark mode"

gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark' || true
gsettings set org.gnome.desktop.interface gtk-theme 'Adwaita-dark' || true

# Firefox: follow the system dark preference for website content
sudo mkdir -p /etc/firefox/policies
write_file /etc/firefox/policies/policies.json root <<'EOF_FIREFOX'
{
    "policies": {
        "Preferences": {
            "layout.css.prefers-color-scheme.content-override": {
                "Value": 2,
                "Status": "locked"
            }
        }
    }
}
EOF_FIREFOX

# ---------------------------------------------------------------- services
log "Enabling services"

sudo systemctl enable fstrim.timer
sudo systemctl --global enable pipewire.socket pipewire-pulse.socket wireplumber.service

# ---------------------------------------------------------------- networking (plain iwd)
if [[ "$SETUP_IWD" == "1" ]]; then
    if systemctl is-enabled --quiet NetworkManager.service 2>/dev/null; then
        warn "NetworkManager is enabled; skipping the iwd setup to avoid conflicts."
    elif systemctl is-enabled --quiet systemd-networkd.service 2>/dev/null; then
        # Typical result of archinstall's "Copy ISO network configuration": DHCP already handled by networkd.
        warn "systemd-networkd is already enabled (DHCP). Leaving it as is and only making sure iwd + systemd-resolved are enabled."
        sudo systemctl enable iwd.service systemd-resolved.service
    else
        log "Configuring iwd (built-in DHCP + systemd-resolved)"
        write_file /etc/iwd/main.conf root <<'EOF_IWD'
[General]
EnableNetworkConfiguration=true

[Network]
NameResolvingService=systemd
EOF_IWD
        sudo systemctl enable iwd.service
        sudo systemctl enable --now systemd-resolved.service
        sudo ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
        warn "iwd is configured but NOT restarted now (to avoid dropping your connection). It takes effect on the next boot."
    fi
fi

# ---------------------------------------------------------------- user configs
log "Writing configuration files to ~/.config"

# Hyprland
write_file "$HOME/.config/hypr/hyprland.lua" <<'EOF_HYPR'
-- ~/.config/hypr/hyprland.lua
-- Minimal config: dwindle, no visual effects, performance first.
-- Based on the official example config of the 0.56 series.
-- Wiki: https://wiki.hypr.land/Configuring/Start/

------------------
---- MONITOR  ----
------------------
-- AOC Q27G4F: 2560x1440. Check the output name and available modes with `hyprctl monitors`.
-- 180 Hz usually requires DisplayPort; over HDMI the limit may be lower.
hl.monitor({
    output   = "",
    mode     = "2560x1440@180",
    position = "auto",
    scale    = 1,
})

---------------------
---- PROGRAMS    ----
---------------------
local terminal = "footclient"
local menu     = "fuzzel"

-------------------
---- AUTOSTART ----
-------------------
hl.on("hyprland.start", function()
    hl.exec_cmd("foot --server")
    hl.exec_cmd("waybar")
    -- Automount for USB sticks / external SSDs (no tray icon, no notifications)
    hl.exec_cmd("udiskie --automount --no-tray --no-notify")
end)

hl.env("XCURSOR_SIZE", "24")
hl.env("GTK_THEME", "Adwaita-dark")

-------------------
---- LOOK      ----
-------------------
hl.config({
    general = {
        gaps_in     = 2,
        gaps_out    = 4,
        border_size = 2,
        col = {
            active_border   = "rgba(ffffffff)",
            inactive_border = "rgba(333333ff)",
        },
        resize_on_border = false,
        allow_tearing    = false,
        layout           = "dwindle",
    },

    decoration = {
        rounding = 0,
        shadow   = { enabled = false },
        blur     = { enabled = false },
    },

    animations = {
        enabled = false,
    },

    dwindle = {
        preserve_split = true,
    },

    misc = {
        force_default_wallpaper = 0,
        disable_hyprland_logo   = true,
    },

    input = {
        kb_layout     = "us",
        kb_options    = "compose:ralt", -- Right Alt as the Compose key
        follow_mouse  = 1,
        sensitivity   = 0,
        accel_profile = "flat",
    },
})

----------------------
---- KEYBINDINGS  ----
----------------------
local mod = "SUPER"

-- Apps
hl.bind(mod .. " + Return",  hl.dsp.exec_cmd(terminal))
hl.bind(mod .. " + space",   hl.dsp.exec_cmd(menu))
hl.bind(mod .. " + w",       hl.dsp.exec_cmd("firefox"))
hl.bind(mod .. " + e",       hl.dsp.exec_cmd("thunar"))

-- Windows
hl.bind(mod .. " + Q", hl.dsp.window.close())
hl.bind(mod .. " + F", hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle" }))
hl.bind(mod .. " + V", hl.dsp.window.float({ action = "toggle" }))
hl.bind(mod .. " + T", hl.dsp.layout("togglesplit")) -- toggle split orientation (dwindle)

-- Maximize/restore focused window (Super+D)
hl.bind(mod .. " + D", hl.dsp.window.fullscreen({ mode = "maximized", action = "toggle" }))

-- Exit Hyprland
hl.bind(mod .. " + SHIFT + E", hl.dsp.exit())

-- Focus (arrow keys)
hl.bind(mod .. " + left",  hl.dsp.focus({ direction = "left" }))
hl.bind(mod .. " + right", hl.dsp.focus({ direction = "right" }))
hl.bind(mod .. " + up",    hl.dsp.focus({ direction = "up" }))
hl.bind(mod .. " + down",  hl.dsp.focus({ direction = "down" }))

-- Move window (Shift + arrow keys)
hl.bind(mod .. " + SHIFT + left",  hl.dsp.window.move({ direction = "left" }))
hl.bind(mod .. " + SHIFT + right", hl.dsp.window.move({ direction = "right" }))
hl.bind(mod .. " + SHIFT + up",    hl.dsp.window.move({ direction = "up" }))
hl.bind(mod .. " + SHIFT + down",  hl.dsp.window.move({ direction = "down" }))

-- Workspaces 1-9
for i = 1, 9 do
    hl.bind(mod .. " + " .. i,           hl.dsp.focus({ workspace = i }))
    hl.bind(mod .. " + SHIFT + " .. i,   hl.dsp.window.move({ workspace = i }))
end

-- Mouse: move/resize floating windows
hl.bind(mod .. " + mouse:272", hl.dsp.window.drag(),   { mouse = true })
hl.bind(mod .. " + mouse:273", hl.dsp.window.resize(), { mouse = true })

-- Volume in 1% steps (media keys, if the keyboard sends them, plus fallback shortcuts)
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 1%+"), { locked = true, repeating = true })
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 1%-"),      { locked = true, repeating = true })
hl.bind("XF86AudioMute",        hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"),     { locked = true })
hl.bind(mod .. " + equal",      hl.dsp.exec_cmd("wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 1%+"), { repeating = true })
hl.bind(mod .. " + minus",      hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 1%-"),      { repeating = true })
hl.bind(mod .. " + M",          hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"))

-- Region screenshot to the clipboard (needs grim, slurp and wl-clipboard)
hl.bind("Print", hl.dsp.exec_cmd('grim -g "$(slurp)" - | wl-copy'))

----------------------
---- RULES        ----
----------------------
-- Ignore maximize requests coming from apps
hl.window_rule({
    name  = "suppress-maximize-events",
    match = { class = ".*" },
    suppress_event = "maximize",
})
EOF_HYPR

# foot
write_file "$HOME/.config/foot/foot.ini" <<'EOF_FOOT'
[main]
font=JetBrainsMono Nerd Font Mono:size=11
pad=6x6
EOF_FOOT

# fuzzel
write_file "$HOME/.config/fuzzel/fuzzel.ini" <<'EOF_FUZZEL'
[main]
font=JetBrainsMono Nerd Font:size=12
terminal=footclient -e
EOF_FUZZEL

# waybar: workspaces on the left, date/time in the center, volume on the right
write_file "$HOME/.config/waybar/config.jsonc" <<'EOF_WAYBAR'
{
    "layer": "top",
    "position": "top",
    "height": 26,
    "spacing": 0,

    "modules-left": ["hyprland/workspaces"],
    "modules-center": ["clock"],
    "modules-right": ["pulseaudio"],

    "hyprland/workspaces": {
        "format": "{id}",
        "disable-scroll": true
    },

    "clock": {
        "format": "{:%d/%m/%Y  %H:%M}",
        "tooltip": false
    },

    "pulseaudio": {
        "format": "{volume}%",
        "format-muted": "muted",
        "tooltip": false,
        "on-click": "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"
    }
}
EOF_WAYBAR

write_file "$HOME/.config/waybar/style.css" <<'EOF_CSS'
* {
    font-family: "JetBrainsMono Nerd Font";
    font-size: 13px;
    border: none;
    border-radius: 0;
    min-height: 0;
}

window#waybar {
    background: #111111;
    color: #d0d0d0;
}

#workspaces button {
    padding: 0 8px;
    color: #777777;
    background: transparent;
}

#workspaces button.active {
    color: #ffffff;
    background: #333333;
}

#workspaces button:hover {
    background: #222222;
    box-shadow: none;
    text-shadow: none;
}

#clock,
#pulseaudio {
    padding: 0 10px;
}
EOF_CSS

# mpv: hardware decoding (VA-API) when available; falls back to software otherwise
write_file "$HOME/.config/mpv/mpv.conf" <<'EOF_MPV'
hwdec=auto-safe
EOF_MPV

# ---------------------------------------------------------------- Android (MTP)
log "Installing Android (MTP) helper scripts"

write_file "$HOME/.local/bin/android-mount" <<'EOF_AMOUNT'
#!/usr/bin/env bash
# Mount an Android phone (MTP) at ~/mnt/android. The phone must be unlocked
# and set to "File transfer" in the USB mode.
set -euo pipefail
mnt="$HOME/mnt/android"
mkdir -p "$mnt"
if mountpoint -q "$mnt"; then
    echo "Already mounted at $mnt"
    exit 0
fi
if mtpfs "$mnt"; then
    echo "Mounted at $mnt"
else
    echo "Failed. Unlock the phone and choose 'File transfer (MTP)' in the USB notification." >&2
    exit 1
fi
EOF_AMOUNT

write_file "$HOME/.local/bin/android-umount" <<'EOF_AUMOUNT'
#!/usr/bin/env bash
mnt="$HOME/mnt/android"
fusermount3 -u "$mnt" 2>/dev/null || fusermount -u "$mnt"
echo "Unmounted."
EOF_AUMOUNT

chmod +x "$HOME/.local/bin/android-mount" "$HOME/.local/bin/android-umount"

# ---------------------------------------------------------------- start Hyprland from TTY1
log "Setting up Hyprland autostart on TTY1"

PROFILE="$HOME/.bash_profile"
if [[ ! -s "$PROFILE" ]]; then
    # make sure ~/.bashrc is still loaded for login shells
    echo '[[ -f ~/.bashrc ]] && . ~/.bashrc' > "$PROFILE"
fi
if ! grep -q '# >>> hyprland autostart >>>' "$PROFILE"; then
    cat >> "$PROFILE" <<'EOF_PROFILE'

# >>> hyprland autostart >>>
export PATH="$HOME/.local/bin:$PATH"
export EDITOR=micro
export VISUAL=micro
if [[ -z "${WAYLAND_DISPLAY:-}" && "${XDG_VTNR:-}" == "1" ]]; then
    exec start-hyprland
fi
# <<< hyprland autostart <<<
EOF_PROFILE
fi

# ---------------------------------------------------------------- done
log "Done."
cat <<'EOF_END'

Next steps:
  1. Reboot.
  2. Log in on TTY1: Hyprland starts automatically.
  3. If Wi-Fi is not connected yet (one time only):
       iwctl station <interface> connect <SSID>
     (use `iwctl device list` to find the interface name)

SSH key created at: ~/.ssh/id_ed25519
Add the public key to GitHub later:
  cat ~/.ssh/id_ed25519.pub

USB sticks / external SSDs: mounted automatically under /run/media/<user>/<label> and shown in lsblk.
Android (MTP): not a block device, so it does not show up in lsblk.
  Use android-mount / android-umount (mounts at ~/mnt/android).

Dark mode:
  - GTK apps (including Thunar) follow Adwaita-dark via GTK_THEME env var.
  - Firefox follows the system dark preference via policies.json.
EOF_END#!/usr/bin/env bash
# Arch Linux post-install: minimal Hyprland desktop
# (foot, fuzzel, waybar, firefox, micro, imv, mpv, git, python, openssh).
#
# Usage: run as a regular user (with sudo), after the first boot and with a working
# internet connection:
#   bash setup.sh
#
# The script is idempotent: running it again will not break anything.
# Existing config files that get replaced are saved as <file>.bak.<timestamp>.

set -euo pipefail

# ---------------------------------------------------------------- options
SETUP_IWD=1   # 1 = configure iwd (built-in DHCP + systemd-resolved). 0 = leave networking alone.

# ---------------------------------------------------------------- helpers
log()  { printf '\n\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[warning]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[error]\033[0m %s\n' "$*" >&2; exit 1; }

# Write stdin to $1 (using sudo if $2 = root), keeping a backup if the file already exists.
write_file() {
    local dest="$1" as_root="${2:-user}" tmp
    tmp="$(mktemp)"
    cat > "$tmp"
    if [[ "$as_root" == "root" ]]; then
        sudo mkdir -p "$(dirname "$dest")"
        if sudo test -f "$dest" && ! sudo cmp -s "$tmp" "$dest"; then
            sudo cp -a "$dest" "$dest.bak.$(date +%Y%m%d%H%M%S)"
        fi
        sudo install -m 0644 "$tmp" "$dest"
    else
        mkdir -p "$(dirname "$dest")"
        if [[ -f "$dest" ]] && ! cmp -s "$tmp" "$dest"; then
            cp -a "$dest" "$dest.bak.$(date +%Y%m%d%H%M%S)"
        fi
        install -m 0644 "$tmp" "$dest"
    fi
    rm -f "$tmp"
}

# ---------------------------------------------------------------- checks
[[ $EUID -ne 0 ]] || die "Run this as a regular user, not root (the script uses sudo when needed)."
command -v sudo >/dev/null || die "sudo not found. Install and configure sudo first."
command -v pacman >/dev/null || die "This script is for Arch Linux (pacman not found)."
getent hosts archlinux.org >/dev/null || die "No internet/DNS. Connect first (iwctl station <wlan> connect <SSID>)."

# ---------------------------------------------------------------- packages
log "Updating the system and installing packages"

PKGS=(
    # graphical base / session
    hyprland
    xorg-xwayland
    xdg-desktop-portal-hyprland
    xdg-desktop-portal-gtk
    mesa
    vulkan-radeon
    linux-firmware
    amd-ucode

    # chosen tools
    foot
    fuzzel
    waybar
    firefox

    # audio (waybar reads the volume through the pulse compatibility layer)
    pipewire
    pipewire-pulse
    wireplumber

    # networking
    iwd

    # fonts
    ttf-jetbrains-mono-nerd
    noto-fonts
    noto-fonts-emoji

    # utilities
    grim
    slurp
    wl-clipboard
    xdg-utils

    # text editor
    micro

    # development
    git
    openssh
    python

    # dark mode / GTK settings
    glib2

    # image viewer and video player
    imv
    mpv

    # removable storage (USB sticks, external SSDs)
    udisks2
    udiskie
    dosfstools
    exfatprogs
    ntfs-3g

    # Android (MTP)
    libmtp
    mtpfs
)

sudo pacman -Syu --needed --noconfirm "${PKGS[@]}"

# imv as the default app for images (used by xdg-open)
imv_desktop="$(pacman -Ql imv 2>/dev/null | awk '/\/imv\.desktop$/ {print $2}')" || true
imv_desktop="${imv_desktop%%$'\n'*}"   # first line only
if [[ -n "${imv_desktop:-}" ]]; then
    for mt in image/jpeg image/png image/gif image/webp image/bmp image/svg+xml image/avif; do
        xdg-mime default "$(basename "$imv_desktop")" "$mt" || true
    done
fi

# mpv as the default app for videos (used by xdg-open)
mpv_desktop="$(pacman -Ql mpv 2>/dev/null | awk '/\/mpv\.desktop$/ {print $2}')" || true
mpv_desktop="${mpv_desktop%%$'\n'*}"   # first line only
if [[ -n "${mpv_desktop:-}" ]]; then
    for mt in video/mp4 video/x-matroska video/webm video/quicktime video/x-msvideo video/mpeg; do
        xdg-mime default "$(basename "$mpv_desktop")" "$mt" || true
    done
fi

# ---------------------------------------------------------------- Git & SSH
log "Configuring Git & SSH"

GIT_USER="andguerreiro"
GIT_EMAIL="andguerreiro@yahoo.com"
KEY_PATH="$HOME/.ssh/id_ed25519"

git config --global user.name "$GIT_USER"
git config --global user.email "$GIT_EMAIL"
git config --global init.defaultBranch main

mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"

if [[ ! -f "$KEY_PATH" ]]; then
    log "Generating SSH key..."
    ssh-keygen -t ed25519 -C "$GIT_EMAIL" -f "$KEY_PATH" -N ""
else
    log "SSH key already exists at $KEY_PATH, reusing it."
fi

eval "$(ssh-agent -s)" >/dev/null
ssh-add "$KEY_PATH" 2>/dev/null || true

SSH_CONFIG="$HOME/.ssh/config"
if ! grep -q "Host github.com" "$SSH_CONFIG" 2>/dev/null; then
    cat >> "$SSH_CONFIG" <<EOF_SSH
Host github.com
    HostName github.com
    User git
    IdentityFile $KEY_PATH
    IdentitiesOnly yes
EOF_SSH
fi
chmod 600 "$SSH_CONFIG"

# ---------------------------------------------------------------- Dark mode
log "Applying dark mode"

gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark' || true
gsettings set org.gnome.desktop.interface gtk-theme 'Adwaita-dark' || true

# Firefox: follow the system dark preference for website content
sudo mkdir -p /etc/firefox/policies
write_file /etc/firefox/policies/policies.json root <<'EOF_FIREFOX'
{
    "policies": {
        "Preferences": {
            "layout.css.prefers-color-scheme.content-override": {
                "Value": 2,
                "Status": "locked"
            }
        }
    }
}
EOF_FIREFOX

# ---------------------------------------------------------------- services
log "Enabling services"

sudo systemctl enable fstrim.timer
sudo systemctl --global enable pipewire.socket pipewire-pulse.socket wireplumber.service

# ---------------------------------------------------------------- networking (plain iwd)
if [[ "$SETUP_IWD" == "1" ]]; then
    if systemctl is-enabled --quiet NetworkManager.service 2>/dev/null; then
        warn "NetworkManager is enabled; skipping the iwd setup to avoid conflicts."
    elif systemctl is-enabled --quiet systemd-networkd.service 2>/dev/null; then
        # Typical result of archinstall's "Copy ISO network configuration": DHCP already handled by networkd.
        warn "systemd-networkd is already enabled (DHCP). Leaving it as is and only making sure iwd + systemd-resolved are enabled."
        sudo systemctl enable iwd.service systemd-resolved.service
    else
        log "Configuring iwd (built-in DHCP + systemd-resolved)"
        write_file /etc/iwd/main.conf root <<'EOF_IWD'
[General]
EnableNetworkConfiguration=true

[Network]
NameResolvingService=systemd
EOF_IWD
        sudo systemctl enable iwd.service
        sudo systemctl enable --now systemd-resolved.service
        sudo ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
        warn "iwd is configured but NOT restarted now (to avoid dropping your connection). It takes effect on the next boot."
    fi
fi

# ---------------------------------------------------------------- user configs
log "Writing configuration files to ~/.config"

# Hyprland
write_file "$HOME/.config/hypr/hyprland.lua" <<'EOF_HYPR'
-- ~/.config/hypr/hyprland.lua
-- Minimal config: dwindle, no visual effects, performance first.
-- Based on the official example config of the 0.56 series.
-- Wiki: https://wiki.hypr.land/Configuring/Start/

------------------
---- MONITOR  ----
------------------
-- AOC Q27G4F: 2560x1440. Check the output name and available modes with `hyprctl monitors`.
-- 180 Hz usually requires DisplayPort; over HDMI the limit may be lower.
hl.monitor({
    output   = "",
    mode     = "2560x1440@180",
    position = "auto",
    scale    = 1,
})

---------------------
---- PROGRAMS    ----
---------------------
local terminal = "footclient"
local menu     = "fuzzel"

-------------------
---- AUTOSTART ----
-------------------
hl.on("hyprland.start", function()
    hl.exec_cmd("foot --server")
    hl.exec_cmd("waybar")
    -- Automount for USB sticks / external SSDs (no tray icon, no notifications)
    hl.exec_cmd("udiskie --automount --no-tray --no-notify")
end)

hl.env("XCURSOR_SIZE", "24")

-------------------
---- LOOK      ----
-------------------
hl.config({
    general = {
        gaps_in     = 2,
        gaps_out    = 4,
        border_size = 2,
        col = {
            active_border   = "rgba(ffffffff)",
            inactive_border = "rgba(333333ff)",
        },
        resize_on_border = false,
        allow_tearing    = false,
        layout           = "dwindle",
    },

    decoration = {
        rounding = 0,
        shadow   = { enabled = false },
        blur     = { enabled = false },
    },

    animations = {
        enabled = false,
    },

    dwindle = {
        preserve_split = true,
    },

    misc = {
        force_default_wallpaper = 0,
        disable_hyprland_logo   = true,
    },

    input = {
        kb_layout     = "us",
        kb_options    = "compose:ralt", -- Right Alt as the Compose key
        follow_mouse  = 1,
        sensitivity   = 0,
        accel_profile = "flat",
    },
})

----------------------
---- KEYBINDINGS  ----
----------------------
local mod = "SUPER"

-- Apps
hl.bind(mod .. " + Return",  hl.dsp.exec_cmd(terminal))
hl.bind(mod .. " + space",   hl.dsp.exec_cmd(menu))
hl.bind(mod .. " + w",       hl.dsp.exec_cmd("firefox"))

-- Windows
hl.bind(mod .. " + Q", hl.dsp.window.close())
hl.bind(mod .. " + F", hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle" }))
hl.bind(mod .. " + V", hl.dsp.window.float({ action = "toggle" }))
hl.bind(mod .. " + T", hl.dsp.layout("togglesplit")) -- toggle split orientation (dwindle)

-- Maximize/restore focused window (Super+D)
hl.bind(mod .. " + D", hl.dsp.window.fullscreen({ mode = "maximized", action = "toggle" }))

-- Exit Hyprland
hl.bind(mod .. " + SHIFT + E", hl.dsp.exit())

-- Focus (arrow keys)
hl.bind(mod .. " + left",  hl.dsp.focus({ direction = "left" }))
hl.bind(mod .. " + right", hl.dsp.focus({ direction = "right" }))
hl.bind(mod .. " + up",    hl.dsp.focus({ direction = "up" }))
hl.bind(mod .. " + down",  hl.dsp.focus({ direction = "down" }))

-- Move window (Shift + arrow keys)
hl.bind(mod .. " + SHIFT + left",  hl.dsp.window.move({ direction = "left" }))
hl.bind(mod .. " + SHIFT + right", hl.dsp.window.move({ direction = "right" }))
hl.bind(mod .. " + SHIFT + up",    hl.dsp.window.move({ direction = "up" }))
hl.bind(mod .. " + SHIFT + down",  hl.dsp.window.move({ direction = "down" }))

-- Workspaces 1-9
for i = 1, 9 do
    hl.bind(mod .. " + " .. i,           hl.dsp.focus({ workspace = i }))
    hl.bind(mod .. " + SHIFT + " .. i,   hl.dsp.window.move({ workspace = i }))
end

-- Mouse: move/resize floating windows
hl.bind(mod .. " + mouse:272", hl.dsp.window.drag(),   { mouse = true })
hl.bind(mod .. " + mouse:273", hl.dsp.window.resize(), { mouse = true })

-- Volume in 1% steps (media keys, if the keyboard sends them, plus fallback shortcuts)
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 1%+"), { locked = true, repeating = true })
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 1%-"),      { locked = true, repeating = true })
hl.bind("XF86AudioMute",        hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"),     { locked = true })
hl.bind(mod .. " + equal",      hl.dsp.exec_cmd("wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 1%+"), { repeating = true })
hl.bind(mod .. " + minus",      hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 1%-"),      { repeating = true })
hl.bind(mod .. " + M",          hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"))

-- Region screenshot to the clipboard (needs grim, slurp and wl-clipboard)
hl.bind("Print", hl.dsp.exec_cmd('grim -g "$(slurp)" - | wl-copy'))

----------------------
---- RULES        ----
----------------------
-- Ignore maximize requests coming from apps
hl.window_rule({
    name  = "suppress-maximize-events",
    match = { class = ".*" },
    suppress_event = "maximize",
})
EOF_HYPR

# foot
write_file "$HOME/.config/foot/foot.ini" <<'EOF_FOOT'
[main]
font=JetBrainsMono Nerd Font Mono:size=11
pad=6x6
EOF_FOOT

# fuzzel
write_file "$HOME/.config/fuzzel/fuzzel.ini" <<'EOF_FUZZEL'
[main]
font=JetBrainsMono Nerd Font:size=12
terminal=footclient -e
EOF_FUZZEL

# waybar: workspaces on the left, date/time in the center, volume on the right
write_file "$HOME/.config/waybar/config.jsonc" <<'EOF_WAYBAR'
{
    "layer": "top",
    "position": "top",
    "height": 26,
    "spacing": 0,

    "modules-left": ["hyprland/workspaces"],
    "modules-center": ["clock"],
    "modules-right": ["pulseaudio"],

    "hyprland/workspaces": {
        "format": "{id}",
        "disable-scroll": true
    },

    "clock": {
        "format": "{:%d/%m/%Y  %H:%M}",
        "tooltip": false
    },

    "pulseaudio": {
        "format": "{volume}%",
        "format-muted": "muted",
        "tooltip": false,
        "on-click": "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"
    }
}
EOF_WAYBAR

write_file "$HOME/.config/waybar/style.css" <<'EOF_CSS'
* {
    font-family: "JetBrainsMono Nerd Font";
    font-size: 13px;
    border: none;
    border-radius: 0;
    min-height: 0;
}

window#waybar {
    background: #111111;
    color: #d0d0d0;
}

#workspaces button {
    padding: 0 8px;
    color: #777777;
    background: transparent;
}

#workspaces button.active {
    color: #ffffff;
    background: #333333;
}

#workspaces button:hover {
    background: #222222;
    box-shadow: none;
    text-shadow: none;
}

#clock,
#pulseaudio {
    padding: 0 10px;
}
EOF_CSS

# mpv: hardware decoding (VA-API) when available; falls back to software otherwise
write_file "$HOME/.config/mpv/mpv.conf" <<'EOF_MPV'
hwdec=auto-safe
EOF_MPV

# ---------------------------------------------------------------- Android (MTP)
log "Installing Android (MTP) helper scripts"

write_file "$HOME/.local/bin/android-mount" <<'EOF_AMOUNT'
#!/usr/bin/env bash
# Mount an Android phone (MTP) at ~/mnt/android. The phone must be unlocked
# and set to "File transfer" in the USB mode.
set -euo pipefail
mnt="$HOME/mnt/android"
mkdir -p "$mnt"
if mountpoint -q "$mnt"; then
    echo "Already mounted at $mnt"
    exit 0
fi
if mtpfs "$mnt"; then
    echo "Mounted at $mnt"
else
    echo "Failed. Unlock the phone and choose 'File transfer (MTP)' in the USB notification." >&2
    exit 1
fi
EOF_AMOUNT

write_file "$HOME/.local/bin/android-umount" <<'EOF_AUMOUNT'
#!/usr/bin/env bash
mnt="$HOME/mnt/android"
fusermount3 -u "$mnt" 2>/dev/null || fusermount -u "$mnt"
echo "Unmounted."
EOF_AUMOUNT

chmod +x "$HOME/.local/bin/android-mount" "$HOME/.local/bin/android-umount"

# ---------------------------------------------------------------- start Hyprland from TTY1
log "Setting up Hyprland autostart on TTY1"

PROFILE="$HOME/.bash_profile"
if [[ ! -s "$PROFILE" ]]; then
    # make sure ~/.bashrc is still loaded for login shells
    echo '[[ -f ~/.bashrc ]] && . ~/.bashrc' > "$PROFILE"
fi
if ! grep -q '# >>> hyprland autostart >>>' "$PROFILE"; then
    cat >> "$PROFILE" <<'EOF_PROFILE'

# >>> hyprland autostart >>>
export PATH="$HOME/.local/bin:$PATH"
export EDITOR=micro
export VISUAL=micro
if [[ -z "${WAYLAND_DISPLAY:-}" && "${XDG_VTNR:-}" == "1" ]]; then
    exec start-hyprland
fi
# <<< hyprland autostart <<<
EOF_PROFILE
fi

# ---------------------------------------------------------------- done
log "Done."
cat <<'EOF_END'

Next steps:
  1. Reboot.
  2. Log in on TTY1: Hyprland starts automatically.
  3. If Wi-Fi is not connected yet (one time only):
       iwctl station <interface> connect <SSID>
     (use `iwctl device list` to find the interface name)

SSH key created at: ~/.ssh/id_ed25519
Add the public key to GitHub later:
  cat ~/.ssh/id_ed25519.pub

USB sticks / external SSDs: mounted automatically under /run/media/<user>/<label> and shown in lsblk.
Android (MTP): not a block device, so it does not show up in lsblk.
  Use android-mount / android-umount (mounts at ~/mnt/android).
EOF_END#!/usr/bin/env bash
# Arch Linux post-install: minimal Hyprland desktop
# (foot, fuzzel, waybar, firefox, micro, imv, mpv, git, python, openssh).
#
# Usage: run as a regular user (with sudo), after the first boot and with a working
# internet connection:
#   bash setup.sh
#
# The script is idempotent: running it again will not break anything.
# Existing config files that get replaced are saved as <file>.bak.<timestamp>.

set -euo pipefail

# ---------------------------------------------------------------- options
SETUP_IWD=1   # 1 = configure iwd (built-in DHCP + systemd-resolved). 0 = leave networking alone.

# ---------------------------------------------------------------- helpers
log()  { printf '\n\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[warning]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[error]\033[0m %s\n' "$*" >&2; exit 1; }

# Write stdin to $1 (using sudo if $2 = root), keeping a backup if the file already exists.
write_file() {
    local dest="$1" as_root="${2:-user}" tmp
    tmp="$(mktemp)"
    cat > "$tmp"
    if [[ "$as_root" == "root" ]]; then
        sudo mkdir -p "$(dirname "$dest")"
        if sudo test -f "$dest" && ! sudo cmp -s "$tmp" "$dest"; then
            sudo cp -a "$dest" "$dest.bak.$(date +%Y%m%d%H%M%S)"
        fi
        sudo install -m 0644 "$tmp" "$dest"
    else
        mkdir -p "$(dirname "$dest")"
        if [[ -f "$dest" ]] && ! cmp -s "$tmp" "$dest"; then
            cp -a "$dest" "$dest.bak.$(date +%Y%m%d%H%M%S)"
        fi
        install -m 0644 "$tmp" "$dest"
    fi
    rm -f "$tmp"
}

# ---------------------------------------------------------------- checks
[[ $EUID -ne 0 ]] || die "Run this as a regular user, not root (the script uses sudo when needed)."
command -v sudo >/dev/null || die "sudo not found. Install and configure sudo first."
command -v pacman >/dev/null || die "This script is for Arch Linux (pacman not found)."
getent hosts archlinux.org >/dev/null || die "No internet/DNS. Connect first (iwctl station <wlan> connect <SSID>)."

# ---------------------------------------------------------------- packages
log "Updating the system and installing packages"

PKGS=(
    # graphical base / session
    hyprland
    xorg-xwayland
    xdg-desktop-portal-hyprland
    xdg-desktop-portal-gtk
    mesa
    vulkan-radeon
    linux-firmware
    amd-ucode

    # chosen tools
    foot
    fuzzel
    waybar
    firefox

    # audio (waybar reads the volume through the pulse compatibility layer)
    pipewire
    pipewire-pulse
    wireplumber

    # networking
    iwd

    # fonts
    ttf-jetbrains-mono-nerd
    noto-fonts
    noto-fonts-emoji

    # utilities
    grim
    slurp
    wl-clipboard
    xdg-utils

    # text editor
    micro

    # development
    git
    openssh
    python

    # dark mode / GTK settings
    glib2

    # image viewer and video player
    imv
    mpv

    # removable storage (USB sticks, external SSDs)
    udisks2
    udiskie
    dosfstools
    exfatprogs
    ntfs-3g

    # Android (MTP)
    libmtp
    mtpfs
)

sudo pacman -Syu --needed --noconfirm "${PKGS[@]}"

# imv as the default app for images (used by xdg-open)
imv_desktop="$(pacman -Ql imv 2>/dev/null | awk '/\/imv\.desktop$/ {print $2}')" || true
imv_desktop="${imv_desktop%%$'\n'*}"   # first line only
if [[ -n "${imv_desktop:-}" ]]; then
    for mt in image/jpeg image/png image/gif image/webp image/bmp image/svg+xml image/avif; do
        xdg-mime default "$(basename "$imv_desktop")" "$mt" || true
    done
fi

# mpv as the default app for videos (used by xdg-open)
mpv_desktop="$(pacman -Ql mpv 2>/dev/null | awk '/\/mpv\.desktop$/ {print $2}')" || true
mpv_desktop="${mpv_desktop%%$'\n'*}"   # first line only
if [[ -n "${mpv_desktop:-}" ]]; then
    for mt in video/mp4 video/x-matroska video/webm video/quicktime video/x-msvideo video/mpeg; do
        xdg-mime default "$(basename "$mpv_desktop")" "$mt" || true
    done
fi

# ---------------------------------------------------------------- Git & SSH
log "Configuring Git & SSH"

GIT_USER="andguerreiro"
GIT_EMAIL="andguerreiro@yahoo.com"
KEY_PATH="$HOME/.ssh/id_ed25519"

git config --global user.name "$GIT_USER"
git config --global user.email "$GIT_EMAIL"
git config --global init.defaultBranch main

mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"

if [[ ! -f "$KEY_PATH" ]]; then
    log "Generating SSH key..."
    ssh-keygen -t ed25519 -C "$GIT_EMAIL" -f "$KEY_PATH" -N ""
else
    log "SSH key already exists at $KEY_PATH, reusing it."
fi

eval "$(ssh-agent -s)" >/dev/null
ssh-add "$KEY_PATH" 2>/dev/null || true

SSH_CONFIG="$HOME/.ssh/config"
if ! grep -q "Host github.com" "$SSH_CONFIG" 2>/dev/null; then
    cat >> "$SSH_CONFIG" <<EOF_SSH
Host github.com
    HostName github.com
    User git
    IdentityFile $KEY_PATH
    IdentitiesOnly yes
EOF_SSH
fi
chmod 600 "$SSH_CONFIG"

# ---------------------------------------------------------------- Dark mode
log "Applying dark mode"

gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark' || true
gsettings set org.gnome.desktop.interface gtk-theme 'Adwaita-dark' || true

# Firefox: follow the system dark preference for website content
sudo mkdir -p /etc/firefox/policies
write_file /etc/firefox/policies/policies.json root <<'EOF_FIREFOX'
{
    "policies": {
        "Preferences": {
            "layout.css.prefers-color-scheme.content-override": {
                "Value": 2,
                "Status": "locked"
            }
        }
    }
}
EOF_FIREFOX

# ---------------------------------------------------------------- services
log "Enabling services"

sudo systemctl enable fstrim.timer
sudo systemctl --global enable pipewire.socket pipewire-pulse.socket wireplumber.service

# ---------------------------------------------------------------- networking (plain iwd)
if [[ "$SETUP_IWD" == "1" ]]; then
    if systemctl is-enabled --quiet NetworkManager.service 2>/dev/null; then
        warn "NetworkManager is enabled; skipping the iwd setup to avoid conflicts."
    elif systemctl is-enabled --quiet systemd-networkd.service 2>/dev/null; then
        # Typical result of archinstall's "Copy ISO network configuration": DHCP already handled by networkd.
        warn "systemd-networkd is already enabled (DHCP). Leaving it as is and only making sure iwd + systemd-resolved are enabled."
        sudo systemctl enable iwd.service systemd-resolved.service
    else
        log "Configuring iwd (built-in DHCP + systemd-resolved)"
        write_file /etc/iwd/main.conf root <<'EOF_IWD'
[General]
EnableNetworkConfiguration=true

[Network]
NameResolvingService=systemd
EOF_IWD
        sudo systemctl enable iwd.service
        sudo systemctl enable --now systemd-resolved.service
        sudo ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
        warn "iwd is configured but NOT restarted now (to avoid dropping your connection). It takes effect on the next boot."
    fi
fi

# ---------------------------------------------------------------- user configs
log "Writing configuration files to ~/.config"

# Hyprland
write_file "$HOME/.config/hypr/hyprland.lua" <<'EOF_HYPR'
-- ~/.config/hypr/hyprland.lua
-- Minimal config: dwindle, no visual effects, performance first.
-- Based on the official example config of the 0.56 series.
-- Wiki: https://wiki.hypr.land/Configuring/Start/

------------------
---- MONITOR  ----
------------------
-- AOC Q27G4F: 2560x1440. Check the output name and available modes with `hyprctl monitors`.
-- 180 Hz usually requires DisplayPort; over HDMI the limit may be lower.
hl.monitor({
    output   = "",
    mode     = "2560x1440@180",
    position = "auto",
    scale    = 1,
})

---------------------
---- PROGRAMS    ----
---------------------
local terminal = "footclient"
local menu     = "fuzzel"

-------------------
---- AUTOSTART ----
-------------------
hl.on("hyprland.start", function()
    hl.exec_cmd("foot --server")
    hl.exec_cmd("waybar")
    -- Automount for USB sticks / external SSDs (no tray icon, no notifications)
    hl.exec_cmd("udiskie --automount --no-tray --no-notify")
end)

hl.env("XCURSOR_SIZE", "24")

-------------------
---- LOOK      ----
-------------------
hl.config({
    general = {
        gaps_in     = 2,
        gaps_out    = 4,
        border_size = 2,
        col = {
            active_border   = "rgba(ffffffff)",
            inactive_border = "rgba(333333ff)",
        },
        resize_on_border = false,
        allow_tearing    = false,
        layout           = "dwindle",
    },

    decoration = {
        rounding = 0,
        shadow   = { enabled = false },
        blur     = { enabled = false },
    },

    animations = {
        enabled = false,
    },

    dwindle = {
        preserve_split = true,
    },

    misc = {
        force_default_wallpaper = 0,
        disable_hyprland_logo   = true,
    },

    input = {
        kb_layout     = "us",
        kb_options    = "compose:ralt", -- Right Alt as the Compose key
        follow_mouse  = 1,
        sensitivity   = 0,
        accel_profile = "flat",
    },
})

----------------------
---- KEYBINDINGS  ----
----------------------
local mod = "SUPER"

-- Apps
hl.bind(mod .. " + Return",  hl.dsp.exec_cmd(terminal))
hl.bind(mod .. " + space",   hl.dsp.exec_cmd(menu))
hl.bind(mod .. " + w",       hl.dsp.exec_cmd("firefox"))

-- Windows
hl.bind(mod .. " + Q", hl.dsp.window.close())
hl.bind(mod .. " + F", hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle" }))
hl.bind(mod .. " + V", hl.dsp.window.float({ action = "toggle" }))
hl.bind(mod .. " + T", hl.dsp.layout("togglesplit")) -- toggle split orientation (dwindle)

-- Maximize the focused window (keeps the bar; not true fullscreen)
hl.bind(mod .. " + D", hl.dsp.exec_cmd("hyprctl dispatch fullscreen 1"))

-- Exit Hyprland
hl.bind(mod .. " + SHIFT + E", hl.dsp.exit())

-- Focus (arrow keys)
hl.bind(mod .. " + left",  hl.dsp.focus({ direction = "left" }))
hl.bind(mod .. " + right", hl.dsp.focus({ direction = "right" }))
hl.bind(mod .. " + up",    hl.dsp.focus({ direction = "up" }))
hl.bind(mod .. " + down",  hl.dsp.focus({ direction = "down" }))

-- Move window (Shift + arrow keys)
hl.bind(mod .. " + SHIFT + left",  hl.dsp.window.move({ direction = "left" }))
hl.bind(mod .. " + SHIFT + right", hl.dsp.window.move({ direction = "right" }))
hl.bind(mod .. " + SHIFT + up",    hl.dsp.window.move({ direction = "up" }))
hl.bind(mod .. " + SHIFT + down",  hl.dsp.window.move({ direction = "down" }))

-- Workspaces 1-9
for i = 1, 9 do
    hl.bind(mod .. " + " .. i,           hl.dsp.focus({ workspace = i }))
    hl.bind(mod .. " + SHIFT + " .. i,   hl.dsp.window.move({ workspace = i }))
end

-- Mouse: move/resize floating windows
hl.bind(mod .. " + mouse:272", hl.dsp.window.drag(),   { mouse = true })
hl.bind(mod .. " + mouse:273", hl.dsp.window.resize(), { mouse = true })

-- Volume in 1% steps (media keys, if the keyboard sends them, plus fallback shortcuts)
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 1%+"), { locked = true, repeating = true })
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 1%-"),      { locked = true, repeating = true })
hl.bind("XF86AudioMute",        hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"),     { locked = true })
hl.bind(mod .. " + equal",      hl.dsp.exec_cmd("wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 1%+"), { repeating = true })
hl.bind(mod .. " + minus",      hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 1%-"),      { repeating = true })
hl.bind(mod .. " + M",          hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"))

-- Region screenshot to the clipboard (needs grim, slurp and wl-clipboard)
hl.bind("Print", hl.dsp.exec_cmd('grim -g "$(slurp)" - | wl-copy'))

----------------------
---- RULES        ----
----------------------
-- Ignore maximize requests coming from apps
hl.window_rule({
    name  = "suppress-maximize-events",
    match = { class = ".*" },
    suppress_event = "maximize",
})
EOF_HYPR

# foot
write_file "$HOME/.config/foot/foot.ini" <<'EOF_FOOT'
[main]
font=JetBrainsMono Nerd Font Mono:size=11
pad=6x6
EOF_FOOT

# fuzzel
write_file "$HOME/.config/fuzzel/fuzzel.ini" <<'EOF_FUZZEL'
[main]
font=JetBrainsMono Nerd Font:size=12
terminal=footclient -e
EOF_FUZZEL

# waybar: workspaces on the left, date/time in the center, volume on the right
write_file "$HOME/.config/waybar/config.jsonc" <<'EOF_WAYBAR'
{
    "layer": "top",
    "position": "top",
    "height": 26,
    "spacing": 0,

    "modules-left": ["hyprland/workspaces"],
    "modules-center": ["clock"],
    "modules-right": ["pulseaudio"],

    "hyprland/workspaces": {
        "format": "{id}",
        "disable-scroll": true
    },

    "clock": {
        "format": "{:%d/%m/%Y  %H:%M}",
        "tooltip": false
    },

    "pulseaudio": {
        "format": "{volume}%",
        "format-muted": "muted",
        "tooltip": false,
        "on-click": "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"
    }
}
EOF_WAYBAR

write_file "$HOME/.config/waybar/style.css" <<'EOF_CSS'
* {
    font-family: "JetBrainsMono Nerd Font";
    font-size: 13px;
    border: none;
    border-radius: 0;
    min-height: 0;
}

window#waybar {
    background: #111111;
    color: #d0d0d0;
}

#workspaces button {
    padding: 0 8px;
    color: #777777;
    background: transparent;
}

#workspaces button.active {
    color: #ffffff;
    background: #333333;
}

#workspaces button:hover {
    background: #222222;
    box-shadow: none;
    text-shadow: none;
}

#clock,
#pulseaudio {
    padding: 0 10px;
}
EOF_CSS

# mpv: hardware decoding (VA-API) when available; falls back to software otherwise
write_file "$HOME/.config/mpv/mpv.conf" <<'EOF_MPV'
hwdec=auto-safe
EOF_MPV

# ---------------------------------------------------------------- Android (MTP)
log "Installing Android (MTP) helper scripts"

write_file "$HOME/.local/bin/android-mount" <<'EOF_AMOUNT'
#!/usr/bin/env bash
# Mount an Android phone (MTP) at ~/mnt/android. The phone must be unlocked
# and set to "File transfer" in the USB mode.
set -euo pipefail
mnt="$HOME/mnt/android"
mkdir -p "$mnt"
if mountpoint -q "$mnt"; then
    echo "Already mounted at $mnt"
    exit 0
fi
if mtpfs "$mnt"; then
    echo "Mounted at $mnt"
else
    echo "Failed. Unlock the phone and choose 'File transfer (MTP)' in the USB notification." >&2
    exit 1
fi
EOF_AMOUNT

write_file "$HOME/.local/bin/android-umount" <<'EOF_AUMOUNT'
#!/usr/bin/env bash
mnt="$HOME/mnt/android"
fusermount3 -u "$mnt" 2>/dev/null || fusermount -u "$mnt"
echo "Unmounted."
EOF_AUMOUNT

chmod +x "$HOME/.local/bin/android-mount" "$HOME/.local/bin/android-umount"

# ---------------------------------------------------------------- start Hyprland from TTY1
log "Setting up Hyprland autostart on TTY1"

PROFILE="$HOME/.bash_profile"
if [[ ! -s "$PROFILE" ]]; then
    # make sure ~/.bashrc is still loaded for login shells
    echo '[[ -f ~/.bashrc ]] && . ~/.bashrc' > "$PROFILE"
fi
if ! grep -q '# >>> hyprland autostart >>>' "$PROFILE"; then
    cat >> "$PROFILE" <<'EOF_PROFILE'

# >>> hyprland autostart >>>
export PATH="$HOME/.local/bin:$PATH"
export EDITOR=micro
export VISUAL=micro
if [[ -z "${WAYLAND_DISPLAY:-}" && "${XDG_VTNR:-}" == "1" ]]; then
    exec start-hyprland
fi
# <<< hyprland autostart <<<
EOF_PROFILE
fi

# ---------------------------------------------------------------- done
log "Done."
cat <<'EOF_END'

Next steps:
  1. Reboot.
  2. Log in on TTY1: Hyprland starts automatically.
  3. If Wi-Fi is not connected yet (one time only):
       iwctl station <interface> connect <SSID>
     (use `iwctl device list` to find the interface name)

SSH key created at: ~/.ssh/id_ed25519
Add the public key to GitHub later:
  cat ~/.ssh/id_ed25519.pub

USB sticks / external SSDs: mounted automatically under /run/media/<user>/<label> and shown in lsblk.
Android (MTP): not a block device, so it does not show up in lsblk.
  Use android-mount / android-umount (mounts at ~/mnt/android).
EOF_END
