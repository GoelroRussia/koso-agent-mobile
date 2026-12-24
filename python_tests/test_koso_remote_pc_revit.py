"""koso_remote_pc: Revit steps with pictures, the current selection, and their routes. No Revit is needed."""
import importlib.util
import os
import sqlite3
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

DASH = Path(__file__).resolve().parents[1] / "hermes_plugins" / "koso_remote_pc" / "dashboard"
os.environ["KOSO_PC_NO_RECORDER"] = "1"


def load(name):
    spec = importlib.util.spec_from_file_location(f"koso_pc_test_{name}", DASH / f"{name}.py")
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


steps, pick = load("revit_steps"), load("revit_pick")


class Journal:
    """The table koso-bim writes (koso/tools/mcp_log.py)."""

    def __init__(self, path):
        self.path = path
        self.run("CREATE TABLE calls (id INTEGER PRIMARY KEY AUTOINCREMENT, at REAL NOT NULL, app TEXT NOT NULL, cmd TEXT NOT NULL,"
                 " action TEXT, write INTEGER, params TEXT, session TEXT, profile TEXT, call_id TEXT, port INTEGER, title TEXT,"
                 " year TEXT, deadline REAL, ms INTEGER, ok INTEGER, note TEXT)")

    def run(self, sql, args=()):
        con = sqlite3.connect(self.path)
        try:
            with con:
                return con.execute(sql, args).lastrowid
        finally:
            con.close()

    def begin(self, *, write=1, app="Revit", port=8080):
        now = time.time()
        return self.run("INSERT INTO calls (at, app, cmd, write, port, deadline) VALUES (?,?,?,?,?,?)",
                        (now, app, "send_code_to_revit", write, port, now + 100))

    def finish(self, rid, ok=1):
        self.run("UPDATE calls SET ok = ?, ms = 5 WHERE id = ?", (ok, rid))


class RecorderTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.journal = Journal(self.root / "log.db")
        self.now, self.picture, self.asked = 0.0, b"idle", []
        self.shots = steps.Shots(self.root / "shots")
        self.rec = steps.Recorder(self.root / "log.db", self.shots, self.grab, clock=lambda: self.now)
        self.rec.tick()

    def grab(self, port):
        self.asked.append(port)
        return self.picture

    def tick(self, after=0.0):
        self.now += after
        self.rec.tick()

    def shot(self, rid, which):
        at = sqlite3.connect(self.root / "log.db")
        try:
            path = self.shots.path(rid, at.execute("SELECT at FROM calls WHERE id=?", (rid,)).fetchone()[0], which)
        finally:
            at.close()
        return path.read_bytes() if path.is_file() else None

    def test_a_write_gets_a_picture_before_and_after(self):
        rid = self.journal.begin()
        self.picture = b"old"
        self.tick()
        self.assertEqual(self.shot(rid, "before"), b"old")
        self.journal.finish(rid)
        self.picture = b"still drawing"
        self.tick()
        self.assertIsNone(self.shot(rid, "after"))  # Revit redraws first
        self.picture = b"new"
        self.tick(after=steps.SETTLE_S)
        self.assertEqual(self.shot(rid, "after"), b"new")
        self.assertEqual(self.asked, [8080, 8080])

    def test_the_next_command_ends_the_step_before_it(self):
        one = self.journal.begin()
        self.tick()
        self.journal.finish(one)
        self.tick()
        self.picture = b"between"
        two = self.journal.begin()
        self.tick()
        self.assertEqual((self.shot(one, "after"), self.shot(two, "before")), (b"between", b"between"))

    def test_another_revit_does_not_end_it(self):
        one = self.journal.begin(port=8080)
        self.tick()
        self.journal.finish(one)
        self.tick()
        self.journal.begin(port=8081)
        self.tick()
        self.assertIsNone(self.shot(one, "after"))

    def test_a_command_already_done_has_no_before(self):
        rid = self.journal.begin()
        self.journal.finish(rid)
        self.tick()
        self.tick(after=steps.SETTLE_S)
        self.assertEqual((self.shot(rid, "before"), self.shot(rid, "after")), (None, b"idle"))

    def test_reads_other_programs_and_old_rows_get_none(self):
        self.journal.begin(write=0)
        self.journal.begin(app="CAD")
        self.tick()
        late = steps.Recorder(self.root / "log.db", self.shots, self.grab, clock=lambda: self.now)
        late.tick()
        late.tick()
        self.assertEqual(self.asked, [])

    def test_no_picture_and_a_failing_camera_never_stop_it(self):
        self.picture = None
        one = self.journal.begin()
        self.tick()
        self.assertIsNone(self.shot(one, "before"))
        self.rec.grab = mock.Mock(side_effect=OSError("gone"))
        self.journal.begin()
        self.tick()
        self.rec.grab, self.picture = self.grab, b"back"
        three = self.journal.begin()
        self.tick()
        self.assertEqual(self.shot(three, "before"), b"back")

    def test_a_new_journal_starts_over(self):
        for _ in range(3):
            self.journal.begin()
        self.tick()
        (self.root / "log.db").unlink()
        self.tick()
        self.journal = Journal(self.root / "log.db")
        self.tick()
        rid = self.journal.begin()
        self.tick()
        self.assertEqual(self.shot(rid, "before"), b"idle")

    def test_only_the_newest_pictures_stay(self):
        shots = steps.Shots(self.root / "few", keep=2)
        for i in range(1, 5):
            shots.save(i, 100.0 + i, "before", b"x")
            os.utime(shots.path(i, 100.0 + i, "before"), (i, i))
            shots.trim()
        self.assertEqual(sorted(p.name for p in (self.root / "few").iterdir()), ["3-103-before.jpg", "4-104-before.jpg"])


class SelectionTest(unittest.TestCase):
    TITLE = "Autodesk Revit 2025.4 - [Tower - Structural Plan: 2F]"

    def ask(self, reply=None, title=TITLE, on_top=7, windows=None, error=None, dialog=False):
        self.sent = []

        def send(port, method, params, timeout):
            self.sent.append((port, method))
            if error:
                raise error
            return {"result": reply}

        window = pick.screen.Window(11, 7, title, False, dialog)
        with mock.patch.multiple(pick.screen, windows=lambda: [window] if windows is None else windows, foreground_pid=lambda: on_top,
                                 mcp_port=lambda pid: 8081), mock.patch.object(pick, "_send", send):
            return pick.current()

    def test_one_element(self):
        got = self.ask([{"Id": 284486, "UniqueId": "x", "Name": "500x500", "Category": "Structural Columns"}])
        self.assertEqual((got["state"], got["count"], got["port"], got["pid"], got["year"]), ("ok", 1, 8081, 7, "2025"))
        self.assertEqual(got["label"], "Cột 500x500")
        self.assertEqual(got["detail"], "Id 284486")
        self.assertIn("Tower - Structural Plan: 2F", got["context"])
        self.assertIn("284486", got["context"])
        self.assertIn("8081", got["context"])
        self.assertEqual(self.sent, [(8081, "get_selected_elements")])

    def test_many_elements_are_counted_by_kind(self):
        got = self.ask([{"Id": i, "Name": "500x500", "Category": "Structural Columns"} for i in range(30)]
                       + [{"Id": 99, "Name": "W200", "Category": "Something New"}])
        self.assertEqual(got["label"], "30 Cột 500x500 + 1 loại khác")
        self.assertEqual(got["detail"], "31 phần tử")
        self.assertIn("Something New W200", got["context"])
        self.assertLess(len(got["context"]), 1500)

    def test_nothing_selected_still_names_the_file(self):
        got = self.ask([])
        self.assertEqual((got["state"], got["count"]), ("none", 0))
        self.assertIn("Tower", got["context"])

    def test_revit_is_not_asked_without_an_open_view(self):
        # get_selected_elements opens an error box in Revit when no document is open.
        for title in ("Autodesk Revit 2025.4 - [Home]", "Autodesk Revit 2025.4", ""):
            self.assertEqual(self.ask([], title=title)["state"], "no_view", title)
            self.assertEqual(self.sent, [])

    def test_another_program_on_top(self):
        self.assertEqual(self.ask([], on_top=8)["state"], "no_revit")
        self.assertEqual(self.sent, [])

    def test_an_open_dialog_is_busy_and_nothing_is_asked(self):
        got = self.ask([{"Id": 1, "Name": "x", "Category": "Walls"}], dialog=True)
        self.assertEqual((got["state"], got["port"], self.sent), ("busy", 8081, []))
        self.assertIn("hộp thoại", got["context"])

    def test_busy_revit(self):
        got = self.ask(error=TimeoutError())
        self.assertEqual((got["state"], got["port"]), ("busy", 8081))
        self.assertIn("Tower", got["context"])


try:
    from fastapi import FastAPI
    from fastapi.testclient import TestClient
except Exception:  # noqa: BLE001 - optional dependency of this test only
    FastAPI = None  # type: ignore[assignment]


@unittest.skipIf(FastAPI is None, "FastAPI is not installed")
class RoutesTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.api = load("plugin_api")
        self.shots = self.api.steps.Shots(self.root / "shots")
        self.rows = [{"id": 5, "at": 1000.5, "app": "Revit", "label": "Đổi 8 cột", "action": "", "write": True, "params": "code", "session": "s1",
                      "profile": "p", "port": 8080, "title": "Tower", "year": "2025", "ms": 3200, "state": "ok", "note": "8/8", "cmd": "x"},
                     {"id": 4, "at": 990.0, "app": "Revit", "label": "Đọc", "action": "", "write": False, "params": "", "session": "s1",
                      "profile": "p", "port": 8080, "title": "Tower", "year": "2025", "ms": 20, "state": "ok", "note": "", "cmd": "y"},
                     {"id": 3, "at": 980.0, "app": "CAD", "label": "CAD", "action": "", "write": True, "params": "", "session": "s1",
                      "profile": "p", "port": None, "title": "", "year": "", "ms": 20, "state": "ok", "note": "", "cmd": "z"}]
        app = FastAPI()
        app.include_router(self.api.router)
        self.client = TestClient(app)
        for name, value in (("_shots", lambda: self.shots), ("_rows", lambda limit: self.rows[:limit])):
            patch = mock.patch.object(self.api, name, value)
            patch.start()
            self.addCleanup(patch.stop)

    def test_steps_are_revits_and_say_which_pictures_exist(self):
        self.shots.save(5, 1000.5, "after", b"\xff\xd8jpeg")
        got = self.client.get("/steps").json()["steps"]
        self.assertEqual([(s["id"], s["before"], s["after"]) for s in got], [(5, False, True)])
        self.assertEqual((got[0]["label"], got[0]["file"], got[0]["session"]), ("Đổi 8 cột", "Tower", "s1"))
        self.assertEqual([s["id"] for s in self.client.get("/steps?all=1").json()["steps"]], [5, 4])

    def test_a_picture_and_its_absence(self):
        self.shots.save(5, 1000.5, "after", b"\xff\xd8jpeg")
        self.assertEqual(self.client.get("/steps/5/after").json()["jpeg"], "/9hqcGVn")
        for path in ("/steps/5/before", "/steps/77/after", "/steps/5/..%2Fafter", "/steps/x/after"):
            self.assertIn(self.client.get(path).status_code, (404, 422), path)

    def test_the_brief_of_a_step_names_the_pictures(self):
        self.shots.save(5, 1000.5, "after", b"x")
        text = self.client.get("/steps/5/brief").json()["text"]
        for part in ("Đổi 8 cột", "Tower", "8/8", str(self.shots.path(5, 1000.5, "after")), "8080"):
            self.assertIn(part, text)
        self.assertNotIn("Ảnh trước", text)
        self.assertEqual(self.client.get("/steps/5/brief").json()["label"], "Đổi 8 cột")

    def test_selection(self):
        for context in ("", "Revit 2025"):
            with mock.patch.object(self.api.pick, "current", return_value={"state": "none", "context": context}):
                got = self.client.get("/selection").json()
            self.assertEqual((got["api"], got["state"]), (1, "none"))
            self.assertTrue(got["context"].startswith(context) and got["context"].endswith(self.api.pick.RULES))
            self.assertIn("clarify", got["context"])

    def test_bind_ties_the_chat_to_the_revit_without_asking_revit(self):
        tools = self.root / "koso" / "tools"
        tools.mkdir(parents=True)
        (tools / "revit_mcp.py").write_text(
            "saved = {}\n"
            "def chat_root_id(session, home): return 'root-of-' + session\n"
            "def load_bindings(root): return dict(saved)\n"
            "def save_binding(root, key, entry): saved[key] = {**entry, 'n': saved.get(key, {}).get('n', 0) + 1}\n", encoding="utf-8")
        self.addCleanup(sys.modules.pop, "koso_remote_pc_revit_mcp", None)
        body = {"session": "s1", "port": 8081, "pid": 7, "title": "Tower", "year": "2025"}
        with mock.patch.object(self.api, "_root", lambda: self.root), mock.patch.object(self.api.screen, "ask", side_effect=AssertionError):
            self.assertEqual(self.client.post("/bind", json={**body, "running": True}).json(), {"api": 1, "bound": True})
            saved = sys.modules["koso_remote_pc_revit_mcp"].saved
            entry = {"port": 8081, "pid": 7, "path": None, "title": "Tower", "year": "2025", "set_by": "user"}
            self.assertEqual(saved, {"root-of-s1": {**entry, "n": 1}})
            # Another file on top in the same Revit: the path of the first one must go.
            saved["root-of-s1"]["path"] = "C:/Tower.rvt"
            self.client.post("/bind", json={**body, "title": "Annex"})
            self.assertEqual(saved, {"root-of-s1": {**entry, "title": "Annex", "n": 2}})
            # A running turn stays in the Revit it works in.
            self.client.post("/bind", json={**body, "port": 8080, "pid": 9, "running": True})
            self.assertEqual(saved["root-of-s1"]["port"], 8081)
            for wrong in ({"port": 80}, {"pid": 0}, {"session": "../x"}, {"session": ""}):
                self.assertEqual(self.client.post("/bind", json={**body, **wrong}).status_code, 422, wrong)
        with mock.patch.object(self.api, "_root", lambda: self.root / "none"):
            self.assertFalse(self.client.post("/bind", json=body).json()["bound"])

    def test_a_client_that_failed_to_load_is_tried_again(self):
        tools = self.root / "koso" / "tools"
        tools.mkdir(parents=True)
        file = tools / "revit_mcp.py"
        file.write_text("raise OSError('half written')\n", encoding="utf-8")
        self.addCleanup(sys.modules.pop, "koso_remote_pc_revit_mcp", None)
        with self.assertRaises(OSError):
            pick.bind(self.root, "s1", 8081, 7)
        file.write_text("def chat_root_id(s, h): return s\ndef load_bindings(r): return {}\ndef save_binding(r, k, e): pass\n# whole\n", encoding="utf-8")
        self.assertTrue(pick.bind(self.root, "s1", 8081, 7))


if __name__ == "__main__":
    unittest.main()
