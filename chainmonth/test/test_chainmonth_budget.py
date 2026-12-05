import copy
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
FIXTURES = ROOT / "test/fixtures"


class BudgetTest(unittest.TestCase):
    def setUp(self):
        self.snapshot = json.loads((FIXTURES / "chainmonth_month_end.json").read_text())
        self.config = json.loads((FIXTURES / "chainmonth_budgets.json").read_text())

    def run_report(self, config=None):
        with tempfile.TemporaryDirectory() as directory:
            snapshot = Path(directory) / "snapshot.json"
            budgets = Path(directory) / "budgets.json"
            snapshot.write_text(json.dumps(self.snapshot))
            budgets.write_text(json.dumps(self.config if config is None else config))
            return subprocess.run(
                [sys.executable, str(ROOT / "script/chainmonth_report.py"), str(snapshot),
                 "--timezone", "Asia/Shanghai", "--budgets", str(budgets)],
                capture_output=True, text=True, check=False,
            )

    def rows(self):
        result = self.run_report()
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(result.stdout)["rows"]

    def test_below_exactly_at_and_above_budget(self):
        for limit, status, remaining, excess in (
            (10, "within_budget", "1", "0"),
            (9, "at_limit", "0", "0"),
            (8, "exceeded", "0", "1"),
        ):
            with self.subTest(limit=limit):
                self.config["budgets"][0]["limitRaw"] = str(limit)
                rows = self.rows()
                december = rows[1]
                self.assertEqual(december["outgoingRaw"], "9")
                self.assertEqual(december["budgetStatus"], status)
                self.assertEqual(december["remainingBudgetRaw"], remaining)
                self.assertEqual(december["overBudgetRaw"], excess)
                self.assertNotIn("budgetRaw", rows[0])
                self.assertEqual(rows[2]["remainingBudgetRaw"], "5")

    def test_income_does_not_offset_spending_and_large_amounts_are_exact(self):
        amount = 2**200 + 1
        self.snapshot["transfers"][1]["amount"] = str(amount)
        income = dict(self.snapshot["transfers"][0], sourceBlockNumber=101, sourceTxHash="0xaaa", amount=str(amount * 2))
        self.snapshot["transfers"].append(income)
        self.config["budgets"][0]["limitRaw"] = str(amount - 1)
        december = self.rows()[1]
        self.assertEqual(december["netRaw"], str(amount))
        self.assertEqual(december["budgetStatus"], "exceeded")
        self.assertEqual(december["overBudgetRaw"], "1")

    def test_zero_budget_and_a_month_without_transfers(self):
        budget = self.config["budgets"][0]
        budget["month"] = "2027-01"
        budget["limitRaw"] = "0"
        january = self.rows()[-1]
        self.assertEqual(january["month"], "2027-01")
        self.assertEqual(january["transferCount"], 0)
        self.assertEqual(january["budgetStatus"], "at_limit")
        budget["month"] = "2026-12"
        december = self.rows()[1]
        self.assertEqual(december["budgetStatus"], "exceeded")
        self.assertEqual(december["overBudgetRaw"], "9")

    def test_budgets_are_separate_for_chain_wallet_and_token(self):
        for field, value in (
            ("sourceChainId", 1),
            ("wallet", "0x" + "3" * 40),
            ("token", "0x" + "4" * 40),
        ):
            with self.subTest(field=field):
                config = copy.deepcopy(self.config)
                config["budgets"] = [dict(config["budgets"][0], **{field: value})]
                result = self.run_report(config)
                self.assertEqual(result.returncode, 0, result.stderr)
                rows = json.loads(result.stdout)["rows"]
                configured = [row for row in rows if "budgetStatus" in row]
                self.assertEqual(len(configured), 1)
                self.assertEqual(configured[0]["transferCount"], 0)
                self.assertEqual(configured[0]["remainingBudgetRaw"], "8")

    def test_invalid_or_ambiguous_configuration_is_rejected(self):
        for field, value in (("limitRaw", "-1"), ("limitRaw", "1.5"), ("month", "2026-13"), ("wallet", "bad")):
            with self.subTest(field=field, value=value):
                config = copy.deepcopy(self.config)
                config["budgets"][0][field] = value
                result = self.run_report(config)
                self.assertEqual(result.returncode, 2)
                self.assertEqual(result.stdout, "")
        config = copy.deepcopy(self.config)
        config["budgets"].append(dict(config["budgets"][0]))
        self.assertIn("duplicate budget", self.run_report(config).stderr)
        config["timezone"] = "UTC"
        self.assertIn("timezone must match", self.run_report(config).stderr)
