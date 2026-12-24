"""koso_remote_pc: what is selected in Revit, and the routes. No Revit is needed."""
import importlib.util
import sys
import tempfile
import threading
import unittest
from pathlib import Path
from unittest import mock

DASH = Path(__file__).resolve().parents[1] / "hermes_plugins" / "koso_remote_pc" / "dashboard"


def load(name):
    spec = importlib.util.spec_from_file_location(f"koso_pc_test_{name}", DASH / f"{name}.py")
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


pick = load("revit_pick")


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
        app = FastAPI()
        app.include_router(self.api.router)
        self.client = TestClient(app)

    def test_nothing_is_recorded_or_replayed(self):
        for path in ("/steps", "/steps/5/after", "/steps/5/out1", "/steps/5/brief"):
            self.assertEqual(self.client.get(path).status_code, 404, path)
        self.assertNotIn("koso-pc-steps", [t.name for t in threading.enumerate()])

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
