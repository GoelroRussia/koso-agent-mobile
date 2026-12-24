"""koso_remote_pc dashboard router: this computer's screen and its Revit, for the KOSO Agent app.

``GET /api/plugins/koso_remote_pc/status`` (behind the dashboard's own sign-in). It runs
``rustdesk --get-id`` and nothing else. The RustDesk password is never read here.

``GET /api/plugins/koso_remote_pc/controls`` gives ``controls.js`` and ``revit.js``, which the app runs over
RustDesk's web client. They are read on every request, so a change here needs no new app and no restart.

``GET /selection``: what is selected in the Revit on top. Every GET only reads.
``POST /bind`` ties a chat to one Revit.

At import it also starts widget_server.py (the home-screen widget feed on the Tailscale address, port 9120).
"""

import asyncio
import importlib.util
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Any, Optional

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel, Field

router = APIRouter()

API_VERSION = 1
ENGINE = "rustdesk"
_TIMEOUT_S = 10.0
_CONTROLS = Path(__file__).with_name("controls.js")
_REVIT = "revit.js"  # beside it, and run after it
_ID = re.compile(r"^[A-Za-z0-9_-]{6,32}$")


def _module(name: str, path: Path):
    """A file loaded once under its own name: the dashboard imports this router outside any package."""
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


screen, pick = (_module(f"koso_remote_pc_{name}", Path(__file__).with_name(f"{name}.py")) for name in ("revit_screen", "revit_pick"))


def _start_widget_feed() -> None:
    """The home-screen widget's own small server (widget_server.py): never stops the router from loading."""
    try:
        _module("koso_remote_pc_widget_server", Path(__file__).with_name("widget_server.py")).start(_root())
    except Exception:  # noqa: BLE001
        pass


def rustdesk_exe() -> Optional[str]:
    """The installed RustDesk program, or None."""
    for base in (os.environ.get("ProgramFiles"), os.environ.get("ProgramW6432")):
        if base:
            exe = Path(base) / "RustDesk" / "rustdesk.exe"
            if exe.is_file():
                return str(exe)
    return shutil.which("rustdesk")


def rustdesk_id(exe: str) -> str:
    """The ID RustDesk prints, or an empty string when it gives no usable one."""
    try:
        done = subprocess.run(  # noqa: S603 - fixed arguments, no shell
            [exe, "--get-id"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            timeout=_TIMEOUT_S, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0), check=False)
    except (OSError, subprocess.SubprocessError):
        return ""
    lines = [line.strip() for line in done.stdout.decode("utf-8", "replace").splitlines() if line.strip()]
    return lines[-1] if lines and _ID.match(lines[-1]) else ""


@router.get("/status")
async def status() -> dict[str, Any]:
    exe = rustdesk_exe()
    found = await asyncio.to_thread(rustdesk_id, exe) if exe else ""
    return {"api": API_VERSION, "engine": ENGINE, "installed": exe is not None, "id": found}


@router.get("/controls")
async def controls() -> dict[str, Any]:
    def read() -> str:
        script = _CONTROLS.read_text(encoding="utf-8")
        more = _CONTROLS.with_name(_REVIT)
        return f"{script}\n{more.read_text(encoding='utf-8')}" if more.is_file() else script

    try:
        script = await asyncio.to_thread(read)
    except (OSError, UnicodeDecodeError) as error:
        raise HTTPException(status_code=404, detail="controls.js is missing") from error
    return {"api": API_VERSION, "engine": ENGINE, "script": script}


# ---- Revit


def _root() -> Path:
    """The KO.SO home all profiles share: this file is in <home>/plugins/koso_remote_pc/dashboard."""
    home = Path(__file__).resolve().parents[3]
    return home.parent.parent if home.parent.name == "profiles" else home


@router.get("/selection")
async def selection() -> dict[str, Any]:
    found = await asyncio.to_thread(pick.current)
    return {"api": API_VERSION, **found, "context": f"{found.get('context', '')}\n{pick.RULES}".strip(), "rules": pick.RULES}


class Bind(BaseModel):
    session: str = Field(pattern=r"^[A-Za-z0-9_.:-]{1,160}$")
    port: int = Field(ge=screen.PORTS.start, lt=screen.PORTS.stop)
    pid: int = Field(gt=0)
    title: str = Field("", max_length=400)
    year: str = Field("", max_length=8)
    running: bool = False


@router.post("/bind")
async def bind(body: Bind) -> dict[str, Any]:
    return {"api": API_VERSION, "bound": await asyncio.to_thread(pick.bind, _root(), body.session, body.port, body.pid, body.title, body.year,
                                                                   body.running)}


_start_widget_feed()
