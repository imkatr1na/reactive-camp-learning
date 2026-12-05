# ChainMonth

ChainMonth 是基于 Reactive Builder Camp 的 ERC-20 钱包记账原型。它通过 Xfers 监听 Sepolia 上指定代币的转入和转出，用经过认证的回调保存逐笔记录，并按源链 ID、交易哈希和日志索引去重。

## 本地验证

需要已安装 Foundry、Python 3 和 Node.js。从学习仓库根目录运行以下命令。合约测试使用本地模拟系统和回调代理。

```bash
git submodule update --init --recursive
cd chainmonth
forge test
python3 -B -m unittest discover -s test -p 'test_chainmonth_*.py' -v
node --test test/chainmonth_web.test.cjs
```

## 查看离线月报

```bash
python3 script/chainmonth_report.py test/fixtures/chainmonth_month_end.json --timezone Asia/Shanghai
```

月报按源链区块时间归入自然月，逐钱包、逐代币汇总转入、转出和净额。示例输入用 `transfers` 存放 `walletTransferAt` 的记录，用 `blockTimestamps` 存放以 `chainId:blockNumber` 为键的 Unix 秒数。输出金额采用代币最小单位，默认时区是 UTC。

此版本通过本地测试演示，月报直接读取快照中的时间戳。只读链上导出器的用法见下文，预算提醒的用法见下文。

项目基于 [Reactive Builder Camp](https://github.com/ethpanda-org/reactive-builder-camp) 和 [Reactive Omni Solidity 库](https://github.com/Reactive-Network/reactive-lib-omni)。

## 只读导出链上账本

使用已部署的新版 XfersCallback 地址、目标链 RPC 和源链 RPC。以下示例的目标链 ID 为 Sepolia，实际使用时应填写回调合约所在链的 ID。

```bash
python3 script/chainmonth_export.py --callback "$CALLBACK_ADDR" --destination-chain 11155111 --destination-rpc "$DESTINATION_RPC_URL" --source-rpc "$SOURCE_RPC_URL" > ledger.json && python3 script/chainmonth_report.py ledger.json --timezone Asia/Shanghai
```

导出器默认读取目标链的 finalized 区块，在同一个区块高度读取记录数量和全部记录，并在完成时复核目标区块哈希。源链区块时间按区块号查询。账本自身未保存源链区块哈希，源链历史重组的核对仍需进一步实现。源链 RPC 需要提供对应历史区块，目标链 RPC 需要支持 finalized 和该区块的合约读取。

当前导出到月报的完整流程已通过本地模拟 RPC 验证。已完成从已部署合约导出数据并导入页面的验证。预算提醒的用法见下文。

```bash
python3 -B -m unittest discover -s test -p 'test_chainmonth_*.py' -v
```

## 月度预算提醒

运行随附的上海时区预算示例。

```bash
python3 script/chainmonth_report.py test/fixtures/chainmonth_month_end.json --timezone Asia/Shanghai --budgets test/fixtures/chainmonth_budgets.json
```

预算文件包含 `timezone` 和 `budgets`。每条预算用 `month`、`sourceChainId`、`wallet` 和 `token` 指定适用范围，`limitRaw` 填写代币最小单位的非负整数。预算时区应与月报时区一致。重复配置同一个范围会报错。

配置预算的行会增加 `budgetRaw`、`remainingBudgetRaw`、`overBudgetRaw` 和 `budgetStatus`。状态为 `within_budget`、`at_limit` 或 `exceeded`。预算按当月总转出金额计算，转入金额单独统计。剩余额度最低为零，超额金额另列。预算为零时，发生支出即超额。设置了预算但没有交易的月份也会显示。

示例中第一种代币在 2026 年 12 月支出 9、预算 8，因此超额 1。第二种代币预算 5、支出 0，剩余额度为 5。提醒根据已记录的转账生成。

## 页面运行与演示

以下命令在项目目录 `chainmonth/` 中执行。如果使用已有 Camp Codespace，项目目录为 `/workspaces/codespaces-blank/reactive-builder-camp/starter`。

1. 启动月度账本页面。保留这个终端运行服务器。

   ```bash
   python3 -m http.server 8080 --directory web
   ```

   在本机打开 http://localhost:8080/。在 Codespaces 中打开“端口”面板，找到 8080，点击“在浏览器中打开”。预览链接依赖 Codespace 和服务器持续运行。

2. 在另一个终端进入同一个项目目录，生成包含预算的示例月报。

   ```bash
   python3 script/chainmonth_report.py test/fixtures/chainmonth_month_end.json --timezone Asia/Shanghai --budgets test/fixtures/chainmonth_budgets.json > chainmonth-demo.json
   ```

3. 在页面点击“导入月报 JSON”，选择 `chainmonth-demo.json`。使用 Codespaces 时，先在文件列表中找到这个文件，右键选择 Download，将文件下载到本机。

4. 切到 2026 年 12 月。地址末尾为 `1000` 的代币显示转出 9、预算 8、超额 1。地址末尾为 `2000` 的代币显示转入 4、支出 0、剩余额度 5。切到 11 月可看到第一种代币转入 25。

页面初始显示随附示例，导入后显示所选文件名和月报时区。金额以代币最小单位显示，使用整数精度处理。导入文件在当前浏览器中读取。

## 当前验证范围

已通过 20 项合约测试、13 项导出及月报相关测试和 4 项页面数据测试。页面月份切换、月报文件导入和预算提示已完成本地演示验收。

已完成真实测试网转入、转出和页面导入验收。源链历史重组核对尚未实现。

## 测试网验收记录

- Lasna Monitor 为 0xab0e90a320570765f3ef0a9247ba1df47c522f31
- Sepolia Callback 为 0x24bdeff758d2e6eb6589743d168f0a0853d36d57
- Sepolia CTT 为 0x38b3d4f7e9131b9c274ebd0e927d44226249f2b2
- 回调 Gas 上限已修复为 3000000，修复后 20 项合约测试通过。
- 真实账本验证为 2 笔转账，转入和转出各 1 CTT，净额为 0。
- 单文件页面位于 web/chainmonth-standalone.html，下载后直接打开，导入 chainmonth-live-report.json。
- 源链历史重组核对尚未实现。

## 保护措施与测试

- 防误触发。校验系统调用者、源链、代币、事件格式及指定钱包，忽略无关转账和自身转账。
- 防重复。Monitor 与 Callback 分别按源链 ID、交易哈希及日志索引去重。重复事件不增加次数或金额。
- 金额上限。owner 调用 setVolumeLimits(singleLimit, totalLimit)，配置单次和累计自动处理金额上限。金额采用代币最小单位，0 表示关闭对应上限。
- 累计金额包含转入和转出，从合约启用至今累计。次数上限由 remaining 控制。
- 超过金额上限的事件会被跳过。达到累计上限或次数上限时，将 remaining 置零并取消订阅。
- 测试覆盖正常执行、错误地址与格式、重复事件、单次超额、累计超额、达到上限暂停及 owner 恢复。

## 出问题怎么办

余额、储备不足或欠费时，网络可能暂停处理事件或投递回调。先查询对应系统合约或回调代理的 debt、reserves，以及业务合约余额。通过对应系统合约或代理的 depositTo(业务合约地址) 补充资金并清偿欠费，再核对处理状态。

次数用完后，owner 调用 updateLimit 设置新次数并恢复订阅。累计金额额度用完后，先通过 setVolumeLimits 提高累计上限，再调用 updateLimit 恢复。单次上限需要调整时也由 owner 修改。

目标链交易失败时，检查 CallbackFailure 和执行轨迹，核对授权、Gas 上限及资金。本项目曾因回调 Gas 不足失败，调整为 3000000 后重新部署并完成真实验收。Monitor 已成功发出请求后，目标链执行失败不会回滚 Monitor 的次数、累计金额及去重标记。恢复监听后需要人工核对漏记事件，并制定受控补记方案。

金额保护限制自动回调处理的范围。源钱包转账发生在监听之前，因此跳过的事件仍需人工核对，当前账本可能只覆盖额度内事件。月度预算提醒使用离线月报计算。

本次新增金额保护的验证范围为 Foundry 本地测试。启用链上金额保护需部署更新版本并配置 setVolumeLimits。此前 README 中的测试网地址对应此前已验收版本。
