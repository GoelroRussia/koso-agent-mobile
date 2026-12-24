"""What is selected in the Revit on top of this PC's screen.

Only `get_selected_elements` is used. `send_code_to_revit` could say more, but the add-in keeps one shared slot
for it: asked while an agent's code waits there, it would replace that code.
"""
from __future__ import annotations

import importlib.util
import re
import sys
import threading
from collections import Counter
from pathlib import Path


def _load(key: str, path: Path):
    if key not in sys.modules:
        spec = importlib.util.spec_from_file_location(key, path)
        module = importlib.util.module_from_spec(spec)
        sys.modules[key] = module
        try:
            spec.loader.exec_module(module)
        except BaseException:
            del sys.modules[key]  # the next call tries again
            raise
    return sys.modules[key]


screen = _load("koso_remote_pc_revit_screen", Path(__file__).with_name("revit_screen.py"))

TIMEOUT_S = 4.0
MOST = 200  # elements asked for
LISTED = 20  # elements named to the agent
_KINDS = {
    "structural columns": "Cột", "columns": "Cột kiến trúc", "structural framing": "Dầm", "walls": "Tường", "floors": "Sàn",
    "structural foundations": "Móng", "structural rebar": "Thép", "roofs": "Mái", "ceilings": "Trần", "doors": "Cửa đi",
    "windows": "Cửa sổ", "stairs": "Cầu thang", "railings": "Lan can", "grids": "Trục", "levels": "Cao độ", "rooms": "Phòng",
    "pipes": "Ống nước", "pipe fittings": "Phụ kiện ống", "ducts": "Ống gió", "duct fittings": "Phụ kiện ống gió",
    "cable trays": "Máng cáp", "conduits": "Ống luồn dây", "generic models": "Generic Model",
}
# Added to everything said from the PC page. The add-in has no approval of its own and approvals may be switched
# off in a profile, so the question before a change is the agent's to ask; its card shows in the app either way.
RULES = (
    "[Nói từ iPad, có thể nghe nhầm: số hoặc tên không hợp lý thì hỏi lại. \"Cái này\" là phần tử đang chọn. Đọc model thì làm ngay. "
    "Trước khi SỬA model phải gọi tool clarify một lần, nêu rõ sửa gì và bao nhiêu phần tử, lựa chọn \"Duyệt\" và \"Không\"; "
    "được Duyệt mới sửa, và chỉ sửa đúng phần đã nêu. Mỗi đoạn code gửi vào Revit có dòng đầu \"// Tiêu đề: <việc đang làm>\". "
    "Trả lời ngắn: người dùng đang xem trên hình PC.]")
_one = threading.Lock()


def bind(root: Path, session: str, port: int, pid: int, title: str = "", year: str = "", running: bool = False) -> bool:
    """The chat works in this Revit from now on: the choice the desktop app's "Revit" box makes.

    The file's path stays open (None): koso's client fills it in with its next command. Reading it here would need
    `send_code_to_revit`. It is saved again for the same Revit too, where another file may be on top by now.
    A turn that is running keeps the Revit it works in, or the rest of its commands would land in this one."""
    source = Path(root) / "koso" / "tools" / "revit_mcp.py"
    if not source.is_file():
        return False
    client = _load("koso_remote_pc_revit_mcp", source)
    chat = client.chat_root_id(session, Path(root))
    if not (running and client.load_bindings(Path(root)).get(chat)):
        client.save_binding(Path(root), chat, {"port": port, "pid": pid, "path": None, "title": title, "year": year, "set_by": "user"})
    return True


def _send(port: int, method: str, params: dict, timeout: float) -> dict:
    return screen.ask(port, method, params, timeout)


def _view(title: str) -> str:
    """'file - view' of Revit's window title; empty on its Home page or with nothing open."""
    hit = re.search(r"\[(.+)\]\s*$", title)
    name = hit.group(1).strip() if hit else ""
    return "" if name.lower() == "home" else name


def _name(element: dict) -> str:
    kind = str(element.get("Category") or "").strip()
    return " ".join(p for p in (_KINDS.get(kind.lower(), kind), str(element.get("Name") or "").strip()) if p) or "Phần tử"


def current() -> dict:
    """state: ok | none (nothing selected) | busy | no_view | no_mcp | no_revit; `context` is what the agent is told."""
    on_top = screen.foreground_pid()
    window = next((each for each in screen.windows() if each.pid == on_top), None)
    if window is None:
        return {"state": "no_revit", "count": 0, "context": ""}
    where = _view(window.title)
    if not where:  # the command below opens an error box in Revit when no document is open
        return {"state": "no_view", "count": 0, "context": ""}
    port = screen.mcp_port(window.pid)
    if port is None:
        return {"state": "no_mcp", "count": 0, "context": f"Revit đang mở: {where} (MCP đang tắt)."}
    year = next(iter(re.findall(r"Revit\D*(20\d\d)", window.title)), "")
    found = {"port": port, "pid": window.pid, "year": year, "where": where}
    head = f"Revit {year} đang mở, cổng MCP {port}: {where}.".replace("  ", " ")
    try:
        if window.dialog:  # a question would wait inside Revit until the dialog is closed
            raise OSError("a dialog is open")
        with _one:
            reply = _send(port, "get_selected_elements", {"limit": MOST}, TIMEOUT_S)
        elements = reply.get("result")
        if not isinstance(elements, list):
            raise ValueError("no list")
    except (OSError, ValueError):
        return {**found, "state": "busy", "count": 0, "context": f"{head} Không đọc được phần tử đang chọn ({'đang mở hộp thoại' if window.dialog else 'Revit bận'})."}
    elements = [e for e in elements if isinstance(e, dict)]
    if not elements:
        return {**found, "state": "none", "count": 0, "context": f"{head} Không có phần tử nào đang chọn."}
    kinds = Counter(map(_name, elements)).most_common()
    first, many = kinds[0]
    count = f"{len(elements)}{'+' if len(elements) >= MOST else ''}"
    label = first if len(elements) == 1 else f"{many} {first}" + (f" + {len(kinds) - 1} loại khác" if len(kinds) > 1 else "")
    detail = f"Id {elements[0].get('Id')}" if len(elements) == 1 else f"{count} phần tử"
    ids = ", ".join(str(e.get("Id")) for e in elements[:LISTED])
    more = f" và {len(elements) - LISTED} phần tử nữa" if len(elements) > LISTED else ""
    summary = "; ".join(f"{n} {name}" for name, n in kinds[:8])
    return {**found, "state": "ok", "count": len(elements), "label": label, "detail": detail,
            "context": f"{head} Đang chọn {count} phần tử: {summary}. Id: {ids}{more}."}
