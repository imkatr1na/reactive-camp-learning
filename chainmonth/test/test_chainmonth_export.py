import importlib.util
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import subprocess
import sys
import tempfile
from threading import Thread
import unittest


ROOT = Path(__file__).resolve().parents[1]
EXPORTER = ROOT / "script/chainmonth_export.py"
spec = importlib.util.spec_from_file_location("chainmonth_export", EXPORTER)
exporter = importlib.util.module_from_spec(spec)
spec.loader.exec_module(exporter)
CALLBACK = "0x" + "1" * 40


class ExportTest(unittest.TestCase):
    def setUp(self):
        self.snapshot = json.loads((ROOT / "test/fixtures/chainmonth_month_end.json").read_text())
        self.calls = []
        self.failure = None
        test = self

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def do_POST(self):
                request = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                test.calls.append((self.path, request))
                response = {"jsonrpc": "2.0", "id": request["id"], "result": test.answer(self.path, request)}
                encoded = json.dumps(response).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(encoded)))
                self.end_headers()
                self.wfile.write(encoded)

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.thread = Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.url = f"http://127.0.0.1:{self.server.server_port}"
        self.addCleanup(self.close_server)

    def close_server(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()

    def answer(self, path, request):
        method, params = request["method"], request["params"]
        if method == "eth_chainId":
            return hex(1 if self.failure == "chain" and path == "/source" else 11155111)
        if method == "eth_getBlockByNumber":
            if path == "/source":
                if self.failure == "missing":
                    return None
                block = int(params[0], 16)
                timestamp = self.snapshot["blockTimestamps"][f"11155111:{block}"]
                return {"number": params[0], "hash": "0x" + "2" * 64, "timestamp": hex(timestamp)}
            block_hash = "3" if self.failure == "reorg" and params[0] == "0x10" else "1"
            return {"number": "0x10", "hash": "0x" + block_hash * 64, "timestamp": "0x1"}
        if method == "eth_call":
            data = params[0]["data"]
            if self.failure == "abi":
                return "0x"
            if data == exporter.COUNT_SELECTOR:
                return "0x" + format(len(self.snapshot["transfers"]), "064x")
            index = int(data[10:], 16)
            transfer = self.snapshot["transfers"][index]
            values = []
            for field in exporter.FIELDS:
                value = transfer[field]
                values.append(int(value, 16) if isinstance(value, str) and value.startswith("0x") else int(value))
            return "0x" + "".join(format(value, "064x") for value in values)
        raise AssertionError(f"Unexpected method {method}")

    def run_export(self):
        return subprocess.run(
            [sys.executable, str(EXPORTER), "--callback", CALLBACK,
             "--destination-rpc", self.url + "/destination", "--source-rpc", self.url + "/source",
             "--destination-chain", "11155111"],
            capture_output=True, text=True, check=False,
        )

    def test_exported_snapshot_generates_the_monthly_report(self):
        result = self.run_export()
        self.assertEqual(result.returncode, 0, result.stderr)
        snapshot = json.loads(result.stdout)
        self.assertEqual(len(snapshot["transfers"]), 3)
        self.assertEqual(snapshot["blockTimestamps"], self.snapshot["blockTimestamps"])
        self.assertEqual(snapshot["destination"]["blockNumber"], "0x10")
        calls = [request for path, request in self.calls if request["method"] == "eth_call"]
        self.assertEqual(len(calls), 4)
        self.assertTrue(all(request["params"][1] == "0x10" for request in calls))
        self.assertEqual(sum(path == "/source" and request["method"] == "eth_getBlockByNumber" for path, request in self.calls), 2)
        self.assertTrue(all(request["method"] in {"eth_chainId", "eth_call", "eth_getBlockByNumber"} for path, request in self.calls))

        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "ledger.json"
            path.write_text(result.stdout)
            report = subprocess.run([sys.executable, str(ROOT / "script/chainmonth_report.py"), str(path),
                                     "--timezone", "Asia/Shanghai"], capture_output=True, text=True)
        self.assertEqual(report.returncode, 0, report.stderr)
        rows = json.loads(report.stdout)["rows"]
        self.assertEqual([(row["month"], row["netRaw"]) for row in rows],
                         [("2026-11", "25"), ("2026-12", "-9"), ("2026-12", "4")])

    def test_wrong_chain_missing_block_and_bad_abi_fail_without_partial_output(self):
        for failure in ("chain", "missing", "abi"):
            with self.subTest(failure=failure):
                self.failure = failure
                result = self.run_export()
                self.assertEqual(result.returncode, 2)
                self.assertEqual(result.stdout, "")
                self.assertIn("chainmonth_export:", result.stderr)

    def test_destination_reorg_rejects_the_snapshot(self):
        self.failure = "reorg"
        result = self.run_export()
        self.assertEqual(result.returncode, 2)
        self.assertEqual(result.stdout, "")
        self.assertIn("destination block changed", result.stderr)

    def test_empty_ledger_exports_an_empty_snapshot(self):
        self.snapshot["transfers"] = []
        result = self.run_export()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout)["transfers"], [])
        self.assertEqual(json.loads(result.stdout)["blockTimestamps"], {})
