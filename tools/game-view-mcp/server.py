# /// script
# requires-python = ">=3.10"
# dependencies = ["mcp>=1.2,<2", "pillow", "pywin32", "mss"]
# ///
#
# game-view-mcp: lets a coding agent see and poke a running game window.
# Copyright (C) 2026 AutoComput
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/>.
"""Game window viewer and key sender, as a stdio MCP server and a CLI.

Run as MCP server:   uv run --script tools/game-view-mcp/server.py
CLI:                 python server.py window-info
                     python server.py screenshot out.png [--max-width N] [--region L T R B]
                     python server.py press-key KEY [--hold-ms N] [--modifier CTRL ...] [--dry-run]
                     python server.py click [--button left] [--hold-ms N] [--dry-run]
                     python server.py key-sequence '<json>' [--dry-run]

Windows only. Input (keys, mouse buttons) is only sent while the game window is the
foreground window; the cursor is never moved. Only queries process image names
(PROCESS_QUERY_LIMITED_INFORMATION) to find the game window.
"""

from __future__ import annotations

import ctypes
import io
import json
import os
import sys
import time
from ctypes import wintypes

# ---------------------------------------------------------------------------
# DPI awareness: must happen before any window or GDI call so sizes are real pixels.
# ---------------------------------------------------------------------------


def _set_dpi_awareness() -> str:
    user32 = ctypes.windll.user32
    try:
        # DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 = -4
        if user32.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4)):
            return "per-monitor-v2"
    except (AttributeError, OSError):
        pass
    try:
        # PROCESS_PER_MONITOR_DPI_AWARE = 2; S_OK = 0, E_ACCESSDENIED means already set.
        hr = ctypes.windll.shcore.SetProcessDpiAwareness(2)
        if hr in (0, -2147024891):
            return "per-monitor"
    except (AttributeError, OSError):
        pass
    try:
        user32.SetProcessDPIAware()
        return "system"
    except (AttributeError, OSError):
        return "unaware"


DPI_MODE = _set_dpi_awareness()

import win32con  # noqa: E402
import win32gui  # noqa: E402
import win32process  # noqa: E402
from PIL import Image as PILImage  # noqa: E402
from PIL import ImageStat  # noqa: E402

DEFAULT_PROCESS = "CrabChampions-Win64-Shipping.exe"
MAX_HOLD_MS = 5000
TARGET_MAX_BYTES = 900_000

user32 = ctypes.WinDLL("user32", use_last_error=True)
gdi32 = ctypes.WinDLL("gdi32", use_last_error=True)
kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)


class GameViewError(RuntimeError):
    """Raised for any condition the caller should see as a clear error message."""


# ---------------------------------------------------------------------------
# Finding the game window
# ---------------------------------------------------------------------------

PROCESS_QUERY_LIMITED_INFORMATION = 0x1000

kernel32.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
kernel32.OpenProcess.restype = wintypes.HANDLE
kernel32.QueryFullProcessImageNameW.argtypes = [
    wintypes.HANDLE, wintypes.DWORD, wintypes.LPWSTR, ctypes.POINTER(wintypes.DWORD)]
kernel32.QueryFullProcessImageNameW.restype = wintypes.BOOL
kernel32.CloseHandle.argtypes = [wintypes.HANDLE]
kernel32.CloseHandle.restype = wintypes.BOOL


def _process_basename(pid: int) -> str | None:
    """Return the image file name (no directory) of a process, or None."""
    handle = kernel32.OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, False, pid)
    if not handle:
        return None
    try:
        size = wintypes.DWORD(1024)
        buf = ctypes.create_unicode_buffer(size.value)
        if not kernel32.QueryFullProcessImageNameW(handle, 0, buf, ctypes.byref(size)):
            return None
        return os.path.basename(buf.value)
    finally:
        kernel32.CloseHandle(handle)


def target_process_name() -> str:
    return os.environ.get("GAME_VIEW_PROCESS", "").strip() or DEFAULT_PROCESS


def find_game_window() -> tuple[int, int]:
    """Return (hwnd, pid) of the game's main window. Raises GameViewError if not found."""
    want = target_process_name().lower()
    name_cache: dict[int, str | None] = {}
    candidates: list[tuple[int, int, int]] = []  # (area, hwnd, pid)

    def visit(hwnd: int, _: object) -> bool:
        if not win32gui.IsWindowVisible(hwnd):
            return True
        if win32gui.GetWindow(hwnd, win32con.GW_OWNER):
            return True
        _, pid = win32process.GetWindowThreadProcessId(hwnd)
        if pid not in name_cache:
            name_cache[pid] = _process_basename(pid)
        name = name_cache[pid]
        if not name or name.lower() != want:
            return True
        left, top, right, bottom = win32gui.GetWindowRect(hwnd)
        candidates.append(((right - left) * (bottom - top), hwnd, pid))
        return True

    win32gui.EnumWindows(visit, None)
    if not candidates:
        raise GameViewError(
            f"Game window not found: no visible top-level window belongs to a process named "
            f"'{target_process_name()}'. Is the game running? (Override the process name with "
            f"the GAME_VIEW_PROCESS environment variable.)")
    # Prefer titled windows, then the biggest one.
    candidates.sort(key=lambda c: (bool(win32gui.GetWindowText(c[1])), c[0]), reverse=True)
    _, hwnd, pid = candidates[0]
    return hwnd, pid


def _client_rect_screen(hwnd: int) -> tuple[int, int, int, int]:
    """Client area as (left, top, width, height) in screen pixels."""
    _, _, w, h = win32gui.GetClientRect(hwnd)
    x, y = win32gui.ClientToScreen(hwnd, (0, 0))
    return x, y, w, h


def window_info() -> dict:
    hwnd, pid = find_game_window()
    minimized = bool(win32gui.IsIconic(hwnd))
    x, y, w, h = _client_rect_screen(hwnd)
    return {
        "process": target_process_name(),
        "pid": pid,
        "hwnd": hwnd,
        "title": win32gui.GetWindowText(hwnd),
        "client_width": w,
        "client_height": h,
        "client_left": x,
        "client_top": y,
        "foreground": win32gui.GetForegroundWindow() == hwnd,
        "minimized": minimized,
        "dpi_awareness": DPI_MODE,
    }


# ---------------------------------------------------------------------------
# Screenshot
# ---------------------------------------------------------------------------


class BITMAPINFOHEADER(ctypes.Structure):
    _fields_ = [
        ("biSize", wintypes.DWORD), ("biWidth", wintypes.LONG), ("biHeight", wintypes.LONG),
        ("biPlanes", wintypes.WORD), ("biBitCount", wintypes.WORD),
        ("biCompression", wintypes.DWORD), ("biSizeImage", wintypes.DWORD),
        ("biXPelsPerMeter", wintypes.LONG), ("biYPelsPerMeter", wintypes.LONG),
        ("biClrUsed", wintypes.DWORD), ("biClrImportant", wintypes.DWORD),
    ]


class BITMAPINFO(ctypes.Structure):
    _fields_ = [("bmiHeader", BITMAPINFOHEADER), ("bmiColors", wintypes.DWORD * 3)]


user32.GetDC.argtypes = [wintypes.HWND]
user32.GetDC.restype = wintypes.HDC
user32.ReleaseDC.argtypes = [wintypes.HWND, wintypes.HDC]
user32.PrintWindow.argtypes = [wintypes.HWND, wintypes.HDC, wintypes.UINT]
user32.PrintWindow.restype = wintypes.BOOL
gdi32.CreateCompatibleDC.argtypes = [wintypes.HDC]
gdi32.CreateCompatibleDC.restype = wintypes.HDC
gdi32.CreateCompatibleBitmap.argtypes = [wintypes.HDC, ctypes.c_int, ctypes.c_int]
gdi32.CreateCompatibleBitmap.restype = wintypes.HBITMAP
gdi32.SelectObject.argtypes = [wintypes.HDC, wintypes.HGDIOBJ]
gdi32.SelectObject.restype = wintypes.HGDIOBJ
gdi32.DeleteObject.argtypes = [wintypes.HGDIOBJ]
gdi32.DeleteDC.argtypes = [wintypes.HDC]
gdi32.BitBlt.argtypes = [wintypes.HDC, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int,
                         wintypes.HDC, ctypes.c_int, ctypes.c_int, wintypes.DWORD]
gdi32.BitBlt.restype = wintypes.BOOL
gdi32.GetDIBits.argtypes = [wintypes.HDC, wintypes.HBITMAP, wintypes.UINT, wintypes.UINT,
                            ctypes.c_void_p, ctypes.POINTER(BITMAPINFO), wintypes.UINT]
gdi32.GetDIBits.restype = ctypes.c_int

PW_CLIENTONLY = 0x1
PW_RENDERFULLCONTENT = 0x2
SRCCOPY = 0x00CC0020
CAPTUREBLT = 0x40000000


def _gdi_capture(w: int, h: int, draw) -> PILImage.Image:
    """Create a w x h bitmap, let draw(mem_dc) fill it, return it as an RGB image."""
    screen_dc = user32.GetDC(None)
    mem_dc = gdi32.CreateCompatibleDC(screen_dc)
    bmp = gdi32.CreateCompatibleBitmap(screen_dc, w, h)
    old = gdi32.SelectObject(mem_dc, bmp)
    try:
        if not draw(mem_dc):
            raise GameViewError("GDI capture call failed.")
        gdi32.SelectObject(mem_dc, old)
        bmi = BITMAPINFO()
        bmi.bmiHeader.biSize = ctypes.sizeof(BITMAPINFOHEADER)
        bmi.bmiHeader.biWidth = w
        bmi.bmiHeader.biHeight = -h  # top-down
        bmi.bmiHeader.biPlanes = 1
        bmi.bmiHeader.biBitCount = 32
        bmi.bmiHeader.biCompression = 0  # BI_RGB
        buf = ctypes.create_string_buffer(w * h * 4)
        if gdi32.GetDIBits(mem_dc, bmp, 0, h, buf, ctypes.byref(bmi), 0) != h:
            raise GameViewError("GetDIBits failed.")
        return PILImage.frombuffer("RGB", (w, h), buf.raw, "raw", "BGRX", 0, 1)
    finally:
        gdi32.SelectObject(mem_dc, old)
        gdi32.DeleteObject(bmp)
        gdi32.DeleteDC(mem_dc)
        user32.ReleaseDC(None, screen_dc)


def _is_blank(img: PILImage.Image) -> bool:
    """True if the image is (nearly) one flat colour, e.g. all black."""
    small = img.resize((64, 36))
    stat = ImageStat.Stat(small)
    return max(stat.stddev) < 2.0 and max(stat.extrema[i][1] for i in range(3)) - min(
        stat.extrema[i][0] for i in range(3)) < 12


def _capture_printwindow(hwnd: int, w: int, h: int) -> PILImage.Image:
    return _gdi_capture(w, h, lambda dc: user32.PrintWindow(
        hwnd, dc, PW_CLIENTONLY | PW_RENDERFULLCONTENT))


def _capture_screen(x: int, y: int, w: int, h: int) -> tuple[PILImage.Image, str]:
    try:
        import mss  # type: ignore

        with mss.mss() as sct:
            shot = sct.grab({"left": x, "top": y, "width": w, "height": h})
            return PILImage.frombytes("RGB", shot.size, shot.bgra, "raw", "BGRX"), "screen grab (mss)"
    except ImportError:
        pass

    def draw(dc):
        src = user32.GetDC(None)
        try:
            return gdi32.BitBlt(dc, 0, 0, w, h, src, x, y, SRCCOPY | CAPTUREBLT)
        finally:
            user32.ReleaseDC(None, src)

    return _gdi_capture(w, h, draw), "screen grab (BitBlt)"


def _validate_region(region) -> tuple[float, float, float, float] | None:
    if region is None:
        return None
    if len(region) != 4:
        raise GameViewError("region must be [left, top, right, bottom] fractions of the client area.")
    l, t, r, b = (float(v) for v in region)
    if not (0.0 <= l < r <= 1.0 and 0.0 <= t < b <= 1.0):
        raise GameViewError("region values must satisfy 0 <= left < right <= 1 and 0 <= top < bottom <= 1.")
    return l, t, r, b


def capture(max_width: int = 1280, region=None) -> tuple[PILImage.Image, dict]:
    """Capture the game client area. Returns (image, info). Raises GameViewError."""
    reg = _validate_region(region)
    hwnd, _ = find_game_window()
    if win32gui.IsIconic(hwnd):
        raise GameViewError("The game window is minimized; restore it (or call focus_window) "
                            "before taking a screenshot.")
    x, y, w, h = _client_rect_screen(hwnd)
    if w <= 0 or h <= 0:
        raise GameViewError(f"The game window has an empty client area ({w}x{h}).")

    foreground = win32gui.GetForegroundWindow() == hwnd
    warnings: list[str] = []
    img = None
    method = "PrintWindow (PW_RENDERFULLCONTENT)"
    try:
        img = _capture_printwindow(hwnd, w, h)
        if _is_blank(img):
            warnings.append("PrintWindow returned a blank image; fell back to a screen grab.")
            img = None
    except GameViewError as exc:
        warnings.append(f"PrintWindow failed ({exc}); fell back to a screen grab.")
        img = None
    if img is None:
        # A screen grab copies whatever is on screen in the game's rectangle. With the game
        # in the background that would be other windows, so refuse instead of returning them.
        if not foreground:
            raise GameViewError("PrintWindow gave no image and the game is not the foreground "
                                "window, so a screen grab could show other windows. Bring the "
                                "game to the foreground (focus_window) and try again.")
        img, method = _capture_screen(x, y, w, h)
        if win32gui.GetForegroundWindow() != hwnd:  # focus changed during the grab
            raise GameViewError("The game lost the foreground during the screen grab; the "
                                "image was discarded. Try again.")
        if _is_blank(img):
            warnings.append("The screen grab is also blank (the game may be showing a black "
                            "screen, or uses exclusive fullscreen).")

    if reg:
        l, t, r, b = reg
        img = img.crop((round(l * w), round(t * h), max(round(r * w), round(l * w) + 1),
                        max(round(b * h), round(t * h) + 1)))
    crop_size = img.size
    max_width = max(16, int(max_width))
    if img.width > max_width:
        img = img.resize((max_width, max(1, round(img.height * max_width / img.width))),
                         PILImage.LANCZOS)
    info = {
        "method": method,
        "client_size": [w, h],
        "captured_size": list(crop_size),
        "output_size": list(img.size),
        "region": list(reg) if reg else None,
        "foreground": foreground,
        "warnings": warnings,
    }
    return img, info


def encode(img: PILImage.Image) -> tuple[bytes, str]:
    """PNG if small enough, else JPEG, aiming for well under 1 MB."""
    buf = io.BytesIO()
    img.save(buf, "PNG", optimize=True)
    if buf.tell() <= TARGET_MAX_BYTES:
        return buf.getvalue(), "png"
    for quality in (85, 75, 60, 45):
        buf = io.BytesIO()
        img.save(buf, "JPEG", quality=quality)
        if buf.tell() <= TARGET_MAX_BYTES:
            break
    return buf.getvalue(), "jpeg"


# ---------------------------------------------------------------------------
# Focus and key presses
# ---------------------------------------------------------------------------

user32.GetWindowThreadProcessId.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.DWORD)]
user32.GetWindowThreadProcessId.restype = wintypes.DWORD
user32.AttachThreadInput.argtypes = [wintypes.DWORD, wintypes.DWORD, wintypes.BOOL]
user32.AttachThreadInput.restype = wintypes.BOOL
user32.GetForegroundWindow.restype = wintypes.HWND
user32.SetForegroundWindow.argtypes = [wintypes.HWND]
user32.BringWindowToTop.argtypes = [wintypes.HWND]
user32.ShowWindow.argtypes = [wintypes.HWND, ctypes.c_int]
user32.IsIconic.argtypes = [wintypes.HWND]
kernel32.GetCurrentThreadId.restype = wintypes.DWORD


def _is_foreground(hwnd: int) -> bool:
    return (user32.GetForegroundWindow() or 0) == hwnd


def _bring_to_foreground(hwnd: int) -> bool:
    if _is_foreground(hwnd):
        return True
    if user32.IsIconic(hwnd):
        user32.ShowWindow(hwnd, win32con.SW_RESTORE)
    fg = user32.GetForegroundWindow()
    fg_thread = user32.GetWindowThreadProcessId(fg, None) if fg else 0
    me = kernel32.GetCurrentThreadId()
    attached = False
    try:
        if fg_thread and fg_thread != me:
            attached = bool(user32.AttachThreadInput(me, fg_thread, True))
        user32.BringWindowToTop(hwnd)
        user32.SetForegroundWindow(hwnd)
    finally:
        if attached:
            user32.AttachThreadInput(me, fg_thread, False)
    time.sleep(0.15)
    return _is_foreground(hwnd)


def focus_window() -> dict:
    hwnd, _ = find_game_window()
    was = _is_foreground(hwnd)
    ok = _bring_to_foreground(hwnd)
    if not ok:
        raise GameViewError("Could not bring the game window to the foreground (Windows "
                            "foreground-lock rules may block it; click the game once by hand).")
    return {"focused": True, "was_foreground": was}


# Scan codes (set 1). Value: (scan code, extended flag).
_SCAN: dict[str, tuple[int, bool]] = {}
for _i, _ch in enumerate("QWERTYUIOP"):
    _SCAN[_ch] = (0x10 + _i, False)
for _i, _ch in enumerate("ASDFGHJKL"):
    _SCAN[_ch] = (0x1E + _i, False)
for _i, _ch in enumerate("ZXCVBNM"):
    _SCAN[_ch] = (0x2C + _i, False)
for _i, _ch in enumerate("123456789"):
    _SCAN[_ch] = (0x02 + _i, False)
_SCAN["0"] = (0x0B, False)
for _i in range(1, 11):
    _SCAN[f"F{_i}"] = (0x3A + _i, False)
_SCAN["F11"] = (0x57, False)
_SCAN["F12"] = (0x58, False)
_SCAN.update({
    "ESC": (0x01, False),
    "ENTER": (0x1C, False),
    "SPACE": (0x39, False),
    "TAB": (0x0F, False),
    "TILDE": (0x29, False),  # the ` / ~ key (opens the UE console)
    "UP": (0x48, True),
    "DOWN": (0x50, True),
    "LEFT": (0x4B, True),
    "RIGHT": (0x4D, True),
})
KEY_ALIASES = {"ESCAPE": "ESC", "RETURN": "ENTER", "BACKQUOTE": "TILDE", "GRAVE": "TILDE",
               "ARROWUP": "UP", "ARROWDOWN": "DOWN", "ARROWLEFT": "LEFT", "ARROWRIGHT": "RIGHT"}
MODIFIERS: dict[str, tuple[int, bool]] = {
    "CTRL": (0x1D, False), "SHIFT": (0x2A, False), "ALT": (0x38, False)}
MODIFIER_ALIASES = {"CONTROL": "CTRL", "LCTRL": "CTRL", "LSHIFT": "SHIFT", "LALT": "ALT"}

KEYEVENTF_EXTENDEDKEY = 0x0001
KEYEVENTF_KEYUP = 0x0002
KEYEVENTF_SCANCODE = 0x0008
INPUT_KEYBOARD = 1


class KEYBDINPUT(ctypes.Structure):
    _fields_ = [("wVk", wintypes.WORD), ("wScan", wintypes.WORD), ("dwFlags", wintypes.DWORD),
                ("time", wintypes.DWORD), ("dwExtraInfo", ctypes.c_size_t)]


class MOUSEINPUT(ctypes.Structure):  # only to give the union its real size
    _fields_ = [("dx", wintypes.LONG), ("dy", wintypes.LONG), ("mouseData", wintypes.DWORD),
                ("dwFlags", wintypes.DWORD), ("time", wintypes.DWORD),
                ("dwExtraInfo", ctypes.c_size_t)]


class _INPUTUNION(ctypes.Union):
    _fields_ = [("ki", KEYBDINPUT), ("mi", MOUSEINPUT)]


class INPUT(ctypes.Structure):
    _fields_ = [("type", wintypes.DWORD), ("u", _INPUTUNION)]


user32.SendInput.argtypes = [wintypes.UINT, ctypes.POINTER(INPUT), ctypes.c_int]
user32.SendInput.restype = wintypes.UINT


def resolve_key(key: str) -> tuple[str, int, bool]:
    name = key.strip().upper()
    name = KEY_ALIASES.get(name, name)
    if name not in _SCAN:
        raise GameViewError(f"Unknown key '{key}'. Supported: {', '.join(supported_keys())}.")
    sc, ext = _SCAN[name]
    return name, sc, ext


def resolve_modifier(mod: str) -> tuple[str, int, bool]:
    name = mod.strip().upper()
    name = MODIFIER_ALIASES.get(name, name)
    if name not in MODIFIERS:
        raise GameViewError(f"Unknown modifier '{mod}'. Supported: CTRL, SHIFT, ALT.")
    sc, ext = MODIFIERS[name]
    return name, sc, ext


def supported_keys() -> list[str]:
    return list(_SCAN)


def _key_event(sc: int, ext: bool, up: bool) -> INPUT:
    flags = KEYEVENTF_SCANCODE | (KEYEVENTF_EXTENDEDKEY if ext else 0) | (KEYEVENTF_KEYUP if up else 0)
    inp = INPUT(type=INPUT_KEYBOARD)
    inp.u.ki = KEYBDINPUT(wVk=0, wScan=sc, dwFlags=flags, time=0, dwExtraInfo=0)
    return inp


def _send(events: list[INPUT]) -> None:
    arr = (INPUT * len(events))(*events)
    sent = user32.SendInput(len(events), arr, ctypes.sizeof(INPUT))
    if sent != len(events):
        raise GameViewError(f"SendInput injected {sent}/{len(events)} events "
                            f"(error {ctypes.get_last_error()}); input may be blocked (UIPI?).")


def plan_key_press(key: str, hold_ms: int = 50, modifiers: list[str] | None = None) -> dict:
    """Validate a key press and describe the events that would be sent."""
    name, sc, ext = resolve_key(key)
    mods = []
    for m in modifiers or []:
        r = resolve_modifier(m)
        if r[0] not in [x[0] for x in mods]:
            mods.append(r)
    hold = max(0, min(int(hold_ms), MAX_HOLD_MS))
    steps = [f"down {m[0]} (scan 0x{m[1]:02X})" for m in mods]
    steps.append(f"down {name} (scan 0x{sc:02X}{', extended' if ext else ''})")
    steps.append(f"wait {hold} ms")
    steps.append(f"up {name}")
    steps += [f"up {m[0]}" for m in reversed(mods)]
    return {"key": name, "scan": sc, "extended": ext, "modifiers": mods, "hold_ms": hold,
            "steps": steps}


def _acquire_focus(what: str) -> int:
    """Make the game the foreground window or raise; returns its hwnd."""
    hwnd, _ = find_game_window()
    if not _bring_to_foreground(hwnd):
        raise GameViewError(f"The game window could not be made the foreground window; no "
                            f"{what} was sent.")
    return hwnd


def _require_foreground(hwnd: int, what: str) -> None:
    if not _is_foreground(hwnd):
        raise GameViewError(f"The game window is no longer the foreground window; no {what} "
                            f"was sent.")


def _execute_key_press(hwnd: int, plan: dict) -> None:
    _require_foreground(hwnd, "key")  # re-check right before sending
    pressed: list[tuple[int, bool]] = []
    try:
        for _, sc, ext in plan["modifiers"]:
            _send([_key_event(sc, ext, False)])
            pressed.append((sc, ext))
        _send([_key_event(plan["scan"], plan["extended"], False)])
        pressed.append((plan["scan"], plan["extended"]))
        time.sleep(plan["hold_ms"] / 1000.0)
    finally:
        # Always release whatever went down, in reverse order.
        for sc, ext in reversed(pressed):
            try:
                _send([_key_event(sc, ext, True)])
            except GameViewError:
                pass


def _describe(plan: dict) -> dict:
    combo = "+".join([m[0] for m in plan["modifiers"]] + [plan["key"]])
    return {"combo": combo, "hold_ms": plan["hold_ms"], "steps": plan["steps"]}


def press_key(key: str, hold_ms: int = 50, modifiers: list[str] | None = None,
              dry_run: bool = False) -> dict:
    plan = plan_key_press(key, hold_ms, modifiers)
    result = _describe(plan)
    result["method"] = "SendInput, KEYEVENTF_SCANCODE"
    if dry_run:
        result.update(dry_run=True, sent=False)
        return result
    hwnd = _acquire_focus("key")
    _execute_key_press(hwnd, plan)
    result["sent"] = True
    return result


MAX_SEQUENCE_STEPS = 20
MAX_WAIT_MS = 5000


def key_sequence(steps: list[dict], dry_run: bool = False) -> dict:
    """Run several key presses in order, focusing once and stopping if focus is lost."""
    if not isinstance(steps, list) or not steps:
        raise GameViewError("steps must be a non-empty list of {key, hold_ms?, modifiers?, "
                            "wait_ms_after?} objects.")
    if len(steps) > MAX_SEQUENCE_STEPS:
        raise GameViewError(f"Too many steps ({len(steps)}); the maximum is {MAX_SEQUENCE_STEPS}.")
    plans = []  # validate everything before sending anything
    for i, step in enumerate(steps):
        if not isinstance(step, dict) or "key" not in step:
            raise GameViewError(f"Step {i + 1} must be an object with at least a 'key'.")
        unknown = set(step) - {"key", "hold_ms", "modifiers", "wait_ms_after"}
        if unknown:
            raise GameViewError(f"Step {i + 1} has unknown fields: {', '.join(sorted(unknown))}.")
        mods = step.get("modifiers") or []
        if isinstance(mods, str):
            mods = [mods]
        plan = plan_key_press(str(step["key"]), int(step.get("hold_ms", 50)), mods)
        wait = max(0, min(int(step.get("wait_ms_after", 0)), MAX_WAIT_MS))
        plans.append((plan, wait))

    described = []
    for plan, wait in plans:
        d = _describe(plan)
        d["wait_ms_after"] = wait
        described.append(d)
    result = {"method": "SendInput, KEYEVENTF_SCANCODE", "steps": described}
    if dry_run:
        result.update(dry_run=True, completed_steps=0)
        return result

    hwnd = _acquire_focus("key")
    done = 0
    for i, (plan, wait) in enumerate(plans):
        if not _is_foreground(hwnd):
            raise GameViewError(f"Focus lost before step {i + 1} of {len(plans)}; "
                                f"{done} step(s) were sent, the rest were not.")
        _execute_key_press(hwnd, plan)
        done += 1
        if wait:
            time.sleep(wait / 1000.0)
    result["completed_steps"] = done
    return result


MOUSEEVENTF = {
    "left": (0x0002, 0x0004),
    "right": (0x0008, 0x0010),
    "middle": (0x0020, 0x0040),
}
INPUT_MOUSE = 0


def _mouse_event(flags: int) -> INPUT:
    inp = INPUT(type=INPUT_MOUSE)
    # No MOUSEEVENTF_MOVE / ABSOLUTE flag: the cursor does not move.
    inp.u.mi = MOUSEINPUT(dx=0, dy=0, mouseData=0, dwFlags=flags, time=0, dwExtraInfo=0)
    return inp


def click(button: str = "left", hold_ms: int = 50, dry_run: bool = False) -> dict:
    """Press and release a mouse button at the current cursor position."""
    name = str(button).strip().lower()
    if name not in MOUSEEVENTF:
        raise GameViewError(f"Unknown button '{button}'. Supported: left, right, middle.")
    down, up = MOUSEEVENTF[name]
    hold = max(0, min(int(hold_ms), MAX_HOLD_MS))
    result = {"button": name, "hold_ms": hold, "method": "SendInput mouse button, no movement",
              "steps": [f"down {name}", f"wait {hold} ms", f"up {name}"]}
    if dry_run:
        result.update(dry_run=True, sent=False)
        return result
    hwnd = _acquire_focus("click")
    _require_foreground(hwnd, "click")
    _send([_mouse_event(down)])
    try:
        time.sleep(hold / 1000.0)
    finally:
        _send([_mouse_event(up)])
    result["sent"] = True
    return result


# ---------------------------------------------------------------------------
# MCP server
# ---------------------------------------------------------------------------


def run_mcp() -> None:
    from mcp.server.fastmcp import FastMCP, Image

    mcp = FastMCP("game-view")

    @mcp.tool(name="window_info")
    def window_info_tool() -> dict:
        """Find the game's main window (by process name, env GAME_VIEW_PROCESS overrides
        CrabChampions-Win64-Shipping.exe) and report title, client size, foreground, minimized."""
        return window_info()

    @mcp.tool(name="screenshot")
    def screenshot_tool(max_width: int = 1280, region: list[float] | None = None) -> list:
        """Capture ONLY the game window's client area as an image, downscaled to max_width.
        region: optional [left, top, right, bottom] fractions (0..1) of the client area to crop.
        Works when the game is in the background; fails if it is minimized."""
        img, info = capture(max_width, region)
        data, fmt = encode(img)
        text = (f"method: {info['method']}; client {info['client_size'][0]}x{info['client_size'][1]}"
                f"; output {info['output_size'][0]}x{info['output_size'][1]} {fmt}, "
                f"{len(data) // 1024} KB; foreground: {info['foreground']}")
        if info["region"]:
            text += f"; region {info['region']}"
        for w in info["warnings"]:
            text += f"\nwarning: {w}"
        return [text, Image(data=data, format=fmt)]

    @mcp.tool(name="press_key")
    def press_key_tool(key: str, hold_ms: int = 50, modifiers: list[str] | None = None,
                       dry_run: bool = False) -> dict:
        """Press a key in the game via SendInput scan codes. Focuses the game first and sends
        nothing if focus cannot be obtained. Keys: A-Z, 0-9, F1-F12, ESC, ENTER, SPACE, TAB,
        TILDE, UP, DOWN, LEFT, RIGHT. modifiers: any of CTRL, SHIFT, ALT (e.g. key "L",
        modifiers ["CTRL"]). hold_ms is capped at 5000. dry_run=true only describes the events."""
        return press_key(key, hold_ms, modifiers or [], dry_run)

    @mcp.tool(name="focus_window")
    def focus_window_tool() -> dict:
        """Bring the game window to the foreground (restores it if minimized)."""
        return focus_window()

    @mcp.tool(name="click")
    def click_tool(button: str = "left", hold_ms: int = 50, dry_run: bool = False) -> dict:
        """Press and release a mouse button (left, right or middle) at the current cursor
        position, without moving the cursor, e.g. to fire the held weapon. Focuses the game
        first and sends nothing if focus cannot be obtained. hold_ms is capped at 5000."""
        return click(button, hold_ms, dry_run)

    @mcp.tool(name="key_sequence")
    def key_sequence_tool(steps: list[dict], dry_run: bool = False) -> dict:
        """Run several key presses in order. Each step: {"key": "W", "hold_ms": 50,
        "modifiers": ["SHIFT"], "wait_ms_after": 0} (only key is required). Focuses the game
        once at the start and stops with an error if focus is lost midway. Max 20 steps;
        hold_ms and wait_ms_after are each capped at 5000."""
        return key_sequence(steps, dry_run)

    mcp.run()


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------


def run_cli(argv: list[str]) -> int:
    import argparse

    p = argparse.ArgumentParser(prog="server.py", description="Game window viewer / key sender.")
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("window-info", help="print the game window's info as JSON")
    s = sub.add_parser("screenshot", help="capture the game client area to a file")
    s.add_argument("out", help="output image path (.png or .jpg)")
    s.add_argument("--max-width", type=int, default=1280)
    s.add_argument("--region", type=float, nargs=4, metavar=("L", "T", "R", "B"),
                   help="crop fractions 0..1 of the client area")
    k = sub.add_parser("press-key", help="press a key in the game (focuses it first)")
    k.add_argument("key")
    k.add_argument("--hold-ms", type=int, default=50)
    k.add_argument("--modifier", action="append", default=[], choices=None,
                   help="CTRL, SHIFT or ALT; repeat for several")
    k.add_argument("--dry-run", action="store_true", help="print what would be sent, send nothing")
    c = sub.add_parser("click", help="click a mouse button at the current cursor position")
    c.add_argument("--button", default="left", choices=["left", "right", "middle"])
    c.add_argument("--hold-ms", type=int, default=50)
    c.add_argument("--dry-run", action="store_true", help="print what would be sent, send nothing")
    q = sub.add_parser("key-sequence", help="run a JSON list of key steps")
    q.add_argument("steps_json", help='e.g. \'[{"key": "W", "hold_ms": 1000, "wait_ms_after": 200}]\'')
    q.add_argument("--dry-run", action="store_true", help="print what would be sent, send nothing")
    sub.add_parser("serve", help="run the stdio MCP server (the default with no arguments)")
    args = p.parse_args(argv)

    try:
        if args.cmd == "window-info":
            out = window_info()
        elif args.cmd == "screenshot":
            img, out = capture(args.max_width, args.region)
            img.save(args.out)
        elif args.cmd == "press-key":
            out = press_key(args.key, args.hold_ms, args.modifier, args.dry_run)
        elif args.cmd == "click":
            out = click(args.button, args.hold_ms, args.dry_run)
        elif args.cmd == "key-sequence":
            try:
                steps = json.loads(args.steps_json)
            except json.JSONDecodeError as exc:
                raise GameViewError(f"steps is not valid JSON: {exc}") from None
            out = key_sequence(steps, args.dry_run)
        else:
            run_mcp()
            return 0
    except GameViewError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1
    print(json.dumps(out, indent=2))
    return 0


if __name__ == "__main__":
    if len(sys.argv) == 1:
        run_mcp()
    else:
        sys.exit(run_cli(sys.argv[1:]))
