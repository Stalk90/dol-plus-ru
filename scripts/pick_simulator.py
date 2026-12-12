#!/usr/bin/env python3
"""Print the UDID of the first available iPhone simulator (used by CI)."""
from __future__ import annotations

import json
import subprocess
import sys


def main() -> int:
    raw = subprocess.check_output(
        ["xcrun", "simctl", "list", "devices", "available", "-j"], text=True
    )
    devices = json.loads(raw).get("devices", {})
    for runtime, entries in devices.items():
        if "iOS" not in runtime:
            continue
        for device in entries:
            if device.get("isAvailable") and str(device.get("name", "")).startswith("iPhone"):
                print(device["udid"])
                return 0
    print("no available iPhone simulator found", file=sys.stderr)
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
