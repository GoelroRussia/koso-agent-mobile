"""koso_remote_pc dashboard router with a fake RustDesk. Needs FastAPI; skipped where it is absent."""
import importlib.util
import subprocess
import unittest
from pathlib import Path
from unittest import mock

API_FILE = (Path(__file__).resolve().parents[1] / "hermes_plugins" / "koso_remote_pc" / "dashboard"
            / "plugin_api.py")

try:
    from fastapi import FastAPI
    from fastapi.testclient import TestClient
except Exception:  # noqa: BLE001 - optional dependency of this test only
    FastAPI = None  # type: ignore[assignment]


@unittest.skipIf(FastAPI is None, "FastAPI is not installed")
class RemotePcPluginTest(unittest.TestCase):
    def setUp(self):
        spec = importlib.util.spec_from_file_location("koso_remote_pc_api", API_FILE)
        self.api = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.api)
        app = FastAPI()
        app.include_router(self.api.router)
        self.client = TestClient(app)

    def ask(self, exe="rustdesk.exe", **run):
        with mock.patch.object(self.api, "rustdesk_exe", return_value=exe), \
                mock.patch.object(self.api.subprocess, "run", **run) as called:
            return self.client.get("/status").json(), called

    @staticmethod
    def out(data: bytes):
        return {"return_value": subprocess.CompletedProcess([], 0, stdout=data)}

    def test_reads_the_id_and_runs_only_get_id(self):
        body, called = self.ask(**self.out(b"123456789\r\n"))
        self.assertEqual(body, {"api": 1, "engine": "rustdesk", "installed": True, "id": "123456789"})
        self.assertEqual(called.call_args.args[0], ["rustdesk.exe", "--get-id"])

    def test_no_rustdesk(self):
        body, called = self.ask(exe=None, **self.out(b""))
        self.assertEqual((body["installed"], body["id"]), (False, ""))
        called.assert_not_called()

    def test_unusable_output_and_timeout_give_no_id(self):
        for data in (b"", b"failed to connect: x", b"12/../3456789"):
            self.assertEqual(self.ask(**self.out(data))[0]["id"], "")
        self.assertEqual(self.ask(side_effect=subprocess.TimeoutExpired("x", 1))[0]["id"], "")


if __name__ == "__main__":
    unittest.main()
