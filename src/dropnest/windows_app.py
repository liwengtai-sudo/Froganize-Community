"""Windows beta launcher. Local files only; no AI/login/network requests."""

from __future__ import annotations

import argparse
import ctypes
import json
import os
import subprocess
import sys
import tempfile
import uuid
from pathlib import Path

from dropnest.desktop_app import DesktopApplication
from dropnest.exceptions import DropNestError
from dropnest.models import OperationStatus
from dropnest.platform_safety import is_link_like
from dropnest.workspace import initialize_workspace

VERSION = "0.3.1-beta.1"
DESKTOP_FOLDER_ID = "B4BFCC3A-DB2C-424C-B029-7FE99A87C641"
LOCAL_APPDATA_FOLDER_ID = "F1B32785-6FBA-4FCF-9D55-7B8E7F157091"
DEMO_MARKER = ".froganize-synthetic-demo-v1"


def configure_fonts(qt) -> None:
    """Use the native Windows UI font."""
    from PySide6.QtGui import QFont
    from PySide6.QtCore import QLocale
    QLocale.setDefault(QLocale("en_US"))
    qt.setFont(QFont("Segoe UI", 10))


def known_folder(folder_id: str) -> Path:
    """Use Shell's Unicode Known Folders API, including redirected Desktops."""
    from ctypes import wintypes

    class GUID(ctypes.Structure):
        _fields_ = [("bytes", ctypes.c_ubyte * 16)]

    guid = GUID((ctypes.c_ubyte * 16).from_buffer_copy(uuid.UUID(folder_id).bytes_le))
    shell = ctypes.WinDLL("shell32", use_last_error=True)
    ole = ctypes.WinDLL("ole32", use_last_error=True)
    shell.SHGetKnownFolderPath.argtypes = [ctypes.POINTER(GUID), wintypes.DWORD,
                                          wintypes.HANDLE, ctypes.POINTER(ctypes.c_void_p)]
    shell.SHGetKnownFolderPath.restype = ctypes.c_long
    ole.CoTaskMemFree.argtypes = [ctypes.c_void_p]
    pointer = ctypes.c_void_p()
    result = shell.SHGetKnownFolderPath(ctypes.byref(guid), 0, None, ctypes.byref(pointer))
    if result != 0:
        raise OSError(f"Windows could not locate the system folder (0x{result & 0xffffffff:08x})")
    try:
        return Path(ctypes.wstring_at(pointer))
    finally:
        ole.CoTaskMemFree(pointer)


def open_folder(path: Path) -> None:
    os.startfile(str(path))  # type: ignore[attr-defined]  # Native Windows API, no shell text.


def reveal_item(path: Path) -> None:
    executable = Path(os.environ.get("SystemRoot", r"C:\Windows")) / "explorer.exe"
    subprocess.Popen([str(executable), f"/select,{path}"], close_fds=True)


def unavailable_trash(_path: Path) -> None:
    # No permanent-delete fallback. This beta tests move/undo, not cleanup.
    raise OSError("Cleanup is unavailable on Windows. Review items in File Explorer.")


def create_demo(root: Path) -> tuple[Path, Path]:
    """Create synthetic fixtures once; never reset existing demo/user files."""
    if is_link_like(root):
        raise ValueError("The demo folder cannot be a link, junction, or cloud placeholder.")
    marker = root / DEMO_MARKER
    if root.exists():
        if not marker.is_file() or is_link_like(marker):
            raise ValueError("The existing demo folder could not be verified. No files were changed.")
        return root / "Desktop", root / "Workspace"
    root.mkdir(parents=True)
    desktop = root / "Desktop"
    desktop.mkdir()
    files = {
        "Meeting notes.txt": "Fictional meeting notes for the demo.\n",
        "Screenshot naming guide.txt": "Screenshot AI is not available in the Windows beta.\n",
        "Project materials/Client document.txt": "Synthetic fixture for moving and undoing a whole folder.\n",
        "Desktop shortcut.lnk": "Synthetic shortcut; not executable.\n",
        "desktop.ini": "; Synthetic Windows metadata fixture\n",
    }
    for name, content in files.items():
        path = desktop / name
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("x", encoding="utf-8") as handle:
            handle.write(content)
        os.utime(path, (1577880000, 1577880000))
    os.utime(desktop / "Project materials", (1577880000, 1577880000))
    workspace = initialize_workspace(root / "Workspace").workspace.root
    marker.write_text("synthetic-only-v1\n", encoding="utf-8")
    return desktop, workspace


def create_application(desktop: Path, workspace: Path) -> DesktopApplication:
    if str(desktop).startswith("\\\\") or str(workspace).startswith("\\\\"):
        raise ValueError("The Windows beta supports local drives only, not network shares.")
    initialized = initialize_workspace(workspace).workspace
    if desktop.stat().st_dev != initialized.root.stat().st_dev:
        raise ValueError("Desktop and workspace must be on the same drive. No cross-drive copies or deletions are performed.")
    return DesktopApplication.create(
        initialized.root, desktop_path=desktop, opener=open_folder,
        revealer=reveal_item, trasher=unavailable_trash,
    )


def self_test() -> dict[str, object]:
    """Exercise the packaged core with temp files, never the user's Desktop."""
    with tempfile.TemporaryDirectory(prefix="Froganize-test-") as temporary:
        desktop, workspace = create_demo(Path(temporary) / "Sample workspace")
        app = create_application(desktop, workspace)
        original = (desktop / "Meeting notes.txt").read_bytes()
        result = app.collect_all()
        moved = [entry for entry in result.results if entry.status is OperationStatus.MOVED]
        expected = 3 if sys.platform == "win32" else 5
        assert len(moved) == expected, result
        assert all(entry.status is not OperationStatus.FAILED for entry in result.results)
        assert len(app.history_calendar().batches) == 1
        # Occupy a restore name: the existing file MUST survive unchanged.
        (desktop / "Meeting notes.txt").write_text("new file: must not be replaced", encoding="utf-8")
        conflict = app.undo()
        assert conflict.count(OperationStatus.FAILED) == 1, conflict
        assert (desktop / "Meeting notes.txt").read_text(encoding="utf-8") == "new file: must not be replaced"
        (desktop / "Meeting notes.txt").unlink()  # Synthetic fixture only.
        retried = app.undo()
        assert retried.count(OperationStatus.RESTORED) == 1, retried
        assert (desktop / "Meeting notes.txt").read_bytes() == original
        assert (desktop / "Project materials/Client document.txt").is_file()
        assert app.undo().count(OperationStatus.RESTORED) == 0
        if sys.platform == "win32":
            assert (desktop / "Desktop shortcut.lnk").exists()
            assert (desktop / "desktop.ini").exists()
        return {"ok": True, "version": VERSION, "synthetic_only": True,
                "checks": ["unicode_paths", "whole_folder_move", "calendar_history",
                           "no_overwrite_on_undo", "retry_undo", "repeat_undo_safe"],
                "moved": len(moved), "ai_available": False}


def gui_smoke(output: Path) -> int:
    """Render the installed executable against synthetic fixtures, then exit."""
    from PySide6.QtCore import QTimer
    from PySide6.QtWidgets import QApplication
    from dropnest.gui import FroganizeWindow

    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="Froganize-gui-") as temporary:
        desktop, workspace = create_demo(Path(temporary) / "demo")
        qt = QApplication.instance() or QApplication(["Froganize"])
        configure_fonts(qt)
        environment = dict(os.environ, FROGANIZE_STATE_DIR=str(Path(temporary) / "state"),
                           FROGANIZE_WINDOWS_DEMO="1")
        window = FroganizeWindow(create_application(desktop, workspace),
                                  auto_assess=True, environment=environment)
        window.show()
        errors: list[str] = []

        attempts = 0

        def capture() -> None:
            nonlocal attempts
            attempts += 1
            if window._busy or window._assessment is None:
                if attempts < 50:
                    QTimer.singleShot(200, capture)
                    return
                errors.append("Desktop assessment did not finish")
                window.close()
                qt.quit()
                return
            try:
                assert window.collect_button.isEnabled()
                if sys.platform == "win32":
                    from PySide6.QtGui import QRawFont
                    raw = QRawFont.fromFont(window.summary.font())
                    assert raw.isValid() and all(raw.supportsCharacter(ord(char)) for char in "Desk0123")
                assert window.grab().save(str(output / "windows-desktop.png"))
                window.pages.setCurrentIndex(1)
                qt.processEvents()
                assert window.grab().save(str(output / "windows-calendar.png"))
                window.pages.setCurrentIndex(2)
                qt.processEvents()
                assert window.grab().save(str(output / "windows-ai-unavailable.png"))
                assert window.intelligence_nav.isHidden()
                assert not window.intelligence_enabled.isEnabled()
            except Exception as exc:
                errors.append(f"{type(exc).__name__}: {exc}")
            finally:
                window.close()
                qt.quit()

        QTimer.singleShot(900, capture)
        qt.exec()
        if errors:
            raise RuntimeError("; ".join(errors))
    return 0


def run_application(*, demo: bool = False) -> int:
    from PySide6.QtWidgets import QApplication, QMessageBox
    from dropnest.gui import run_gui

    qt = QApplication.instance() or QApplication(["Froganize"])
    configure_fonts(qt)
    state = known_folder(LOCAL_APPDATA_FOLDER_ID) / "FroganizeBeta"
    if not demo:
        chooser = QMessageBox()
        chooser.setWindowTitle("Froganize · Windows beta")
        chooser.setText("Try the sample files or organize your desktop?")
        chooser.setInformativeText("Start with the sample files. Organization, the calendar, and undo run locally. Screenshot AI is unavailable on Windows.")
        demo_button = chooser.addButton("Try sample files", QMessageBox.AcceptRole)
        real_button = chooser.addButton("Use my desktop", QMessageBox.ActionRole)
        chooser.addButton("Cancel", QMessageBox.RejectRole)
        chooser.setDefaultButton(demo_button)
        chooser.exec()
        selected = chooser.clickedButton()
        if selected is not demo_button and selected is not real_button:
            return 0
        demo = selected is demo_button
    if demo:
        desktop, workspace = create_demo(state / "Demo-v1")
    else:
        desktop = known_folder(DESKTOP_FOLDER_ID)
        workspace = desktop.parent / "FroganizeWorkspace"
        if is_link_like(desktop):
            raise ValueError("This desktop is a junction or cloud placeholder. Please use demo mode.")
        answer = QMessageBox.question(
            None, "Confirm desktop and workspace",
            f"Source: {desktop}\nWorkspace: {workspace}\n\nFiles move only when you choose Tidy desktop. Back up important files first.",
            QMessageBox.Ok | QMessageBox.Cancel, QMessageBox.Cancel,
        )
        if answer != QMessageBox.Ok:
            return 0
    application = create_application(desktop, workspace)
    environment = dict(os.environ, FROGANIZE_STATE_DIR=str(state),
                       FROGANIZE_START_PANEL="1", FROGANIZE_WINDOWS_DEMO="1" if demo else "0")
    run_gui(application, argv=["Froganize"], environment=environment)
    return qt.exec()


def main() -> int:
    parser = argparse.ArgumentParser(description="Froganize Windows beta")
    parser.add_argument("--demo", action="store_true")
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--report", type=Path)
    parser.add_argument("--gui-smoke", type=Path)
    args = parser.parse_args()
    try:
        if args.self_test:
            result = self_test()
            if args.report:
                args.report.parent.mkdir(parents=True, exist_ok=True)
                args.report.write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding="utf-8")
            return 0
        if args.gui_smoke:
            return gui_smoke(args.gui_smoke)
        if sys.platform != "win32":
            raise RuntimeError("This launcher is for Windows only.")
        return run_application(demo=args.demo)
    except (DropNestError, OSError, RuntimeError, ValueError, AssertionError) as exc:
        if args.self_test or args.gui_smoke:
            if args.gui_smoke:
                import traceback
                args.gui_smoke.mkdir(parents=True, exist_ok=True)
                (args.gui_smoke / "gui-smoke-error.txt").write_text(traceback.format_exc(), encoding="utf-8")
            if args.report:
                args.report.write_text(json.dumps({"ok": False, "error": str(exc)}, ensure_ascii=False), encoding="utf-8")
        else:
            from PySide6.QtWidgets import QApplication, QMessageBox
            qt = QApplication.instance() or QApplication(["Froganize"])
            QMessageBox.critical(None, "Froganize could not start", str(exc))
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
