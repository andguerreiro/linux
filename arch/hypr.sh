#!/usr/bin/env bash
set -euo pipefail

log()  { printf '\n\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[warning]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[error]\033[0m %s\n' "$*" >&2; exit 1; }

write_file() {
    local dest=$1 mode=${2:-644} tmp sudo=
    [[ $dest == "$HOME"/* ]] || sudo=sudo
    tmp=$(mktemp)
    cat > "$tmp"
    if ! $sudo cmp -s "$tmp" "$dest" 2>/dev/null; then
        $sudo install -D -m "$mode" "$tmp" "$dest.new"
        $sudo mv -f "$dest.new" "$dest"
    fi
    rm -f "$tmp"
}

[[ $EUID -ne 0 ]] || die "Run as a regular user (script uses sudo)."
command -v sudo >/dev/null || die "sudo not found."
command -v pacman >/dev/null || die "Arch Linux required (pacman not found)."
getent hosts archlinux.org >/dev/null || die "No internet/DNS. Connect first."

log "Updating system and installing packages"
sudo pacman -Syu --needed --noconfirm \
    hyprland xorg-xwayland xdg-desktop-portal-hyprland xdg-desktop-portal-gtk \
    mesa vulkan-radeon \
    foot fuzzel waybar firefox yazi micro less btop \
    ffmpeg poppler fd ripgrep fzf jq imagemagick \
    pipewire pipewire-pulse wireplumber networkmanager wpa_supplicant \
    ttf-jetbrains-mono-nerd ttf-liberation noto-fonts noto-fonts-emoji \
    wl-clipboard cliphist hyprshot playerctl \
    imv mpv udisks2 udiskie dosfstools exfatprogs ntfs-3g mtpfs \
    ddcutil hyprpolkitagent dconf xdg-utils xdg-user-dirs \
    git openssh python rsync nano fastfetch unzip p7zip pacman-contrib \
    zram-generator bash-completion ufw

log "Writing Hyprland config"
sudo modprobe i2c-dev || true
ddc_bus=$(sudo ddcutil detect 2>/dev/null | awk -F'/dev/i2c-' '/I2C bus:/ {print $2; exit}' || true)

if [[ -n $ddc_bus ]]; then
    ddc_keybinds=$(cat <<EOF_DDC
hl.bind("XF86MonBrightnessUp", hl.dsp.exec_cmd("$HOME/.local/bin/brightness up"), { locked = true, repeating = true })
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd("$HOME/.local/bin/brightness down"), { locked = true, repeating = true })
EOF_DDC
)
else
    warn "No DDC/CI monitor detected; brightness hotkeys omitted."
    ddc_keybinds='-- DDC/CI unavailable: no brightness bindings.'
fi

write_file "$HOME/.config/hypr/hyprland.lua" <<EOF_HYPR
hl.monitor({ output = "*", mode = "preferred", position = "auto", scale = 1 })

local terminal, menu = "foot", "fuzzel"

hl.on("hyprland.start", function()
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

hl.bind(mod .. " + Return", hl.dsp.exec_cmd(terminal))
hl.bind(mod .. " + Space",  hl.dsp.exec_cmd(menu))
hl.bind(mod .. " + W",      hl.dsp.exec_cmd("firefox"))
hl.bind(mod .. " + E",      hl.dsp.exec_cmd("foot yazi"))
hl.bind(mod .. " + M",      hl.dsp.exec_cmd("foot micro"))
hl.bind(mod .. " + D",      hl.dsp.window.fullscreen({ mode = "maximized", action = "toggle" }))

hl.bind(mod .. " + Q", hl.dsp.window.close())
hl.bind(mod .. " + F", hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle" }))
hl.bind(mod .. " + SHIFT + V", hl.dsp.window.float({ action = "toggle" }))
hl.bind(mod .. " + T", hl.dsp.layout("togglesplit"))
hl.bind(mod .. " + SHIFT + E", hl.dsp.exit())

for _, dir in ipairs({ "left", "right", "up", "down" }) do
    hl.bind(mod .. " + " .. dir, hl.dsp.focus({ direction = dir }))
    hl.bind(mod .. " + SHIFT + " .. dir, hl.dsp.window.move({ direction = dir }))
end

for i = 1, 9 do
    hl.bind(mod .. " + " .. i, hl.dsp.focus({ workspace = i }))
    hl.bind(mod .. " + SHIFT + " .. i, hl.dsp.window.move({ workspace = i }))
end

hl.bind(mod .. " + mouse:272", hl.dsp.window.drag(),   { mouse = true })
hl.bind(mod .. " + mouse:273", hl.dsp.window.resize(), { mouse = true })

${ddc_keybinds}

hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 1%+"), { locked = true, repeating = true })
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 1%-"), { locked = true, repeating = true })
hl.bind("XF86AudioMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"), { locked = true })
hl.bind(mod .. " + equal", hl.dsp.exec_cmd("wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 1%+"), { repeating = true })
hl.bind(mod .. " + minus", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 1%-"), { repeating = true })

hl.bind("XF86AudioPlay",  hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
hl.bind("XF86AudioPause", hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
hl.bind("XF86AudioPrev",  hl.dsp.exec_cmd("playerctl previous"), { locked = true })
hl.bind("XF86AudioNext",  hl.dsp.exec_cmd("playerctl next"), { locked = true })
hl.bind("XF86AudioStop",  hl.dsp.exec_cmd("playerctl stop"), { locked = true })

hl.bind(mod .. " + V", hl.dsp.exec_cmd("$HOME/.local/bin/clipboard-menu"))
hl.bind(mod .. " + Escape", hl.dsp.exec_cmd("$HOME/.local/bin/power-menu"))

hl.bind("Print", hl.dsp.exec_cmd("hyprshot -s -m region"))
hl.bind(mod .. " + Print", hl.dsp.exec_cmd("hyprshot -s -m window"))
hl.bind(mod .. " + SHIFT + Print", hl.dsp.exec_cmd("hyprshot -s -m output"))

hl.window_rule({ name = "suppress-maximize-events", match = { class = ".*" }, suppress_event = "maximize" })
EOF_HYPR

log "Default applications"

set_mime_defaults() {
    local desktop=$1 mime
    shift
    for mime in "$@"; do
        xdg-mime default "$desktop" "$mime" || warn "xdg-mime failed for $mime"
    done
}

mkdir -p "$HOME/.config" "$HOME/.local/share/applications"
touch "$HOME/.config/mimeapps.list"

set_mime_defaults imv.desktop \
    image/jpeg image/png image/gif image/webp image/bmp image/svg+xml image/avif

set_mime_defaults mpv.desktop \
    video/mp4 video/x-matroska video/webm video/quicktime video/x-msvideo video/mpeg

set_mime_defaults firefox.desktop \
    x-scheme-handler/http x-scheme-handler/https x-scheme-handler/about \
    x-scheme-handler/unknown text/html application/xhtml+xml application/pdf

set_mime_defaults micro.desktop \
    text/plain text/markdown text/csv text/css text/x-log text/x-readme \
    text/x-python text/x-python3 text/x-csrc text/x-chdr text/x-c++src \
    text/x-lua text/x-makefile text/x-shellscript application/x-shellscript \
    application/json application/xml application/x-yaml application/toml

log "Configuring git and ssh"
git config --global user.name "andguerreiro"
git config --global user.email "andguerreiro@yahoo.com"
git config --global init.defaultBranch main
git config --global gpg.format ssh
git config --global user.signingkey "$HOME/.ssh/id_ed25519.pub"
git config --global commit.gpgsign true
git config --global tag.gpgsign true
git config --global push.autoSetupRemote true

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

log "Configuring udev rules (DDC/CI, Keychron)"

sudo groupadd -rf i2c
sudo usermod -aG i2c "$USER"
echo "i2c-dev" | write_file /etc/modules-load.d/i2c-dev.conf

write_file /etc/udev/rules.d/45-ddcutil-i2c.rules <<'EOF'
KERNEL=="i2c-[0-9]*", GROUP="i2c", MODE="0660"
EOF

write_file /etc/udev/rules.d/99-keychron.rules <<'EOF'
ACTION=="add", SUBSYSTEM=="hidraw", ATTRS{idVendor}=="3434", MODE="0666", GROUP="wheel"
ACTION=="add", SUBSYSTEM=="usb", ATTRS{idVendor}=="3434", MODE="0666", GROUP="wheel"
EOF

sudo udevadm control --reload-rules
sudo udevadm trigger --subsystem-match=i2c-dev --subsystem-match=hidraw --subsystem-match=usb

log "Configuring system services"

sudo systemctl enable fstrim.timer paccache.timer

log "Configuring firewall (ufw)"
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw --force enable
sudo systemctl enable ufw.service
sudo systemctl --global enable pipewire.socket pipewire-pulse.socket wireplumber.service

write_file "$HOME/.config/pipewire/pipewire.conf.d/custom-rates.conf" <<'EOF'
context.properties = { default.clock.allowed-rates = [ 44100 48000 96000 192000 ] }
EOF

systemctl --user restart pipewire pipewire-pulse wireplumber 2>/dev/null || true

write_file /etc/systemd/journald.conf.d/size.conf <<'EOF'
[Journal]
SystemMaxUse=200M
EOF

if [[ "$(swapon --show=NAME --noheadings)" != *zram* ]]; then
    write_file /etc/systemd/zram-generator.conf <<'EOF'
[zram0]
zram-size = min(ram / 2, 4096)
compression-algorithm = zstd
EOF
    sudo systemctl daemon-reload
    sudo systemctl start systemd-zram-setup@zram0.service || warn "zram could not start now; it will work after reboot."
fi

write_file /etc/dconf/profile/user <<'EOF'
user-db:user
system-db:local
EOF

write_file /etc/dconf/db/local.d/00-dark <<'EOF'
[org/gnome/desktop/interface]
color-scheme='prefer-dark'
EOF

sudo dconf update || warn "dconf update failed."

write_file "$HOME/.config/yazi/keymap.toml" <<'EOF'
[mgr]
prepend_keymap = [
    { on = "<C-c>", run = "yank", desc = "Copy" },
    { on = "<C-x>", run = "yank --cut", desc = "Cut" },
    { on = "<C-v>", run = "paste", desc = "Paste" },
    { on = "<S-Delete>", run = "remove --permanently", desc = "Delete permanently" },
    { on = "<C-a>", run = "toggle_all --state=on", desc = "Select all" },
    { on = "<S-Down>", run = [ "toggle --state=on", "arrow 1" ], desc = "Select and move down" },
    { on = "<S-Up>", run = [ "toggle --state=on", "arrow -1" ], desc = "Select and move up" },
    { on = "<F2>", run = "rename", desc = "Rename" },
    { on = "<C-n>", run = "create", desc = "New file/folder" },
    { on = "<C-f>", run = "search --via=fd", desc = "Search" },
    { on = "<C-t>", run = 'shell "foot" --orphan', desc = "Open terminal here" },
    { on = "M", run = "plugin mount", desc = "Mount manager" },
]
EOF

grep -qs "yazi-rs/plugins:mount" "$HOME/.config/yazi/package.toml" ||
    ya pkg add yazi-rs/plugins:mount ||
    warn "mount.yazi not installed; later run: ya pkg add yazi-rs/plugins:mount"

write_file "$HOME/.config/foot/foot.ini" <<'EOF'
[main]
font=JetBrainsMono Nerd Font Mono:size=11
pad=6x6

[colors-dark]
background=111111
foreground=d0d0d0
EOF

write_file "$HOME/.config/fuzzel/fuzzel.ini" <<'EOF'
[main]
font=JetBrainsMono Nerd Font:size=12
terminal=foot

[colors]
background=111111ee
text=d0d0d0ff
match=7aa2f7ff
selection=1f1f1fff
selection-text=ffffffff
selection-match=7aa2f7ff
border=7aa2f7ff
EOF

log "Configuring Waybar"

theme_module=$(cat <<'EOF'
        "custom/theme": {
            "exec": "$HOME/.local/bin/theme-toggle watch",
            "format": "{}",
            "tooltip": false,
            "on-click": "$HOME/.local/bin/theme-toggle toggle"
        },
EOF
)

if [[ -n $ddc_bus ]]; then
    brightness_module=$(cat <<'EOF'
        "custom/brightness": {
            "exec": "$HOME/.local/bin/brightness watch",
            "format": "{}",
            "tooltip": false,
            "on-scroll-up": "$HOME/.local/bin/brightness up",
            "on-scroll-down": "$HOME/.local/bin/brightness down"
        },
EOF
)
    modules_right='["mpris", "custom/theme", "custom/brightness", "pulseaudio"]'
else
    brightness_module=''
    modules_right='["mpris", "custom/theme", "pulseaudio"]'
fi

write_file "$HOME/.config/waybar/config.jsonc" <<EOF
{
    "layer": "top",
    "position": "top",
    "height": 26,
    "spacing": 0,
    "modules-left": ["hyprland/workspaces"],
    "modules-center": ["clock"],
    "modules-right": ${modules_right},

    "hyprland/workspaces": {
        "format": "{id}",
        "disable-scroll": true
    },

    "clock": {
        "format": "{:%d %b %H:%M}",
        "interval": 60,
        "tooltip": false,
        "on-click": "foot -W 66x9 sh -c 'cal -3; read -rsn1'"
    },

${theme_module}
${brightness_module}
    "mpris": {
        "format": "▶\ufe0e {title}, {artist}",
        "format-paused": "⏸\ufe0e {title}, {artist}",
        "max-length": 50,
        "tooltip": false,
        "hide-empty-text": true,
        "margin": "0 20px 0 0"
    },

    "pulseaudio": {
        "format": "󰕾 {volume}%",
        "format-muted": "󰕾 muted",
        "tooltip": false,
        "on-click": "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle",
        "on-scroll-up": "wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 1%+",
        "on-scroll-down": "wpctl set-volume @DEFAULT_AUDIO_SINK@ 1%-"
    }
}
EOF

write_file "$HOME/.config/waybar/style.css" <<'EOF'
* { font-family: "JetBrainsMono Nerd Font"; font-size: 13px; border: none; border-radius: 0; min-height: 0; }
window#waybar { background: #111111; color: #d0d0d0; }
#workspaces button { padding: 0 8px; color: #777777; background: transparent; }
#workspaces button.active { color: #ffffff; background: #333333; }
#workspaces button:hover { background: #222222; box-shadow: none; text-shadow: none; }
#clock, #custom-theme, #custom-brightness, #pulseaudio { padding: 0 10px; }
#custom-theme:hover { background: #222222; }
#mpris { padding: 0 14px 0 0; }
EOF

write_file "$HOME/.config/mpv/mpv.conf" <<'EOF'
hwdec=auto-safe
EOF

write_file "$HOME/.config/gtk-3.0/settings.ini" <<'EOF'
[Settings]
gtk-theme-name=Adwaita-dark
gtk-application-prefer-dark-theme=true
EOF

log "Creating helper scripts"

write_file "$HOME/.local/bin/theme-toggle" 755 <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

fifo="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/waybar-theme"
mkdir -p "$(dirname "$fifo")"
[[ -p $fifo ]] || mkfifo "$fifo"

mode() {
    gsettings get org.gnome.desktop.interface color-scheme 2>/dev/null || echo "'prefer-dark'"
}

icon() {
    if [[ "$(mode)" == *prefer-light* ]]; then
        printf '%s\n' "$(printf '\ue30d')"
    else
        printf '%s\n' "$(printf '\uf186')"
    fi
}

toggle() {
    if [[ "$(mode)" == *prefer-light* ]]; then
        next="prefer-dark"
        gtk_theme="Adwaita-dark"
        gtk_dark="true"
    else
        next="prefer-light"
        gtk_theme="Adwaita"
        gtk_dark="false"
    fi

    gsettings set org.gnome.desktop.interface color-scheme "$next"

    mkdir -p "$HOME/.config/gtk-3.0"
    cat > "$HOME/.config/gtk-3.0/settings.ini" <<GTK
[Settings]
gtk-theme-name=$gtk_theme
gtk-application-prefer-dark-theme=$gtk_dark
GTK

    timeout 2 bash -c 'printf "\n" > "$1"' _ "$fifo" &
}

case "${1:-}" in
    watch)
        icon
        while true; do
            while read -r _; do
                icon
            done < "$fifo"
        done
        ;;
    toggle)
        toggle
        ;;
    *)
        echo "usage: theme-toggle {watch|toggle}" >&2
        exit 1
        ;;
esac
EOF

if [[ -n $ddc_bus ]]; then
    write_file "$HOME/.local/bin/brightness" 755 <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

fifo="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/waybar-brightness"
mkdir -p "$(dirname "$fifo")"
[[ -p $fifo ]] || mkfifo "$fifo"

push() {
    timeout 1 bash -c 'printf "%s\n" "$1" > "$2"' _ "$(get)" "$fifo" &
}

get() {
    ddcutil --noverify getvcp 10 2>/dev/null |
        sed -nE 's/.*current value[[:space:]]*=[[:space:]]*([0-9]+).*/\1/p' |
        head -n1
}

case "${1:-}" in
    up)
        ddcutil --noverify --sleep-multiplier 0.1 setvcp 10 + 5 >/dev/null 2>&1
        push
        ;;
    down)
        ddcutil --noverify --sleep-multiplier 0.1 setvcp 10 - 5 >/dev/null 2>&1
        push
        ;;
    watch)
        value=$(get)
        printf '󰃟 %s%%\n' "${value:-0}"
        while true; do
            while read -r value; do
                printf '󰃟 %s%%\n' "$value"
            done < "$fifo"
        done
        ;;
    *)
        echo "usage: brightness {up|down|watch}" >&2
        exit 1
        ;;
esac
EOF
fi

xdg-user-dirs-update

write_file "$HOME/.local/bin/android-mount" 755 <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
mnt="$HOME/mnt/android"
mkdir -p "$mnt"
mountpoint -q "$mnt" && { echo "Already mounted"; exit 0; }
mtpfs "$mnt" && echo "Mounted at $mnt" || { echo "Failed. Unlock phone, choose 'File transfer (MTP)'." >&2; exit 1; }
EOF

write_file "$HOME/.local/bin/android-umount" 755 <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
mnt="$HOME/mnt/android"
mkdir -p "$mnt"
mountpoint -q "$mnt" || { echo "Not mounted"; exit 0; }
fusermount3 -u "$mnt" && echo "Unmounted $mnt" || { echo "Failed to unmount (is it in use?)." >&2; exit 1; }
EOF

write_file "$HOME/.local/bin/power-menu" 755 <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
choice=$(printf 'Poweroff\nReboot\nLogout' | fuzzel --dmenu --prompt='> ')
case "$choice" in
    Poweroff) systemctl poweroff ;;
    Reboot)   systemctl reboot ;;
    Logout)   hyprctl dispatch 'hl.dsp.exit()' ;;
esac
EOF

write_file "$HOME/.local/bin/clipboard-menu" 755 <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
cliphist list | fuzzel --dmenu --with-nth 2 | cliphist decode | wl-copy
EOF

log "Configuring Hyprland autostart"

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

log "Configuring NetworkManager and systemd-resolved"

# Disable conflicting network stacks (takes effect after reboot; current connection is not dropped)
for svc in iwd.service systemd-networkd.service systemd-networkd-wait-online.service wpa_supplicant.service; do
    if systemctl is-enabled --quiet "$svc" 2>/dev/null; then
        sudo systemctl disable "$svc" || warn "Could not disable $svc."
    fi
done

# Remove old iwd network configuration (iwd no longer manages networking)
[[ -f /etc/iwd/main.conf ]] && sudo mv -f /etc/iwd/main.conf /etc/iwd/main.bak || true

write_file /etc/NetworkManager/conf.d/10-dns.conf <<'EOF'
[main]
dns=systemd-resolved
EOF

sudo systemctl enable NetworkManager.service systemd-resolved.service
sudo ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf

[[ -s $HOME/.config/hypr/hyprland.lua ]] || die "hyprland.lua was not created."

log "Done. Reboot to apply everything (i2c group, NetworkManager, services)."
