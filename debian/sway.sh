#!/usr/bin/env bash
# Debian 13 (trixie) + sway. Only official Debian packages, no git/cargo/snap installs.
set -euo pipefail

log()  { printf '\n\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[warning]\033[0m %s\n' "$*" >&2; }

# write_file DEST [MODE]: content from stdin; sudo outside $HOME; skips if unchanged
write_file() {
    local dest=$1 mode=${2:-644} tmp s=
    [[ $dest == "$HOME"/* ]] || s=sudo
    tmp=$(mktemp)
    cat > "$tmp"
    $s cmp -s "$tmp" "$dest" 2>/dev/null || $s install -D -m "$mode" "$tmp" "$dest"
    rm -f "$tmp"
}

[[ $EUID -ne 0 ]] || { echo "Run as a regular user (script uses sudo)." >&2; exit 1; }
command -v sudo >/dev/null || { echo "sudo not found. As root: apt install sudo && usermod -aG sudo $USER (then log in again)." >&2; exit 1; }
. /etc/os-release
[[ ${ID:-} == debian && ${VERSION_ID:-} == 13 ]] || warn "Written for Debian 13; found ${PRETTY_NAME:-unknown}."

log "Enabling non-free-firmware (AMD GPU, MediaTek Wi-Fi, CPU microcode)"
if [[ -f /etc/apt/sources.list.d/debian.sources ]]; then
    sudo sed -i -E '/^Components:/{/non-free-firmware/!s/$/ non-free-firmware/}' /etc/apt/sources.list.d/debian.sources
elif [[ -f /etc/apt/sources.list ]]; then
    sudo sed -i -E '/^deb +https?:/{/non-free-firmware/!s/$/ non-free-firmware/}' /etc/apt/sources.list
fi

pkgs=(
    sway xwayland xdg-desktop-portal-wlr xdg-desktop-portal-gtk dbus-user-session
    mesa-vulkan-drivers libgl1-mesa-dri firmware-amd-graphics firmware-misc-nonfree amd64-microcode
    foot fuzzel waybar firefox-esr ranger micro less btop
    ffmpeg poppler-utils fd-find ripgrep fzf jq imagemagick
    pipewire pipewire-pulse wireplumber network-manager wpasupplicant systemd-resolved
    fonts-jetbrains-mono fonts-dejavu-core fonts-liberation fonts-noto-core fonts-noto-color-emoji
    wl-clipboard cliphist grim slurp playerctl
    imv mpv udisks2 udiskie dosfstools exfatprogs ntfs-3g mtpfs
    ddcutil lxpolkit dconf-cli dconf-gsettings-backend libglib2.0-bin gnome-themes-extra adwaita-icon-theme
    xdg-utils xdg-user-dirs
    git openssh-client python3 rsync nano fastfetch unzip 7zip
    systemd-zram-generator bash-completion ufw
)

log "Updating system and installing packages"
sudo apt-get update
avail=()
for p in "${pkgs[@]}"; do
    if apt-cache show "$p" >/dev/null 2>&1; then
        avail+=("$p")
    else
        warn "Package not found in APT, skipping: $p"
    fi
done
sudo apt-get full-upgrade -y
sudo apt-get install -y "${avail[@]}"

log "Detecting DDC/CI monitor"
sudo modprobe i2c-dev || true
ddc_bus=$(sudo ddcutil detect 2>/dev/null | awk -F'/dev/i2c-' '/I2C bus:/ {print $2; exit}' || true)

if [[ -n $ddc_bus ]]; then
    ddc_keybinds='bindsym --locked XF86MonBrightnessUp exec brightness up
bindsym --locked XF86MonBrightnessDown exec brightness down'
    brightness_module='    "custom/brightness": {
        "exec": "brightness watch",
        "format": "{}",
        "tooltip": false,
        "on-scroll-up": "brightness up",
        "on-scroll-down": "brightness down"
    },'
    modules_right='["mpris", "custom/theme", "custom/brightness", "pulseaudio"]'

    write_file "$HOME/.local/bin/brightness" 755 <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

fifo="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/waybar-brightness"
mkdir -p "$(dirname "$fifo")"
[[ -p $fifo ]] || mkfifo "$fifo"

get() {
    ddcutil --noverify getvcp 10 2>/dev/null |
        sed -nE 's/.*current value[[:space:]]*=[[:space:]]*([0-9]+).*/\1/p' |
        head -n1
}

push() {
    ( v=$(get || true); timeout 1 bash -c 'printf "%s\n" "$1" > "$2"' _ "$v" "$fifo" ) &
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
        printf 'bri %s%%\n' "${value:-0}"
        while true; do
            while read -r value; do
                printf 'bri %s%%\n' "$value"
            done < "$fifo"
        done
        ;;
    *)
        echo "usage: brightness {up|down|watch}" >&2
        exit 1
        ;;
esac
EOF
else
    warn "No DDC/CI monitor detected; brightness hotkeys and module omitted."
    ddc_keybinds='# DDC/CI unavailable: no brightness bindings.'
    brightness_module=
    modules_right='["mpris", "custom/theme", "pulseaudio"]'
fi

log "Writing sway config"

{
    cat <<'EOF'
set $mod Mod4
set $term foot
set $menu fuzzel

output * bg #000000 solid_color
seat * xcursor_theme Adwaita 24

default_border pixel 2
default_floating_border pixel 2
gaps inner 2
gaps outer 2
client.focused          #ffffff #ffffff #ffffff #ffffff #ffffff
client.focused_inactive #333333 #333333 #333333 #333333 #333333
client.unfocused        #333333 #333333 #333333 #333333 #333333
focus_follows_mouse yes
floating_modifier $mod normal

input type:keyboard {
    xkb_layout us
    xkb_options compose:ralt
}

input type:pointer {
    accel_profile flat
    pointer_accel 0
}

bindsym $mod+Return exec $term
bindsym $mod+space  exec $menu
bindsym $mod+w      exec firefox-esr
bindsym $mod+e      exec foot ranger
bindsym $mod+m      exec foot micro
bindsym $mod+d      layout toggle

bindsym $mod+q kill
bindsym $mod+f fullscreen toggle
bindsym $mod+Shift+v floating toggle
bindsym $mod+t layout toggle split
bindsym $mod+Shift+r reload
bindsym $mod+Shift+e exit

bindsym --locked XF86AudioRaiseVolume exec wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 1%+
bindsym --locked XF86AudioLowerVolume exec wpctl set-volume @DEFAULT_AUDIO_SINK@ 1%-
bindsym --locked XF86AudioMute exec wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle
bindsym $mod+equal exec wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 1%+
bindsym $mod+minus exec wpctl set-volume @DEFAULT_AUDIO_SINK@ 1%-

bindsym --locked XF86AudioPlay  exec playerctl play-pause
bindsym --locked XF86AudioPause exec playerctl play-pause
bindsym --locked XF86AudioPrev  exec playerctl previous
bindsym --locked XF86AudioNext  exec playerctl next
bindsym --locked XF86AudioStop  exec playerctl stop

bindsym $mod+v exec clipboard-menu
bindsym $mod+Escape exec power-menu

bindsym Print exec screenshot region
bindsym $mod+Print exec screenshot window
bindsym $mod+Shift+Print exec screenshot output

exec lxpolkit
exec udiskie --automount --no-tray --no-notify
exec wl-paste --type text --watch cliphist store
exec wl-paste --type image --watch cliphist store

bar {
    swaybar_command waybar
}

EOF
    for d in left right up down; do
        echo "bindsym \$mod+${d^} focus $d"
        echo "bindsym \$mod+Shift+${d^} move $d"
    done
    for i in 1 2 3 4 5 6 7 8 9; do
        echo "bindsym \$mod+$i workspace number $i"
        echo "bindsym \$mod+Shift+$i move container to workspace number $i"
    done
    printf '%s\n\n' "$ddc_keybinds"
    echo 'include /etc/sway/config.d/*'
} | write_file "$HOME/.config/sway/config"

log "Default applications"

mkdir -p "$HOME/.config" "$HOME/.local/share/applications" "$HOME/.local/bin"
touch "$HOME/.config/mimeapps.list"

mime() { xdg-mime default "$@" || warn "xdg-mime failed for $1"; }

mime imv.desktop \
    image/jpeg image/png image/gif image/webp image/bmp image/svg+xml image/avif
mime mpv.desktop \
    video/mp4 video/x-matroska video/webm video/quicktime video/x-msvideo video/mpeg
mime firefox-esr.desktop \
    x-scheme-handler/http x-scheme-handler/https x-scheme-handler/about \
    x-scheme-handler/unknown text/html application/xhtml+xml application/pdf
mime micro.desktop \
    text/plain text/markdown text/csv text/css text/x-log text/x-readme \
    text/x-python text/x-python3 text/x-csrc text/x-chdr text/x-c++src \
    text/x-lua text/x-makefile text/x-shellscript application/x-shellscript \
    application/json application/xml application/x-yaml application/toml

# Debian ships fd as "fdfind"
[[ -x /usr/bin/fdfind ]] && ln -sf /usr/bin/fdfind "$HOME/.local/bin/fd"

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

log "Configuring udev rules (DDC/CI, Keychron)"

sudo groupadd -rf i2c
sudo usermod -aG i2c "$USER"
echo "i2c-dev" | write_file /etc/modules-load.d/i2c-dev.conf

write_file /etc/udev/rules.d/45-ddcutil-i2c.rules <<'EOF'
KERNEL=="i2c-[0-9]*", GROUP="i2c", MODE="0660"
EOF

write_file /etc/udev/rules.d/70-keychron.rules <<'EOF'
KERNEL=="hidraw*", SUBSYSTEM=="hidraw", ATTRS{idVendor}=="3434", MODE="0660", TAG+="uaccess"
EOF

sudo udevadm control --reload-rules
sudo udevadm trigger --action=add --subsystem-match=i2c-dev --subsystem-match=hidraw

log "Configuring system services"

sudo systemctl enable fstrim.timer

sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw --force enable
sudo systemctl enable ufw.service
sudo systemctl --global enable pipewire.socket pipewire-pulse.socket wireplumber.service || warn "Could not enable user audio units globally."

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

log "Writing application configs"

write_file "$HOME/.config/ranger/rc.conf" <<'EOF'
# Extra keys on top of ranger's defaults
map <C-c> copy
map <C-x> cut
map <C-v> paste
map <C-a> mark_files all=True toggle=True
map <F2> console rename%space
map <C-n> console touch%space
map <C-f> console search%space
map <C-t> shell -f foot
EOF

write_file "$HOME/.config/foot/foot.ini" <<'EOF'
[main]
font=JetBrains Mono:size=11
pad=6x6

[colors-dark]
background=111111
foreground=d0d0d0
EOF

write_file "$HOME/.config/fuzzel/fuzzel.ini" <<'EOF'
[main]
font=JetBrains Mono:size=12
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

write_file "$HOME/.config/waybar/config.jsonc" <<EOF
{
    "layer": "top",
    "position": "top",
    "height": 26,
    "spacing": 0,
    "modules-left": ["sway/workspaces"],
    "modules-center": ["clock"],
    "modules-right": ${modules_right},

    "sway/workspaces": {
        "format": "{name}",
        "disable-scroll": true
    },

    "clock": {
        "format": "{:%d %b %H:%M}",
        "interval": 60,
        "tooltip": false,
        "on-click": "foot -W 66x9 sh -c 'cal -3; read -rsn1'"
    },

    "custom/theme": {
        "exec": "theme-toggle watch",
        "format": "{}",
        "tooltip": false,
        "on-click": "theme-toggle toggle"
    },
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
        "format": "vol {volume}%",
        "format-muted": "vol muted",
        "tooltip": false,
        "on-click": "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle",
        "on-scroll-up": "wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 1%+",
        "on-scroll-down": "wpctl set-volume @DEFAULT_AUDIO_SINK@ 1%-"
    }
}
EOF

write_file "$HOME/.config/waybar/style.css" <<'EOF'
* { font-family: "JetBrains Mono", "DejaVu Sans"; font-size: 13px; border: none; border-radius: 0; min-height: 0; }
window#waybar { background: #111111; color: #d0d0d0; }
#workspaces button { padding: 0 8px; color: #777777; background: transparent; }
#workspaces button.focused { color: #ffffff; background: #333333; }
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
        echo "☀"
    else
        echo "☾"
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

write_file "$HOME/.local/bin/screenshot" 755 <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
dir="$(xdg-user-dir PICTURES)/Screenshots"
mkdir -p "$dir"
file="$dir/$(date +%Y-%m-%d_%H-%M-%S).png"
case "${1:-}" in
    region)
        geo=$(slurp)
        grim -g "$geo" "$file"
        ;;
    window)
        geo=$(swaymsg -t get_tree | jq -r '.. | select(.pid? and .visible?) | .rect | "\(.x),\(.y) \(.width)x\(.height)"' | slurp)
        grim -g "$geo" "$file"
        ;;
    output)
        grim -o "$(swaymsg -t get_outputs | jq -r '.[] | select(.focused) | .name')" "$file"
        ;;
    *)
        echo "usage: screenshot {region|window|output}" >&2
        exit 1
        ;;
esac
wl-copy < "$file"
EOF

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
{ fusermount3 -u "$mnt" 2>/dev/null || fusermount -u "$mnt"; } && echo "Unmounted $mnt" || { echo "Failed to unmount (is it in use?)." >&2; exit 1; }
EOF

write_file "$HOME/.local/bin/power-menu" 755 <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
choice=$(printf 'Poweroff\nReboot\nLogout' | fuzzel --dmenu --prompt='> ')
case "$choice" in
    Poweroff) systemctl poweroff ;;
    Reboot)   systemctl reboot ;;
    Logout)   swaymsg exit ;;
esac
EOF

write_file "$HOME/.local/bin/clipboard-menu" 755 <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
cliphist list | fuzzel --dmenu --with-nth 2 | cliphist decode | wl-copy
EOF

xdg-user-dirs-update

log "Configuring sway autostart"

profile_file="$HOME/.bash_profile"
[[ -s "$profile_file" ]] || echo '[[ -f ~/.profile ]] && . ~/.profile' > "$profile_file"

grep -q '# >>> sway autostart >>>' "$profile_file" || cat >> "$profile_file" <<'EOF'

# >>> sway autostart >>>
export PATH="$HOME/.local/bin:$PATH"
export EDITOR=micro
export VISUAL=micro
export XDG_CURRENT_DESKTOP=sway
export XDG_SESSION_TYPE=wayland
[[ -z "${WAYLAND_DISPLAY:-}" && "${XDG_VTNR:-}" == "1" ]] && exec sway
# <<< sway autostart <<<
EOF

log "Configuring NetworkManager and systemd-resolved"

# Hand interfaces over from ifupdown to NetworkManager (takes effect after reboot)
if grep -qE '^\s*(auto|allow-hotplug|iface)\s+(en|eth|wl)' /etc/network/interfaces 2>/dev/null; then
    sudo cp -n /etc/network/interfaces /etc/network/interfaces.bak
    printf 'source /etc/network/interfaces.d/*\n\nauto lo\niface lo inet loopback\n' | write_file /etc/network/interfaces
fi

write_file /etc/NetworkManager/conf.d/10-dns.conf <<'EOF'
[main]
dns=systemd-resolved
EOF

sudo systemctl enable NetworkManager.service systemd-resolved.service
sudo ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf

log "Done. Reboot to apply everything (i2c group, NetworkManager, services). After reboot, connect Wi-Fi with: nmtui"
