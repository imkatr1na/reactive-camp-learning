"""Summarize a ChainMonth ledger snapshot by source-block calendar month."""

import argparse
from collections import defaultdict
from datetime import datetime
import json
from pathlib import Path
import re
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError


def uint(value):
    if isinstance(value, str) and re.fullmatch(r"(?:[0-9]+|0x[0-9a-fA-F]+)", value):
        value = int(value, 16 if value.startswith("0x") else 10)
    if type(value) is not int or not 0 <= value < 2**256:
        raise ValueError("expected an unsigned EVM integer")
    return value


def address(value):
    if not isinstance(value, str) or not re.fullmatch(r"0x[0-9a-fA-F]{40}", value):
        raise ValueError("expected a 20-byte EVM address")
    return value.lower()


def monthly_totals(snapshot, timezone):
    if not isinstance(snapshot, dict):
        raise ValueError("expected a snapshot object")
    transfers = snapshot["transfers"]
    block_times = snapshot["blockTimestamps"]
    if not isinstance(transfers, list) or not isinstance(block_times, dict):
        raise ValueError("expected a transfers list and a blockTimestamps object")

    events = {}
    totals = defaultdict(lambda: {"incoming": 0, "outgoing": 0, "transferCount": 0})
    for index, transfer in enumerate(transfers):
        try:
            chain = uint(transfer["sourceChainId"])
            block = uint(transfer["sourceBlockNumber"])
            wallet = address(transfer["wallet"])
            token = address(transfer["token"])
            from_address = address(transfer["from"])
            to_address = address(transfer["to"])
            amount = uint(transfer["amount"])
            event = (wallet, chain, uint(transfer["sourceTxHash"]), uint(transfer["sourceLogIndex"]))
            if (from_address == wallet) == (to_address == wallet):
                raise ValueError("expected a transfer into or out of the tracked wallet")

            record = (block, token, from_address, to_address, amount)
            if event in events:
                if events[event] != record:
                    raise ValueError("conflicting records for the same wallet and source log")
                continue

            block_key = f"{chain}:{block}"
            if block_key not in block_times:
                raise ValueError(f"missing source block timestamp for {block_key}")
            timestamp = uint(block_times[block_key])
            month = datetime.fromtimestamp(timestamp, timezone).strftime("%Y-%m")
        except (KeyError, TypeError, OverflowError, OSError, ValueError) as error:
            raise ValueError(f"transfer {index + 1}: {error}") from error

        events[event] = record
        row = totals[month, chain, wallet, token]
        row["incoming" if to_address == wallet else "outgoing"] += amount
        row["transferCount"] += 1

    return [
        {
            "month": month,
            "sourceChainId": chain,
            "wallet": wallet,
            "token": token,
            "incomingRaw": str(row["incoming"]),
            "outgoingRaw": str(row["outgoing"]),
            "netRaw": str(row["incoming"] - row["outgoing"]),
            "transferCount": row["transferCount"],
        }
        for (month, chain, wallet, token), row in sorted(totals.items())
    ]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "snapshot", type=Path,
        help="JSON with XfersCallback walletTransferAt records in transfers and Unix seconds in blockTimestamps keyed by chainId:blockNumber",
    )
    parser.add_argument("--timezone", default="UTC", help="IANA timezone for calendar months (default: UTC)")
    args = parser.parse_args()

    try:
        timezone = ZoneInfo(args.timezone)
        snapshot = json.loads(args.snapshot.read_text(encoding="utf-8"))
        rows = monthly_totals(snapshot, timezone)
    except (OSError, ValueError, KeyError, ZoneInfoNotFoundError) as error:
        parser.exit(2, f"chainmonth_report: {error}\n")
    print(json.dumps({"timezone": timezone.key, "rows": rows}, indent=2))


if __name__ == "__main__":
    main()
