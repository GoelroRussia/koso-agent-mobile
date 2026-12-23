"""koso_remote_pc dashboard router: this computer's RustDesk ID and mouse controls for the KOSO Agent app.

``GET /api/plugins/koso_remote_pc/status`` (behind the dashboard's own sign-in). It runs
``rustdesk --get-id`` and nothing else. The RustDesk password is never read here.

``GET /api/plugins/koso_remote_pc/controls`` gives ``controls.js``, which the app runs over RustDesk's
web client. It is read on every request, so a change here needs no new app and no restart.
"""

import asyncio
import os
import re
import shutil
import subprocess
from pathlib import Path
from typing import Any, Optional

from fastapi import APIRouter, HTTPException

router = APIRouter()

API_VERSION = 1
ENGINE = "rustdesk"
_TIMEOUT_S = 10.0
_CONTROLS = Path(__file__).with_name("controls.js")
_ID = re.compile(r"^[A-Za-z0-9_-]{6,32}$")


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
    try:
        script = await asyncio.to_thread(_CONTROLS.read_text, encoding="utf-8")
    except (OSError, UnicodeDecodeError) as error:
        raise HTTPException(status_code=404, detail="controls.js is missing") from error
    return {"api": API_VERSION, "engine": ENGINE, "script": script}
