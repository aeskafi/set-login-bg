#!/usr/bin/env bash
# set-login-bg — Universal Linux Wallpaper, Login, Lock Screen & Boot Splash Manager
# Works on Parrot OS (KDE/MATE), Debian, Ubuntu, Kali, Linux Mint, Fedora, Arch, etc.

set -euo pipefail
shopt -s nullglob

VERSION="2.0.0"
APP_NAME="set-login-bg"
SYSTEM_BG_DIR="/usr/local/share/backgrounds"
PLYMOUTH_THEME_NAME="custom-splash"
PLYMOUTH_THEME_DIR="/usr/share/plymouth/themes/${PLYMOUTH_THEME_NAME}"
STATE_DIR="${SYSTEM_BG_DIR}/.state"

# Colors (disabled if non-TTY)
if [[ -t 1 ]]; then
    C_RESET=$'\033[0m'
    C_BOLD=$'\033[1m'
    C_DIM=$'\033[2m'
    C_GREEN=$'\033[32m'
    C_CYAN=$'\033[36m'
    C_YELLOW=$'\033[33m'
    C_RED=$'\033[31m'
else
    C_RESET="" C_BOLD="" C_DIM="" C_GREEN="" C_CYAN="" C_YELLOW="" C_RED=""
fi

info()  { printf '%s[INFO]%s %s\n' "$C_CYAN" "$C_RESET" "$*"; }
ok()    { printf '%s[ OK ]%s %s\n' "$C_GREEN" "$C_RESET" "$*"; }
warn()  { printf '%s[WARN]%s %s\n' "$C_YELLOW" "$C_RESET" "$*" >&2; }
err()   { printf '%s[ERR ]%s %s\n' "$C_RED" "$C_RESET" "$*" >&2; }

# ---------------------------------------------------------------------------
# Path & Media Helpers
# ---------------------------------------------------------------------------

# Handles all terminal drag-and-drop formats:
# 'single quoted', "double quoted", backslash\ escaped, file:// URIs, spaces, and ~
resolve_path() {
    local raw="$1"
    if command -v python3 >/dev/null 2>&1; then
        python3 - "$raw" <<'PY'
import os, shlex, sys, urllib.parse

raw = sys.argv[1].strip()
if not raw:
    sys.exit(0)

candidates = [raw]
try:
    parts = shlex.split(raw)
    if len(parts) == 1:
        candidates.append(parts[0])
except ValueError:
    pass

for c in candidates:
    c = c.strip()
    if c.startswith("file://"):
        c = urllib.parse.unquote(urllib.parse.urlparse(c).path)
    c = os.path.expanduser(c)
    if os.path.isfile(c):
        print(os.path.realpath(c))
        sys.exit(0)

best = candidates[-1].strip()
if best.startswith("file://"):
    best = urllib.parse.unquote(urllib.parse.urlparse(best).path)
print(os.path.expanduser(best))
PY
    else
        local s="$raw"
        s="${s#"${s%%[![:space:]]*}"}"
        s="${s%"${s##*[![:space:]]*}"}"
        s="${s#\'}" ; s="${s%\'}"
        s="${s#\"}" ; s="${s%\"}"
        s="${s#file://}"
        s="${s/#\~/$HOME}"
        printf '%s\n' "$s"
    fi
}

is_image_file() {
    local f="$1"
    [[ -f "$f" ]] || return 1
    if command -v file >/dev/null 2>&1; then
        local mime
        mime="$(file --mime-type -Lb "$f" 2>/dev/null || true)"
        [[ "$mime" == image/* ]] && return 0
    fi
    case "${f,,}" in
        *.jpg|*.jpeg|*.png|*.webp|*.bmp|*.svg|*.gif|*.tiff|*.tif|*.avif|*.heic) return 0 ;;
        *) return 1 ;;
    esac
}

is_animated_media() {
    local f="$1"
    [[ -f "$f" ]] || return 1
    case "${f,,}" in
        *.gif|*.mp4|*.webm|*.mkv|*.mov|*.apng) return 0 ;;
    esac
    if command -v file >/dev/null 2>&1; then
        local mime
        mime="$(file --mime-type -Lb "$f" 2>/dev/null || true)"
        [[ "$mime" == video/* || "$mime" == image/gif ]] && return 0
    fi
    return 1
}

is_splash_media() {
    local f="$1"
    is_image_file "$f" || is_animated_media "$f"
}

# Convert WebP/AVIF/SVG/HEIC/etc. to PNG when a target (like LightDM/Plymouth) prefers standard formats
ensure_compatible_image() {
    local src="$1"
    local dst_base="$2" # path without extension
    local force_png="${3:-0}"

    local ext="${src##*.}"
    [[ "$ext" == "$src" ]] && ext=""
    ext="${ext//[^a-zA-Z0-9]/}"
    ext="${ext,,}"

    if [[ "$force_png" -eq 0 && ( "$ext" == "jpg" || "$ext" == "jpeg" || "$ext" == "png" ) ]]; then
        local out="${dst_base}.${ext}"
        cp -f "$src" "$out"
        chmod 644 "$out"
        printf '%s\n' "$out"
        return 0
    fi

    local out="${dst_base}.png"
    if command -v python3 >/dev/null 2>&1 && python3 -c "import PIL" >/dev/null 2>&1; then
        if python3 - "$src" "$out" <<'PY'
import sys
from PIL import Image
im = Image.open(sys.argv[1])
if im.mode not in ("RGB", "RGBA"):
    im = im.convert("RGBA")
im.save(sys.argv[2], "PNG")
PY
        then
            chmod 644 "$out"
            printf '%s\n' "$out"
            return 0
        fi
    fi

    if command -v magick >/dev/null 2>&1; then
        magick "$src" "$out" && chmod 644 "$out" && printf '%s\n' "$out" && return 0
    elif command -v convert >/dev/null 2>&1; then
        convert "$src" "$out" && chmod 644 "$out" && printf '%s\n' "$out" && return 0
    fi

    # Fallback: copy as-is
    [[ -z "$ext" ]] && ext="jpg"
    out="${dst_base}.${ext}"
    cp -f "$src" "$out"
    chmod 644 "$out"
    printf '%s\n' "$out"
}

# ---------------------------------------------------------------------------
# System Detection
# ---------------------------------------------------------------------------

detect_distro() {
    if [[ -r /etc/os-release ]]; then
        # shellcheck disable=SC1091
        ( . /etc/os-release; printf '%s\n' "${PRETTY_NAME:-${NAME:-Linux}}" )
    else
        uname -s
    fi
}

detect_de() {
    local de="${XDG_CURRENT_DESKTOP:-${DESKTOP_SESSION:-}}"
    de="${de,,}"
    case "$de" in
        *kde*|*plasma*) printf 'kde\n' ;;
        *gnome*|*ubuntu*|*pop*) printf 'gnome\n' ;;
        *mate*) printf 'mate\n' ;;
        *xfce*) printf 'xfce\n' ;;
        *cinnamon*|*x-cinnamon*) printf 'cinnamon\n' ;;
        *lxqt*) printf 'lxqt\n' ;;
        *lxde*) printf 'lxde\n' ;;
        *hyprland*) printf 'hyprland\n' ;;
        *sway*) printf 'sway\n' ;;
        *budgie*) printf 'budgie\n' ;;
        *) printf '%s\n' "${de:-unknown}" ;;
    esac
}

detect_dm() {
    local dm=""
    if [[ -r /etc/X11/default-display-manager ]]; then
        dm="$(basename "$(tr -d '[:space:]' < /etc/X11/default-display-manager)")"
    fi
    if [[ -z "$dm" ]] && command -v systemctl >/dev/null 2>&1; then
        dm="$(systemctl show -p Id --value display-manager.service 2>/dev/null | sed 's/\.service$//' || true)"
    fi
    if [[ -z "$dm" ]]; then
        for candidate in sddm lightdm gdm3 gdm lxdm; do
            if pgrep -x "$candidate" >/dev/null 2>&1; then
                dm="$candidate"
                break
            fi
        done
    fi
    printf '%s\n' "$dm"
}

detect_lightdm_greeter() {
    if [[ -f /etc/lightdm/slick-greeter.conf ]] || command -v slick-greeter >/dev/null 2>&1 || dpkg -s slick-greeter >/dev/null 2>&1; then
        printf 'slick-greeter\n'
    elif [[ -f /etc/lightdm/lightdm-gtk-greeter.conf ]] || command -v lightdm-gtk-greeter >/dev/null 2>&1; then
        printf 'lightdm-gtk-greeter\n'
    else
        printf 'lightdm-gtk-greeter\n'
    fi
}

detect_plymouth_theme() {
    if command -v plymouth-set-default-theme >/dev/null 2>&1; then
        plymouth-set-default-theme 2>/dev/null || true
    elif [[ -r /etc/plymouth/plymouthd.conf ]]; then
        awk -F= '/^[[:space:]]*Theme[[:space:]]*=/{gsub(/^[[:space:]]+|[[:space:]\r]+$/,"",$2); print $2}' /etc/plymouth/plymouthd.conf | tail -n1
    fi
}

list_plymouth_themes() {
    if command -v plymouth-set-default-theme >/dev/null 2>&1; then
        plymouth-set-default-theme --list 2>/dev/null || true
    elif [[ -d /usr/share/plymouth/themes ]]; then
        for d in /usr/share/plymouth/themes/*; do
            [[ -d "$d" ]] && basename "$d"
        done
    fi
}

detect_screen_resolution() {
    local res=""
    if command -v xrandr >/dev/null 2>&1 && [[ -n "${DISPLAY:-}" ]]; then
        res="$(xrandr 2>/dev/null | awk '/\*/{print $1; exit}' || true)"
    fi
    if [[ -z "$res" ]] && command -v kscreen-doctor >/dev/null 2>&1; then
        res="$(kscreen-doctor -o 2>/dev/null | grep -oE '[0-9]{3,4}x[0-9]{3,4}@[0-9]+' | head -n1 | cut -d@ -f1 || true)"
    fi
    if [[ -z "$res" && -r /sys/class/graphics/fb0/virtual_size ]]; then
        res="$(tr ',' 'x' < /sys/class/graphics/fb0/virtual_size 2>/dev/null || true)"
    fi
    if [[ "$res" =~ ^([0-9]{3,4})x([0-9]{3,4})$ ]]; then
        local w="${BASH_REMATCH[1]}" h="${BASH_REMATCH[2]}"
        if (( w >= 1024 && h >= 600 && w != h )); then
            printf '%s\n' "$res"
            return 0
        fi
    fi
    printf '1920x1080\n'
}

print_status() {
    local distro de dm greeter plymouth res session
    distro="$(detect_distro)"
    de="$(detect_de)"
    dm="$(detect_dm)"
    session="${XDG_SESSION_TYPE:-unknown}"
    plymouth="$(detect_plymouth_theme)"
    res="$(detect_screen_resolution)"

    printf 'DISTRO=%s\n' "$distro"
    printf 'DE=%s\n' "$de"
    printf 'SESSION=%s\n' "$session"
    printf 'DM=%s\n' "${dm:-unknown}"
    if [[ "$dm" == "lightdm" ]]; then
        greeter="$(detect_lightdm_greeter)"
        printf 'DM_GREETER=%s\n' "$greeter"
    fi
    printf 'PLYMOUTH_AVAILABLE=%s\n' "$(command -v plymouth-set-default-theme >/dev/null 2>&1 && echo yes || echo no)"
    printf 'PLYMOUTH_THEME=%s\n' "${plymouth:-none}"
    printf 'PLYMOUTH_THEMES=%s\n' "$(list_plymouth_themes | paste -sd ',' -)"
    printf 'RESOLUTION=%s\n' "$res"
}

# ---------------------------------------------------------------------------
# INI Helper
# ---------------------------------------------------------------------------

upsert_ini() {
    local file="$1" section="$2" key="$3" val="$4"
    local tmp
    tmp="$(mktemp "${file}.XXXXXX")"
    awk -v sec="$section" -v k="$key" -v v="$val" '
        BEGIN { in_sec=0; found_sec=0; written=0 }
        /^[[:space:]]*\[.*\][[:space:]]*$/ {
            if (in_sec && !written) { print k "=" v; written=1 }
            in_sec = ($0 ~ "^[[:space:]]*\\[" sec "\\][[:space:]]*$")
            if (in_sec) found_sec=1
            print; next
        }
        in_sec && tolower($0) ~ "^[[:space:]]*" tolower(k) "[[:space:]]*=" {
            if (!written) { print k "=" v; written=1 }
            next
        }
        { print }
        END {
            if (!found_sec) { print "[" sec "]"; print k "=" v }
            else if (in_sec && !written) { print k "=" v }
        }
    ' "$file" > "$tmp"
    mv "$tmp" "$file"
    chmod 644 "$file"
}

# ---------------------------------------------------------------------------
# User-Space Targets: Desktop Wallpaper & Lock Screen
# ---------------------------------------------------------------------------

apply_wallpaper() {
    local img="$1"
    local fill_mode="${2:-cover}"
    local de
    de="$(detect_de)"

    info "Applying desktop wallpaper for DE='${de}': $img"

    case "$de" in
        kde)
            if command -v plasma-apply-wallpaperimage >/dev/null 2>&1; then
                local kde_fill="preserveAspectCrop"
                case "$fill_mode" in
                    contain) kde_fill="preserveAspectFit" ;;
                    stretch) kde_fill="stretch" ;;
                    *)       kde_fill="preserveAspectCrop" ;;
                esac
                plasma-apply-wallpaperimage -f "$kde_fill" "$img"
                ok "Updated KDE Plasma desktop wallpaper."
                return 0
            fi
            # Fallback via qdbus6 / qdbus for Plasma 5/6
            local qdbus_bin
            qdbus_bin="$(command -v qdbus6 || command -v qdbus-qt5 || command -v qdbus || true)"
            if [[ -n "$qdbus_bin" ]]; then
                "$qdbus_bin" org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript "
                    var allDesktops = desktops();
                    for (var i = 0; i < allDesktops.length; i++) {
                        var d = allDesktops[i];
                        d.wallpaperPlugin = 'org.kde.image';
                        d.currentConfigGroup = ['Wallpaper', 'org.kde.image', 'General'];
                        d.writeConfig('Image', 'file://${img}');
                    }
                "
                ok "Updated KDE Plasma desktop wallpaper via D-Bus."
                return 0
            fi
            err "Neither plasma-apply-wallpaperimage nor qdbus found for KDE."
            return 1
            ;;

        gnome|budgie)
            if command -v gsettings >/dev/null 2>&1; then
                local uri="file://${img}"
                local gopt="zoom"
                case "$fill_mode" in
                    contain) gopt="scaled" ;;
                    stretch) gopt="stretched" ;;
                    *)       gopt="zoom" ;;
                esac
                gsettings set org.gnome.desktop.background picture-uri "$uri"
                gsettings set org.gnome.desktop.background picture-uri-dark "$uri" 2>/dev/null || true
                gsettings set org.gnome.desktop.background picture-options "$gopt" 2>/dev/null || true
                ok "Updated GNOME desktop wallpaper."
                return 0
            fi
            ;;

        mate)
            if command -v gsettings >/dev/null 2>&1; then
                local mopt="zoom"
                case "$fill_mode" in
                    contain) mopt="scaled" ;;
                    stretch) mopt="stretched" ;;
                    *)       mopt="zoom" ;;
                esac
                gsettings set org.mate.background picture-filename "$img"
                gsettings set org.mate.background picture-options "$mopt" 2>/dev/null || true
                ok "Updated MATE desktop wallpaper."
                return 0
            fi
            ;;

        cinnamon)
            if command -v gsettings >/dev/null 2>&1; then
                gsettings set org.cinnamon.desktop.background picture-uri "file://${img}"
                ok "Updated Cinnamon desktop wallpaper."
                return 0
            fi
            ;;

        xfce)
            if command -v xfconf-query >/dev/null 2>&1; then
                local props prop applied=0
                props="$(xfconf-query -c xfce4-desktop -l 2>/dev/null | grep -E '/last-image$' || true)"
                for prop in $props; do
                    xfconf-query -c xfce4-desktop -p "$prop" -s "$img" && applied=1
                done
                if [[ "$applied" -eq 1 ]]; then
                    ok "Updated XFCE desktop wallpaper across all monitors/workspaces."
                    return 0
                fi
            fi
            ;;

        lxqt)
            if command -v pcmanfm-qt >/dev/null 2>&1; then
                pcmanfm-qt --set-wallpaper="$img"
                ok "Updated LXQt desktop wallpaper."
                return 0
            fi
            ;;

        hyprland)
            if command -v swww >/dev/null 2>&1; then
                swww img "$img" && ok "Updated Hyprland wallpaper via swww." && return 0
            elif command -v hyprctl >/dev/null 2>&1; then
                hyprctl hyprpaper preload "$img" >/dev/null 2>&1 || true
                hyprctl hyprpaper wallpaper ",${img}" && ok "Updated Hyprland wallpaper via hyprpaper." && return 0
            fi
            ;;

        sway)
            if command -v swaymsg >/dev/null 2>&1; then
                swaymsg "output * bg \"${img}\" fill" && ok "Updated Sway wallpaper." && return 0
            fi
            ;;
    esac

    # Generic fallbacks (i3, Openbox, AwesomeWM, etc.)
    if command -v feh >/dev/null 2>&1; then
        feh --bg-fill "$img"
        ok "Updated desktop wallpaper via feh."
        return 0
    elif command -v nitrogen >/dev/null 2>&1; then
        nitrogen --set-zoom-fill --save "$img"
        ok "Updated desktop wallpaper via nitrogen."
        return 0
    fi

    err "Could not detect a supported wallpaper setter for DE='${de}'."
    return 1
}

apply_lockscreen() {
    local img="$1"
    local de
    de="$(detect_de)"

    info "Applying lock screen background for DE='${de}': $img"

    case "$de" in
        kde)
            local kw=""
            kw="$(command -v kwriteconfig6 || command -v kwriteconfig5 || true)"
            if [[ -n "$kw" ]]; then
                "$kw" --file kscreenlockerrc --group Greeter --key WallpaperPlugin "org.kde.image"
                "$kw" --file kscreenlockerrc --group Greeter --group Wallpaper --group org.kde.image --group General --key Image "file://${img}"
                ok "Updated KDE Plasma lock screen ($kw)."
                return 0
            fi
            err "Neither kwriteconfig6 nor kwriteconfig5 found."
            return 1
            ;;

        gnome|budgie)
            if command -v gsettings >/dev/null 2>&1; then
                gsettings set org.gnome.desktop.screensaver picture-uri "file://${img}"
                gsettings set org.gnome.desktop.screensaver picture-options "zoom" 2>/dev/null || true
                ok "Updated GNOME lock screen."
                return 0
            fi
            ;;

        mate)
            if command -v gsettings >/dev/null 2>&1; then
                gsettings set org.mate.screensaver picture-filename "$img" 2>/dev/null || true
                ok "Updated MATE lock screen (if using LightDM locker, the Login background is also used)."
                return 0
            fi
            ;;

        cinnamon)
            if command -v gsettings >/dev/null 2>&1; then
                gsettings set org.cinnamon.desktop.screensaver picture-uri "file://${img}" 2>/dev/null || true
                gsettings set org.cinnamon.desktop.background picture-uri "file://${img}" 2>/dev/null || true
                ok "Updated Cinnamon lock screen."
                return 0
            fi
            ;;

        xfce)
            if command -v xfconf-query >/dev/null 2>&1; then
                xfconf-query -c xfce4-screensaver -p /lock/enabled -n -t bool -s true 2>/dev/null || true
                ok "Note: XFCE often uses LightDM for lock screen; updating Login screen also updates LightDM lock screen."
                return 0
            fi
            ;;
    esac

    warn "No dedicated lock-screen config handler found for DE='${de}'. (If your distro uses light-locker, updating the Login screen applies to lock screen too.)"
    return 0
}

# ---------------------------------------------------------------------------
# System/Root Targets: Login Screen (DM) & Boot Splash (Plymouth)
# ---------------------------------------------------------------------------

stage_system_image() {
    local src_img="$1"
    local name_prefix="$2"
    local force_png="${3:-0}"

    mkdir -p "$SYSTEM_BG_DIR" "$STATE_DIR"
    chmod 755 "$SYSTEM_BG_DIR" "$STATE_DIR"

    rm -f "${SYSTEM_BG_DIR}/${name_prefix}."*
    local final_img
    final_img="$(ensure_compatible_image "$src_img" "${SYSTEM_BG_DIR}/${name_prefix}" "$force_png")"
    chmod 644 "$final_img"
    printf '%s\n' "$final_img"
}

apply_login_system() {
    local src_img="$1"
    local final_img
    final_img="$(stage_system_image "$src_img" "login-wallpaper" 0)"
    info "Staged system-readable login background: $final_img"

    local dm
    dm="$(detect_dm)"
    info "Detected display manager: ${dm:-unknown}"

    case "$dm" in
        sddm)
            local theme="" f val
            for f in /usr/lib/sddm/sddm.conf.d/*.conf /etc/sddm.conf.d/*.conf /etc/sddm.conf; do
                [[ -f "$f" ]] || continue
                val="$(awk -F= '
                    /^[[:space:]]*\[/ { in_theme = ($0 ~ /^[[:space:]]*\[Theme\][[:space:]]*$/) }
                    in_theme && /^[[:space:]]*Current[[:space:]]*=/ {
                        sub(/#.*/, "", $2)
                        gsub(/^[[:space:]]+|[[:space:]\r]+$/, "", $2)
                        v = $2
                    }
                    END { print v }
                ' "$f")"
                [[ -n "$val" ]] && theme="$val"
            done

            if [[ -z "$theme" ]]; then
                if [[ -e /usr/share/sddm/themes/debian-theme ]]; then
                    theme="debian-theme"
                elif [[ -e /usr/share/sddm/themes/breeze ]]; then
                    theme="breeze"
                    mkdir -p /etc/sddm.conf.d
                    printf "[Theme]\nCurrent=breeze\n" > /etc/sddm.conf.d/99-theme.conf
                    chmod 644 /etc/sddm.conf.d/99-theme.conf
                fi
            fi

            local theme_dir
            theme_dir="$(readlink -f "/usr/share/sddm/themes/$theme")"
            if [[ ! -d "$theme_dir" ]]; then
                err "SDDM theme directory not found for '${theme}'."
                return 1
            fi

            local conf_user="$theme_dir/theme.conf.user"
            if [[ -f "$conf_user" && ! -f "${STATE_DIR}/sddm-theme.conf.user.orig" ]]; then
                cp -a "$conf_user" "${STATE_DIR}/sddm-theme.conf.user.orig"
            fi
            [[ -f "$conf_user" ]] && cp -a "$conf_user" "${conf_user}.bak.$(date +%Y%m%d%H%M%S)"
            printf '%s\n' "$conf_user" > "${STATE_DIR}/sddm-conf-path.txt"
            touch "$conf_user"

            local bg_key="background"
            if [[ -f "$theme_dir/theme.conf" ]] && grep -qE '^[[:space:]]*Background[[:space:]]*=' "$theme_dir/theme.conf"; then
                bg_key="Background"
            fi

            upsert_ini "$conf_user" "General" "type" "image"
            upsert_ini "$conf_user" "General" "$bg_key" "$final_img"

            ok "Updated SDDM login background: $conf_user"
            printf 'SDDM_THEME_DIR=%s\n' "$theme_dir"
            printf 'FINAL_LOGIN_IMG=%s\n' "$final_img"
            ;;

        lightdm)
            local greeter
            greeter="$(detect_lightdm_greeter)"
            info "Detected LightDM greeter: $greeter"

            if [[ "$greeter" == "slick-greeter" ]]; then
                local cfg="/etc/lightdm/slick-greeter.conf"
                if [[ -f "$cfg" && ! -f "${STATE_DIR}/slick-greeter.conf.orig" ]]; then
                    cp -a "$cfg" "${STATE_DIR}/slick-greeter.conf.orig"
                fi
                [[ -f "$cfg" ]] && cp -a "$cfg" "${cfg}.bak.$(date +%Y%m%d%H%M%S)"
                touch "$cfg"
                upsert_ini "$cfg" "Greeter" "background" "$final_img"
                # Handle both singular (Parrot OS default) and plural (upstream slick-greeter) keys cleanly
                if grep -qiE '^[[:space:]]*draw-user-background[[:space:]]*=' "$cfg"; then
                    upsert_ini "$cfg" "Greeter" "draw-user-background" "false"
                fi
                upsert_ini "$cfg" "Greeter" "draw-user-backgrounds" "false"
                ok "Updated LightDM Slick Greeter: $cfg"
            else
                mkdir -p /etc/lightdm/lightdm-gtk-greeter.conf.d
                local cfg="/etc/lightdm/lightdm-gtk-greeter.conf.d/99-custom-wallpaper.conf"
                printf "[greeter]\nbackground=%s\nuser-background=false\n" "$final_img" > "$cfg"
                chmod 644 "$cfg"
                ok "Updated LightDM GTK Greeter: $cfg"
            fi
            printf 'FINAL_LOGIN_IMG=%s\n' "$final_img"
            ;;

        gdm|gdm3)
            if command -v gdm-settings >/dev/null 2>&1; then
                warn "GDM detected. For full GNOME Shell gresource theming, you can also use gdm-settings."
            fi
            # Safe dconf override for GDM if supported, otherwise explain cleanly
            local gdm_dconf="/etc/dconf/db/gdm.d/99-custom-login-bg"
            if command -v dconf >/dev/null 2>&1; then
                mkdir -p /etc/dconf/db/gdm.d /etc/dconf/profile
                if [[ ! -f /etc/dconf/profile/gdm ]]; then
                    printf "user-db:user\nsystem-db:gdm\nfile-db:/usr/share/gdm/greeter-dconf-defaults\n" > /etc/dconf/profile/gdm
                fi
                cat > "$gdm_dconf" <<EOF
[org/gnome/desktop/background]
picture-uri='file://${final_img}'
picture-uri-dark='file://${final_img}'
picture-options='zoom'

[org/gnome/desktop/screensaver]
picture-uri='file://${final_img}'
picture-options='zoom'
EOF
                chmod 644 "$gdm_dconf"
                dconf update 2>/dev/null || true
                ok "Updated GDM dconf background: $gdm_dconf (Note: GNOME 42+ Shell login screen may also require a gresource theme tool like gdm-settings)."
                printf 'FINAL_LOGIN_IMG=%s\n' "$final_img"
            else
                err "GDM detected, but dconf is not available. Consider installing gdm-settings."
                return 1
            fi
            ;;

        *)
            err "Unsupported or undetected display manager: ${dm:-none}"
            return 1
            ;;
    esac
}

rebuild_initramfs() {
    info "Rebuilding initramfs so the new boot splash takes effect (this may take 10-30s)..."
    if command -v update-initramfs >/dev/null 2>&1; then
        update-initramfs -u
    elif command -v dracut >/dev/null 2>&1; then
        dracut --regenerate-all --force
    elif command -v mkinitcpio >/dev/null 2>&1; then
        mkinitcpio -P
    else
        warn "Could not find update-initramfs, dracut, or mkinitcpio. Please rebuild your initramfs manually."
        return 1
    fi
    ok "Initramfs rebuilt successfully."
}

apply_splash_existing_theme() {
    local theme_name="$1"
    if ! command -v plymouth-set-default-theme >/dev/null 2>&1; then
        err "Plymouth is not installed (plymouth-set-default-theme not found)."
        return 1
    fi
    if [[ ! -d "/usr/share/plymouth/themes/${theme_name}" ]]; then
        err "Plymouth theme not found: ${theme_name}"
        return 1
    fi

    mkdir -p "$STATE_DIR"
    local current_theme
    current_theme="$(detect_plymouth_theme)"
    if [[ -n "$current_theme" && "$current_theme" != "$PLYMOUTH_THEME_NAME" && ! -f "${STATE_DIR}/previous-plymouth-theme.txt" ]]; then
        printf '%s\n' "$current_theme" > "${STATE_DIR}/previous-plymouth-theme.txt"
    fi

    info "Switching Plymouth boot splash theme to: ${theme_name}"
    plymouth-set-default-theme "$theme_name"
    rebuild_initramfs
    ok "Boot splash theme set to '${theme_name}'."
}

apply_splash_system() {
    local src_media="$1"
    local fit_mode="${2:-cover}"        # cover | contain | stretch
    local resolution="${3:-1920x1080}"  # e.g. 1920x1080
    local show_progress="${4:-1}"       # 1 | 0

    if ! command -v plymouth-set-default-theme >/dev/null 2>&1; then
        err "Plymouth is not installed (plymouth-set-default-theme not found)."
        err "On Debian/Parrot/Ubuntu install it with: sudo apt install plymouth plymouth-themes"
        return 1
    fi

    # Verify Plymouth script module exists
    if [[ ! -e /usr/lib/x86_64-linux-gnu/plymouth/script.so && ! -e /usr/lib/plymouth/script.so && ! -e /usr/lib64/plymouth/script.so && ! -e /usr/lib/aarch64-linux-gnu/plymouth/script.so ]]; then
        warn "Plymouth 'script' module (script.so) was not found in standard paths; theme may require plymouth-themes package."
    fi

    mkdir -p "$STATE_DIR" "$PLYMOUTH_THEME_DIR"
    chmod 755 "$STATE_DIR" "$PLYMOUTH_THEME_DIR"

    # Save original theme once so restore works cleanly
    local current_theme
    current_theme="$(detect_plymouth_theme)"
    if [[ -n "$current_theme" && "$current_theme" != "$PLYMOUTH_THEME_NAME" && ! -f "${STATE_DIR}/previous-plymouth-theme.txt" ]]; then
        printf '%s\n' "$current_theme" > "${STATE_DIR}/previous-plymouth-theme.txt"
        info "Saved previous Plymouth theme '${current_theme}' for easy restore."
    fi

    # Clean old generated assets inside our dedicated theme folder
    rm -f "${PLYMOUTH_THEME_DIR}"/*.png "${PLYMOUTH_THEME_DIR}"/*.script "${PLYMOUTH_THEME_DIR}"/*.plymouth

    local width="${resolution%x*}"
    local height="${resolution#*x}"
    [[ "$width" =~ ^[0-9]+$ ]] || width=1920
    [[ "$height" =~ ^[0-9]+$ ]] || height=1080

    local frame_count=1
    if is_animated_media "$src_media"; then
        info "Preparing animated boot splash from: $src_media (fit=$fit_mode, target=${width}x${height})"
        # Keep animated splash compact so /boot doesn't run out of space (cap at 1280x720 and 45 frames)
        local anim_w="$width" anim_h="$height"
        if (( anim_w > 1280 )); then
            anim_h=$(( anim_h * 1280 / anim_w ))
            anim_w=1280
        fi

        if command -v python3 >/dev/null 2>&1 && python3 -c "import PIL" >/dev/null 2>&1 && [[ "${src_media,,}" == *.gif ]]; then
            frame_count="$(python3 - "$src_media" "$PLYMOUTH_THEME_DIR" "$anim_w" "$anim_h" "$fit_mode" <<'PY'
import os, sys
from PIL import Image, ImageOps

src, out_dir, w, h, fit = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4]), sys.argv[5]
im = Image.open(src)
total = getattr(im, "n_frames", 1)
max_frames = 45
step = max(1, total // max_frames) if total > max_frames else 1
idx = 0

for f in range(0, total, step):
    if idx >= max_frames:
        break
    im.seek(f)
    frame = im.convert("RGB")
    if fit == "stretch":
        canvas = frame.resize((w, h), Image.Resampling.LANCZOS)
    elif fit == "contain":
        canvas = Image.new("RGB", (w, h), (0, 0, 0))
        contained = ImageOps.contain(frame, (w, h), Image.Resampling.LANCZOS)
        canvas.paste(contained, ((w - contained.width) // 2, (h - contained.height) // 2))
    else:
        canvas = ImageOps.fit(frame, (w, h), Image.Resampling.LANCZOS)
    canvas.save(os.path.join(out_dir, f"frame-{idx}.png"), "PNG", optimize=True)
    idx += 1

print(idx)
PY
)"
        elif command -v ffmpeg >/dev/null 2>&1; then
            local vf=""
            case "$fit_mode" in
                stretch) vf="fps=12,scale=${anim_w}:${anim_h}" ;;
                contain) vf="fps=12,scale=${anim_w}:${anim_h}:force_original_aspect_ratio=decrease,pad=${anim_w}:${anim_h}:(ow-iw)/2:(oh-ih)/2:black" ;;
                *)       vf="fps=12,scale=${anim_w}:${anim_h}:force_original_aspect_ratio=increase,crop=${anim_w}:${anim_h}" ;;
            esac
            ffmpeg -y -loglevel error -i "$src_media" -t 4 -vf "$vf" -frames:v 45 -start_number 0 "${PLYMOUTH_THEME_DIR}/frame-%d.png"
            frame_count="$(find "$PLYMOUTH_THEME_DIR" -maxdepth 1 -name 'frame-*.png' | wc -l | tr -d '[:space:]')"
        else
            err "Animated media requires Pillow (for GIF) or ffmpeg (for video)."
            return 1
        fi
        [[ "$frame_count" -ge 1 ]] || { err "Failed to extract animation frames from $src_media"; return 1; }
        info "Extracted ${frame_count} animation frames for Plymouth."
    else
        info "Preparing static boot splash image: $src_media (fit=$fit_mode, target=${width}x${height})"
        if command -v python3 >/dev/null 2>&1 && python3 -c "import PIL" >/dev/null 2>&1; then
            python3 - "$src_media" "${PLYMOUTH_THEME_DIR}/background.png" "$width" "$height" "$fit_mode" <<'PY'
import sys
from PIL import Image, ImageOps

src, dst, w, h, fit = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4]), sys.argv[5]
im = Image.open(src).convert("RGB")
if fit == "stretch":
    out = im.resize((w, h), Image.Resampling.LANCZOS)
elif fit == "contain":
    out = Image.new("RGB", (w, h), (0, 0, 0))
    contained = ImageOps.contain(im, (w, h), Image.Resampling.LANCZOS)
    out.paste(contained, ((w - contained.width) // 2, (h - contained.height) // 2))
else:
    out = ImageOps.fit(im, (w, h), Image.Resampling.LANCZOS)
out.save(dst, "PNG", optimize=True)
PY
        elif command -v convert >/dev/null 2>&1; then
            case "$fit_mode" in
                stretch) convert "$src_media" -resize "${width}x${height}!" "${PLYMOUTH_THEME_DIR}/background.png" ;;
                contain) convert "$src_media" -resize "${width}x${height}" -background black -gravity center -extent "${width}x${height}" "${PLYMOUTH_THEME_DIR}/background.png" ;;
                *)       convert "$src_media" -resize "${width}x${height}^" -gravity center -extent "${width}x${height}" "${PLYMOUTH_THEME_DIR}/background.png" ;;
            esac
        else
            ensure_compatible_image "$src_media" "${PLYMOUTH_THEME_DIR}/background" 1 >/dev/null
        fi
        frame_count=0
    fi

    # Generate clean UI assets for progress bar & LUKS password prompt
    if command -v python3 >/dev/null 2>&1 && python3 -c "import PIL" >/dev/null 2>&1; then
        python3 - "$PLYMOUTH_THEME_DIR" <<'PY'
import os, sys
from PIL import Image, ImageDraw

out_dir = sys.argv[1]

# Progress bar track (320x8 translucent dark pill)
box = Image.new("RGBA", (320, 8), (0, 0, 0, 0))
d = ImageDraw.Draw(box)
d.rounded_rectangle([0, 0, 319, 7], radius=4, fill=(255, 255, 255, 45), outline=(255, 255, 255, 90), width=1)
box.save(os.path.join(out_dir, "progress_box.png"), "PNG")

# Progress bar fill (316x4 crisp cyan-white bar)
bar = Image.new("RGBA", (316, 4), (0, 0, 0, 0))
d = ImageDraw.Draw(bar)
d.rounded_rectangle([0, 0, 315, 3], radius=2, fill=(56, 217, 255, 235))
bar.save(os.path.join(out_dir, "progress_bar.png"), "PNG")

# Password entry box (360x42 translucent dark pill)
entry = Image.new("RGBA", (360, 42), (0, 0, 0, 0))
d = ImageDraw.Draw(entry)
d.rounded_rectangle([0, 0, 359, 41], radius=10, fill=(15, 20, 30, 195), outline=(56, 217, 255, 180), width=2)
entry.save(os.path.join(out_dir, "entry.png"), "PNG")

# Password bullet dot (12x12)
bullet = Image.new("RGBA", (12, 12), (0, 0, 0, 0))
d = ImageDraw.Draw(bullet)
d.ellipse([2, 2, 10, 10], fill=(240, 248, 255, 255))
bullet.save(os.path.join(out_dir, "bullet.png"), "PNG")
PY
    fi

    cat > "${PLYMOUTH_THEME_DIR}/${PLYMOUTH_THEME_NAME}.plymouth" <<EOF
[Plymouth Theme]
Name=Custom Splash
Description=Custom boot splash created by set-login-bg
ModuleName=script

[script]
ImageDir=${PLYMOUTH_THEME_DIR}
ScriptFile=${PLYMOUTH_THEME_DIR}/${PLYMOUTH_THEME_NAME}.script
EOF

    cat > "${PLYMOUTH_THEME_DIR}/${PLYMOUTH_THEME_NAME}.script" <<EOF
// Generated by set-login-bg v${VERSION}
Window.SetBackgroundTopColor(0.0, 0.0, 0.0);
Window.SetBackgroundBottomColor(0.0, 0.0, 0.0);

screen_w = Window.GetWidth(0);
screen_h = Window.GetHeight(0);
half_w = screen_w / 2;
half_h = screen_h / 2;

frame_count = ${frame_count};
show_progress = ${show_progress};

if (frame_count > 0) {
    for (i = 0; i < frame_count; i++) {
        raw_frame = Image("frame-" + i + ".png");
        frames[i] = raw_frame.Scale(screen_w, screen_h);
    }
    bg_sprite = Sprite(frames[0]);
    bg_sprite.SetPosition(0, 0, -100);
    anim_tick = 0;
    fun refresh_callback() {
        idx = Math.Int(anim_tick / 3) % frame_count;
        bg_sprite.SetImage(frames[idx]);
        anim_tick++;
    }
    Plymouth.SetRefreshFunction(refresh_callback);
} else {
    bg_raw = Image("background.png");
    bg_scaled = bg_raw.Scale(screen_w, screen_h);
    bg_sprite = Sprite(bg_scaled);
    bg_sprite.SetPosition(0, 0, -100);
}

// Progress bar
if (show_progress == 1) {
    progress_box_img = Image("progress_box.png");
    progress_bar_img = Image("progress_bar.png");
    if (progress_box_img && progress_bar_img) {
        pbox_sprite = Sprite(progress_box_img);
        pbox_x = half_w - progress_box_img.GetWidth() / 2;
        pbox_y = screen_h * 0.88;
        pbox_sprite.SetPosition(pbox_x, pbox_y, 10);

        pbar_sprite = Sprite();
        pbar_sprite.SetPosition(pbox_x + 2, pbox_y + 2, 11);

        fun boot_progress_callback(duration, progress) {
            if (progress < 0.02) progress = 0.02;
            if (progress > 1.0) progress = 1.0;
            bar_w = Math.Int(progress_bar_img.GetWidth() * progress);
            if (bar_w < 4) bar_w = 4;
            scaled_bar = progress_bar_img.Scale(bar_w, progress_bar_img.GetHeight());
            pbar_sprite.SetImage(scaled_bar);
        }
        Plymouth.SetBootProgressFunction(boot_progress_callback);
    }
}

// LUKS Password & Question Prompts
dialog.opacity = 0;
prompt_sprite = Sprite();
entry_img = Image("entry.png");
bullet_img = Image("bullet.png");
entry_sprite = Sprite();
bullet_sprites = [];

fun clear_password_dialog() {
    prompt_sprite.SetOpacity(0);
    entry_sprite.SetOpacity(0);
    for (i = 0; bullet_sprites[i]; i++) {
        bullet_sprites[i].SetOpacity(0);
    }
}

fun display_normal_callback() {
    clear_password_dialog();
}

fun display_password_callback(prompt, bullets) {
    clear_password_dialog();

    prompt_img = Image.Text(prompt, 1, 1, 1);
    prompt_sprite.SetImage(prompt_img);
    prompt_sprite.SetPosition(half_w - prompt_img.GetWidth() / 2, screen_h * 0.72, 20);
    prompt_sprite.SetOpacity(1);

    if (entry_img) {
        ex = half_w - entry_img.GetWidth() / 2;
        ey = screen_h * 0.72 + prompt_img.GetHeight() + 14;
        entry_sprite.SetImage(entry_img);
        entry_sprite.SetPosition(ex, ey, 20);
        entry_sprite.SetOpacity(1);

        max_bullets = 22;
        count = bullets;
        if (count > max_bullets) count = max_bullets;
        for (i = 0; i < count; i++) {
            if (bullet_img) {
                bullet_sprites[i] = Sprite(bullet_img);
                bullet_sprites[i].SetPosition(ex + 16 + i * 15, ey + 15, 21);
                bullet_sprites[i].SetOpacity(1);
            }
        }
    }
}

fun display_question_callback(prompt, entry) {
    clear_password_dialog();
    text = prompt + " " + entry;
    q_img = Image.Text(text, 1, 1, 1);
    prompt_sprite.SetImage(q_img);
    prompt_sprite.SetPosition(half_w - q_img.GetWidth() / 2, screen_h * 0.76, 20);
    prompt_sprite.SetOpacity(1);
}

msg_sprite = Sprite();
fun message_callback(text) {
    m_img = Image.Text(text, 0.9, 0.95, 1.0);
    msg_sprite.SetImage(m_img);
    msg_sprite.SetPosition(half_w - m_img.GetWidth() / 2, screen_h * 0.93, 15);
}

Plymouth.SetDisplayNormalFunction(display_normal_callback);
Plymouth.SetDisplayPasswordFunction(display_password_callback);
Plymouth.SetDisplayQuestionFunction(display_question_callback);
Plymouth.SetMessageFunction(message_callback);
EOF

    chmod 644 "${PLYMOUTH_THEME_DIR}"/*

    info "Setting default Plymouth theme to '${PLYMOUTH_THEME_NAME}'..."
    plymouth-set-default-theme "$PLYMOUTH_THEME_NAME"
    rebuild_initramfs
    ok "Custom boot splash screen installed! Reboot to see it."
}

# ---------------------------------------------------------------------------
# Restore / Rollback
# ---------------------------------------------------------------------------

restore_system() {
    local target="${1:-all}"
    local restored=0

    if [[ "$target" == "login" || "$target" == "all" ]]; then
        if [[ -f "${STATE_DIR}/slick-greeter.conf.orig" ]]; then
            cp -a "${STATE_DIR}/slick-greeter.conf.orig" /etc/lightdm/slick-greeter.conf
            chmod 644 /etc/lightdm/slick-greeter.conf
            ok "Restored original /etc/lightdm/slick-greeter.conf"
            restored=1
        fi
        if [[ -f /etc/lightdm/lightdm-gtk-greeter.conf.d/99-custom-wallpaper.conf ]]; then
            rm -f /etc/lightdm/lightdm-gtk-greeter.conf.d/99-custom-wallpaper.conf
            ok "Removed custom LightDM GTK Greeter wallpaper drop-in."
            restored=1
        fi
        if [[ -f "${STATE_DIR}/sddm-conf-path.txt" ]]; then
            local sddm_conf
            sddm_conf="$(cat "${STATE_DIR}/sddm-conf-path.txt")"
            if [[ -f "${STATE_DIR}/sddm-theme.conf.user.orig" ]]; then
                cp -a "${STATE_DIR}/sddm-theme.conf.user.orig" "$sddm_conf"
                ok "Restored original SDDM $sddm_conf"
            else
                rm -f "$sddm_conf"
                ok "Removed custom SDDM $sddm_conf"
            fi
            restored=1
        fi
        if [[ -f /etc/dconf/db/gdm.d/99-custom-login-bg ]]; then
            rm -f /etc/dconf/db/gdm.d/99-custom-login-bg
            dconf update 2>/dev/null || true
            ok "Removed custom GDM dconf background."
            restored=1
        fi
    fi

    if [[ "$target" == "splash" || "$target" == "all" ]]; then
        if command -v plymouth-set-default-theme >/dev/null 2>&1; then
            local prev_theme=""
            if [[ -f "${STATE_DIR}/previous-plymouth-theme.txt" ]]; then
                prev_theme="$(tr -d '[:space:]' < "${STATE_DIR}/previous-plymouth-theme.txt")"
            fi
            if [[ -z "$prev_theme" ]]; then
                for fallback in parrot6 bgrt spinner debian-theme details; do
                    if [[ -d "/usr/share/plymouth/themes/${fallback}" ]]; then
                        prev_theme="$fallback"
                        break
                    fi
                done
            fi
            if [[ -n "$prev_theme" ]]; then
                info "Restoring Plymouth theme to '${prev_theme}'..."
                plymouth-set-default-theme "$prev_theme"
                rebuild_initramfs
                ok "Restored Plymouth boot splash to '${prev_theme}'."
                restored=1
            fi
        fi
    fi

    if [[ "$restored" -eq 0 ]]; then
        warn "No saved backups found to restore for target '${target}'."
    fi
}

# ---------------------------------------------------------------------------
# Privilege Helper
# ---------------------------------------------------------------------------

run_as_root() {
    local script_path
    script_path="$(readlink -f "$0")"
    if [[ "$EUID" -eq 0 ]]; then
        bash "$script_path" "$@"
    elif [[ -n "${USE_PKEXEC:-}" || ( ! -t 0 && -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ) ]] && command -v pkexec >/dev/null 2>&1; then
        pkexec bash "$script_path" "$@"
    else
        sudo bash "$script_path" "$@"
    fi
}

# ---------------------------------------------------------------------------
# CLI Usage & Interactive Mode
# ---------------------------------------------------------------------------

usage() {
    cat <<EOF
${C_BOLD}${APP_NAME} v${VERSION}${C_RESET} — Universal Linux Wallpaper, Login, Lock & Boot Splash Manager

${C_BOLD}USAGE:${C_RESET}
  ${APP_NAME}                             Interactive drag-and-drop mode
  ${APP_NAME} <image>                     Interactive target picker for <image>
  ${APP_NAME} --gui                       Launch the graphical interface (PyQt6)
  ${APP_NAME} --status                    Show detected Distro, DE, Display Manager & Plymouth

${C_BOLD}DIRECT OPTIONS:${C_RESET}
  --all <image>                           Apply <image> to Desktop, Login, and Lock screen
  --wallpaper <image>                     Set Desktop Wallpaper (KDE/GNOME/MATE/XFCE/Cinnamon/etc.)
  --login <image>                         Set Welcome / Login Screen (LightDM/SDDM/GDM)
  --lock <image>                          Set Lock Screen (KDE/GNOME/MATE/Cinnamon/XFCE)
  --splash <image|gif|mp4>                Set Boot Splash Screen (Plymouth custom image/animation)
  --splash-theme <name>                   Switch Plymouth to an existing installed theme (e.g. parrot6)
  --splash-fit <cover|contain|stretch>    Scaling mode for Boot Splash (default: cover)
  --splash-res <WxH>                      Target resolution for Boot Splash (default: auto)
  --no-splash-progress                    Hide progress bar on custom Boot Splash
  --fill-mode <cover|contain|stretch>     Fill mode for Desktop Wallpaper (default: cover)
  --restore <login|splash|all>            Restore original login config and/or previous Plymouth theme
  --preview                               Preview SDDM login screen (when using SDDM)
  -h, --help                              Show this help message

${C_BOLD}EXAMPLES:${C_RESET}
  ${APP_NAME} --all ~/Pictures/cyber.jpg
  ${APP_NAME} --wallpaper ~/Pictures/desk.png --login ~/Pictures/login.jpg --lock ~/Pictures/lock.png
  ${APP_NAME} --splash ~/Pictures/boot.png --splash-fit cover
  ${APP_NAME} --splash ~/Downloads/intro.gif
  ${APP_NAME} --restore splash
EOF
}

prompt_for_media() {
    local prompt_label="${1:-image}"
    local allow_anim="${2:-0}"
    local raw resolved

    while true; do
        printf '%sDrag & drop a %s file here (then press Enter):%s ' "$C_CYAN" "$prompt_label" "$C_RESET" >&2
        IFS= read -r raw || exit 1
        resolved="$(resolve_path "$raw")"
        if [[ -z "$resolved" ]]; then
            warn "No path entered. Try again (or Ctrl+C to cancel)."
            continue
        fi
        if [[ ! -f "$resolved" ]]; then
            warn "File not found: $resolved — try again."
            continue
        fi
        if [[ "$allow_anim" -eq 1 ]]; then
            if ! is_splash_media "$resolved"; then
                warn "Not a recognized image/GIF/video file: $resolved"
                continue
            fi
        else
            if ! is_image_file "$resolved"; then
                warn "Not a recognized image file: $resolved (JPG/PNG/WebP/BMP/SVG)"
                continue
            fi
        fi
        printf '%s\n' "$resolved"
        return 0
    done
}

# ---------------------------------------------------------------------------
# Internal Entrypoints (used by GUI & privilege escalation)
# ---------------------------------------------------------------------------

if [[ "${1:-}" == "--internal-apply-system" ]]; then
    shift
    login_img=""
    splash_media=""
    splash_theme=""
    splash_fit="cover"
    splash_res="1920x1080"
    splash_progress="1"

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --login)              login_img="$2"; shift 2 ;;
            --splash)             splash_media="$2"; shift 2 ;;
            --splash-theme)       splash_theme="$2"; shift 2 ;;
            --splash-fit)         splash_fit="$2"; shift 2 ;;
            --splash-res)         splash_res="$2"; shift 2 ;;
            --splash-progress)    splash_progress="$2"; shift 2 ;;
            *) err "Unknown internal option: $1"; exit 1 ;;
        esac
    done

    if [[ -n "$login_img" ]]; then
        apply_login_system "$login_img"
    fi
    if [[ -n "$splash_theme" ]]; then
        apply_splash_existing_theme "$splash_theme"
    elif [[ -n "$splash_media" ]]; then
        apply_splash_system "$splash_media" "$splash_fit" "$splash_res" "$splash_progress"
    fi
    exit 0
fi

if [[ "${1:-}" == "--internal-restore" ]]; then
    shift
    restore_system "${1:-all}"
    exit 0
fi

# Backward-compatible internal flag from v1
if [[ "${1:-}" == "--apply-system" ]]; then
    shift
    apply_login_system "${1:?Missing image path}"
    exit 0
fi

# ---------------------------------------------------------------------------
# Main Argument Parsing
# ---------------------------------------------------------------------------

WALLPAPER_IMG=""
LOGIN_IMG=""
LOCK_IMG=""
SPLASH_MEDIA=""
SPLASH_THEME=""
SPLASH_FIT="cover"
SPLASH_RES=""
SPLASH_PROGRESS="1"
FILL_MODE="cover"
DO_PREVIEW=0
DO_RESTORE=""
POSITIONAL_IMG=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        --version)
            printf '%s %s\n' "$APP_NAME" "$VERSION"
            exit 0
            ;;
        --status)
            print_status
            exit 0
            ;;
        --gui)
            SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
            if [[ -x "${SCRIPT_DIR}/set-login-bg-gui.py" ]]; then
                exec python3 "${SCRIPT_DIR}/set-login-bg-gui.py"
            elif command -v set-login-bg-gui >/dev/null 2>&1; then
                exec set-login-bg-gui
            else
                err "GUI script not found. Ensure set-login-bg-gui.py is next to this script or installed."
                exit 1
            fi
            ;;
        --all)
            [[ $# -ge 2 ]] || { err "--all requires an image path"; exit 1; }
            p="$(resolve_path "$2")"
            WALLPAPER_IMG="$p"
            LOGIN_IMG="$p"
            LOCK_IMG="$p"
            shift 2
            ;;
        --wallpaper)
            [[ $# -ge 2 ]] || { err "--wallpaper requires an image path"; exit 1; }
            WALLPAPER_IMG="$(resolve_path "$2")"
            shift 2
            ;;
        --login)
            [[ $# -ge 2 ]] || { err "--login requires an image path"; exit 1; }
            LOGIN_IMG="$(resolve_path "$2")"
            shift 2
            ;;
        --lock)
            [[ $# -ge 2 ]] || { err "--lock requires an image path"; exit 1; }
            LOCK_IMG="$(resolve_path "$2")"
            shift 2
            ;;
        --splash)
            [[ $# -ge 2 ]] || { err "--splash requires an image/GIF/video path"; exit 1; }
            SPLASH_MEDIA="$(resolve_path "$2")"
            shift 2
            ;;
        --splash-theme)
            [[ $# -ge 2 ]] || { err "--splash-theme requires a Plymouth theme name"; exit 1; }
            SPLASH_THEME="$2"
            shift 2
            ;;
        --splash-fit)
            [[ $# -ge 2 ]] || { err "--splash-fit requires cover|contain|stretch"; exit 1; }
            SPLASH_FIT="$2"
            shift 2
            ;;
        --splash-res)
            [[ $# -ge 2 ]] || { err "--splash-res requires WxH"; exit 1; }
            SPLASH_RES="$2"
            shift 2
            ;;
        --no-splash-progress)
            SPLASH_PROGRESS="0"
            shift
            ;;
        --fill-mode)
            [[ $# -ge 2 ]] || { err "--fill-mode requires cover|contain|stretch"; exit 1; }
            FILL_MODE="$2"
            shift 2
            ;;
        --restore)
            DO_RESTORE="${2:-all}"
            if [[ $# -ge 2 && "$2" != -* ]]; then shift 2; else shift; fi
            ;;
        --preview)
            DO_PREVIEW=1
            shift
            ;;
        -*)
            err "Unknown option: $1 (try --help)"
            exit 1
            ;;
        *)
            POSITIONAL_IMG="$(resolve_path "$1")"
            shift
            ;;
    esac
done

# Handle restore directly
if [[ -n "$DO_RESTORE" ]]; then
    run_as_root --internal-restore "$DO_RESTORE"
    exit 0
fi

# Interactive mode when no explicit target flags were given
if [[ -z "$WALLPAPER_IMG" && -z "$LOGIN_IMG" && -z "$LOCK_IMG" && -z "$SPLASH_MEDIA" && -z "$SPLASH_THEME" ]]; then
    printf '%s=== %s v%s ===%s\n' "$C_BOLD" "$APP_NAME" "$VERSION" "$C_RESET"
    printf 'Detected: %s | DE: %s | DM: %s | Splash: %s\n\n' \
        "$(detect_distro)" "$(detect_de)" "$(detect_dm)" "$(detect_plymouth_theme || echo none)"

    IMG=""
    if [[ -n "$POSITIONAL_IMG" ]]; then
        [[ -f "$POSITIONAL_IMG" ]] || { err "File not found: $POSITIONAL_IMG"; exit 1; }
        is_splash_media "$POSITIONAL_IMG" || { err "Not a recognized media file: $POSITIONAL_IMG"; exit 1; }
        IMG="$POSITIONAL_IMG"
    else
        IMG="$(prompt_for_media "image (or GIF/video for splash)" 1)"
    fi

    info "Selected media: $IMG"
    echo ""
    echo "Where would you like to apply this?"
    echo "  1) Welcome / Login Screen only"
    echo "  2) Desktop Wallpaper + Login + Lock Screen (Recommended)"
    echo "  3) ALL (Desktop + Login + Lock + Boot Splash Screen)"
    echo "  4) Boot Splash Screen (Plymouth) only"
    echo "  5) Custom selection (choose individually)"
    printf 'Choose [1-5] (default 2): '
    read -r choice
    choice="${choice:-2}"

    case "$choice" in
        1) LOGIN_IMG="$IMG" ;;
        2) WALLPAPER_IMG="$IMG"; LOGIN_IMG="$IMG"; LOCK_IMG="$IMG" ;;
        3) WALLPAPER_IMG="$IMG"; LOGIN_IMG="$IMG"; LOCK_IMG="$IMG"; SPLASH_MEDIA="$IMG" ;;
        4) SPLASH_MEDIA="$IMG" ;;
        5)
            read -r -p "  Apply to Desktop Wallpaper? [y/N]: " a && [[ "${a,,}" == y* ]] && WALLPAPER_IMG="$IMG"
            read -r -p "  Apply to Welcome / Login Screen? [y/N]: " a && [[ "${a,,}" == y* ]] && LOGIN_IMG="$IMG"
            read -r -p "  Apply to Lock Screen? [y/N]: " a && [[ "${a,,}" == y* ]] && LOCK_IMG="$IMG"
            read -r -p "  Apply to Boot Splash Screen (Plymouth)? [y/N]: " a && [[ "${a,,}" == y* ]] && SPLASH_MEDIA="$IMG"
            ;;
        *)
            err "Invalid choice."
            exit 1
            ;;
    esac
fi

# Validate selected files
for check_img in "$WALLPAPER_IMG" "$LOGIN_IMG" "$LOCK_IMG"; do
    if [[ -n "$check_img" ]]; then
        [[ -f "$check_img" ]] || { err "File not found: $check_img"; exit 1; }
        is_image_file "$check_img" || { err "Not a recognized image file: $check_img"; exit 1; }
    fi
done

if [[ -n "$SPLASH_MEDIA" ]]; then
    [[ -f "$SPLASH_MEDIA" ]] || { err "File not found: $SPLASH_MEDIA"; exit 1; }
    is_splash_media "$SPLASH_MEDIA" || { err "Not a recognized image/GIF/video file: $SPLASH_MEDIA"; exit 1; }
fi

# 1) System / Root targets (single elevation prompt for Login + Splash!)
THEME_DIR=""
FINAL_LOGIN_IMG=""
if [[ -n "$LOGIN_IMG" || -n "$SPLASH_MEDIA" || -n "$SPLASH_THEME" ]]; then
    sys_args=(--internal-apply-system)
    [[ -n "$LOGIN_IMG" ]] && sys_args+=(--login "$LOGIN_IMG")
    if [[ -n "$SPLASH_THEME" ]]; then
        sys_args+=(--splash-theme "$SPLASH_THEME")
    elif [[ -n "$SPLASH_MEDIA" ]]; then
        [[ -z "$SPLASH_RES" ]] && SPLASH_RES="$(detect_screen_resolution)"
        sys_args+=(--splash "$SPLASH_MEDIA" --splash-fit "$SPLASH_FIT" --splash-res "$SPLASH_RES" --splash-progress "$SPLASH_PROGRESS")
    fi

    OUT="$(run_as_root "${sys_args[@]}")"
    printf '%s\n' "$OUT" | grep -vE '^(SDDM_THEME_DIR|FINAL_LOGIN_IMG)=' || true
    THEME_DIR="$(printf '%s\n' "$OUT" | sed -n 's/^SDDM_THEME_DIR=//p' | tail -n1)"
    FINAL_LOGIN_IMG="$(printf '%s\n' "$OUT" | sed -n 's/^FINAL_LOGIN_IMG=//p' | tail -n1)"
fi

# 2) User-space targets (Desktop Wallpaper & Lock Screen)
if [[ -n "$WALLPAPER_IMG" ]]; then
    if [[ "$EUID" -eq 0 ]]; then
        warn "Running as root: skipping user desktop wallpaper (run without sudo to update your user session)."
    else
        apply_wallpaper "$WALLPAPER_IMG" "$FILL_MODE"
    fi
fi

if [[ -n "$LOCK_IMG" ]]; then
    if [[ "$EUID" -eq 0 ]]; then
        warn "Running as root: skipping user lock screen (run without sudo to update your user session)."
    else
        # Prefer system-readable copy if lock image matches login image
        lock_target="$LOCK_IMG"
        if [[ -n "$FINAL_LOGIN_IMG" && "$LOCK_IMG" == "$LOGIN_IMG" ]]; then
            lock_target="$FINAL_LOGIN_IMG"
        fi
        apply_lockscreen "$lock_target"
    fi
fi

# 3) Optional SDDM live preview
if [[ "$DO_PREVIEW" -eq 1 || ( -t 0 && "$EUID" -ne 0 && -n "$THEME_DIR" && ( -n "${DISPLAY:-}" || -n "${WAYLAND_DISPLAY:-}" ) ) ]]; then
    if [[ -n "$THEME_DIR" ]]; then
        GREETER_BIN="$(command -v sddm-greeter-qt6 || command -v sddm-greeter || true)"
        if [[ -n "$GREETER_BIN" ]]; then
            if [[ "$DO_PREVIEW" -eq 1 ]]; then
                "$GREETER_BIN" --test-mode --theme "$THEME_DIR"
            else
                read -r -p "Preview the SDDM login screen now? (Close with Alt+F4 or Ctrl+C) [y/N]: " ans
                if [[ "${ans,,}" == "y" || "${ans,,}" == "yes" ]]; then
                    "$GREETER_BIN" --test-mode --theme "$THEME_DIR"
                fi
            fi
        fi
    fi
fi

ok "All selected changes applied!"
