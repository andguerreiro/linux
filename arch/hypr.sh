#!/usr/bin/env bash
# Arch Linux post-install: minimal Hyprland desktop (foot, fuzzel, waybar, firefox, mousepad).
# Run as a regular user: bash hypr.sh
# Idempotent; replaced configs are backed up as <file>.bak.<timestamp>.

set -euo pipefail

SETUP_IWD=1

log()  { printf '\n\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[warning]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[error]\033[0m %s\n' "$*" >&2; exit 1; }

write_file() {
    local dest="$1" as_root="${2:-user}" tmp
    tmp="$(mktemp)"; cat > "$tmp"
    if [[ "$as_root" == "root" ]]; then
        sudo mkdir -p "$(dirname "$dest")"
        if sudo test -f "$dest" && ! sudo cmp -s "$tmp" "$dest"; then
            sudo cp -a "$dest" "$dest.bak.$(date +%Y%m%d%H%M%S)"
        fi
        sudo install -m 0644 "$tmp" "$dest.new.$$" && sudo mv -f "$dest.new.$$" "$dest"
    else
        mkdir -p "$(dirname "$dest")"
        if [[ -f "$dest" ]] && ! cmp -s "$tmp" "$dest"; then
            cp -a "$dest" "$dest.bak.$(date +%Y%m%d%H%M%S)"
        fi
        install -m 0644 "$tmp" "$dest.new.$$" && mv -f "$dest.new.$$" "$dest"
    fi
    rm -f "$tmp"
}

[[ $EUID -ne 0 ]] || die "Run as a regular user (script uses sudo)."
command -v sudo >/dev/null || die "sudo not found."
command -v pacman >/dev/null || die "Arch Linux required (pacman not found)."
getent hosts archlinux.org >/dev/null || die "No internet/DNS. Connect first."

log "Updating system and installing packages"
PKGS=(
    hyprland xorg-xwayland xdg-desktop-portal-hyprland xdg-desktop-portal-gtk
    mesa vulkan-radeon linux-firmware amd-ucode
    foot fuzzel waybar firefox thunar
    pipewire pipewire-pulse wireplumber iwd
    ttf-jetbrains-mono-nerd noto-fonts noto-fonts-emoji
    grim slurp wl-clipboard xdg-utils micro mousepad dconf git openssh python
    imv mpv udisks2 udiskie dosfstools exfatprogs ntfs-3g
    libmtp mtpfs
    ddcutil i2c-tools brightnessctl hyprpolkitagent xdg-user-dirs
    qt5-wayland qt6-wayland playerctl
    cliphist hyprshot hyprshutdown
    fastfetch unzip p7zip
)
sudo pacman -Syu --needed --noconfirm "${PKGS[@]}"

# Default apps for images/videos (xdg-open)
for app in imv mpv; do
    desktop="$(pacman -Ql "$app" 2>/dev/null | awk '/\/'"$app"'\.desktop$/ {print $2; exit}')" || true
    [[ -n "${desktop:-}" ]] || continue
    if [[ "$app" == "imv" ]]; then
        mimes=(image/jpeg image/png image/gif image/webp image/bmp image/svg+xml image/avif)
    else
        mimes=(video/mp4 video/x-matroska video/webm video/quicktime video/x-msvideo video/mpeg)
    fi
    for mt in "${mimes[@]}"; do xdg-mime default "$(basename "$desktop")" "$mt" || true; done
done

log "Setting mousepad as the default GUI text editor"
if [[ -f /usr/share/applications/org.xfce.mousepad.desktop ]]; then
    for mt in \
        text/plain text/markdown text/csv text/css text/x-log text/x-readme \
        text/x-python text/x-python3 text/x-csrc text/x-chdr text/x-c++src \
        text/x-lua text/x-makefile text/x-shellscript application/x-shellscript \
        application/json application/xml text/xml application/x-yaml application/toml; do
        xdg-mime default org.xfce.mousepad.desktop "$mt" || true
    done
else
    warn "org.xfce.mousepad.desktop not found; skipping mousepad default-app setup."
fi

# Mousepad preferences (GSettings); each key is only set if it exists in the installed version
gs_set() {
    gsettings list-keys "$1" 2>/dev/null | grep -qx "$2" || return 0
    gsettings set "$1" "$2" "$3" || true
}
mousepad_config() {
    local v=org.xfce.mousepad.preferences.view w=org.xfce.mousepad.preferences.window
    gs_set "$v" color-scheme               "'oblivion'"
    gs_set "$v" use-default-monospace-font false
    gs_set "$v" font-name                  "'JetBrainsMono Nerd Font Mono 11'"
    gs_set "$v" show-line-numbers          true
    gs_set "$v" highlight-current-line     true
    gs_set "$v" word-wrap                  false
    gs_set "$v" auto-indent                true
    gs_set "$v" insert-spaces              true
    gs_set "$v" tab-width                  4
    gs_set "$w" statusbar-visible          true
}
export -f gs_set mousepad_config
if [[ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]]; then
    mousepad_config || warn "Could not apply mousepad preferences."
elif command -v dbus-run-session >/dev/null; then
    dbus-run-session -- bash -c mousepad_config || warn "Could not apply mousepad preferences."
else
    warn "dbus-run-session not found; mousepad preferences not applied."
fi

log "Configuring git, ssh, i2c"
git config --global user.name "andguerreiro"
git config --global user.email "andguerreiro@yahoo.com"
git config --global init.defaultBranch main

mkdir -p "$HOME/.ssh"; chmod 700 "$HOME/.ssh"
[[ -f "$HOME/.ssh/id_ed25519" ]] || ssh-keygen -t ed25519 -C "andguerreiro@yahoo.com" -f "$HOME/.ssh/id_ed25519" -N ""
grep -q "Host github.com" "$HOME/.ssh/config" 2>/dev/null || cat >> "$HOME/.ssh/config" <<'EOF'
Host github.com
    IdentityFile ~/.ssh/id_ed25519
    IdentitiesOnly yes
EOF
chmod 600 "$HOME/.ssh/config" 2>/dev/null || true

# i2c access for ddcutil: group, kernel module (i2c-dev) and udev rule
getent group i2c >/dev/null || sudo groupadd -r i2c
if ! getent group i2c | cut -d: -f4 | tr ',' '\n' | grep -qx "$USER"; then
    sudo usermod -aG i2c "$USER"
    warn "Group i2c added. Reboot/login required."
fi
if ! grep -rqsE '^[[:space:]]*i2c[-_]dev' /usr/lib/modules-load.d /etc/modules-load.d; then
    echo "i2c-dev" | sudo tee /etc/modules-load.d/i2c-dev.conf >/dev/null
fi
sudo modprobe i2c-dev 2>/dev/null || true
if ! grep -rqs 'GROUP="i2c"' /usr/lib/udev/rules.d /etc/udev/rules.d; then
    write_file /etc/udev/rules.d/45-ddcutil-i2c.rules root <<'EOF'
KERNEL=="i2c-[0-9]*", GROUP="i2c", MODE="0660"
EOF
    sudo udevadm control --reload-rules && sudo udevadm trigger --subsystem-match=i2c-dev || true
fi

log "Enabling services"
sudo systemctl enable fstrim.timer
sudo systemctl --global enable pipewire.socket pipewire-pulse.socket wireplumber.service

if [[ "$SETUP_IWD" == "1" ]]; then
    if systemctl is-enabled --quiet NetworkManager.service 2>/dev/null; then
        warn "NetworkManager enabled; skipping iwd setup."
    elif systemctl is-enabled --quiet systemd-networkd.service 2>/dev/null; then
        warn "systemd-networkd already enabled (DHCP). Ensuring iwd + resolved."
        sudo systemctl enable iwd.service systemd-resolved.service
    else
        log "Configuring iwd (DHCP + systemd-resolved)"
        write_file /etc/iwd/main.conf root <<'EOF'
[General]
EnableNetworkConfiguration=true
[Network]
NameResolvingService=systemd
EOF
        sudo systemctl enable iwd.service
        sudo systemctl enable --now systemd-resolved.service
        sudo ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
        warn "iwd configured; takes effect next boot."
    fi
fi

log "Writing configs to ~/.config"

write_file "$HOME/.config/hypr/hyprland.lua" <<'EOF_HYPR'
-- Minimal Hyprland config (dwindle, no effects, performance first)
hl.monitor({ output = "", mode = "2560x1440@180", position = "auto", scale = 1 })

local terminal, menu = "footclient", "fuzzel"

hl.on("hyprland.start", function()
    hl.exec_cmd("foot --server")
    hl.exec_cmd("waybar")
    hl.exec_cmd("hyprpolkitagent")
    hl.exec_cmd("udiskie --automount --no-tray --no-notify")
    hl.exec_cmd("wl-paste --type text --watch cliphist store")
    hl.exec_cmd("wl-paste --type image --watch cliphist store")
end)

hl.env("XCURSOR_SIZE", "24")

hl.config({
    general = {
        gaps_in = 2, gaps_out = 4, border_size = 2, layout = "dwindle",
        col = { active_border = "rgba(ffffffff)", inactive_border = "rgba(333333ff)" },
        resize_on_border = false, allow_tearing = false,
    },
    decoration = { rounding = 0, shadow = { enabled = false }, blur = { enabled = false } },
    animations = { enabled = false },
    dwindle = { preserve_split = true },
    misc = { force_default_wallpaper = 0, disable_hyprland_logo = true },
    input = {
        kb_layout = "us", kb_options = "compose:ralt",
        follow_mouse = 1, sensitivity = 0, accel_profile = "flat",
    },
})

local mod = "SUPER"

-- Apps
hl.bind(mod .. " + Return", hl.dsp.exec_cmd(terminal))
hl.bind(mod .. " + Space",  hl.dsp.exec_cmd(menu))
hl.bind(mod .. " + W",      hl.dsp.exec_cmd("firefox"))
hl.bind(mod .. " + E",      hl.dsp.exec_cmd("thunar"))
hl.bind(mod .. " + M",      hl.dsp.exec_cmd("mousepad"))
hl.bind(mod .. " + D",      hl.dsp.window.fullscreen({ mode = "maximized", action = "toggle" })) -- maximize toggle

-- Windows
hl.bind(mod .. " + Q", hl.dsp.window.close())
hl.bind(mod .. " + F", hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle" }))
hl.bind(mod .. " + SHIFT + V", hl.dsp.window.float({ action = "toggle" }))
hl.bind(mod .. " + T", hl.dsp.layout("togglesplit"))
hl.bind(mod .. " + SHIFT + E", hl.dsp.exit())

-- Focus / move (arrows)
for _, dir in ipairs({ "left", "right", "up", "down" }) do
    hl.bind(mod .. " + " .. dir, hl.dsp.focus({ direction = dir }))
    hl.bind(mod .. " + SHIFT + " .. dir, hl.dsp.window.move({ direction = dir }))
end

-- Workspaces 1-9
for i = 1, 9 do
    hl.bind(mod .. " + " .. i, hl.dsp.focus({ workspace = i }))
    hl.bind(mod .. " + SHIFT + " .. i, hl.dsp.window.move({ workspace = i }))
end

-- Mouse (floating windows)
hl.bind(mod .. " + mouse:272", hl.dsp.window.drag(),   { mouse = true })
hl.bind(mod .. " + mouse:273", hl.dsp.window.resize(), { mouse = true })

-- Brightness (DDC/CI via ddcutil)
hl.bind("XF86MonBrightnessUp",   hl.dsp.exec_cmd("ddcutil setvcp 10 + 5"), { locked = true, repeating = true })
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd("ddcutil setvcp 10 - 5"), { locked = true, repeating = true })

-- Volume
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 1%+"), { locked = true, repeating = true })
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 1%-"), { locked = true, repeating = true })
hl.bind("XF86AudioMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"), { locked = true })
hl.bind(mod .. " + equal", hl.dsp.exec_cmd("wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 1%+"), { repeating = true })
hl.bind(mod .. " + minus", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 1%-"), { repeating = true })

-- Media keys (playerctl / MPRIS)
hl.bind("XF86AudioPlay",  hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
hl.bind("XF86AudioPause", hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
hl.bind("XF86AudioPrev",  hl.dsp.exec_cmd("playerctl previous"), { locked = true })
hl.bind("XF86AudioNext",  hl.dsp.exec_cmd("playerctl next"), { locked = true })
hl.bind("XF86AudioStop",  hl.dsp.exec_cmd("playerctl stop"), { locked = true })

-- Clipboard history (cliphist + fuzzel, via script)
hl.bind(mod .. " + V", hl.dsp.exec_cmd("$HOME/.local/bin/clipboard-menu"))

-- Power menu (fuzzel + systemctl/hyprshutdown): Poweroff, Reboot, Logout
hl.bind(mod .. " + Escape", hl.dsp.exec_cmd("$HOME/.local/bin/power-menu"))

-- Screenshots (hyprshot)
hl.bind("Print", hl.dsp.exec_cmd("hyprshot -m region"))
hl.bind(mod .. " + Print", hl.dsp.exec_cmd("hyprshot -m window"))
hl.bind(mod .. " + SHIFT + Print", hl.dsp.exec_cmd("hyprshot -m output"))

-- Suppress app maximize requests
hl.window_rule({ name = "suppress-maximize-events", match = { class = ".*" }, suppress_event = "maximize" })
EOF_HYPR

write_file "$HOME/.config/foot/foot.ini" <<'EOF'
[main]
font=JetBrainsMono Nerd Font Mono:size=11
pad=6x6
EOF

write_file "$HOME/.config/fuzzel/fuzzel.ini" <<'EOF'
[main]
font=JetBrainsMono Nerd Font:size=12
terminal=footclient -e

[colors]
background=111111ee
text=d0d0d0ff
match=7aa2f7ff
selection=1f1f1fff
selection-text=ffffffff
selection-match=7aa2f7ff
border=7aa2f7ff
EOF

write_file "$HOME/.config/waybar/config.jsonc" <<'EOF'
{
    "layer": "top", "position": "top", "height": 26, "spacing": 0,
    "modules-left": ["hyprland/workspaces"],
    "modules-center": ["clock"],
    "modules-right": ["pulseaudio"],
    "hyprland/workspaces": { "format": "{id}", "disable-scroll": true },
    "clock": { "format": "{:%d/%m/%Y  %H:%M}", "tooltip": false },
    "pulseaudio": {
        "format": "{icon} {volume}%",
        "format-muted": "muted",
        "tooltip": false,
        "on-click": "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle",
        "format-icons": { "default": ["󰕿", "󰖀", "󰕾"] }
    }
}
EOF

write_file "$HOME/.config/waybar/style.css" <<'EOF'
* { font-family: "JetBrainsMono Nerd Font"; font-size: 13px; border: none; border-radius: 0; min-height: 0; }
window#waybar { background: #111111; color: #d0d0d0; }
#workspaces button { padding: 0 8px; color: #777777; background: transparent; }
#workspaces button.active { color: #ffffff; background: #333333; }
#workspaces button:hover { background: #222222; box-shadow: none; text-shadow: none; }
#clock, #pulseaudio { padding: 0 10px; }
EOF

write_file "$HOME/.config/mpv/mpv.conf" <<'EOF'
hwdec=auto-safe
EOF

log "Applying dark theme (GTK + Firefox)"
mkdir -p "$HOME/.config/gtk-3.0" "$HOME/.config/gtk-4.0"
for v in 3.0 4.0; do
    write_file "$HOME/.config/gtk-$v/settings.ini" <<'EOF'
[Settings]
gtk-theme-name=Adwaita-dark
gtk-application-prefer-dark-theme=true
EOF
done

# Firefox 147+ stores profiles in ~/.config/mozilla/firefox (older: ~/.mozilla/firefox); handle both
ff_find_profiles() {
    find "$HOME/.config/mozilla/firefox" "$HOME/.mozilla/firefox" \
        -maxdepth 1 -type d -name '*.default*' 2>/dev/null || true
}
mapfile -t ff_profiles < <(ff_find_profiles)

if (( ${#ff_profiles[@]} == 0 )) && ! pgrep -x firefox >/dev/null; then
    log "Creating the Firefox profile (headless start, a few seconds)"
    MOZ_HEADLESS=1 firefox --no-remote about:blank >/dev/null 2>&1 &
    ff_pid=$!
    for _ in $(seq 1 30); do
        sleep 1
        [[ -n "$(ff_find_profiles)" ]] && break
    done
    sleep 3
    kill "$ff_pid" 2>/dev/null || true
    for _ in $(seq 1 10); do
        pgrep -x firefox >/dev/null || break
        sleep 1
    done
    pkill -u "$USER" -x firefox 2>/dev/null || true
    wait "$ff_pid" 2>/dev/null || true
    mapfile -t ff_profiles < <(ff_find_profiles)
fi

if (( ${#ff_profiles[@]} )); then
    for profile in "${ff_profiles[@]}"; do
        for pref in \
            'user_pref("layout.css.prefers-color-scheme.content-override", 0);' \
            'user_pref("browser.theme.content-theme", 0);' \
            'user_pref("browser.theme.toolbar-theme", 0);'; do
            grep -qxF "$pref" "$profile/user.js" 2>/dev/null || echo "$pref" >> "$profile/user.js"
        done
    done
    if pgrep -x firefox >/dev/null; then
        warn "Firefox is running: restart it to apply the dark theme."
    fi
else
    warn "Could not create a Firefox profile automatically. Open Firefox once, close it and run this script again to apply the dark theme."
fi

log "Setting foot as Thunar default terminal"
mkdir -p "$HOME/.config/xfce4"
write_file "$HOME/.config/xfce4/helpers.rc" <<'EOF'
TerminalEmulator=foot
EOF

log "Creating user directories"
xdg-user-dirs-update

log "Installing Android (MTP) helpers, power menu and clipboard menu"
mkdir -p "$HOME/.local/bin"
write_file "$HOME/.local/bin/android-mount" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
mnt="$HOME/mnt/android"; mkdir -p "$mnt"
mountpoint -q "$mnt" && { echo "Already mounted"; exit 0; }
mtpfs "$mnt" && echo "Mounted at $mnt" || { echo "Failed. Unlock phone, choose 'File transfer (MTP)'." >&2; exit 1; }
EOF
write_file "$HOME/.local/bin/android-umount" <<'EOF'
#!/usr/bin/env bash
mnt="$HOME/mnt/android"
fusermount3 -u "$mnt" 2>/dev/null || fusermount -u "$mnt"
echo "Unmounted."
EOF
write_file "$HOME/.local/bin/power-menu" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
choice=$(printf 'Poweroff\nReboot\nLogout' | fuzzel --dmenu --prompt='Power: ')
case "$choice" in
    Poweroff) systemctl poweroff ;;
    Reboot)   systemctl reboot ;;
    Logout)   hyprshutdown ;;
esac
EOF
write_file "$HOME/.local/bin/clipboard-menu" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
cliphist list | fuzzel --dmenu --with-nth 2 | cliphist decode | wl-copy
EOF
chmod +x "$HOME/.local/bin/android-mount" "$HOME/.local/bin/android-umount" "$HOME/.local/bin/power-menu" "$HOME/.local/bin/clipboard-menu"

log "Setting up Hyprland autostart on TTY1"
profile_file="$HOME/.bash_profile"
[[ -s "$profile_file" ]] || echo '[[ -f ~/.bashrc ]] && . ~/.bashrc' > "$profile_file"
grep -q '# >>> hyprland autostart >>>' "$profile_file" || cat >> "$profile_file" <<'EOF'

# >>> hyprland autostart >>>
export PATH="$HOME/.local/bin:$PATH"
export EDITOR=micro
export VISUAL=micro
[[ -z "${WAYLAND_DISPLAY:-}" && "${XDG_VTNR:-}" == "1" ]] && exec start-hyprland
# <<< hyprland autostart <<<
EOF

log "Done."
cat <<'EOF'

Next steps:
  1. Reboot.
  2. Log in on TTY1 (Hyprland starts automatically).
  3. Wi-Fi (one time): iwctl station <iface> connect <SSID>

USB/SSD: auto-mounted under /run/media/<user>/<label>.
Android (MTP): android-mount / android-umount (~/mnt/android).
Brightness: ddcutil (needs i2c group + i2c-dev module, set up above; test: ddcutil setvcp 10 55).
Thunar terminal: foot (via ~/.config/xfce4/helpers.rc).
SSH key for GitHub (after logging in to Hyprland): cat ~/.ssh/id_ed25519.pub
Text editors: mousepad (GUI) is the default for text/code/config files (xdg-open, Thunar,
  fuzzel); micro stays as $EDITOR/$VISUAL for the terminal (git commit, sudoedit).
Media keys: playerctl (MPRIS) — works with Firefox/YouTube, Spotify, mpv.
Super+M: opens Mousepad.
Super+V: clipboard history (cliphist + fuzzel, via clipboard-menu script).
Super+Shift+V: float/unfloat window.
Super+Escape: power menu (Poweroff / Reboot / Logout via hyprshutdown).
Print: screenshot region (hyprshot).
Super+Print: screenshot window.
Super+Shift+Print: screenshot monitor.
fastfetch: run 'fastfetch' in a terminal to see system info.
unzip / p7zip: extract ZIP and 7z archives (unzip file.zip, 7z x file.7z).
EOF
