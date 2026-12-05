# ChainMonth

ChainMonth 是基于 Reactive Builder Camp 的 ERC-20 钱包记账原型。它通过 Xfers 监听 Sepolia 上指定代币的转入和转出，用经过认证的回调保存逐笔记录，并按源链 ID、交易哈希和日志索引去重。

## 本地验证

从学习仓库根目录运行以下命令。合约测试使用本地模拟系统和回调代理。

```bash
git submodule update --init --recursive
cd chainmonth
forge test
python3 -B -m unittest discover -s test -p test_chainmonth_report.py -v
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

当前导出到月报的完整流程已通过本地模拟 RPC 验证。连接已部署合约的验证仍待进行。预算提醒的用法见下文。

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
