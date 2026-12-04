# D3 | Sepolia ERC-20 Transfer Monitoring

## 1. Objective

Deploy a Reactive Smart Contract on Lasna to monitor ERC-20 Transfer events on Ethereum Sepolia.

The contract automatically reacts to matching transfer events, records transfer amounts, and unsubscribes after processing three events.

## 2. Architecture

```text
Ethereum Sepolia
    |
    | ERC-20 Transfer Event
    v
Reactive Network (Lasna)
    |
    | Event Detection
    v
XfersMonitor.sol
    |
    | react()
    v
Record Transfer Volume
    |
    | After 3 Events
    v
Automatic Unsubscription
```

## 3. Deployment Information

### Test Token

- Name: Camp Test Token
- Symbol: CTT
- Network: Ethereum Sepolia
- Chain ID: 11155111
- Token Address: `0xd70080970b5D9f0501c7457c46AE3BAEe5AEb909`

### Reactive Contract

- Network: Lasna
- Contract Address: `0xf42dBf3076d8129d8cdd4c9f3149953114ABfF18`
- [View on Reactscan](https://lasna.reactscan.net/address/0xf42dbf3076d8129d8cdd4c9f3149953114abff18)

## 4. Subscription Configuration

The contract subscribes to ERC-20 Transfer events emitted by the test token on Ethereum Sepolia.

Filtering conditions:

- Chain ID: 11155111
- Contract address: The deployed Camp Test Token address
- topic0: ERC-20 Transfer event signature
- Remaining topics: REACTIVE_IGNORE

The contract processes a maximum of three matching events.

After reaching the limit, it automatically calls `SYSTEM.unsubscribe()`.

## 5. Reactive Execution

A successful Reactive execution was verified on Reactscan.

- Transaction Hash: `0x01de861631561b931da3b4658e347d7277b3d99801033c38203cbc84274747bb`
- [View Transaction on Reactscan](https://lasna.reactscan.net/tx/0x01de861631561b931da3b4658e347d7277b3d99801033c38203cbc84274747bb)
- Status: SUCCESS
- Method: `trigger()`

The transaction confirms that the Reactive System triggered the monitoring contract with a Sepolia event.

## 6. Verification Results

| Metric | Result |
|---|---:|
| Maximum executions | 3 |
| Remaining executions | 0 |
| Total transfer volume | 3 CTT |
| Last Reactive block | 9211115 |
| Subscription after completion | 0 |

The contract successfully processed three matching Transfer events and reached its execution limit.

## 7. Key Learnings

1. Reactive contracts can subscribe to events on external blockchain networks.
2. `SYSTEM.subscribe()` establishes event subscriptions.
3. `react()` processes events delivered by the Reactive System.
4. `onlySystem` restricts execution to the Reactive System.
5. `REACTIVE_IGNORE` allows wildcard matching for selected event topics.
6. `SYSTEM.unsubscribe()` stops further event monitoring.
7. Contract balance, reserves and debt are important for maintaining execution and fee settlement.

## 8. Official References

- [Reactive Contracts Documentation](https://dev.reactive.network/reactive-contracts)
- [Xfers.sol Official Example](https://github.com/Reactive-Network/reactive-smart-contract-demos/blob/omni/src/micro-demos/Xfers.sol)
- [Reactive Economy](https://dev.reactive.network/economy)
- [Reactscan Lasna](https://lasna.reactscan.net/)

## 9. Conclusion

Successfully deployed a Reactive monitoring contract on Lasna that listens to ERC-20 Transfer events on Ethereum Sepolia.

The integration demonstrated cross-chain event monitoring, automated contract execution, execution-limit control, and automatic unsubscription.

## D3 跨链回调实测成功

2026-12-04，完成 Sepolia → Lasna → Sepolia 的真实跨链回调。

### 合约地址

- Sepolia 测试代币 CTT — `0x38b3d4f7e9131b9c274ebd0e927d44226249f2b2`
- Lasna Monitor — `0x428b99aff133f062fe9c7a97d9029c47c43c7034`
- Sepolia Callback — `0x9eC6B78136E43859F6ce64E9A4255499bc524CD0`

### 三笔链上证据

1. [Sepolia 转出 5 CTT](https://sepolia.etherscan.io/tx/0x43937a79b71229f178629c78aae66b7211f89a831a72e809a80d619ee602513f)
2. [Lasna Monitor 执行并请求回调](https://lasna.reactscan.net/tx/0xaabeb49f8a25a5a058c1fe821a080a03eaad16998d2ae6cf062d22117977c7d9)
3. [Sepolia Callback 成功接收回调](https://sepolia.etherscan.io/tx/0xc619d5db929eb7f79e08a131b1a21cc718c18b3d3f3c3cf733c615d9408aabbf)

### 验证结果

Callback 发出 `TransferCallbackReceived`，链上读回 `callbackCount = 1`，`totalVolume = 5000000000000000000`，对应 5 CTT。记录的源交易哈希与本次转账一致。核验时，目标链交易已有 14 个区块确认。

### 遇到的问题及修复

首次实测时，Monitor 设置的回调 gas 上限为 `300_000`。代理转发给 Callback 的 gas 不足，内部调用出现 `Out of gas`，计数仍为 0。

将 `CALLBACK_GAS_LIMIT` 提高到 `1_000_000`，重新部署 Monitor 和授权它的 Callback，完成绑定并停用旧 Monitor 后，再次转账，回调成功。

为适配测试钱包余额，将部署时给 Monitor 和 Callback 的初始充值分别调整为 0.1 lREACT 和 0.005 Sepolia ETH。

本次已验证一笔真实跨链回调。三次处理后自动退订的行为仍只有本地模拟测试覆盖。

