"""Pictures of Revit before and after each command an agent sends to it, and those the command itself exports.

koso-bim keeps a journal of those commands (`<root>/.koso-mcp-log.db`, every chat and every profile): a row
appears when a command leaves and is completed by its answer. This only watches that file. It is no hook, so
it can neither delay nor block a command, whatever goes wrong here.
"""
from __future__ import annotations

import ctypes
import json
import logging
import os
import re
import sqlite3
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Callable, NamedTuple, Optional
from urllib.parse import quote

logger = logging.getLogger(__name__)

EVERY_S = 0.1
SETTLE_S = 0.6  # Revit redraws after it has answered
KEEP = 600  # pictures, about 200 KB each
WHICH = ("before", "after")
MOST = 12  # pictures kept of what one command exports
PICTURES = {".png", ".jpg", ".jpeg", ".bmp", ".tif", ".tiff"}
_PATH = re.compile(r'(?<![A-Za-z])[A-Za-z]:[\\/][^"<>|*?:;\r\n]*')


def plain(note: str) -> str:
    """An answer as text. The journal has it as a JSON string, cut after 300 characters, maybe inside an escape."""
    if not note.startswith('"'):
        return note
    start = note.removesuffix("…")
    for text in [note] if start == note else [start[:len(start) - k] + '"' for k in range(7)]:
        try:
            # Half of a character pair cannot be sent on.
            return json.loads(text).encode("utf-8", "replace").decode("utf-8") + ("" if start == note else "…")
        except ValueError:
            pass
    return note


def exported(at: float, ms: float, *texts: str) -> list[Path]:
    """The pictures a command wrote: those that appeared while it ran in a folder its answer or its code names."""
    folders, found = {}, []
    for text in texts:
        for hit in _PATH.finditer(text):
            named = Path(hit.group())  # with the start of a file name, or with a rest that is no path
            folder = next((p for p in (named, *named.parents) if p.is_dir()), None)
            if folder:
                folders[os.path.normcase(folder)] = folder
    for folder in folders.values():
        try:
            for file in os.scandir(folder):
                changed = file.stat().st_mtime
                if os.path.splitext(file.name)[1].lower() in PICTURES and at - 0.1 <= changed <= at + ms / 1000 + 0.1:
                    found.append((changed, file.name, Path(file.path)))
        except OSError:
            continue
    return [path for _, _, path in sorted(found)]


class Export(NamedTuple):
    path: Path
    title: str
    of: int  # how many the command wrote, also when fewer were kept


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

    def exported(self, step: int, at: float, names: Optional[set[str]] = None) -> list[Export]:
        """The kept pictures a command exported itself, in its order."""
        lead, found = f"{int(step)}-{int(at)}-out", []
        for name in self.names() if names is None else names:
            if name.startswith(lead) and name.endswith(".jpg"):
                n, of, title = name[len(lead):-4].split("-", 2)
                found.append((int(n), Export(self.folder / name, title, int(of))))
        return [export for _, export in sorted(found)]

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
    write: Optional[int]
    ms: int
    note: str
    params: str


class Recorder:
    """`tick()` looks once; `grab(port)` gives a JPEG of Revit or None, `shrink(path)` one of a picture file.
    `later` runs what may take a while, a folder on the network for one."""

    def __init__(self, journal: Path, shots: Shots, grab: Callable[[Optional[int]], Optional[bytes]], shrink: Callable[[Path], bytes],
                 clock: Callable[[], float] = time.monotonic, later: Callable = lambda do, *args: do(*args)):
        self.journal, self.shots, self.grab, self.shrink, self.clock, self.later = Path(journal), shots, grab, shrink, clock, later
        self._stamp = None
        self._seen: Optional[int] = None  # None: the rows already there are not ours
        self._open: dict[int, Step] = {}
        self._due: list[tuple[float, Step]] = []

    def tick(self) -> None:
        for step in self._changed():
            if step.id > self._seen:
                self._seen = step.id
                if step.write and step.ok is None:
                    picture = self._take(step.port)
                    # What this command starts from is what the one before it left.
                    for one in [s for _, s in self._due if s.port == step.port]:
                        self._keep(one, "after", picture)
                    self._due = [d for d in self._due if d[1].port != step.port]
                    self._keep(step, "before", picture)
                self._open[step.id] = step
            if step.ok is not None and self._open.pop(step.id, None):
                self.later(self.export, step)
                if step.write:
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
            rows = con.execute("SELECT id, at, port, COALESCE(deadline, 0), ok, write, COALESCE(ms, 0), COALESCE(note, ''), COALESCE(params, '')"
                               f" FROM calls WHERE app = 'Revit' AND (id > ? OR id IN ({marks})) ORDER BY id", (self._seen,)).fetchall()
        except sqlite3.Error:
            return []  # being written, or not a journal yet: the next look
        finally:
            con.close()
        self._stamp = stamp
        return [Step(*row) for row in rows]

    def export(self, step: Step) -> None:
        """Keeps the pictures the command wrote: an agent's scratch folder is emptied after a day."""
        made, kept = exported(step.at, step.ms, plain(step.note), step.params), []
        for path in made[:MOST]:
            try:
                kept.append((path.stem[:100], self.shrink(path)))
            except Exception as error:  # noqa: BLE001 - half written, or no picture after all
                logger.debug("koso_remote_pc: %s: %s", path, error)
        for n, (title, picture) in enumerate(kept, 1):
            self._keep(step, f"out{n}-{len(made)}-{title}", picture)
        if kept:
            self.shots.trim()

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


def watch(root: Path, shots: Shots, grab: Callable[[Optional[int]], Optional[bytes]], shrink: Callable[[Path], bytes]) -> None:
    """Runs for good, in a thread of its own."""
    if not _first_here():
        return
    recorder = Recorder(Path(root) / ".koso-mcp-log.db", shots, grab, shrink, later=ThreadPoolExecutor(1, "koso-pc-exports").submit)
    while True:
        try:
            recorder.tick()
            time.sleep(EVERY_S)
        except Exception as error:  # noqa: BLE001
            logger.warning("koso_remote_pc: watching the Revit journal: %s", error)
            time.sleep(5)
