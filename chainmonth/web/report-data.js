(function (root) {
  "use strict";

  function unsigned(value) {
    if (typeof value !== "string" || !/^[0-9]+$/.test(value)) throw new Error("金额须为最小单位的非负整数字符串");
    return BigInt(value);
  }

  function validate(report) {
    if (!report || typeof report.timezone !== "string" || !Array.isArray(report.rows)) throw new Error("请导入 chainmonth_report.py 生成的月报 JSON");
    try { new Intl.DateTimeFormat("zh-CN", { timeZone: report.timezone }); }
    catch { throw new Error("月报时区无效"); }
    const seen = new Set();
    const rows = report.rows.map((row) => {
      if (!row || typeof row.month !== "string" || !/^[0-9]{4}-(0[1-9]|1[0-2])$/.test(row.month)) throw new Error("月报月份无效");
      if (!Number.isSafeInteger(row.sourceChainId) || row.sourceChainId <= 0 || !Number.isSafeInteger(row.transferCount) || row.transferCount < 0) throw new Error("链 ID 或转账笔数无效");
      for (const field of ["wallet", "token"]) {
        if (typeof row[field] !== "string" || !/^0x[0-9a-fA-F]{40}$/.test(row[field])) throw new Error("钱包或代币地址无效");
      }
      const incoming = unsigned(row.incomingRaw);
      const outgoing = unsigned(row.outgoingRaw);
      if (typeof row.netRaw !== "string" || !/^-?[0-9]+$/.test(row.netRaw) || BigInt(row.netRaw) !== incoming - outgoing) throw new Error("月报净额与收支不一致");
      const normalized = { ...row, wallet: row.wallet.toLowerCase(), token: row.token.toLowerCase() };
      const key = [row.month, row.sourceChainId, normalized.wallet, normalized.token].join("/");
      if (seen.has(key)) throw new Error("同一月份、钱包和代币存在重复汇总行");
      seen.add(key);
      const budgetFields = ["budgetRaw", "remainingBudgetRaw", "overBudgetRaw", "budgetStatus"];
      if (budgetFields.some((field) => Object.hasOwn(row, field))) {
        if (!budgetFields.every((field) => Object.hasOwn(row, field))) throw new Error("预算字段不完整");
        const limit = unsigned(row.budgetRaw);
        const remaining = limit > outgoing ? limit - outgoing : 0n;
        const excess = outgoing > limit ? outgoing - limit : 0n;
        const status = outgoing > limit ? "exceeded" : outgoing === limit ? "at_limit" : "within_budget";
        if (unsigned(row.remainingBudgetRaw) !== remaining || unsigned(row.overBudgetRaw) !== excess || row.budgetStatus !== status) throw new Error("预算状态与支出金额不一致");
      }
      return normalized;
    });
    return { timezone: report.timezone, rows };
  }

  function formatRaw(value) {
    return BigInt(value).toString().replace(/\B(?=(\d{3})+(?!\d))/g, ",");
  }

  const api = { validate, formatRaw };
  if (typeof module !== "undefined" && module.exports) module.exports = api;
  else root.ChainMonthData = api;
})(globalThis);
