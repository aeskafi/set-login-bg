#!/usr/bin/env python3
"""
set-login-bg-gui.py — Modern PyQt6 GUI for Universal Linux Wallpaper,
Welcome/Login Screen, Lock Screen, and Boot Splash (Plymouth) Manager.
"""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Dict, List, Optional, Tuple

try:
    from PyQt6.QtCore import (
        QEvent,
        QObject,
        QSize,
        Qt,
        QThread,
        QtMsgType,
        qInstallMessageHandler,
        pyqtSignal,
    )
    from PyQt6.QtGui import (
        QColor,
        QDragEnterEvent,
        QDropEvent,
        QFont,
        QIcon,
        QImage,
        QImageReader,
        QMovie,
        QPainter,
        QPen,
        QPixmap,
    )
    from PyQt6.QtWidgets import (
        QApplication,
        QCheckBox,
        QComboBox,
        QDialog,
        QFileDialog,
        QFrame,
        QGridLayout,
        QHBoxLayout,
        QLabel,
        QMainWindow,
        QMessageBox,
        QPlainTextEdit,
        QProgressBar,
        QPushButton,
        QRadioButton,
        QScrollArea,
        QSizePolicy,
        QStackedWidget,
        QVBoxLayout,
        QWidget,
    )
except ImportError:
    print(
        "PyQt6 is required for the GUI.\n"
        "Install on Debian/Parrot/Ubuntu: sudo apt install python3-pyqt6\n"
        "Or via pip: pip install PyQt6\n"
        "Tip: You can still use the CLI directly: ./set-login-bg.sh --help",
        file=sys.stderr,
    )
    sys.exit(1)

try:
    from PIL import Image as PILImage  # type: ignore
    HAS_PIL = True
except ImportError:
    HAS_PIL = False

APP_VERSION = "2.0.0"

IMAGE_EXTS = {
    ".jpg", ".jpeg", ".png", ".webp", ".bmp", ".svg", ".tiff", ".tif", ".avif", ".heic"
}
ANIM_EXTS = {".gif", ".mp4", ".webm", ".mkv", ".mov"}
ALL_MEDIA_EXTS = IMAGE_EXTS | ANIM_EXTS

IMAGE_FILTER = (
    "Images (*.png *.jpg *.jpeg *.webp *.bmp *.svg *.tif *.tiff);;"
    "All Files (*)"
)
SPLASH_FILTER = (
    "Images & Animations (*.png *.jpg *.jpeg *.webp *.bmp *.gif *.mp4 *.webm *.mkv *.mov);;"
    "Images (*.png *.jpg *.jpeg *.webp *.bmp);;"
    "Animations / Video (*.gif *.mp4 *.webm *.mkv *.mov);;"
    "All Files (*)"
)


def _qt_message_filter(msg_type: QtMsgType, context, message: str) -> None:
    """Suppress harmless Qt image plugin probe noise (e.g. TGAHandler::canRead())."""
    if "TGAHandler::canRead()" in message:
        return
    if msg_type in (QtMsgType.QtWarningMsg, QtMsgType.QtCriticalMsg, QtMsgType.QtFatalMsg):
        sys.stderr.write(f"{message}\n")


def detect_magic_format(path: str) -> Optional[bytes]:
    """Detect real image format from file magic bytes so Qt never probes TGAHandler."""
    try:
        with open(path, "rb") as f:
            head = f.read(64)
    except OSError:
        return None
    if len(head) < 4:
        return None
    if head.startswith(b"\x89PNG\r\n\x1a\n"):
        return b"png"
    if head.startswith(b"\xff\xd8\xff"):
        return b"jpeg"
    if head.startswith((b"GIF87a", b"GIF89a")):
        return b"gif"
    if head.startswith(b"RIFF") and len(head) >= 12 and head[8:12] == b"WEBP":
        return b"webp"
    if head.startswith(b"BM"):
        return b"bmp"
    if head.startswith((b"II*\x00", b"MM\x00*")):
        return b"tiff"
    head_l = head.lstrip().lower()
    if head_l.startswith(b"<svg") or (head_l.startswith(b"<?xml") and b"<svg" in head_l):
        return b"svg"
    return None


def safe_load_qimage(path: str) -> QImage:
    """
    Safely load an image into QImage without triggering Qt's noisy TGAHandler plugin.
    Handles mismatched file extensions (e.g. WebP saved as .jpg) and falls back to Pillow.
    """
    if not os.path.isfile(path) or os.path.getsize(path) < 4:
        return QImage()

    fmt = detect_magic_format(path)
    if fmt is not None:
        reader = QImageReader(path, fmt)
        reader.setAutoTransform(True)
        img = reader.read()
        if not img.isNull():
            return img

    # Fallback to Pillow (handles AVIF, HEIC, odd WebP/JPEG variants silently)
    if HAS_PIL:
        try:
            with PILImage.open(path) as pil_im:
                pil_im = pil_im.convert("RGBA")
                data = pil_im.tobytes("raw", "RGBA")
                qimg = QImage(
                    data,
                    pil_im.width,
                    pil_im.height,
                    pil_im.width * 4,
                    QImage.Format.Format_RGBA8888,
                )
                return qimg.copy()  # detach from temporary buffer
        except Exception:
            return QImage()

    return QImage()


def find_backend_script() -> Path:
    here = Path(__file__).resolve().parent
    candidates = [
        here / "set-login-bg.sh",
        here / "set-login-bg",
        Path("/usr/local/bin/set-login-bg"),
        Path.home() / ".local/bin/set-login-bg",
    ]
    for c in candidates:
        if c.is_file():
            return c
    which = shutil.which("set-login-bg")
    if which:
        return Path(which)
    return here / "set-login-bg.sh"


def format_file_size(num_bytes: int) -> str:
    size = float(num_bytes)
    for unit in ("B", "KB", "MB", "GB"):
        if size < 1024.0:
            return f"{size:.1f} {unit}" if unit != "B" else f"{int(size)} B"
        size /= 1024.0
    return f"{size:.1f} TB"


def short_distro_name(raw: str) -> str:
    if "(" in raw:
        raw = raw.split("(", 1)[0].strip()
    return raw[:26] if len(raw) > 26 else raw


def load_preview_pixmap(path: str, max_size: QSize, crop_fill: bool = False) -> Tuple[QPixmap, str]:
    """Load a scaled preview pixmap and return (pixmap, dimensions_label)."""
    p = Path(path)
    ext = p.suffix.lower()
    if ext in {".mp4", ".webm", ".mkv", ".mov"}:
        if shutil.which("ffmpeg"):
            try:
                proc = subprocess.run(
                    [
                        "ffmpeg", "-y", "-loglevel", "error",
                        "-i", path, "-frames:v", "1",
                        "-f", "image2pipe", "-vcodec", "png", "-",
                    ],
                    capture_output=True,
                    timeout=5,
                )
                if proc.returncode == 0 and proc.stdout:
                    img = QImage.fromData(proc.stdout, "PNG")
                    if not img.isNull():
                        dims = f"{img.width()}×{img.height()} · Video"
                        pm = QPixmap.fromImage(img).scaled(
                            max_size,
                            Qt.AspectRatioMode.KeepAspectRatio,
                            Qt.TransformationMode.SmoothTransformation,
                        )
                        return pm, dims
            except Exception:
                pass
        return QPixmap(), "Video animation"

    img = safe_load_qimage(path)
    if img.isNull():
        return QPixmap(), "Unsupported preview"
    dims = f"{img.width()}×{img.height()}"
    if ext == ".gif":
        dims += " · GIF"

    src_pm = QPixmap.fromImage(img)
    if crop_fill:
        scaled = src_pm.scaled(
            max_size,
            Qt.AspectRatioMode.KeepAspectRatioByExpanding,
            Qt.TransformationMode.SmoothTransformation,
        )
        x = max(0, (scaled.width() - max_size.width()) // 2)
        y = max(0, (scaled.height() - max_size.height()) // 2)
        pm = scaled.copy(x, y, min(max_size.width(), scaled.width()), min(max_size.height(), scaled.height()))
    else:
        pm = src_pm.scaled(
            max_size,
            Qt.AspectRatioMode.KeepAspectRatio,
            Qt.TransformationMode.SmoothTransformation,
        )
    return pm, dims


def extract_dropped_file(event: QDropEvent, allow_anim: bool = True) -> Optional[str]:
    mime = event.mimeData()
    if not mime or not mime.hasUrls():
        return None
    allowed = ALL_MEDIA_EXTS if allow_anim else IMAGE_EXTS
    for url in mime.urls():
        if url.isLocalFile():
            local = url.toLocalFile()
            if os.path.isfile(local) and Path(local).suffix.lower() in allowed:
                return local
    return None


# ---------------------------------------------------------------------------
# Custom Painted Toggle Checkbox
# ---------------------------------------------------------------------------

class CrispCheckBox(QCheckBox):
    """QCheckBox with a crisp, vector-drawn checkmark so it looks identical across distros."""

    def __init__(self, text: str = "", parent: Optional[QWidget] = None):
        super().__init__(text, parent)
        self.setCursor(Qt.CursorShape.PointingHandCursor)

    def paintEvent(self, event) -> None:
        painter = QPainter(self)
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)

        box_size = 16
        y = (self.height() - box_size) // 2
        x = 0

        checked = self.isChecked()
        enabled = self.isEnabled()

        if checked:
            fill = QColor("#14b8a6") if enabled else QColor("#2a4d4a")
            border = QColor("#2dd4bf") if enabled else QColor("#355c59")
        else:
            fill = QColor("#0d131d")
            border = QColor("#475569") if enabled else QColor("#2a3444")

        painter.setPen(QPen(border, 1.3))
        painter.setBrush(fill)
        painter.drawRoundedRect(x + 1, y + 1, box_size - 2, box_size - 2, 4, 4)

        if checked:
            check_pen = QPen(QColor("#041513") if enabled else QColor("#64748b"), 2.1)
            check_pen.setCapStyle(Qt.PenCapStyle.RoundCap)
            check_pen.setJoinStyle(Qt.PenJoinStyle.RoundJoin)
            painter.setPen(check_pen)
            painter.drawLine(x + 4, y + 8, x + 7, y + 11)
            painter.drawLine(x + 7, y + 11, x + 12, y + 5)

        text_color = QColor("#f1f5f9") if enabled else QColor("#64748b")
        painter.setPen(text_color)
        painter.setFont(self.font())
        text_rect = self.rect().adjusted(box_size + 8, 0, 0, 0)
        painter.drawText(text_rect, Qt.AlignmentFlag.AlignVCenter | Qt.AlignmentFlag.AlignLeft, self.text())
        painter.end()

    def sizeHint(self) -> QSize:
        fm = self.fontMetrics()
        w = 16 + 8 + fm.horizontalAdvance(self.text()) + 6
        h = max(20, fm.height() + 4)
        return QSize(w, h)


# ---------------------------------------------------------------------------
# Background Command Runner
# ---------------------------------------------------------------------------

class CommandWorker(QThread):
    log_line = pyqtSignal(str)
    finished_run = pyqtSignal(bool, str)

    def __init__(self, commands: List[Tuple[str, List[str], bool]], parent: Optional[QObject] = None):
        super().__init__(parent)
        self.commands = commands

    def run(self) -> None:
        env = os.environ.copy()
        env["USE_PKEXEC"] = "1"

        for label, argv, needs_root in self.commands:
            self.log_line.emit(f"\n▶ {label}...")
            full_cmd = argv
            if needs_root and os.geteuid() != 0:
                if shutil.which("pkexec"):
                    full_cmd = ["pkexec"] + argv
                else:
                    self.finished_run.emit(
                        False,
                        "pkexec is not installed. Run the CLI with sudo instead.",
                    )
                    return

            try:
                proc = subprocess.Popen(
                    full_cmd,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT,
                    text=True,
                    env=env,
                    bufsize=1,
                )
                assert proc.stdout is not None
                for line in proc.stdout:
                    clean = line.rstrip("\r\n")
                    if clean and not clean.startswith(("SDDM_THEME_DIR=", "FINAL_LOGIN_IMG=")):
                        self.log_line.emit(clean)
                rc = proc.wait()
                if rc != 0:
                    if needs_root and rc in (126, 127):
                        self.finished_run.emit(False, "Authentication was cancelled.")
                    else:
                        self.finished_run.emit(False, f"{label} failed (exit code {rc}). Check the Activity Log.")
                    return
            except Exception as exc:
                self.finished_run.emit(False, f"{label} error: {exc}")
                return

        self.finished_run.emit(True, "All selected changes were applied successfully!")


# ---------------------------------------------------------------------------
# Boot Splash Preview Dialog
# ---------------------------------------------------------------------------

class SplashPreviewDialog(QDialog):
    def __init__(
        self,
        media_path: str,
        fit_mode: str,
        show_progress: bool,
        parent: Optional[QWidget] = None,
    ):
        super().__init__(parent)
        self.setWindowTitle("Boot Splash Preview (Simulated)")
        self.resize(820, 490)
        self.setStyleSheet("QDialog { background-color: #06090f; color: #e2e8f0; } QLabel { background: transparent; }")

        layout = QVBoxLayout(self)
        layout.setContentsMargins(0, 0, 0, 0)
        layout.setSpacing(0)

        canvas = QLabel(self)
        canvas.setAlignment(Qt.AlignmentFlag.AlignCenter)
        canvas.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Expanding)

        target_w, target_h = 800, 445
        src = safe_load_qimage(media_path)
        if not src.isNull():
            result = QPixmap(target_w, target_h)
            result.fill(QColor(0, 0, 0))
            painter = QPainter(result)
            painter.setRenderHint(QPainter.RenderHint.SmoothPixmapTransform)

            if fit_mode == "stretch":
                scaled = QPixmap.fromImage(src).scaled(
                    target_w, target_h,
                    Qt.AspectRatioMode.IgnoreAspectRatio,
                    Qt.TransformationMode.SmoothTransformation,
                )
                painter.drawPixmap(0, 0, scaled)
            elif fit_mode == "contain":
                scaled = QPixmap.fromImage(src).scaled(
                    target_w, target_h,
                    Qt.AspectRatioMode.KeepAspectRatio,
                    Qt.TransformationMode.SmoothTransformation,
                )
                painter.drawPixmap((target_w - scaled.width()) // 2, (target_h - scaled.height()) // 2, scaled)
            else:
                scaled = QPixmap.fromImage(src).scaled(
                    target_w, target_h,
                    Qt.AspectRatioMode.KeepAspectRatioByExpanding,
                    Qt.TransformationMode.SmoothTransformation,
                )
                painter.drawPixmap((target_w - scaled.width()) // 2, (target_h - scaled.height()) // 2, scaled)

            if show_progress:
                bar_w, bar_h = 260, 8
                bx = (target_w - bar_w) // 2
                by = int(target_h * 0.88)
                painter.setPen(QColor(255, 255, 255, 95))
                painter.setBrush(QColor(255, 255, 255, 45))
                painter.drawRoundedRect(bx, by, bar_w, bar_h, 4, 4)
                painter.setPen(Qt.PenStyle.NoPen)
                painter.setBrush(QColor(56, 217, 255, 235))
                painter.drawRoundedRect(bx + 2, by + 2, int((bar_w - 4) * 0.62), bar_h - 4, 2, 2)

            painter.end()
            canvas.setPixmap(result)
        else:
            canvas.setText(f"Animated / Video Splash:\n{Path(media_path).name}\n\n(Will render full-screen on boot)")
            canvas.setStyleSheet("color: #94a3b8; font-size: 14px; padding: 30px;")

        layout.addWidget(canvas, 1)

        footer = QFrame()
        footer.setStyleSheet("QFrame { background-color: #111827; border-top: 1px solid #1f2937; }")
        f_row = QHBoxLayout(footer)
        f_row.setContentsMargins(14, 8, 14, 8)
        hint = QLabel(f"Fit: {fit_mode}  •  Loading bar: {'Shown' if show_progress else 'Hidden'}")
        hint.setStyleSheet("color: #94a3b8; font-size: 12px;")
        close_btn = QPushButton("Close")
        close_btn.clicked.connect(self.accept)
        f_row.addWidget(hint)
        f_row.addStretch()
        f_row.addWidget(close_btn)
        layout.addWidget(footer)


# ---------------------------------------------------------------------------
# Drag & Drop Main Preview Box
# ---------------------------------------------------------------------------

class MainDropZone(QFrame):
    file_selected = pyqtSignal(str)

    def __init__(self, parent: Optional[QWidget] = None):
        super().__init__(parent)
        self.setAcceptDrops(True)
        self.setObjectName("DropZone")
        self.setFixedHeight(220)
        self._movie: Optional[QMovie] = None
        self._current_path: Optional[str] = None

        layout = QVBoxLayout(self)
        layout.setContentsMargins(14, 12, 14, 12)
        layout.setSpacing(6)
        layout.setAlignment(Qt.AlignmentFlag.AlignCenter)

        self.preview_label = QLabel("Drag & Drop an Image, GIF, or Video Here\nor click 'Browse File'")
        self.preview_label.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.preview_label.setWordWrap(True)
        self.preview_label.setStyleSheet("color: #cbd5e1; font-size: 13px; font-weight: 500; background: transparent;")
        self.preview_label.setFixedHeight(164)
        layout.addWidget(self.preview_label)

        self.meta_label = QLabel("JPG · PNG · WebP · BMP · SVG   |   GIF · MP4 · WebM for Boot Splash")
        self.meta_label.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.meta_label.setStyleSheet("color: #64748b; font-size: 11px; background: transparent;")
        layout.addWidget(self.meta_label)

    def set_media(self, path: str) -> None:
        self._current_path = path
        if self._movie:
            self._movie.stop()
            self._movie = None

        p = Path(path)
        size_str = format_file_size(p.stat().st_size) if p.is_file() else ""
        short_name = p.name if len(p.name) <= 34 else p.name[:31] + "…"

        if p.suffix.lower() == ".gif" and detect_magic_format(path) == b"gif":
            movie = QMovie(path, b"gif")
            if movie.isValid():
                movie.setScaledSize(QSize(290, 160))
                self.preview_label.setMovie(movie)
                movie.start()
                self._movie = movie
                self.meta_label.setText(f"{short_name}  •  Animated GIF  •  {size_str}")
                self.meta_label.setStyleSheet("color: #94a3b8; font-size: 11px; background: transparent;")
                return

        pm, dims = load_preview_pixmap(path, QSize(370, 160))
        if not pm.isNull():
            self.preview_label.setPixmap(pm)
        else:
            self.preview_label.setText(f"Selected: {short_name}")
        self.meta_label.setText(f"{short_name}  •  {dims}  •  {size_str}")
        self.meta_label.setStyleSheet("color: #94a3b8; font-size: 11px; background: transparent;")

    def dragEnterEvent(self, event: QDragEnterEvent) -> None:
        if event.mimeData() and event.mimeData().hasUrls():
            event.acceptProposedAction()
            self.setProperty("dragActive", True)
            self.style().unpolish(self)
            self.style().polish(self)

    def dragLeaveEvent(self, event: QEvent) -> None:
        self.setProperty("dragActive", False)
        self.style().unpolish(self)
        self.style().polish(self)

    def dropEvent(self, event: QDropEvent) -> None:
        self.setProperty("dragActive", False)
        self.style().unpolish(self)
        self.style().polish(self)
        dropped = extract_dropped_file(event, allow_anim=True)
        if dropped:
            self.set_media(dropped)
            self.file_selected.emit(dropped)


# ---------------------------------------------------------------------------
# Compact Target Card (rigid vertical policy -> NEVER crushes or overlaps!)
# ---------------------------------------------------------------------------

class TargetCard(QFrame):
    changed = pyqtSignal()

    def __init__(
        self,
        key: str,
        title: str,
        subtitle: str,
        badge_text: str,
        badge_kind: str = "user",
        allow_anim: bool = False,
        default_checked: bool = False,
        parent: Optional[QWidget] = None,
    ):
        super().__init__(parent)
        self.key = key
        self.allow_anim = allow_anim
        self.custom_path: Optional[str] = None
        self.main_path: Optional[str] = None

        self.setAcceptDrops(True)
        self.setObjectName("TargetCard")
        # Fixed vertical size policy guarantees internal rows NEVER squash/overlap
        self.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Fixed)

        outer = QVBoxLayout(self)
        outer.setContentsMargins(12, 9, 12, 9)
        outer.setSpacing(6)

        # Row 1: Checkbox + Badge + [stretch] + Custom / Reset + Mini Thumbnail
        top_row = QHBoxLayout()
        top_row.setSpacing(8)

        self.checkbox = CrispCheckBox(title)
        self.checkbox.setChecked(default_checked)
        title_font = QFont()
        title_font.setPointSize(10)
        title_font.setWeight(QFont.Weight.DemiBold)
        self.checkbox.setFont(title_font)
        self.checkbox.toggled.connect(self._on_toggled)
        top_row.addWidget(self.checkbox)

        badge = QLabel(badge_text)
        badge.setObjectName("BadgeRoot" if badge_kind == "root" else "BadgeUser")
        top_row.addWidget(badge)
        top_row.addStretch()

        self.pick_btn = QPushButton("Custom…")
        self.pick_btn.setObjectName("SmallBtn")
        self.pick_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        self.pick_btn.setToolTip("Choose a different file for this target (or drag & drop directly onto this card)")
        self.pick_btn.clicked.connect(self._pick_custom)
        top_row.addWidget(self.pick_btn)

        self.clear_btn = QPushButton("↺")
        self.clear_btn.setObjectName("SmallBtn")
        self.clear_btn.setFixedWidth(26)
        self.clear_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        self.clear_btn.setToolTip("Use the main image instead")
        self.clear_btn.setVisible(False)
        self.clear_btn.clicked.connect(self.clear_custom)
        top_row.addWidget(self.clear_btn)

        self.thumb = QLabel("—")
        self.thumb.setFixedSize(56, 32)
        self.thumb.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.thumb.setObjectName("CardThumb")
        top_row.addWidget(self.thumb)
        outer.addLayout(top_row)

        # Row 2: Subtitle + Source Indicator
        sub_row = QHBoxLayout()
        sub_row.setSpacing(8)
        self.subtitle_label = QLabel(subtitle)
        self.subtitle_label.setStyleSheet("color: #8b9bb4; font-size: 11px;")
        self.subtitle_label.setWordWrap(False)
        sub_row.addWidget(self.subtitle_label, 1)

        self.override_label = QLabel("No image")
        self.override_label.setStyleSheet("color: #64748b; font-size: 11px;")
        self.override_label.setAlignment(Qt.AlignmentFlag.AlignRight | Qt.AlignmentFlag.AlignVCenter)
        sub_row.addWidget(self.override_label)
        outer.addLayout(sub_row)

        # Optional Row 3+ for extra controls
        self.extra_container = QWidget()
        self.extra_container.setStyleSheet("background: transparent;")
        self.extra_layout = QVBoxLayout(self.extra_container)
        self.extra_layout.setContentsMargins(0, 2, 0, 0)
        self.extra_layout.setSpacing(6)
        self.extra_container.setVisible(False)
        outer.addWidget(self.extra_container)

        self._update_style_state()

    def add_extra_row(self, row_layout: QHBoxLayout) -> None:
        self.extra_container.setVisible(True)
        self.extra_layout.addLayout(row_layout)

    def _on_toggled(self) -> None:
        self._update_style_state()
        self.changed.emit()

    def _update_style_state(self) -> None:
        self.setProperty("selected", self.checkbox.isChecked())
        self.style().unpolish(self)
        self.style().polish(self)

    def set_main_media(self, path: Optional[str]) -> None:
        self.main_path = path
        self.refresh_thumbnail()

    def set_custom_media(self, path: str) -> None:
        self.custom_path = path
        self.clear_btn.setVisible(True)
        self.checkbox.setChecked(True)
        self.refresh_thumbnail()
        self.changed.emit()

    def clear_custom(self) -> None:
        self.custom_path = None
        self.clear_btn.setVisible(False)
        self.refresh_thumbnail()
        self.changed.emit()

    def effective_media(self) -> Optional[str]:
        p = self.custom_path or self.main_path
        if not p:
            return None
        if not self.allow_anim and Path(p).suffix.lower() in ANIM_EXTS:
            return None
        return p

    def refresh_thumbnail(self) -> None:
        eff = self.effective_media()
        if self.custom_path:
            name = Path(self.custom_path).name
            if len(name) > 22:
                name = name[:19] + "…"
            self.override_label.setText(f"Custom: {name}")
            self.override_label.setStyleSheet("color: #38bdf8; font-size: 11px; font-weight: 600;")
        elif self.main_path and not eff:
            self.override_label.setText("Video/GIF — drop static image")
            self.override_label.setStyleSheet("color: #f59e0b; font-size: 11px;")
        elif eff:
            self.override_label.setText("Using main image")
            self.override_label.setStyleSheet("color: #64748b; font-size: 11px;")
        else:
            self.override_label.setText("No image selected")
            self.override_label.setStyleSheet("color: #64748b; font-size: 11px;")

        if eff:
            pm, _ = load_preview_pixmap(eff, QSize(54, 30), crop_fill=True)
            if not pm.isNull():
                self.thumb.setPixmap(pm)
            else:
                self.thumb.setText("ANIM")
        else:
            self.thumb.setPixmap(QPixmap())
            self.thumb.setText("—")

    def _pick_custom(self) -> None:
        flt = SPLASH_FILTER if self.allow_anim else IMAGE_FILTER
        start_dir = str(Path.home() / "Pictures")
        if not os.path.isdir(start_dir):
            start_dir = str(Path.home())
        file_path, _ = QFileDialog.getOpenFileName(
            self, f"Select Media for {self.checkbox.text()}", start_dir, flt
        )
        if file_path:
            self.set_custom_media(file_path)

    def dragEnterEvent(self, event: QDragEnterEvent) -> None:
        if extract_dropped_file(event, allow_anim=self.allow_anim):
            event.acceptProposedAction()

    def dropEvent(self, event: QDropEvent) -> None:
        dropped = extract_dropped_file(event, allow_anim=self.allow_anim)
        if dropped:
            self.set_custom_media(dropped)


# ---------------------------------------------------------------------------
# Main Window
# ---------------------------------------------------------------------------

class BackgroundManagerWindow(QMainWindow):
    def __init__(self) -> None:
        super().__init__()
        self.backend = find_backend_script()
        self.sys_info = self._query_system_status()
        self.main_media: Optional[str] = None
        self.worker: Optional[CommandWorker] = None

        self.setWindowTitle(f"Background & Splash Manager  v{APP_VERSION}")
        self.resize(1130, 710)
        self.setMinimumSize(980, 620)
        self._apply_stylesheet()
        self._build_ui()
        self._load_quick_gallery()
        self._refresh_apply_state()

    def _query_system_status(self) -> Dict[str, str]:
        info: Dict[str, str] = {}
        if not self.backend.is_file():
            return info
        try:
            res = subprocess.run(
                ["bash", str(self.backend), "--status"],
                capture_output=True,
                text=True,
                timeout=6,
            )
            for line in res.stdout.splitlines():
                if "=" in line:
                    k, v = line.split("=", 1)
                    info[k.strip()] = v.strip()
        except Exception:
            pass
        return info

    def _apply_stylesheet(self) -> None:
        self.setStyleSheet("""
            QMainWindow {
                background-color: #0b1017;
                color: #e6edf3;
            }
            QWidget#CentralRoot {
                background-color: #0b1017;
                color: #e6edf3;
                font-family: "Inter", "Noto Sans", "DejaVu Sans", sans-serif;
                font-size: 12px;
            }
            QLabel, QCheckBox, QRadioButton {
                background-color: transparent;
                color: #e2e8f0;
                font-family: "Inter", "Noto Sans", "DejaVu Sans", sans-serif;
            }
            QFrame#HeaderBar {
                background-color: #111824;
                border-bottom: 1px solid #1e293b;
            }
            QFrame#FooterBar {
                background-color: #111824;
                border-top: 1px solid #1e293b;
            }
            QLabel#AppTitle {
                font-size: 16px;
                font-weight: 700;
                color: #f8fafc;
            }
            QLabel#AppSub {
                font-size: 11px;
                color: #8b9bb4;
            }
            QLabel#EnvPill {
                background-color: #182233;
                border: 1px solid #263449;
                border-radius: 9px;
                padding: 3px 9px;
                color: #93c5fd;
                font-size: 11px;
                font-weight: 600;
            }
            QFrame#DropZone {
                background-color: #111824;
                border: 2px dashed #2a3a52;
                border-radius: 11px;
            }
            QFrame#DropZone[dragActive="true"] {
                background-color: #132536;
                border: 2px dashed #38bdf8;
            }
            QFrame#TargetCard {
                background-color: #111824;
                border: 1px solid #1f2b3d;
                border-radius: 10px;
            }
            QFrame#TargetCard[selected="true"] {
                background-color: #131e2c;
                border: 1px solid #14b8a6;
            }
            QLabel#BadgeUser {
                background-color: #0f2c29;
                color: #5eead4;
                border: 1px solid #1b4d46;
                border-radius: 7px;
                padding: 1px 7px;
                font-size: 10px;
                font-weight: 600;
            }
            QLabel#BadgeRoot {
                background-color: #2b1d14;
                color: #fdba74;
                border: 1px solid #543622;
                border-radius: 7px;
                padding: 1px 7px;
                font-size: 10px;
                font-weight: 600;
            }
            QLabel#CardThumb {
                background-color: #090d14;
                border: 1px solid #253348;
                border-radius: 5px;
                color: #475569;
                font-size: 10px;
            }
            QPushButton {
                background-color: #1a2434;
                color: #e2e8f0;
                border: 1px solid #2a3950;
                border-radius: 7px;
                padding: 6px 13px;
                font-size: 12px;
                font-weight: 600;
            }
            QPushButton:hover {
                background-color: #233046;
                border-color: #3b4f6e;
            }
            QPushButton:pressed {
                background-color: #151d2b;
            }
            QPushButton:disabled {
                background-color: #121822;
                color: #475569;
                border-color: #1b2433;
            }
            QPushButton#SmallBtn {
                padding: 3px 9px;
                font-size: 11px;
                border-radius: 5px;
            }
            QPushButton#TabBtn {
                background-color: transparent;
                color: #7c8ea8;
                border: none;
                border-bottom: 2px solid transparent;
                border-radius: 0px;
                padding: 4px 10px;
                font-size: 11px;
                font-weight: 700;
            }
            QPushButton#TabBtn:hover {
                color: #cbd5e1;
            }
            QPushButton#TabBtn:checked {
                color: #2dd4bf;
                border-bottom: 2px solid #2dd4bf;
            }
            QPushButton#PrimaryBtn {
                background-color: #0d9488;
                color: #ffffff;
                border: 1px solid #14b8a6;
                border-radius: 7px;
                padding: 8px 20px;
                font-size: 13px;
                font-weight: 700;
            }
            QPushButton#PrimaryBtn:hover {
                background-color: #14b8a6;
            }
            QPushButton#PrimaryBtn:disabled {
                background-color: #152728;
                color: #537170;
                border-color: #1d3536;
            }
            QRadioButton {
                font-size: 11px;
                color: #cbd5e1;
                spacing: 6px;
            }
            QRadioButton::indicator {
                width: 14px;
                height: 14px;
                border-radius: 7px;
                border: 1.5px solid #475569;
                background-color: #0d131d;
            }
            QRadioButton::indicator:checked {
                width: 14px;
                height: 14px;
                border-radius: 7px;
                border: 1.5px solid #2dd4bf;
                background-color: qradialgradient(
                    cx:0.5, cy:0.5, radius:0.5, fx:0.5, fy:0.5,
                    stop:0 #2dd4bf, stop:0.48 #2dd4bf, stop:0.55 #0d131d, stop:1 #0d131d
                );
            }
            QComboBox {
                background-color: #0d131d;
                color: #e2e8f0;
                border: 1px solid #2a3950;
                border-radius: 5px;
                padding: 3px 8px;
                font-size: 11px;
                min-height: 20px;
            }
            QComboBox:hover {
                border-color: #3b4f6e;
            }
            QComboBox:disabled {
                color: #475569;
                border-color: #1b2433;
            }
            QComboBox QAbstractItemView {
                background-color: #111824;
                color: #e2e8f0;
                border: 1px solid #2a3950;
                selection-background-color: #0d9488;
                selection-color: #ffffff;
            }
            QPlainTextEdit {
                background-color: #080c12;
                color: #cbd5e1;
                border: 1px solid #1e293b;
                border-radius: 8px;
                font-family: "Hack", "DejaVu Sans Mono", monospace;
                font-size: 11px;
                padding: 8px;
            }
            QProgressBar {
                background-color: #111824;
                border: 1px solid #222c3c;
                border-radius: 3px;
                height: 6px;
                text-align: center;
            }
            QProgressBar::chunk {
                background-color: #2dd4bf;
                border-radius: 2px;
            }
            QScrollArea {
                border: none;
                background: transparent;
            }
            QScrollBar:vertical {
                background: #0d131d;
                width: 8px;
                margin: 2px 0 2px 2px;
                border-radius: 4px;
            }
            QScrollBar::handle:vertical {
                background: #2b3a50;
                min-height: 28px;
                border-radius: 4px;
            }
            QScrollBar::handle:vertical:hover {
                background: #3d5270;
            }
            QScrollBar::add-line:vertical, QScrollBar::sub-line:vertical,
            QScrollBar::add-page:vertical, QScrollBar::sub-page:vertical {
                background: none;
                height: 0px;
            }
        """)

    def _build_ui(self) -> None:
        root = QWidget()
        root.setObjectName("CentralRoot")
        self.setCentralWidget(root)
        main_layout = QVBoxLayout(root)
        main_layout.setContentsMargins(0, 0, 0, 0)
        main_layout.setSpacing(0)

        # ---- Header Bar ----
        header = QFrame()
        header.setObjectName("HeaderBar")
        h_layout = QHBoxLayout(header)
        h_layout.setContentsMargins(18, 11, 18, 11)
        h_layout.setSpacing(12)

        title_col = QVBoxLayout()
        title_col.setSpacing(2)
        title = QLabel("Background & Splash Manager")
        title.setObjectName("AppTitle")
        sub = QLabel("Wallpaper, Login Screen, Lock Screen & Boot Splash Customizer")
        sub.setObjectName("AppSub")
        title_col.addWidget(title)
        title_col.addWidget(sub)
        h_layout.addLayout(title_col)
        h_layout.addStretch()

        distro = short_distro_name(self.sys_info.get("DISTRO", "Linux"))
        de = self.sys_info.get("DE", "unknown").upper()
        session = self.sys_info.get("SESSION", "").capitalize()
        dm = self.sys_info.get("DM", "unknown")
        greeter = self.sys_info.get("DM_GREETER", "")
        dm_short = f"{dm} · {greeter.replace('-greeter', '')}" if greeter else dm
        ply_theme = self.sys_info.get("PLYMOUTH_THEME", "none")

        pills = [
            distro,
            f"{de} {session}".strip() if session and session.lower() != "unknown" else de,
            f"DM: {dm_short}",
            f"Splash: {ply_theme}",
        ]
        for text in pills:
            pill = QLabel(text)
            pill.setObjectName("EnvPill")
            h_layout.addWidget(pill)

        main_layout.addWidget(header)

        # ---- Main Two-Column Content ----
        body = QWidget()
        body.setStyleSheet("background: transparent;")
        body_layout = QHBoxLayout(body)
        body_layout.setContentsMargins(16, 14, 16, 12)
        body_layout.setSpacing(16)

        # LEFT COLUMN: DropZone + Browse Buttons + [Quick Picks | Activity Log] Stacked Panel
        left_widget = QWidget()
        left_widget.setStyleSheet("background: transparent;")
        left_widget.setFixedWidth(400)
        left_col = QVBoxLayout(left_widget)
        left_col.setContentsMargins(0, 0, 0, 0)
        left_col.setSpacing(10)

        self.drop_zone = MainDropZone()
        self.drop_zone.file_selected.connect(self._on_main_media_selected)
        left_col.addWidget(self.drop_zone)

        btn_row = QHBoxLayout()
        btn_row.setSpacing(8)
        browse_btn = QPushButton("Browse File…")
        browse_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        browse_btn.clicked.connect(self._browse_main_file)
        sys_bg_btn = QPushButton("System Wallpapers…")
        sys_bg_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        sys_bg_btn.clicked.connect(self._browse_system_wallpapers)
        btn_row.addWidget(browse_btn)
        btn_row.addWidget(sys_bg_btn)
        left_col.addLayout(btn_row)

        # Tab bar switching between Quick Picks and Activity Log (takes ZERO height from Target Cards!)
        tab_bar = QHBoxLayout()
        tab_bar.setContentsMargins(0, 2, 0, 0)
        tab_bar.setSpacing(6)
        self.tab_gallery_btn = QPushButton("QUICK PICKS")
        self.tab_gallery_btn.setObjectName("TabBtn")
        self.tab_gallery_btn.setCheckable(True)
        self.tab_gallery_btn.setChecked(True)
        self.tab_gallery_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        self.tab_gallery_btn.clicked.connect(lambda: self._switch_left_tab(0))

        self.tab_log_btn = QPushButton("ACTIVITY LOG")
        self.tab_log_btn.setObjectName("TabBtn")
        self.tab_log_btn.setCheckable(True)
        self.tab_log_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        self.tab_log_btn.clicked.connect(lambda: self._switch_left_tab(1))

        tab_bar.addWidget(self.tab_gallery_btn)
        tab_bar.addWidget(self.tab_log_btn)
        tab_bar.addStretch()
        left_col.addLayout(tab_bar)

        self.left_stack = QStackedWidget()
        self.left_stack.setStyleSheet("background: transparent;")

        # Page 0: Quick Picks Gallery
        self.gallery_scroll = QScrollArea()
        self.gallery_scroll.setWidgetResizable(True)
        self.gallery_scroll.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self.gallery_scroll.setVerticalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAsNeeded)
        self.gallery_container = QWidget()
        self.gallery_container.setStyleSheet("background: transparent;")
        self.gallery_grid = QGridLayout(self.gallery_container)
        self.gallery_grid.setContentsMargins(0, 0, 4, 0)
        self.gallery_grid.setSpacing(7)
        self.gallery_scroll.setWidget(self.gallery_container)
        self.left_stack.addWidget(self.gallery_scroll)

        # Page 1: Activity Log (never crushes target cards!)
        self.log_box = QPlainTextEdit()
        self.log_box.setReadOnly(True)
        self.log_box.setPlaceholderText("Command output and apply logs will appear here when you apply or restore changes.")
        self.left_stack.addWidget(self.log_box)

        left_col.addWidget(self.left_stack, 1)
        body_layout.addWidget(left_widget)

        # RIGHT COLUMN: Target Header + Scroll-safe Container (0 scrollbars at default size, graceful on tiny screens!)
        right_outer = QWidget()
        right_outer.setStyleSheet("background: transparent;")
        right_outer_layout = QVBoxLayout(right_outer)
        right_outer_layout.setContentsMargins(0, 0, 0, 0)
        right_outer_layout.setSpacing(8)

        qsel_row = QHBoxLayout()
        qsel_row.setSpacing(6)
        qsel_lbl = QLabel("TARGETS TO UPDATE")
        qsel_lbl.setStyleSheet("color: #7c8ea8; font-size: 11px; font-weight: 700; letter-spacing: 0.4px;")
        qsel_row.addWidget(qsel_lbl)
        qsel_row.addStretch()

        sel_desktop_login = QPushButton("Desktop + Login + Lock")
        sel_desktop_login.setObjectName("SmallBtn")
        sel_desktop_login.setCursor(Qt.CursorShape.PointingHandCursor)
        sel_desktop_login.clicked.connect(lambda: self._set_target_preset(True, True, True, False))

        sel_all_btn = QPushButton("Select All 4")
        sel_all_btn.setObjectName("SmallBtn")
        sel_all_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        sel_all_btn.clicked.connect(lambda: self._set_target_preset(True, True, True, True))

        qsel_row.addWidget(sel_desktop_login)
        qsel_row.addWidget(sel_all_btn)
        right_outer_layout.addLayout(qsel_row)

        # Vertical-only scroll safety net (invisible unless window is shrunk smaller than the 4 cards)
        right_scroll = QScrollArea()
        right_scroll.setWidgetResizable(True)
        right_scroll.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        right_scroll.setVerticalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAsNeeded)

        right_cards_widget = QWidget()
        right_cards_widget.setStyleSheet("background: transparent;")
        right_col = QVBoxLayout(right_cards_widget)
        right_col.setContentsMargins(0, 0, 4, 0)
        right_col.setSpacing(9)

        # Card 1: Desktop Wallpaper
        self.card_wallpaper = TargetCard(
            key="wallpaper",
            title="Desktop Wallpaper",
            subtitle=f"Applies immediately to your {de} desktop session.",
            badge_text="Instant",
            badge_kind="user",
            allow_anim=False,
            default_checked=True,
        )
        wall_row = QHBoxLayout()
        wall_row.setSpacing(8)
        lbl_fill = QLabel("Fill Mode:")
        lbl_fill.setStyleSheet("color: #94a3b8; font-size: 11px;")
        self.wall_fill_combo = QComboBox()
        self.wall_fill_combo.addItems(["cover (Fill & Crop)", "contain (Fit)", "stretch"])
        self.wall_fill_combo.setFixedWidth(155)
        wall_row.addWidget(lbl_fill)
        wall_row.addWidget(self.wall_fill_combo)
        wall_row.addStretch()
        self.card_wallpaper.add_extra_row(wall_row)
        self.card_wallpaper.changed.connect(self._refresh_apply_state)
        right_col.addWidget(self.card_wallpaper)

        # Card 2: Welcome / Login Screen
        self.card_login = TargetCard(
            key="login",
            title="Welcome / Login Screen",
            subtitle=f"Detected {dm_short}. Copies image to system-readable folder automatically.",
            badge_text="Admin",
            badge_kind="root",
            allow_anim=False,
            default_checked=True,
        )
        login_row = QHBoxLayout()
        login_row.setSpacing(8)
        login_hint = QLabel("Backs up your existing greeter config before updating.")
        login_hint.setStyleSheet("color: #64748b; font-size: 11px;")
        restore_login_btn = QPushButton("Restore Default")
        restore_login_btn.setObjectName("SmallBtn")
        restore_login_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        restore_login_btn.clicked.connect(lambda: self._run_restore("login"))
        login_row.addWidget(login_hint)
        login_row.addStretch()
        login_row.addWidget(restore_login_btn)
        self.card_login.add_extra_row(login_row)
        self.card_login.changed.connect(self._refresh_apply_state)
        right_col.addWidget(self.card_login)

        # Card 3: Lock Screen
        self.card_lock = TargetCard(
            key="lock",
            title="Lock Screen",
            subtitle=f"Updates your {de} lock screen wallpaper immediately.",
            badge_text="Instant",
            badge_kind="user",
            allow_anim=False,
            default_checked=True,
        )
        self.card_lock.changed.connect(self._refresh_apply_state)
        right_col.addWidget(self.card_lock)

        # Card 4: Boot Splash Screen (Plymouth)
        ply_avail = self.sys_info.get("PLYMOUTH_AVAILABLE", "no") == "yes"
        self.card_splash = TargetCard(
            key="splash",
            title="Boot Splash Screen (Loading OS)",
            subtitle=(
                f"Plymouth active: {ply_theme}. Supports static images, GIFs, or short videos."
                if ply_avail
                else "Plymouth not detected. Install 'plymouth' and 'plymouth-themes'."
            ),
            badge_text="Admin · Initramfs",
            badge_kind="root",
            allow_anim=True,
            default_checked=False,
        )
        self.card_splash.setEnabled(ply_avail)
        self.card_splash.changed.connect(self._refresh_apply_state)

        mode_row = QHBoxLayout()
        mode_row.setSpacing(10)
        self.splash_mode_custom = QRadioButton("Custom Image / GIF / Video")
        self.splash_mode_custom.setChecked(True)
        self.splash_mode_theme = QRadioButton("Installed Theme:")
        self.splash_theme_combo = QComboBox()
        self.splash_theme_combo.setMinimumWidth(130)
        themes_raw = self.sys_info.get("PLYMOUTH_THEMES", "")
        themes = [t for t in themes_raw.split(",") if t]
        if themes:
            self.splash_theme_combo.addItems(themes)
            if ply_theme in themes:
                self.splash_theme_combo.setCurrentText(ply_theme)
        self.splash_theme_combo.setEnabled(False)
        self.splash_mode_custom.toggled.connect(self._on_splash_mode_changed)
        self.splash_mode_theme.toggled.connect(self._on_splash_mode_changed)

        mode_row.addWidget(self.splash_mode_custom)
        mode_row.addWidget(self.splash_mode_theme)
        mode_row.addWidget(self.splash_theme_combo, 1)
        self.card_splash.add_extra_row(mode_row)

        detail_row = QHBoxLayout()
        detail_row.setSpacing(7)
        lbl_fit = QLabel("Fit:")
        lbl_fit.setStyleSheet("color: #94a3b8; font-size: 11px;")
        self.splash_fit_combo = QComboBox()
        self.splash_fit_combo.addItems(["cover", "contain", "stretch"])
        self.splash_fit_combo.setFixedWidth(78)

        lbl_res = QLabel("Res:")
        lbl_res.setStyleSheet("color: #94a3b8; font-size: 11px;")
        self.splash_res_combo = QComboBox()
        detected_res = self.sys_info.get("RESOLUTION", "1920x1080")
        screen = QApplication.primaryScreen()
        if screen is not None:
            geo = screen.geometry()
            if geo.width() >= 1024 and geo.height() >= 600 and geo.width() != geo.height():
                detected_res = f"{geo.width()}x{geo.height()}"
        self.splash_res_combo.addItems(
            [f"Auto ({detected_res})", "1920x1080", "2560x1440", "3840x2160", "1366x768", "1280x720"]
        )
        self.splash_res_combo.setFixedWidth(130)

        self.splash_progress_chk = CrispCheckBox("Bar")
        self.splash_progress_chk.setToolTip("Show subtle loading progress bar on boot splash")
        self.splash_progress_chk.setChecked(True)
        chk_font = QFont()
        chk_font.setPointSize(9)
        self.splash_progress_chk.setFont(chk_font)

        preview_splash_btn = QPushButton("Preview")
        preview_splash_btn.setObjectName("SmallBtn")
        preview_splash_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        preview_splash_btn.clicked.connect(self._preview_splash)

        restore_splash_btn = QPushButton("Restore")
        restore_splash_btn.setObjectName("SmallBtn")
        restore_splash_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        restore_splash_btn.setToolTip("Restore previous Plymouth boot splash theme")
        restore_splash_btn.clicked.connect(lambda: self._run_restore("splash"))

        detail_row.addWidget(lbl_fit)
        detail_row.addWidget(self.splash_fit_combo)
        detail_row.addWidget(lbl_res)
        detail_row.addWidget(self.splash_res_combo)
        detail_row.addWidget(self.splash_progress_chk)
        detail_row.addStretch()
        detail_row.addWidget(preview_splash_btn)
        detail_row.addWidget(restore_splash_btn)
        self.card_splash.add_extra_row(detail_row)

        right_col.addWidget(self.card_splash)
        right_col.addStretch()

        right_scroll.setWidget(right_cards_widget)
        right_outer_layout.addWidget(right_scroll, 1)
        body_layout.addWidget(right_outer, 1)
        main_layout.addWidget(body, 1)

        # ---- Bottom Action Bar ----
        footer = QFrame()
        footer.setObjectName("FooterBar")
        f_layout = QHBoxLayout(footer)
        f_layout.setContentsMargins(18, 10, 18, 10)
        f_layout.setSpacing(10)

        self.status_label = QLabel("Drop an image or pick from Quick Picks to begin.")
        self.status_label.setStyleSheet("color: #94a3b8; font-size: 12px;")
        f_layout.addWidget(self.status_label, 1)

        self.progress_bar = QProgressBar()
        self.progress_bar.setFixedWidth(140)
        self.progress_bar.setRange(0, 0)
        self.progress_bar.setVisible(False)
        f_layout.addWidget(self.progress_bar)

        self.toggle_log_btn = QPushButton("Show Log")
        self.toggle_log_btn.setCheckable(True)
        self.toggle_log_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        self.toggle_log_btn.toggled.connect(self._toggle_log)
        f_layout.addWidget(self.toggle_log_btn)

        self.apply_btn = QPushButton("Apply Selected Changes")
        self.apply_btn.setObjectName("PrimaryBtn")
        self.apply_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        self.apply_btn.clicked.connect(self._apply_changes)
        f_layout.addWidget(self.apply_btn)

        main_layout.addWidget(footer)

    def _switch_left_tab(self, index: int) -> None:
        self.left_stack.setCurrentIndex(index)
        self.tab_gallery_btn.setChecked(index == 0)
        self.tab_log_btn.setChecked(index == 1)
        self.toggle_log_btn.blockSignals(True)
        self.toggle_log_btn.setChecked(index == 1)
        self.toggle_log_btn.setText("Show Picks" if index == 1 else "Show Log")
        self.toggle_log_btn.blockSignals(False)

    def _toggle_log(self, checked: bool) -> None:
        self._switch_left_tab(1 if checked else 0)

    def _load_quick_gallery(self) -> None:
        search_dirs = [
            Path("/usr/share/backgrounds"),
            Path("/usr/share/wallpapers"),
            Path.home() / "Pictures",
        ]
        found: List[Path] = []
        seen = set()
        for d in search_dirs:
            if not d.is_dir():
                continue
            try:
                for item in sorted(d.rglob("*")):
                    if len(found) >= 18:
                        break
                    if item.is_file() and item.suffix.lower() in {".jpg", ".jpeg", ".png", ".webp"}:
                        real = str(item.resolve())
                        if real not in seen and detect_magic_format(real) is not None:
                            seen.add(real)
                            found.append(item)
            except PermissionError:
                continue
            if len(found) >= 18:
                break

        if not found:
            empty = QLabel("No images found in /usr/share/backgrounds or ~/Pictures.")
            empty.setStyleSheet("color: #64748b; font-size: 11px;")
            self.gallery_grid.addWidget(empty, 0, 0)
            return

        cols = 3
        for idx, img_path in enumerate(found):
            btn = QPushButton()
            btn.setCursor(Qt.CursorShape.PointingHandCursor)
            btn.setFixedSize(120, 72)
            btn.setToolTip(f"{img_path.name}\n{img_path}")
            pm, _ = load_preview_pixmap(str(img_path), QSize(114, 66), crop_fill=True)
            if not pm.isNull():
                btn.setIcon(QIcon(pm))
                btn.setIconSize(QSize(114, 66))
            else:
                btn.setText(img_path.stem[:12])
            btn.setStyleSheet(
                "QPushButton { background: #111824; border: 1px solid #243247; border-radius: 6px; padding: 2px; }"
                "QPushButton:hover { border: 1.5px solid #2dd4bf; }"
            )
            btn.clicked.connect(lambda checked=False, p=str(img_path): self._select_from_gallery(p))
            self.gallery_grid.addWidget(btn, idx // cols, idx % cols)

    def _select_from_gallery(self, path: str) -> None:
        self.drop_zone.set_media(path)
        self._on_main_media_selected(path)

    def _browse_main_file(self) -> None:
        start_dir = str(Path.home() / "Pictures")
        if not os.path.isdir(start_dir):
            start_dir = str(Path.home())
        file_path, _ = QFileDialog.getOpenFileName(
            self, "Select Wallpaper / Login / Splash Media", start_dir, SPLASH_FILTER
        )
        if file_path:
            self.drop_zone.set_media(file_path)
            self._on_main_media_selected(file_path)

    def _browse_system_wallpapers(self) -> None:
        start_dir = "/usr/share/backgrounds" if os.path.isdir("/usr/share/backgrounds") else "/usr/share/wallpapers"
        file_path, _ = QFileDialog.getOpenFileName(
            self, "Select System Wallpaper", start_dir, IMAGE_FILTER
        )
        if file_path:
            self.drop_zone.set_media(file_path)
            self._on_main_media_selected(file_path)

    def _on_main_media_selected(self, path: str) -> None:
        self.main_media = path
        for card in (self.card_wallpaper, self.card_login, self.card_lock, self.card_splash):
            card.set_main_media(path)
        if Path(path).suffix.lower() in ANIM_EXTS and self.card_splash.isEnabled():
            self.card_splash.checkbox.setChecked(True)
            self.splash_mode_custom.setChecked(True)
        self._refresh_apply_state()

    def _set_target_preset(self, wall: bool, login: bool, lock: bool, splash: bool) -> None:
        self.card_wallpaper.checkbox.setChecked(wall)
        self.card_login.checkbox.setChecked(login)
        self.card_lock.checkbox.setChecked(lock)
        if self.card_splash.isEnabled():
            self.card_splash.checkbox.setChecked(splash)
        self._refresh_apply_state()

    def _on_splash_mode_changed(self) -> None:
        use_theme = self.splash_mode_theme.isChecked()
        self.splash_theme_combo.setEnabled(use_theme)
        self.splash_fit_combo.setEnabled(not use_theme)
        self.splash_res_combo.setEnabled(not use_theme)
        self.splash_progress_chk.setEnabled(not use_theme)
        self._refresh_apply_state()

    def _refresh_apply_state(self) -> None:
        if self.worker and self.worker.isRunning():
            self.apply_btn.setEnabled(False)
            return

        ready_targets: List[str] = []
        missing_targets: List[str] = []

        if self.card_wallpaper.checkbox.isChecked():
            if self.card_wallpaper.effective_media():
                ready_targets.append("Wallpaper")
            else:
                missing_targets.append("Wallpaper")

        if self.card_login.checkbox.isChecked():
            if self.card_login.effective_media():
                ready_targets.append("Login")
            else:
                missing_targets.append("Login")

        if self.card_lock.checkbox.isChecked():
            if self.card_lock.effective_media():
                ready_targets.append("Lock")
            else:
                missing_targets.append("Lock")

        if self.card_splash.isEnabled() and self.card_splash.checkbox.isChecked():
            if self.splash_mode_theme.isChecked():
                if self.splash_theme_combo.currentText():
                    ready_targets.append(f"Splash ({self.splash_theme_combo.currentText()})")
            else:
                if self.card_splash.effective_media():
                    ready_targets.append("Boot Splash")
                else:
                    missing_targets.append("Boot Splash")

        if ready_targets and not missing_targets:
            self.apply_btn.setEnabled(True)
            self.status_label.setText(f"Ready to update: {', '.join(ready_targets)}")
            self.status_label.setStyleSheet("color: #5eead4; font-size: 12px; font-weight: 500;")
        elif missing_targets:
            self.apply_btn.setEnabled(False)
            self.status_label.setText(f"Select an image for: {', '.join(missing_targets)}")
            self.status_label.setStyleSheet("color: #fbbf24; font-size: 12px;")
        else:
            self.apply_btn.setEnabled(False)
            self.status_label.setText("Select at least one target and an image.")
            self.status_label.setStyleSheet("color: #94a3b8; font-size: 12px;")

    def _preview_splash(self) -> None:
        if self.splash_mode_theme.isChecked():
            QMessageBox.information(
                self,
                "Installed Plymouth Theme",
                f"Selected built-in Plymouth theme: '{self.splash_theme_combo.currentText()}'.\n"
                "Apply it and reboot to see it live.",
            )
            return
        media = self.card_splash.effective_media()
        if not media:
            QMessageBox.warning(self, "No Splash Media", "Drop or select an image/GIF/video first.")
            return
        dlg = SplashPreviewDialog(
            media,
            self.splash_fit_combo.currentText(),
            self.splash_progress_chk.isChecked(),
            self,
        )
        dlg.exec()

    def _start_worker(self, commands: List[Tuple[str, List[str], bool]]) -> None:
        self.log_box.clear()
        self._switch_left_tab(1)
        self.progress_bar.setVisible(True)
        self.apply_btn.setEnabled(False)
        self.status_label.setText("Applying changes… (you may be prompted for your admin password)")
        self.status_label.setStyleSheet("color: #38bdf8; font-size: 12px;")

        self.worker = CommandWorker(commands, self)
        self.worker.log_line.connect(self.log_box.appendPlainText)
        self.worker.finished_run.connect(self._on_worker_finished)
        self.worker.start()

    def _on_worker_finished(self, ok: bool, message: str) -> None:
        self.progress_bar.setVisible(False)
        self.sys_info = self._query_system_status()
        self._refresh_apply_state()

        if ok:
            self.status_label.setText(message)
            self.status_label.setStyleSheet("color: #4ade80; font-size: 12px; font-weight: 600;")
            QMessageBox.information(self, "Done", message)
        else:
            self.status_label.setText(message)
            self.status_label.setStyleSheet("color: #f87171; font-size: 12px; font-weight: 600;")
            QMessageBox.warning(self, "Could Not Complete", message)

    def _apply_changes(self) -> None:
        if not self.backend.is_file():
            QMessageBox.critical(self, "Missing Backend", f"Backend script not found:\n{self.backend}")
            return

        commands: List[Tuple[str, List[str], bool]] = []

        # 1) Root commands batched into ONE pkexec call (Login + Boot Splash)
        sys_args: List[str] = ["bash", str(self.backend), "--internal-apply-system"]
        has_sys = False
        sys_labels: List[str] = []

        if self.card_login.checkbox.isChecked():
            login_img = self.card_login.effective_media()
            if login_img:
                sys_args.extend(["--login", login_img])
                has_sys = True
                sys_labels.append("Login Screen")

        if self.card_splash.isEnabled() and self.card_splash.checkbox.isChecked():
            if self.splash_mode_theme.isChecked():
                theme_name = self.splash_theme_combo.currentText()
                if theme_name:
                    sys_args.extend(["--splash-theme", theme_name])
                    has_sys = True
                    sys_labels.append(f"Boot Splash ({theme_name})")
            else:
                splash_media = self.card_splash.effective_media()
                if splash_media:
                    res_text = self.splash_res_combo.currentText()
                    res_val = res_text[6:-1] if res_text.startswith("Auto (") else res_text
                    sys_args.extend([
                        "--splash", splash_media,
                        "--splash-fit", self.splash_fit_combo.currentText(),
                        "--splash-res", res_val,
                        "--splash-progress", "1" if self.splash_progress_chk.isChecked() else "0",
                    ])
                    has_sys = True
                    sys_labels.append("Boot Splash")

        if has_sys:
            commands.append((f"Updating {' & '.join(sys_labels)} (admin)", sys_args, True))

        # 2) User-space commands (Wallpaper + Lock Screen — no root needed)
        fill_mode = self.wall_fill_combo.currentText().split(" ")[0]
        user_args: List[str] = ["bash", str(self.backend), "--fill-mode", fill_mode]
        has_user = False
        user_labels: List[str] = []

        if self.card_wallpaper.checkbox.isChecked():
            wall_img = self.card_wallpaper.effective_media()
            if wall_img:
                user_args.extend(["--wallpaper", wall_img])
                has_user = True
                user_labels.append("Desktop Wallpaper")

        if self.card_lock.checkbox.isChecked():
            lock_img = self.card_lock.effective_media()
            if lock_img:
                user_args.extend(["--lock", lock_img])
                has_user = True
                user_labels.append("Lock Screen")

        if has_user:
            commands.append((f"Updating {' & '.join(user_labels)}", user_args, False))

        if commands:
            self._start_worker(commands)

    def _run_restore(self, target: str) -> None:
        reply = QMessageBox.question(
            self,
            f"Restore Default ({target.title()})",
            f"Restore the original {target} configuration?"
            + ("\n\nThis will rebuild initramfs and may take 10–30 seconds." if target == "splash" else ""),
            QMessageBox.StandardButton.Yes | QMessageBox.StandardButton.No,
        )
        if reply != QMessageBox.StandardButton.Yes:
            return
        commands = [
            (
                f"Restoring default {target}",
                ["bash", str(self.backend), "--internal-restore", target],
                True,
            )
        ]
        self._start_worker(commands)


def main() -> int:
    qInstallMessageHandler(_qt_message_filter)
    app = QApplication(sys.argv)
    app.setApplicationName("Background & Splash Manager")
    app.setDesktopFileName("set-login-bg-gui")
    win = BackgroundManagerWindow()
    win.show()
    return app.exec()


if __name__ == "__main__":
    sys.exit(main())
