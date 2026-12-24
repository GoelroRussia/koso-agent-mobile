"""The Revit windows of this PC, their MCP ports, and a picture of one window.

A picture is copied from what Windows already shows (BitBlt from the window's own surface). Nothing is sent
to Revit, so it takes a few ms even while Revit works on a command and then shows the state before it.
PrintWindow would wait until Revit is free.
"""
from __future__ import annotations

import ctypes
import io
import json
import socket
import time
from ctypes import wintypes as w
from typing import NamedTuple, Optional

import psutil

PORTS = range(8080, 8090)  # the add-in takes the first free one
MAX_SIZE = (1600, 1000)
QUALITY = 72


class Window(NamedTuple):
    hwnd: int
    pid: int
    title: str
    minimised: bool
    dialog: bool = False  # a dialog holds it: Revit answers nothing until that is closed


_P = ctypes.c_void_p


def _api():
    u, g = ctypes.WinDLL("user32"), ctypes.WinDLL("gdi32")
    for f, args, result in (
            (u.GetWindowDC, [w.HWND], _P), (u.ReleaseDC, [w.HWND, _P], ctypes.c_int), (u.GetWindow, [w.HWND, w.UINT], w.HWND),
            (u.GetForegroundWindow, [], w.HWND), (u.SetThreadDpiAwarenessContext, [_P], _P),
            (g.CreateCompatibleDC, [_P], _P), (g.CreateCompatibleBitmap, [_P, ctypes.c_int, ctypes.c_int], _P),
            (g.SelectObject, [_P, _P], _P), (g.DeleteObject, [_P], w.BOOL), (g.DeleteDC, [_P], w.BOOL),
            (g.BitBlt, [_P] + [ctypes.c_int] * 4 + [_P, ctypes.c_int, ctypes.c_int, w.DWORD], w.BOOL),
            (g.GetDIBits, [_P, _P, w.UINT, w.UINT, _P, _P, w.UINT], ctypes.c_int)):
        f.argtypes, f.restype = args, result
    return u, g


_names: dict[int, tuple[float, bool]] = {}


def _is_revit(pid: int) -> bool:
    known = _names.get(pid)
    if known and time.monotonic() - known[0] < 60:
        return known[1]
    try:
        found = psutil.Process(pid).name().lower() == "revit.exe"
    except psutil.Error:
        found = False
    if len(_names) > 500:
        _names.clear()
    _names[pid] = (time.monotonic(), found)
    return found


def _size(u, hwnd) -> tuple[int, int]:
    r = w.RECT()
    u.GetWindowRect(hwnd, ctypes.byref(r))
    return r.right - r.left, r.bottom - r.top


def windows() -> list[Window]:
    """The main window of each running Revit."""
    u, _ = _api()
    best: dict[int, tuple[int, Window]] = {}

    @ctypes.WINFUNCTYPE(w.BOOL, w.HWND, w.LPARAM)
    def each(hwnd, _):
        if u.IsWindowVisible(hwnd) and not u.GetWindow(hwnd, 4):  # 4: an owner, so a dialog or a palette
            pid = w.DWORD()
            u.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
            if _is_revit(pid.value):
                width, height = _size(u, hwnd)
                text = ctypes.create_unicode_buffer(512)
                u.GetWindowTextW(hwnd, text, 512)
                small = bool(u.IsIconic(hwnd))
                area = width * height + (0 if small else 1)
                if area > best.get(pid.value, (0, None))[0]:
                    best[pid.value] = (area, Window(hwnd, pid.value, text.value, small, not u.IsWindowEnabled(hwnd)))
        return True

    u.EnumWindows(each, 0)
    return [found for _, found in best.values()]


def foreground_pid() -> int:
    u, _ = _api()
    pid = w.DWORD()
    u.GetWindowThreadProcessId(u.GetForegroundWindow(), ctypes.byref(pid))
    return pid.value


def pid_of(port: int) -> Optional[int]:
    """The process that listens on `port`."""
    return next((c.pid for c in psutil.net_connections(kind="tcp4")
                 if c.status == psutil.CONN_LISTEN and c.laddr.port == port and c.pid), None)


def ask(port: int, method: str, params: dict, timeout: float) -> dict:
    """One JSON-RPC question to the add-in. Raises OSError (a timeout included) or ValueError."""
    until = time.monotonic() + timeout
    with socket.create_connection(("127.0.0.1", port), timeout=timeout) as link:
        link.sendall(json.dumps({"jsonrpc": "2.0", "id": "koso-pc", "method": method, "params": params}).encode())
        got = b""
        while True:
            link.settimeout(max(0.01, until - time.monotonic()))
            part = link.recv(65536)
            if not part:
                raise ValueError("no answer")
            got += part
            try:
                answer = json.loads(got)
            except ValueError:
                if time.monotonic() > until:
                    raise TimeoutError from None
                continue
            if not isinstance(answer, dict):
                raise ValueError("not an answer")
            return answer


_ports: dict[int, int] = {}


def mcp_port(pid: int) -> Optional[int]:
    """The MCP port of the Revit `pid`; None when its MCP switch is off. Revit may listen on other ports too."""
    listening = sorted({c.laddr.port for c in psutil.net_connections(kind="tcp4")
                        if c.status == psutil.CONN_LISTEN and c.pid == pid and c.laddr.port in PORTS})
    if _ports.get(pid) in listening:
        return _ports[pid]
    for port in listening:
        try:  # answered beside Revit's own work, so at once
            info = ask(port, "get_instance_info", {}, 1.0).get("result")
        except (OSError, ValueError):
            continue
        if isinstance(info, dict) and info.get("service") == "revit-mcp-plugin":
            _ports[pid] = port
            return port
    return None


def grab(hwnd: int) -> Optional[bytes]:
    """The window as a JPEG, or None when it cannot be seen (minimised, gone)."""
    from PIL import Image  # noqa: PLC0415 - only this needs it

    u, g = _api()
    before = u.SetThreadDpiAwarenessContext(_P(-4))  # real pixels, whatever this process was started as
    try:
        width, height = _size(u, hwnd)
        if u.IsIconic(hwnd) or width < 200 or height < 200:
            return None
        source = u.GetWindowDC(hwnd)
        if not source:
            return None
        memory = g.CreateCompatibleDC(source)
        bitmap = g.CreateCompatibleBitmap(source, width, height)
        old = g.SelectObject(memory, bitmap)
        copied = g.BitBlt(memory, 0, 0, width, height, source, 0, 0, 0x00CC0020)
        g.SelectObject(memory, old)
        header = (ctypes.c_int32 * 10)(40, width, -height, 1 | (32 << 16), 0, 0, 0, 0, 0, 0)
        pixels = ctypes.create_string_buffer(width * height * 4)
        lines = g.GetDIBits(memory, bitmap, 0, height, pixels, header, 0)
        g.DeleteObject(bitmap)
        g.DeleteDC(memory)
        u.ReleaseDC(hwnd, source)
    finally:
        if before:
            u.SetThreadDpiAwarenessContext(before)
    if not copied or not lines:
        return None
    picture = Image.frombuffer("RGB", (width, height), pixels, "raw", "BGRX", 0, 1)
    picture.thumbnail(MAX_SIZE)
    out = io.BytesIO()
    picture.save(out, "JPEG", quality=QUALITY)
    return out.getvalue()


def shrink(path) -> bytes:
    """A picture file as such a JPEG, without its empty margin: Revit puts a small view on a big white sheet."""
    from PIL import Image, ImageChops  # noqa: PLC0415

    with Image.open(path) as file:
        picture = file.convert("RGBA")
    sheet = Image.new("RGB", picture.size, "white")
    sheet.paste(picture, mask=picture.getchannel("A"))
    plain = Image.new("RGB", sheet.size, sheet.getpixel((0, 0)))
    drawn = ImageChops.difference(sheet, plain).convert("L").point(lambda v: 255 * (v > 12)).getbbox()
    if drawn:
        air = max(sheet.size) // 60
        sheet = sheet.crop((max(drawn[0] - air, 0), max(drawn[1] - air, 0), min(drawn[2] + air, sheet.width), min(drawn[3] + air, sheet.height)))
    sheet.thumbnail(MAX_SIZE)
    out = io.BytesIO()
    sheet.save(out, "JPEG", quality=85)  # thin lines
    return out.getvalue()


def grab_port(port: Optional[int]) -> Optional[bytes]:
    """The Revit behind an MCP port; without a port, the only Revit there is."""
    found = windows()
    if port:
        pid = pid_of(port)
        found = [each for each in found if each.pid == pid]
    return grab(found[0].hwnd) if len(found) == 1 else None
