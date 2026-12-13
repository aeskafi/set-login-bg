#!/usr/bin/env bash
# install.sh — Installs set-login-bg CLI, PyQt6 GUI, and Desktop App Menu entry
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

write_desktop_file() {
    local app_dir="$1"
    local gui_exec="$2"
    mkdir -p "$app_dir"
    cat > "${app_dir}/set-login-bg-gui.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Background & Splash Manager
GenericName=Wallpaper, Login & Boot Splash Customizer
Comment=Change Desktop Wallpaper, Welcome/Login Screen, Lock Screen, and Boot Splash (Plymouth)
Exec=${gui_exec}
Icon=preferences-desktop-wallpaper
Terminal=false
Categories=Settings;DesktopSettings;System;Utility;
Keywords=wallpaper;login;sddm;lightdm;gdm;lock;plymouth;splash;parrot;
StartupNotify=true
EOF
    chmod 644 "${app_dir}/set-login-bg-gui.desktop"
    command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$app_dir" 2>/dev/null || true
}

# Internal root worker (runs everything in ONE sudo/pkexec invocation)
if [[ "${1:-}" == "--internal-system-install" ]]; then
    src_dir="$2"
    install -m 0755 "${src_dir}/set-login-bg.sh" /usr/local/bin/set-login-bg
    install -m 0755 "${src_dir}/set-login-bg-gui.py" /usr/local/bin/set-login-bg-gui
    write_desktop_file /usr/local/share/applications /usr/local/bin/set-login-bg-gui
    exit 0
fi

if [[ "${1:-}" == "--internal-system-uninstall" ]]; then
    rm -f /usr/local/bin/set-login-bg /usr/local/bin/set-login-bg-gui /usr/local/share/applications/set-login-bg-gui.desktop
    command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database /usr/local/share/applications 2>/dev/null || true
    exit 0
fi

case "${1:-}" in
    --user)
        echo "Installing set-login-bg for current user (~/.local/bin — no sudo required)..."
        mkdir -p "$HOME/.local/bin"
        install -m 0755 "${SCRIPT_DIR}/set-login-bg.sh" "$HOME/.local/bin/set-login-bg"
        install -m 0755 "${SCRIPT_DIR}/set-login-bg-gui.py" "$HOME/.local/bin/set-login-bg-gui"
        write_desktop_file "$HOME/.local/share/applications" "$HOME/.local/bin/set-login-bg-gui"
        echo ""
        echo "Installed for user '$USER'!"
        echo "  • GUI Launcher : Open 'Background & Splash Manager' from your App Menu, or run: ~/.local/bin/set-login-bg-gui"
        echo "  • CLI Tool     : ~/.local/bin/set-login-bg --help"
        exit 0
        ;;

    --uninstall)
        echo "Removing user and system installs..."
        rm -f "$HOME/.local/bin/set-login-bg" "$HOME/.local/bin/set-login-bg-gui" "$HOME/.local/share/applications/set-login-bg-gui.desktop"
        if [[ -e /usr/local/bin/set-login-bg || -e /usr/local/bin/set-login-bg-gui || -e /usr/local/share/applications/set-login-bg-gui.desktop ]]; then
            echo "Requesting admin privileges (single prompt)..."
            sudo bash "$0" --internal-system-uninstall
        fi
        echo "Uninstalled successfully."
        exit 0
        ;;

    -h|--help)
        echo "Usage: ./install.sh [--user | --uninstall]"
        echo "  (default)    Install system-wide to /usr/local/bin (uses one sudo prompt)"
        echo "  --user       Install for current user only to ~/.local/bin (no sudo needed)"
        echo "  --uninstall  Remove installed files"
        exit 0
        ;;
esac

# Warn if /etc/hosts is missing the current hostname (causes sudo to pause on DNS timeout)
CURRENT_HOST="$(hostname 2>/dev/null || true)"
if [[ -n "$CURRENT_HOST" ]] && ! grep -qw "$CURRENT_HOST" /etc/hosts 2>/dev/null; then
    echo "[NOTE] Hostname '${CURRENT_HOST}' is missing from /etc/hosts, so sudo may pause 5-10s before prompting."
    echo "       You can permanently fix sudo slowness with:"
    echo "         echo \"127.0.1.1 ${CURRENT_HOST}\" | sudo tee -a /etc/hosts"
    echo ""
fi

echo "Installing set-login-bg CLI and GUI system-wide (single sudo prompt)..."
if [[ "$EUID" -eq 0 ]]; then
    bash "$0" --internal-system-install "$SCRIPT_DIR"
else
    sudo bash "$0" --internal-system-install "$SCRIPT_DIR"
fi

echo ""
echo "Installed!"
echo "  • GUI Launcher : Open 'Background & Splash Manager' from your Application Menu, or run: set-login-bg-gui"
echo "  • CLI Tool     : Run 'set-login-bg' or 'set-login-bg --help'"
echo "  • Uninstall    : Run './install.sh --uninstall'"
