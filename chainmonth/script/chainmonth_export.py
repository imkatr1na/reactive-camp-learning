"""Export the XfersCallback ledger and source block times using read-only JSON-RPC."""

import argparse
import json
import re
import sys
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen


COUNT_SELECTOR = "0x7bdf5502"
RECORD_SELECTOR = "0xed73fb6f"
FIELDS = (
    "sourceChainId", "token", "wallet", "from", "to", "amount",
    "sourceBlockNumber", "sourceTxHash", "sourceLogIndex",
)


class Rpc:
    def __init__(self, url):
        if not url.startswith(("https://", "http://")):
            raise ValueError("RPC URL must use HTTP or HTTPS")
        self.url = url
        self.request_id = 0

    def call(self, method, params):
        self.request_id += 1
        payload = {"jsonrpc": "2.0", "id": self.request_id, "method": method, "params": params}
        request = Request(self.url, json.dumps(payload).encode(), {"Content-Type": "application/json"})
        try:
            with urlopen(request, timeout=30) as response:
                result = json.load(response)
        except HTTPError as error:
            raise ValueError(f"{method}: HTTP {error.code}") from None
        except (URLError, TimeoutError, OSError, ValueError):
            raise ValueError(f"{method}: failed to read RPC response") from None
        if not isinstance(result, dict) or result.get("id") != self.request_id:
            raise ValueError(f"{method}: invalid RPC response")
        if result.get("error") is not None or "result" not in result:
            raise ValueError(f"{method}: RPC rejected request")
        return result["result"]


def quantity(value):
    if not isinstance(value, str) or not re.fullmatch(r"0x[0-9a-fA-F]+", value):
        raise ValueError("invalid RPC integer")
    return int(value, 16)


def words(value, length):
    if not isinstance(value, str) or not re.fullmatch(r"0x[0-9a-fA-F]{" + str(length * 64) + r"}", value):
        raise ValueError("unexpected ledger response; check the callback contract address and version")
    return [int(value[index:index + 64], 16) for index in range(2, len(value), 64)]


def block_at(rpc, tag):
    block = rpc.call("eth_getBlockByNumber", [tag, False])
    if not isinstance(block, dict) or not re.fullmatch(r"0x[0-9a-fA-F]{64}", block.get("hash", "")):
        raise ValueError("requested block is unavailable")
    quantity(block["number"])
    quantity(block["timestamp"])
    return block


def export_snapshot(destination, source, callback, destination_chain, source_chain, block_tag="finalized"):
    if quantity(destination.call("eth_chainId", [])) != destination_chain:
        raise ValueError("destination RPC chain ID mismatch")
    if quantity(source.call("eth_chainId", [])) != source_chain:
        raise ValueError("source RPC chain ID mismatch")

    block = block_at(destination, block_tag)
    number = block["number"]
    count = words(destination.call("eth_call", [{"to": callback, "data": COUNT_SELECTOR}, number]), 1)[0]
    transfers = []
    timestamps = {}
    for index in range(count):
        data = RECORD_SELECTOR + format(index, "064x")
        values = words(destination.call("eth_call", [{"to": callback, "data": data}, number]), len(FIELDS))
        transfer = dict(zip(FIELDS, map(str, values)))
        for field in ("token", "wallet", "from", "to"):
            value = int(transfer[field])
            if value >= 2**160:
                raise ValueError("invalid address in ledger response")
            transfer[field] = f"0x{value:040x}"
        if int(transfer["sourceChainId"]) != source_chain:
            raise ValueError("ledger contains a transfer from a different source chain")
        key = f"{source_chain}:{transfer['sourceBlockNumber']}"
        if key not in timestamps:
            source_block = block_at(source, hex(int(transfer["sourceBlockNumber"])))
            if quantity(source_block["number"]) != int(transfer["sourceBlockNumber"]):
                raise ValueError("source RPC returned the wrong block")
            timestamps[key] = quantity(source_block["timestamp"])
        transfers.append(transfer)

    if block_at(destination, number)["hash"] != block["hash"]:
        raise ValueError("destination block changed during export; retry the export")
    return {
        "destination": {"chainId": str(destination_chain), "callback": callback, "blockNumber": number, "blockHash": block["hash"]},
        "transfers": transfers,
        "blockTimestamps": timestamps,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--callback", required=True)
    parser.add_argument("--destination-rpc", required=True)
    parser.add_argument("--source-rpc", required=True)
    parser.add_argument("--destination-chain", required=True, type=int)
    parser.add_argument("--source-chain", type=int, default=11155111)
    parser.add_argument("--block", choices=("finalized", "safe", "latest"), default="finalized")
    args = parser.parse_args()
    if not re.fullmatch(r"0x[0-9a-fA-F]{40}", args.callback):
        parser.error("callback must be a 20-byte EVM address")
    try:
        snapshot = export_snapshot(Rpc(args.destination_rpc), Rpc(args.source_rpc), args.callback,
                                   args.destination_chain, args.source_chain, args.block)
    except (ValueError, KeyError, TypeError) as error:
        parser.exit(2, f"chainmonth_export: {error}\n")
    json.dump(snapshot, sys.stdout, indent=2)
    print()


if __name__ == "__main__":
    main()
