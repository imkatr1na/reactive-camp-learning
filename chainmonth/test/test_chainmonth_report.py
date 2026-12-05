import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
REPORT = ROOT / "script/chainmonth_report.py"
FIXTURE = ROOT / "test/fixtures/chainmonth_month_end.json"


class ChainMonthReportTest(unittest.TestCase):
    def run_report(self, timezone="Asia/Shanghai", snapshot=None):
        with tempfile.TemporaryDirectory() as directory:
            path = FIXTURE
            if snapshot is not None:
                path = Path(directory) / "snapshot.json"
                path.write_text(json.dumps(snapshot), encoding="utf-8")
            return subprocess.run(
                [sys.executable, str(REPORT), str(path), "--timezone", timezone],
                capture_output=True, text=True, check=False,
            )

    def load_fixture(self):
        return json.loads(FIXTURE.read_text(encoding="utf-8"))

    def report_rows(self, **options):
        result = self.run_report(**options)
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(result.stdout)["rows"]

    def test_source_block_time_and_timezone_set_the_month(self):
        rows = self.report_rows()
        self.assertEqual(
            [(row["month"], row["incomingRaw"], row["outgoingRaw"], row["netRaw"]) for row in rows],
            [("2026-11", "25", "0", "25"), ("2026-12", "0", "9", "-9"), ("2026-12", "4", "0", "4")],
        )
        utc_rows = self.report_rows(timezone="UTC")
        self.assertEqual([row["month"] for row in utc_rows], ["2026-11", "2026-11"])
        self.assertEqual(utc_rows[0]["netRaw"], "16")
        self.assertNotEqual(utc_rows[0]["token"], utc_rows[1]["token"])

    def test_duplicate_log_is_counted_once_and_amounts_remain_exact(self):
        snapshot = self.load_fixture()
        transfer = snapshot["transfers"][0]
        transfer["amount"] = str(2**200 + 1)
        snapshot["transfers"].append(dict(transfer, sourceTxHash=str(int(transfer["sourceTxHash"], 16))))
        rows = self.report_rows(snapshot=snapshot)
        self.assertEqual(sum(row["transferCount"] for row in rows), 3)
        self.assertEqual(rows[0]["incomingRaw"], str(2**200 + 1))

    def test_missing_source_timestamp_rejects_the_report(self):
        snapshot = self.load_fixture()
        del snapshot["blockTimestamps"]["11155111:101"]
        result = self.run_report(snapshot=snapshot)
        self.assertEqual(result.returncode, 2)
        self.assertEqual(result.stdout, "")
        self.assertIn("missing source block timestamp for 11155111:101", result.stderr)

    def test_conflicting_duplicate_is_rejected(self):
        snapshot = self.load_fixture()
        snapshot["transfers"].append(dict(snapshot["transfers"][0], amount="26"))
        result = self.run_report(snapshot=snapshot)
        self.assertEqual(result.returncode, 2)
        self.assertEqual(result.stdout, "")
        self.assertIn("conflicting records", result.stderr)
