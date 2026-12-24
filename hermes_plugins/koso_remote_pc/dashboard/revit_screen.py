"""The Revit windows of this PC and their MCP ports."""
from __future__ import annotations

import ctypes
import json
import socket
import time
from ctypes import wintypes as w
from typing import NamedTuple, Optional

import psutil

PORTS = range(8080, 8090)  # the add-in takes the first free one


class Window(NamedTuple):
    hwnd: int
    pid: int
    title: str
    minimised: bool
    dialog: bool = False  # a dialog holds it: Revit answers nothing until that is closed


def _user32():
    u = ctypes.WinDLL("user32")
    for f, args, result in ((u.GetWindow, [w.HWND, w.UINT], w.HWND), (u.GetForegroundWindow, [], w.HWND)):
        f.argtypes, f.restype = args, result
    return u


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
    u = _user32()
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
    u = _user32()
    pid = w.DWORD()
    u.GetWindowThreadProcessId(u.GetForegroundWindow(), ctypes.byref(pid))
    return pid.value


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
