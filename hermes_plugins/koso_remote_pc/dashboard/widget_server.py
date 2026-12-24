"""Home-screen widget feed: what the agents are doing on this PC, for the KOSO AGENT widget on the iPad.

A tiny HTTP server of its own, NOT a dashboard route: the widget runs outside the app and has none of its sign-in.
* Listens only on this PC's Tailscale address (100.x), port 9120; without Tailscale it does not start.
* Answers only peers on the tailnet range, and only with the key in ``<koso root>/.koso-widget-key`` (made once,
  never shipped in the public repo; assemble_widget.py writes it into the widget's Info.plist).
* ``GET /widget?k=<key>`` (every row names its chat tip + profile, MCP rows their call id) reads the "Công việc" and "Lệnh MCP" data (``koso/tasks/overview.py`` and
  ``koso/tools/mcp_log.py`` of the KO.SO home, both read-only) and returns a short summary. Nothing else.
Started by plugin_api at import; the second process that imports it (the app's gateway) finds the port taken and
gives up quietly.
"""

import hmac
import importlib.util
import ipaddress
import json
import secrets
import shutil
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

PORT = 9120
KEY_FILE = ".koso-widget-key"
TAILNET = ipaddress.ip_network("100.64.0.0/10")
TASKS_MAX = 6
MCP_MAX = 6
_ORDER = {"waiting": 0, "running": 1, "stopped": 2, "done": 3}
_started = threading.Event()


def tailscale_ip() -> str:
    exe = next((p for p in (r"C:\Program Files\Tailscale\tailscale.exe", shutil.which("tailscale") or "")
                if p and Path(p).is_file()), None)
    if not exe:
        return ""
    try:
        out = subprocess.run([exe, "ip", "-4"], capture_output=True, text=True, timeout=10,  # noqa: S603
                             creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0), check=False).stdout
    except (OSError, subprocess.SubprocessError):
        return ""
    for line in out.split():
        try:
            if ipaddress.ip_address(line) in TAILNET:
                return line
        except ValueError:
            pass
    return ""


def key_of(root: Path) -> str:
    path = root / KEY_FILE
    if not path.is_file():
        path.write_text(secrets.token_urlsafe(24), encoding="utf-8")
    return path.read_text(encoding="utf-8").strip()


def _load(name: str, path: Path):
    if name not in sys.modules:
        spec = importlib.util.spec_from_file_location(name, path)
        module = importlib.util.module_from_spec(spec)
        sys.modules[name] = module
        try:
            spec.loader.exec_module(module)
        except BaseException:
            del sys.modules[name]
            raise
    return sys.modules[name]


def _cut(text, n: int) -> str:
    text = " ".join(str(text or "").split())
    return text if len(text) <= n else text[: n - 1] + "…"


def _task(c: dict) -> dict:
    cur = c.get("current") or {}
    step = cur.get("content") or cur.get("text") or cur.get("label") or "" if isinstance(cur, dict) else str(cur)
    return {"title": _cut(c.get("title") or "Chat", 60), "state": c.get("state") or "", "done": c.get("done") or 0,
            "total": c.get("total") or 0, "step": _cut(c.get("asking") or step, 80),
            "since": (cur.get("since") if isinstance(cur, dict) else None) or c.get("last_activity"),
            "chat": c.get("tip") or c.get("id") or "", "profile": c.get("profile") or ""}


def summary(root: Path, now: float) -> dict:
    out = {"v": 1, "at": now, "tasks": [], "mcp": {"count": 0, "errors": 0, "items": []}}
    overview = root / "koso" / "tasks" / "overview.py"
    if overview.is_file():
        try:
            cards = _load("koso_widget_overview", overview).collect(root, now).get("chats") or []
            cards.sort(key=lambda c: (_ORDER.get(c.get("state"), 4), -(c.get("last_activity") or 0)))
            out["tasks"] = [_task(c) for c in cards[:TASKS_MAX]]
        except Exception as e:  # noqa: BLE001 - one part failing must not empty the other
            out["tasks_error"] = type(e).__name__
    log = root / "koso" / "tools" / "mcp_log.py"
    if log.is_file():
        try:
            m = _load("koso_widget_mcp_log", log)
            rows = m.read(root, now, MCP_MAX)
            refs = {}
            if overview.is_file():
                try:
                    refs = _load("koso_widget_overview", overview).chat_refs(root, {r["session"] for r in rows})
                except Exception:  # noqa: BLE001 - the rows still show, only without their chat
                    refs = {}
            out["mcp"] = {**m.today(root, now), "items": [
                {"id": r["id"], "at": r["at"], "app": r["app"], "year": r["year"], "label": _cut(r["label"], 70),
                 "state": r["state"], "chat": (refs.get(r["session"]) or {}).get("tip") or r["session"],
                 "profile": (refs.get(r["session"]) or {}).get("profile", r["profile"]) or ""}
                for r in rows]}
        except Exception as e:  # noqa: BLE001
            out["mcp_error"] = type(e).__name__
    return out


def make_handler(root: Path, key: str):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *a):  # noqa: D102 - silent
            pass

        def _send(self, code: int, body: dict):
            data = json.dumps(body, ensure_ascii=False).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):  # noqa: N802
            try:
                peer = ipaddress.ip_address(self.client_address[0])
            except ValueError:
                peer = None
            url = urlsplit(self.path)
            given = (parse_qs(url.query).get("k") or [""])[0]
            if peer is None or peer not in TAILNET or not hmac.compare_digest(given.encode(), key.encode()):
                return self._send(403, {"error": "forbidden"})
            if url.path != "/widget":
                return self._send(404, {"error": "not found"})
            self._send(200, summary(root, time.time()))

    return Handler


def serve(root: Path) -> None:
    """Find the Tailscale address (retry each minute) and serve until the process ends."""
    while True:
        ip = tailscale_ip()
        if ip:
            try:
                server = ThreadingHTTPServer((ip, PORT), make_handler(root, key_of(root)))
            except OSError:
                return  # another process already serves it
            server.daemon_threads = True
            server.serve_forever()
            return
        time.sleep(60)


def start(root: Path) -> None:
    if _started.is_set():
        return
    _started.set()
    threading.Thread(target=serve, args=(root,), name="koso-widget-feed", daemon=True).start()
