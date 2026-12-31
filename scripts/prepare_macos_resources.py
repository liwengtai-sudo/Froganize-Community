"""Collect exact-version dependency license texts for the Mac candidate.

This downloads public upstream license texts only, never credentials or models.
Generated resources are copied into the app BEFORE its temporary signing step.
"""
from __future__ import annotations

import argparse
import hashlib
import importlib.metadata
import json
import shutil
import ssl
import sys
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def verified_ssl_context() -> ssl.SSLContext:
    # python.org's macOS Python may not have its optional system CA symlink
    # installed. Use a trusted CA bundle when available, never disable TLS.
    try:
        import certifi
    except ImportError:
        return ssl.create_default_context()
    return ssl.create_default_context(cafile=certifi.where())


def download(url: str, target: Path, *, limit: int = 300_000) -> None:
    if target.is_file() and 0 < target.stat().st_size < limit:
        return
    request = urllib.request.Request(url, headers={"User-Agent": "Froganize-release-preflight"})
    with urllib.request.urlopen(request, timeout=30, context=verified_ssl_context()) as response:
        data = response.read(limit + 1)
    if not data or len(data) > limit:
        raise RuntimeError("Upstream license response is empty or oversized")
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(data)


def copy_license_cache(cache: Path, output: Path, versions: dict[str, str]) -> None:
    """Reuse exact-version public license texts, never stale candidate metadata."""
    if cache.is_symlink() or not cache.is_dir():
        raise ValueError("License cache must be a real resource directory")
    manifest = cache / "dependency-versions.json"
    if manifest.is_symlink() or json.loads(manifest.read_text()) != versions:
        raise ValueError("License cache dependency versions do not match this build")
    source = cache / "licenses"
    if source.is_symlink() or not source.is_dir():
        raise ValueError("License cache is missing its real licenses directory")
    paths = sorted(source.rglob("*"))
    if len(paths) > 500:
        raise ValueError("Unexpectedly large license cache")
    inventory = []
    for path in paths:
        if path.is_symlink() or not (path.is_dir() or path.is_file()):
            raise ValueError("License cache contains an unsafe entry")
        if not path.is_file():
            continue
        if not 0 < path.stat().st_size <= 1_000_000:
            raise ValueError("License cache contains an empty or oversized file")
        relative = path.relative_to(source)
        target = output / "licenses" / relative
        if target.exists() or target.is_symlink():
            raise ValueError("Refusing to replace an existing cached license")
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(path, target)
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        if hashlib.sha256(target.read_bytes()).hexdigest() != digest:
            raise RuntimeError("License cache changed during copying")
        inventory.append({"path": relative.as_posix(), "sha256": digest})
    if not inventory:
        raise ValueError("License cache is empty")
    (output / "license-cache-manifest.json").write_text(json.dumps({
        "exact_dependency_versions": versions, "files": inventory,
        "purpose": "Public license texts only; no candidate status, credentials or application state copied",
    }, indent=2) + "\n")


def prepare_resources(output: Path, *, source_root: Path = ROOT, license_cache: Path | None = None) -> dict[str, str]:
    output.mkdir(parents=True, exist_ok=True)
    for name in ("LICENSE", "THIRD_PARTY_NOTICES.md"):
        shutil.copy2(source_root / name, output / name)
    shutil.copy2(source_root / "README.md", output / "README.md")
    versions = {name: importlib.metadata.version(name) for name in
                ("PySide6-Essentials", "shiboken6", "PyInstaller", "Pillow")}
    versions["Python"] = ".".join(map(str, sys.version_info[:3]))
    if license_cache is not None:
        copy_license_cache(license_cache, output, versions)
    licenses = output / "licenses"
    qt_version = versions["PySide6-Essentials"]
    for repository in ("pyside/pyside-setup", "qt/qtbase", "qt/qtsvg"):
        listing = licenses / repository.replace("/", "-") / "upstream-list.json"
        download(f"https://api.github.com/repos/{repository}/contents/LICENSES?ref=v{qt_version}", listing)
        entries = json.loads(listing.read_text(encoding="utf-8"))
        for entry in entries:
            if entry["type"] != "file" or not entry["name"].endswith(".txt"):
                continue
            url = entry["download_url"]
            if not url.startswith(f"https://raw.githubusercontent.com/{repository}/"):
                raise RuntimeError("Unexpected upstream license URL")
            download(url, listing.parent / entry["name"])
    for name in ("PyInstaller", "Pillow"):
        distribution = importlib.metadata.distribution(name)
        found = False
        for relative in distribution.files or ():
            if ".." in relative.parts:
                continue
            if not any("license" in part.lower() or "copying" in part.lower() for part in relative.parts):
                continue
            source = Path(distribution.locate_file(relative))
            if source.is_file():
                target = licenses / name / relative
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(source, target)
                found = True
        if not found:
            raise RuntimeError(f"Missing license text for {name}")
    download(f"https://raw.githubusercontent.com/python/cpython/v{versions['Python']}/LICENSE",
             licenses / "Python-LICENSE.txt")
    (output / "dependency-versions.json").write_text(json.dumps(versions, indent=2) + "\n", encoding="utf-8")
    (licenses / "QT-LGPL-NOTICE.txt").write_text(
        "This application dynamically links to unmodified Qt/PySide6 libraries under LGPL v3.\n"
        "Compatible replacement libraries may be used. Reverse engineering for debugging\n"
        "modifications to these libraries is permitted. Full license texts are included.\n"
        "Corresponding upstream release source:\n" +
        "\n".join(f"https://github.com/{repo}/archive/refs/tags/v{qt_version}.tar.gz"
                  for repo in ("pyside/pyside-setup", "qt/qtbase", "qt/qtsvg")) + "\n",
        encoding="utf-8")
    return versions


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    print(json.dumps(prepare_resources(args.output), indent=2))
