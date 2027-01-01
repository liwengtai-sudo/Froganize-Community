# -*- mode: python ; coding: utf-8 -*-
"""Console helper in a proper nested bundle; no onefile extraction at runtime."""
import os
from pathlib import Path

PROJECT_ROOT = Path(SPECPATH).parent
CODESIGN_IDENTITY = os.environ.get("FROGANIZE_CODESIGN_IDENTITY") or None
VERSION = os.environ.get("FROGANIZE_UNIFIED_VERSION", "0.3.0")

a = Analysis(
    [str(PROJECT_ROOT / "scripts/froganize_fileops_entry.py")],
    pathex=[str(PROJECT_ROOT / "src")], binaries=[], datas=[], hiddenimports=[],
    hookspath=[], hooksconfig={},
    runtime_hooks=[str(PROJECT_ROOT / "packaging/runtime_collections_abc.py")],
    excludes=[], noarchive=False, optimize=0,
)
pyz = PYZ(a.pure)
exe = EXE(
    pyz, a.scripts, [], exclude_binaries=True, name="FroganizeFileOps",
    debug=False, bootloader_ignore_signals=False, strip=False, upx=False,
    console=True, disable_windowed_traceback=False, argv_emulation=False,
    target_arch=None, codesign_identity=CODESIGN_IDENTITY, entitlements_file=None,
)
coll = COLLECT(exe, a.binaries, a.datas, strip=False, upx=False, name="FroganizeFileOps")
app = BUNDLE(
    coll, name="FroganizeFileOps.app", bundle_identifier="app.froganize.Froganize.FileOps",
    version=VERSION,
    info_plist={
        "CFBundleDevelopmentRegion": "en",
        "CFBundleLocalizations": ["en"],
        "CFBundleDisplayName": "Froganize File Operations",
        "LSBackgroundOnly": True,
        "LSMinimumSystemVersion": "15.0",
    },
)
