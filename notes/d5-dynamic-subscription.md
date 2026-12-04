# D5 动态订阅实验

完成日期为 2026-12-04。本次选择任务 B，验证合约在运行过程中根据收到的 Transfer 事件自动取消订阅。

## 实验方式

沿用 D4 已部署的 XfersMonitor 和 XfersCallback。本轮 Monitor 的处理上限为 3 次，D4 已成功处理 1 次，因此开始 D5 时 remaining 为 2、callbackCount 为 1。

本次再发送两笔各 5 CTT 的 Sepolia 转账。Monitor 处理每个事件后将 remaining 减 1，在累计第 3 次处理时自动调用 SYSTEM.unsubscribe()。触发退订的是本次第二笔转账的 Transfer 事件。

## 合约地址

| 合约 | 网络 | 地址 |
|---|---|---|
| CampTestToken（CTT） | Ethereum Sepolia，11155111 | `0x38b3d4f7e9131b9c274ebd0e927d44226249f2b2` |
| XfersMonitor | Lasna，5318007 | `0x428b99aff133f062fe9c7a97d9029c47c43c7034` |
| XfersCallback | Ethereum Sepolia，11155111 | `0x9eC6B78136E43859F6ce64E9A4255499bc524CD0` |

## 两次真实触发的交易证据

| 本次实验 | 源链转账 | Lasna 响应 | Sepolia 回调 |
|---|---|---|---|
| 第一次，5 CTT | [Transfer](https://sepolia.etherscan.io/tx/0xa6030bb121ff295fcf780fe0bb19823cb8739458fcb6383bc8dc35403e82ba2a) | [react()](https://lasna.reactscan.net/tx/0x93035c2f058c798329e95e293f654cc14c307d91702948fc2a55468ed162f7dc) | [TransferCallbackReceived](https://sepolia.etherscan.io/tx/0xd7442fe9c36164ff38509c9f72b498a31096bef953cb68b08e2a72340f8efb9c) |
| 第二次，5 CTT | [Transfer](https://sepolia.etherscan.io/tx/0x5cbe797f7614ebd3b7742f923a724db097f371ae26222df9a794fe2eb40fea81) | [react() 与自动退订](https://lasna.reactscan.net/tx/0xabebbff0791654f81489c313d8817ca7a5520117de1607de6e0a43bbe77b38b6) | [TransferCallbackReceived](https://sepolia.etherscan.io/tx/0xbb45e4b32e69ff2681a5c68c2b82d9555b1cafe32fec66501952167981493579) |

两笔 Lasna 响应交易的 refTx 分别对应上表的源链交易，回调事件记录的源交易哈希也分别匹配。两笔回调交易均为成功状态，核验时分别已有 22 和 10 个区块确认。

## 状态变化与退订结果

| 检查时点 | Monitor remaining | Callback callbackCount | 累计金额 |
|---|---:|---:|---:|
| D5 开始前 | 2 | 1 | 5 CTT |
| 本次第一次触发后 | 1 | 2 | 10 CTT |
| 本次第二次触发后 | 0 | 3 | 15 CTT |

累计金额包含 D4 的 5 CTT 和本次 D5 的两笔各 5 CTT。

最后一笔 Lasna 响应交易中，系统合约 `0x8888888888888888888888888888888888888888` 发出了 `Unsubscribe(address,uint256,address,uint256,uint256,uint256,uint256)` 事件。事件中的订阅者为上述 Monitor，来源链为 11155111，来源合约为上述 CTT，topic0 为 ERC-20 Transfer 签名，其余 topic 为 REACTIVE_IGNORE。

核验时，`rnk_getFilters` 返回的活动订阅配置中已没有该 Monitor，原过滤器 ID `0x5b7cfbe5e23423b3d52df843bfdc3051` 的 `rnk_getFilterById` 查询结果为 null。这与退订事件及 remaining 为 0 的状态相互对应。

## 如何防止无限执行和持续耗费余额

本轮处理上限为 3 次。react() 先检查 remaining，归零时直接返回；每次符合条件的事件处理后扣减次数，归零后主动调用 SYSTEM.unsubscribe()，取消相同来源链、CTT 合约及事件 topic 的订阅。正常退订后，后续匹配事件不再持续触发这条订阅，减少继续执行的费用。

react() 使用 onlySystem 限制调用方。setCallback() 和 updateLimit() 只允许 OWNER 调用，调整次数及重新订阅由所有者控制。本轮自动停止后，如果所有者重新设置正数上限，可以开始新一轮监听。

退订后 Monitor 仍有约 0.0493579 lREACT 的合约余额，表明这次停止由次数上限和主动退订触发。回调 gas 上限沿用 D4 修复后的 1,000,000，每次实际执行仍需支付网络费用。

## 官方机制参考

- [运行时修改订阅](https://dev.reactive.network/reactive-contracts#changing-subscriptions-at-runtime)
- [查询活动订阅的 RNK RPC 方法](https://dev.reactive.network/rnk-rpc-methods#rnk_getfilters)
- [执行费用说明](https://dev.reactive.network/economy)
