"""Community interfaces remain English without changing the user's filenames."""

from datetime import date
from pathlib import Path
import plistlib
import re

import pytest


ROOT = Path(__file__).resolve().parents[1]


def test_agent_declares_english_and_local_dashboard_uses_english():
    info = plistlib.loads((ROOT / "swift/ScreenshotIntelligence/Packaging/Info.plist").read_bytes())
    assert info["CFBundleDevelopmentRegion"] == "en"
    assert info["CFBundleLocalizations"] == ["en"]
    html = (ROOT / "src/dropnest/web_assets/index.html").read_text(encoding="utf-8")
    assert '<html lang="en-US">' in html and "Desktop organizer" in html


def test_three_native_panels_use_english_under_a_non_english_locale(tmp_path, monkeypatch):
    monkeypatch.setenv("QT_QPA_PLATFORM", "offscreen")
    pytest.importorskip("PySide6.QtWidgets")
    from PySide6.QtCore import QLocale
    from PySide6.QtWidgets import QApplication, QLabel
    from dropnest.desktop_app import DesktopApplication
    from dropnest.gui import FroganizeWindow
    from dropnest.intelligence_history import IntelligencePaths
    from dropnest.workspace import initialize_workspace

    app = QApplication.instance() or QApplication([])
    old_locale = QLocale()
    QLocale.setDefault(QLocale("zh_CN"))
    try:
        desktop = tmp_path / "Desktop"
        desktop.mkdir()
        backend = DesktopApplication.create(initialize_workspace(tmp_path / "Workspace").workspace.root,
                                            desktop_path=desktop)
        window = FroganizeWindow(backend, auto_assess=False, environment={},
                                 intelligence_paths=IntelligencePaths.from_root(tmp_path / "Agent"))
        try:
            window._history_month = date(2026, 11, 1)
            window._selected_history_day = date(2026, 11, 7)
            window._render_history_calendar()
            window._render_history_detail()
            labels = {w.text() for w in window.findChildren(QLabel)}
            assert {"A little order for your desktop", "Activity calendar", "Screenshot naming",
                    "November 2026", "November 7, 2026"} <= labels
            assert not any(re.search(r"[\u3400-\u9fff]", text) for text in labels)
        finally:
            window.close()
    finally:
        QLocale.setDefault(old_locale)
