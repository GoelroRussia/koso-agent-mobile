"""koso_remote_pc dashboard router: this computer's screen and its Revit, for the KOSO Agent app.

``GET /api/plugins/koso_remote_pc/status`` (behind the dashboard's own sign-in). It runs
``rustdesk --get-id`` and nothing else. The RustDesk password is never read here.

``GET /api/plugins/koso_remote_pc/controls`` gives ``controls.js`` and ``revit.js``, which the app runs over
RustDesk's web client. They are read on every request, so a change here needs no new app and no restart.

``GET /selection``: what is selected in the Revit on top. ``GET /steps``, ``/steps/<id>/before|after|out<n>|brief``: the
commands agents sent to Revit, with the pictures `revit_steps` took around them and those they exported. Every GET
only reads.
``POST /bind`` ties a chat to one Revit.
"""

import asyncio
import base64
import importlib.util
import io
import os
import re
import shutil
import subprocess
import sys
import threading
import time
from pathlib import Path
from typing import Any, Literal, Optional

from fastapi import APIRouter, HTTPException, Query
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


screen, steps, pick = (_module(f"koso_remote_pc_{name}", Path(__file__).with_name(f"{name}.py"))
                       for name in ("revit_screen", "revit_steps", "revit_pick"))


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


def _shots():
    return steps.Shots(_root() / ".koso-pc-steps")


def _rows(limit: int) -> list[dict]:
    """Newest first, from koso-bim's journal. Empty without koso-bim."""
    reader = _root() / "koso" / "tools" / "mcp_log.py"
    return _module("koso_remote_pc_mcp_log", reader).read(_root(), time.time(), limit) if reader.is_file() else []


def _step(step_id: int) -> dict:
    row = next((r for r in _rows(2000) if r["id"] == step_id and r["app"] == "Revit"), None)
    if row is None:
        raise HTTPException(status_code=404, detail="no such step")
    return row


def _small(picture: bytes) -> bytes:
    from PIL import Image  # noqa: PLC0415

    image = Image.open(io.BytesIO(picture))
    image.thumbnail((260, 170))
    out = io.BytesIO()
    image.save(out, "JPEG", quality=60)
    return out.getvalue()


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


@router.get("/steps")
async def list_steps(limit: int = Query(60, ge=1, le=200), everything: bool = Query(False, alias="all")) -> dict[str, Any]:
    def read() -> list[dict]:
        shots = _shots()
        there = shots.names()
        rows = [(r, shots.exported(r["id"], r["at"], there)) for r in _rows(1000) if r["app"] == "Revit"]
        rows = [(r, made) for r, made in rows if everything or r["write"] or made][:limit]
        return [{"id": r["id"], "at": r["at"], "label": r["label"], "file": r["title"], "year": r["year"], "ms": r["ms"], "state": r["state"],
                 "note": steps.plain(r["note"]), "write": r["write"], "session": r["session"], "profile": r["profile"],
                 **{which: shots.path(r["id"], r["at"], which).name in there for which in steps.WHICH},
                 "exported": [e.title for e in made], "made": made[0].of if made else 0} for r, made in rows]

    return {"api": API_VERSION, "steps": await asyncio.to_thread(read)}


@router.get("/steps/{step_id}/brief")
async def step_brief(step_id: int) -> dict[str, Any]:
    """What an agent is told when the user points at this step."""
    def read() -> dict:
        r, shots = _step(step_id), _shots()
        lines = [f"Bước cần xem lại: một lệnh đã gửi vào Revit {r['year']} lúc {time.strftime('%H:%M:%S %d/%m', time.localtime(r['at']))}.",
                 f"- Việc: {r['label']}", f"- File: {r['title'] or 'không rõ'} (cổng MCP {r['port'] or 'không rõ'})",
                 f"- Kết quả: {r['state']}. {steps.plain(r['note'])}".rstrip(), f"- Lệnh: {r['cmd']} {r['action']}".rstrip()]
        if r["params"]:
            lines.append(f"- Tham số (có thể bị cắt): {r['params']}")
        lines += [f"- Ảnh lệnh đã xuất: {e.path}" for e in shots.exported(r["id"], r["at"])]
        for which, name in zip(steps.WHICH, ("Ảnh Revit trước", "Ảnh Revit sau")):
            path = shots.path(r["id"], r["at"], which)
            if path.is_file():
                lines.append(f"- {name}: {path}")
        return {"label": r["label"], "text": "\n".join([*lines, pick.RULES])}

    return {"api": API_VERSION, **await asyncio.to_thread(read)}


def _jpeg(path: Path, small: bool) -> dict[str, Any]:
    try:
        picture = path.read_bytes()
    except OSError as error:
        raise HTTPException(status_code=404, detail="no picture") from error
    return {"api": API_VERSION, "jpeg": base64.b64encode(_small(picture) if small else picture).decode("ascii")}


@router.get("/steps/{step_id}/out{n}")
async def step_export(step_id: int, n: int, small: bool = False) -> dict[str, Any]:
    """The nth picture the command exported itself."""
    def read() -> dict[str, Any]:
        made = _shots().exported(step_id, _step(step_id)["at"])
        if not 1 <= n <= len(made):
            raise HTTPException(status_code=404, detail="no picture")
        return _jpeg(made[n - 1].path, small)

    return await asyncio.to_thread(read)


@router.get("/steps/{step_id}/{which}")
async def step_picture(step_id: int, which: Literal["before", "after"], small: bool = False) -> dict[str, Any]:
    return await asyncio.to_thread(lambda: _jpeg(_shots().path(step_id, _step(step_id)["at"], which), small))


if sys.platform == "win32" and not os.environ.get("KOSO_PC_NO_RECORDER"):
    threading.Thread(target=steps.watch, args=(_root(), _shots(), screen.grab_port, screen.shrink), name="koso-pc-steps", daemon=True).start()
