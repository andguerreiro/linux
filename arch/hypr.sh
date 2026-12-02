#!/usr/bin/env bash
set -euo pipefail

log()  { printf '\n\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[warning]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[error]\033[0m %s\n' "$*" >&2; exit 1; }

write_file() {
    local dest=$1 mode=${2:-644} s="" tmp dir
    dir=$(dirname "$dest")
    [[ $dest == "$HOME"/* ]] || s=sudo

    if [[ -z "$s" ]]; then
        tmp=$(mktemp "$dir/.hypr-sh.XXXXXX")
        cat > "$tmp"
        chmod "$mode" "$tmp"
        if [[ -f "$dest" ]]; then
            if cmp -s "$tmp" "$dest"; then
                rm -f "$tmp"
                return
            fi
            cp -a "$dest" "$dest.bak.$(date +%Y%m%d%H%M%S)"
        fi
        mv -f "$tmp" "$dest"
    else
        tmp=$(mktemp)
        cat > "$tmp"
        $s mkdir -p "$dir"
        if $s test -f "$dest"; then
            if $s cmp -s "$tmp" "$dest"; then
                rm -f "$tmp"
                return
            fi
            $s cp -a "$dest" "$dest.bak.$(date +%Y%m%d%H%M%S)"
        fi
        $s install -m "$mode" "$tmp" "$dest"
        rm -f "$tmp"
    fi
}

[[ $EUID -ne 0 ]] || die "Run as a regular user (script uses sudo)."
command -v sudo >/dev/null || die "sudo not found."
command -v pacman >/dev/null || die "Arch Linux required (pacman not found)."
getent hosts archlinux.org >/dev/null || die "No internet/DNS. Connect first."

log "Updating system and installing packages"
sudo pacman -Syu --needed --noconfirm \
    hyprland xorg-xwayland xdg-desktop-portal-hyprland xdg-desktop-portal-gtk \
    mesa vulkan-radeon \
    foot fuzzel waybar firefox ranger micro \
    pipewire pipewire-pulse wireplumber iwd \
    ttf-jetbrains-mono-nerd ttf-liberation noto-fonts noto-fonts-emoji \
    wl-clipboard cliphist hyprshot hyprshutdown playerctl \
    imv mpv udisks2 udiskie dosfstools exfatprogs ntfs-3g mtpfs \
    ddcutil hyprpolkitagent dconf xdg-utils xdg-user-dirs \
    git openssh python rsync fastfetch unzip p7zip pacman-contrib

log "Default applications"
mime() { xdg-mime default "$@" || warn "xdg-mime failed for $1"; }
mime imv.desktop image/{jpeg,png,gif,webp,bmp,svg+xml,avif}
mime mpv.desktop video/{mp4,x-matroska,webm,quicktime,x-msvideo,mpeg}
mime micro.desktop text/{plain,markdown,csv,css,x-log,x-readme,x-python,x-python3,x-csrc,x-chdr,x-c++src,x-lua,x-makefile,x-shellscript,json,xml,x-yaml,toml} \
    application/{x-shellscript,json,xml,x-yaml,toml}

log "Configuring git and ssh"
git config --global user.name "andguerreiro"
git config --global user.email "andguerreiro@yahoo.com"
git config --global init.defaultBranch main

mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"
[[ -f "$HOME/.ssh/id_ed25519" ]] || ssh-keygen -q -t ed25519 -C "andguerreiro@yahoo.com" -f "$HOME/.ssh/id_ed25519" -N ""
grep -qs "Host github.com" "$HOME/.ssh/config" || cat >> "$HOME/.ssh/config" <<'EOF'
Host github.com
    IdentityFile ~/.ssh/id_ed25519
    IdentitiesOnly yes
EOF
chmod 600 "$HOME/.ssh/config"

log "Configuring DDC/CI brightness access"
sudo groupadd -rf i2c
sudo usermod -aG i2c "$USER"
echo "i2c-dev" | write_file /etc/modules-load.d/i2c-dev.conf
write_file /etc/udev/rules.d/45-ddcutil-i2c.rules <<'EOF'
KERNEL=="i2c-[0-9]*", GROUP="i2c", MODE="0660"
EOF
sudo modprobe i2c-dev || true
sudo udevadm control --reload-rules
sudo udevadm trigger --subsystem-match=i2c-dev

log "Configuring system maintenance"
sudo systemctl enable fstrim.timer paccache.timer
sudo systemctl --global enable pipewire.socket pipewire-pulse.socket wireplumber.service

write_file /etc/systemd/journald.conf.d/size.conf <<'EOF'
[Journal]
SystemMaxUse=200M
EOF

if [[ "$(swapon --show=NAME --noheadings)" != *zram* ]]; then
    sudo pacman -S --needed --noconfirm zram-generator
    write_file /etc/systemd/zram-generator.conf <<'EOF'
[zram0]
zram-size = min(ram / 2, 4096)
compression-algorithm = zstd
EOF
    sudo systemctl daemon-reload
    sudo systemctl start systemd-zram-setup@zram0.service
fi

write_file /etc/dconf/profile/user <<'EOF'
user-db:user
system-db:local
EOF
write_file /etc/dconf/db/local.d/00-dark <<'EOF'
[org/gnome/desktop/interface]
color-scheme='prefer-dark'
EOF
sudo dconf update

log "Writing configs to ~/.config"

lua_tmp=$(mktemp)
cat > "$lua_tmp" <<'EOF_HYPR'
hl.monitor({ output = "", mode = "2560x1440@180", position = "auto", scale = 1 })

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
hl.bind(mod .. " + E",      hl.dsp.exec_cmd("foot ranger"))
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

hl.bind("XF86MonBrightnessUp",   hl.dsp.exec_cmd("$HOME/.local/bin/monitor-brightness +5"), { locked = true, repeating = true })
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd("$HOME/.local/bin/monitor-brightness -5"), { locked = true, repeating = true })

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

hl.window_rule({ name = "suppress-maximize-events", match = { class = ".*" }, suppress_event
