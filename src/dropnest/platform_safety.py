"""Conservative Windows filesystem and process adapters; no GUI dependencies."""

from __future__ import annotations

import ctypes
import os
import sys
from pathlib import Path

IS_WINDOWS = sys.platform == "win32"
REPARSE_POINT = 0x400
UNAVAILABLE_ATTRIBUTES = 0x1000 | 0x40000 | 0x400000


def is_link_like(path: Path) -> bool:
    """Also reject Windows junctions/cloud reparse points and redirected parents.

    Do not resolve first: resolving a junction would erase the evidence that a
    caller supplied a redirected path. macOS retains its existing link policy.
    """
    if path.is_symlink():
        return True
    if not IS_WINDOWS:
        return False
    for candidate in (path, *path.parents):
        try:
            metadata = candidate.lstat()
        except FileNotFoundError:
            continue
        if getattr(metadata, "st_file_attributes", 0) & REPARSE_POINT:
            return True
    return False


def windows_process_is_running(pid: int) -> bool:
    """Query a process without os.kill(pid, 0), which is destructive on Windows."""
    from ctypes import wintypes

    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
    kernel.OpenProcess.restype = wintypes.HANDLE
    kernel.GetExitCodeProcess.argtypes = [wintypes.HANDLE, ctypes.POINTER(wintypes.DWORD)]
    kernel.GetExitCodeProcess.restype = wintypes.BOOL
    kernel.CloseHandle.argtypes = [wintypes.HANDLE]
    kernel.CloseHandle.restype = wintypes.BOOL
    handle = kernel.OpenProcess(0x1000, False, pid)
    if not handle:
        # Access denied means another process may own the lock. Fail closed.
        error = ctypes.get_last_error()
        return error != 87  # ERROR_INVALID_PARAMETER: PID no longer exists.
    try:
        code = wintypes.DWORD()
        if not kernel.GetExitCodeProcess(handle, ctypes.byref(code)):
            return True
        return code.value == 259  # STILL_ACTIVE
    finally:
        kernel.CloseHandle(handle)
