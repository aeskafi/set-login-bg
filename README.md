# Linux Background & Splash Manager (`set-login-bg`)

A fast, drag-and-drop **CLI + PyQt6 GUI** tool for **Parrot OS** and other Linux distributions to customize all four visual layers of your system in one place:

- **Desktop Wallpaper** — instant, no password required
- **Welcome / Login Screen** — LightDM (`slick-greeter` & `lightdm-gtk-greeter`), SDDM, and GDM
- **Lock Screen** — KDE Plasma 5/6, GNOME, MATE, Cinnamon, XFCE
- **Boot Splash Screen (Loading OS / Plymouth)** — static images, animated GIFs, short videos (MP4/WebM), or switching between installed Plymouth themes

---

## Features

- **Modern Dark PyQt6 GUI (`set-login-bg-gui.py`)**
  - **Drag & Drop Everywhere**: drop an image/GIF/video onto the main preview zone to apply to all checked targets, or drop a different file directly onto any individual target card.
  - **Quick Picks & Activity Log Tabs**: browse thumbnails from `/usr/share/backgrounds`, `/usr/share/wallpapers`, and `~/Pictures`, or view live command output in the integrated Activity Log without resizing or cramping the layout.
  - **Safe Media Loading**: detects real image formats via magic bytes + Pillow fallback (prevents Qt plugin warnings and seamlessly handles WebP/AVIF or mismatched extensions).
  - **Simulated Boot Splash Preview**: preview `cover`, `contain`, or `stretch` scaling and the optional loading progress bar before applying.
  - **Single Password Prompt**: batches system changes (Login + Boot Splash) into one `pkexec` call while applying Desktop Wallpaper and Lock Screen instantly in user space.
- **Standalone Cross-Distro CLI (`set-login-bg.sh`)**
  - Works with zero GUI dependencies on servers or minimal desktops.
  - Interactive drag-and-drop terminal mode or scriptable flags.
  - Safe config backups and one-command rollback (`--restore login|splash|all`).
  - Dedicated `/usr/share/plymouth/themes/custom-splash/` theme (never overwrites your distro's default Plymouth theme like Parrot's `parrot6`), with LUKS disk-encryption password prompt support.

---

## Compatibility

| Layer | Supported Environments |
| --- | --- |
| **Desktop Wallpaper** | KDE Plasma 5/6, GNOME, MATE, XFCE, Cinnamon, LXQt, Hyprland (`swww`/`hyprpaper`), Sway, `feh`, `nitrogen` |
| **Welcome / Login Screen** | LightDM (`slick-greeter`, `lightdm-gtk-greeter`), SDDM, GDM (`dconf`) |
| **Lock Screen** | KDE Plasma 5/6 (`kscreenlockerrc`), GNOME, MATE, Cinnamon, XFCE |
| **Boot Splash (Plymouth)** | Debian / Parrot OS / Ubuntu / Kali (`update-initramfs`), Fedora / RHEL (`dracut`), Arch / Manjaro (`mkinitcpio`) |

---

## Installation

### Clone the Repository
```bash
git clone https://github.com/aeskafi/set-login-bg.git
cd set-login-bg
```

### Option 1: System-Wide Install (CLI + App Menu Entry)
```bash
./install.sh
```
Installs:
- `/usr/local/bin/set-login-bg` (CLI)
- `/usr/local/bin/set-login-bg-gui` (GUI)
- `/usr/local/share/applications/set-login-bg-gui.desktop` (**Background & Splash Manager** in your Application Menu)

### Option 2: User-Only Install (No `sudo` Required)
```bash
./install.sh --user
```
Installs into `~/.local/bin` and `~/.local/share/applications`.

### Uninstall
```bash
./install.sh --uninstall
```

---

## Usage

### Graphical Interface (GUI)
Open **Background & Splash Manager** from your Application Menu, or run:
```bash
set-login-bg-gui
# or from the repository directory:
./set-login-bg-gui.py
# or via the CLI flag:
./set-login-bg.sh --gui
```

### Command Line (CLI)
```bash
# Interactive drag-and-drop mode
./set-login-bg.sh

# Apply one image to Desktop Wallpaper + Login + Lock Screen
./set-login-bg.sh --all ~/Pictures/wallpaper.jpg

# Apply different media per screen
./set-login-bg.sh \
  --wallpaper ~/Pictures/desk.png \
  --login ~/Pictures/login.jpg \
  --lock ~/Pictures/lock.png \
  --splash ~/Pictures/boot.png

# Use an animated GIF or short MP4/WebM video as Boot Splash (Plymouth)
./set-login-bg.sh --splash ~/Downloads/boot-anim.gif --splash-fit cover

# Switch Plymouth to an installed theme (e.g. Parrot OS default)
./set-login-bg.sh --splash-theme parrot6

# Restore original login config and/or previous Plymouth theme
./set-login-bg.sh --restore all     # or: login | splash

# Inspect detected Distro, DE, Display Manager, Plymouth theme & resolution
./set-login-bg.sh --status
```

---

## Dependencies

- **CLI**: `bash` (4+), `python3` (optional, for robust path unescaping & Pillow image scaling/conversion), `plymouth` + `plymouth-themes` (only for Boot Splash), `ffmpeg` (only for video-to-splash frames).
- **GUI**: `python3-pyqt6` and `python3-pil` (preinstalled on Parrot Security 7.5 KDE).
  - Debian / Parrot / Ubuntu / Mint:
    ```bash
    sudo apt install python3-pyqt6 python3-pil
    ```
  - Fedora:
    ```bash
    sudo dnf install python3-pyqt6 python3-pillow
    ```
  - Arch / Manjaro:
    ```bash
    sudo pacman -S python-pyqt6 python-pillow
    ```

---

## Troubleshooting

- **`sudo: unable to resolve host <hostname>` delay**: If `sudo` pauses for several seconds on Parrot OS or Debian, ensure your hostname is mapped locally in `/etc/hosts`:
  ```bash
  printf '127.0.1.1 %s\n' "$(hostname)" | sudo tee -a /etc/hosts
  ```
- **Boot splash not visible on reboot**: Ensure `quiet splash` is present in `GRUB_CMDLINE_LINUX_DEFAULT` inside `/etc/default/grub` (and run `sudo update-grub` if modified).
