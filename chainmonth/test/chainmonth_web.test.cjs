const test = require("node:test");
const assert = require("node:assert/strict");
const { execFileSync } = require("node:child_process");
const { resolve } = require("node:path");
const { validate, formatRaw } = require("../web/report-data.js");

function fixture() {
  return JSON.parse(execFileSync("python3", ["script/chainmonth_report.py", "test/fixtures/chainmonth_month_end.json", "--timezone", "Asia/Shanghai", "--budgets", "test/fixtures/chainmonth_budgets.json"], { cwd: resolve(__dirname, ".."), encoding: "utf8" }));
}

test("accepts the existing report and budget output", () => {
  const report = validate(fixture());
  assert.equal(report.rows.length, 3);
  assert.equal(report.rows[1].budgetStatus, "exceeded");
  assert.equal(report.rows[1].overBudgetRaw, "1");
  assert.equal(report.rows[2].remainingBudgetRaw, "5");
});

test("preserves exact integers beyond JavaScript Number precision", () => {
  const report = fixture();
  const amount = (2n ** 200n + 1n).toString();
  report.rows[0].incomingRaw = amount;
  report.rows[0].netRaw = amount;
  assert.equal(validate(report).rows[0].incomingRaw, amount);
  assert.equal(formatRaw(amount).replaceAll(",", ""), amount);
  assert.equal(formatRaw("-12345"), "-12,345");
});

test("rejects inconsistent, duplicate and incomplete rows", () => {
  const wrongNet = fixture();
  wrongNet.rows[0].netRaw = "24";
  assert.throws(() => validate(wrongNet), /净额/);
  const wrongBudget = fixture();
  wrongBudget.rows[1].budgetStatus = "within_budget";
  assert.throws(() => validate(wrongBudget), /预算状态/);
  const duplicate = fixture();
  duplicate.rows.push({ ...duplicate.rows[0] });
  assert.throws(() => validate(duplicate), /重复/);
  const incomplete = fixture();
  delete incomplete.rows[1].remainingBudgetRaw;
  assert.throws(() => validate(incomplete), /不完整/);
});

test("handles an empty report and rejects an unsafe numeric amount", () => {
  assert.deepEqual(validate({ timezone: "UTC", rows: [] }).rows, []);
  const unsafe = fixture();
  unsafe.rows[0].incomingRaw = 9007199254740992;
  assert.throws(() => validate(unsafe), /整数字符串/);
  assert.throws(() => validate({ transfers: [] }), /月报 JSON/);
});
