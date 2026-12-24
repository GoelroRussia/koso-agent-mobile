"""Pictures of Revit before and after each command an agent sends to it.

koso-bim keeps a journal of those commands (`<root>/.koso-mcp-log.db`, every chat and every profile): a row
appears when a command leaves and is completed by its answer. This only watches that file. It is no hook, so
it can neither delay nor block a command, whatever goes wrong here.
"""
from __future__ import annotations

import ctypes
import logging
import os
import sqlite3
import time
from pathlib import Path
from typing import Callable, NamedTuple, Optional
from urllib.parse import quote

logger = logging.getLogger(__name__)

EVERY_S = 0.1
SETTLE_S = 0.6  # Revit redraws after it has answered
KEEP = 600  # pictures, about 200 KB each
WHICH = ("before", "after")


class Shots:
    """The pictures. The start time in the name keeps a new journal's numbers apart from an old one's."""

    def __init__(self, folder: Path, keep: int = KEEP):
        self.folder, self.keep = Path(folder), keep

    def path(self, step: int, at: float, which: str) -> Path:
        return self.folder / f"{int(step)}-{int(at)}-{which}.jpg"

    def save(self, step: int, at: float, which: str, picture: bytes) -> None:
        self.folder.mkdir(parents=True, exist_ok=True)
        target = self.path(step, at, which)
        part = target.with_suffix(".part")
        part.write_bytes(picture)
        os.replace(part, target)

    def names(self) -> set[str]:
        try:
            return set(os.listdir(self.folder))
        except OSError:
            return set()

    def trim(self) -> None:
        try:
            files = sorted((e for e in os.scandir(self.folder) if e.name.endswith(".jpg")), key=lambda e: e.stat().st_mtime)
        except OSError:
            return
        for old in files[:-self.keep] if len(files) > self.keep else []:
            try:
                os.unlink(old.path)
            except OSError:
                pass


class Step(NamedTuple):
    id: int
    at: float
    port: Optional[int]
    deadline: float
    ok: Optional[int]


class Recorder:
    """`tick()` looks once; `grab(port)` gives a JPEG or None."""

    def __init__(self, journal: Path, shots: Shots, grab: Callable[[Optional[int]], Optional[bytes]],
                 clock: Callable[[], float] = time.monotonic):
        self.journal, self.shots, self.grab, self.clock = Path(journal), shots, grab, clock
        self._stamp = None
        self._seen: Optional[int] = None  # None: the rows already there are not ours
        self._open: dict[int, Step] = {}
        self._due: list[tuple[float, Step]] = []

    def tick(self) -> None:
        for step in self._changed():
            if step.id > self._seen:
                self._seen = step.id
                if step.ok is None:
                    picture = self._take(step.port)
                    # What this command starts from is what the one before it left.
                    for one in [s for _, s in self._due if s.port == step.port]:
                        self._keep(one, "after", picture)
                    self._due = [d for d in self._due if d[1].port != step.port]
                    self._keep(step, "before", picture)
                self._open[step.id] = step
            if step.ok is not None and self._open.pop(step.id, None):
                self._due.append((self.clock() + SETTLE_S, step))
        now = self.clock()
        ready = [s for t, s in self._due if t <= now]
        if ready:
            self._due = [d for d in self._due if d[0] > now]
            for step in ready:
                self._keep(step, "after", self._take(step.port))
            self.shots.trim()
        gone = time.time()
        for step in [s for s in self._open.values() if s.deadline < gone]:
            del self._open[step.id]

    def _changed(self) -> list[Step]:
        try:
            stat = os.stat(self.journal)
        except OSError:
            self._stamp, self._seen = None, 0  # a journal made from now on is all ours
            self._open.clear()
            return []
        stamp = (stat.st_mtime_ns, stat.st_size)
        if stamp == self._stamp:
            return []
        # Opened for one look only: an open handle would keep others from replacing the file.
        con = sqlite3.connect(f"file:{quote(self.journal.as_posix())}?mode=ro", uri=True, timeout=0.3)
        try:
            newest = con.execute("SELECT COALESCE(MAX(id), 0) FROM calls").fetchone()[0]
            if self._seen is None or newest < self._seen:
                self._seen = newest
                self._open.clear()
            marks = ",".join(str(int(i)) for i in self._open) or "0"
            rows = con.execute("SELECT id, at, port, COALESCE(deadline, 0), ok FROM calls WHERE app = 'Revit' AND write = 1"
                               f" AND (id > ? OR id IN ({marks})) ORDER BY id", (self._seen,)).fetchall()
        except sqlite3.Error:
            return []  # being written, or not a journal yet: the next look
        finally:
            con.close()
        self._stamp = stamp
        return [Step(*row) for row in rows]

    def _take(self, port: Optional[int]) -> Optional[bytes]:
        try:
            return self.grab(port)
        except Exception as error:  # noqa: BLE001 - no picture is not a reason to stop
            logger.debug("koso_remote_pc: no picture of Revit: %s", error)
            return None

    def _keep(self, step: Step, which: str, picture: Optional[bytes]) -> None:
        if not picture:
            return
        try:
            self.shots.save(step.id, step.at, which, picture)
        except OSError as error:
            logger.debug("koso_remote_pc: picture not saved: %s", error)


def _first_here() -> bool:
    """Whether this process is the one that records. Windows hands the turn on when it ends."""
    kernel = ctypes.WinDLL("kernel32")
    kernel.CreateMutexW.restype = ctypes.c_void_p
    kernel.WaitForSingleObject.argtypes = [ctypes.c_void_p, ctypes.c_uint32]
    handle = kernel.CreateMutexW(None, False, "Local\\koso_remote_pc_steps")
    while handle and kernel.WaitForSingleObject(handle, 5000) not in (0, 0x80):  # ours, or left by a dead process
        pass
    return bool(handle)


def watch(root: Path, shots: Shots, grab: Callable[[Optional[int]], Optional[bytes]]) -> None:
    """Runs for good, in a thread of its own."""
    if not _first_here():
        return
    recorder = Recorder(Path(root) / ".koso-mcp-log.db", shots, grab)
    while True:
        try:
            recorder.tick()
            time.sleep(EVERY_S)
        except Exception as error:  # noqa: BLE001
            logger.warning("koso_remote_pc: watching the Revit journal: %s", error)
            time.sleep(5)
