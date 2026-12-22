#!/usr/bin/env python3
"""Selects an available iPhone simulator for CI from `xcrun simctl list devices available --json`."""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path
from typing import Any

RUNTIME_PATTERN = re.compile(r"\.SimRuntime\.iOS-(\d+)-(\d+)(?:-(\d+))?$")
DEFAULT_MIN_IOS = 17


def parse_runtime_version(runtime_key: str) -> tuple[int, int, int] | None:
    match = RUNTIME_PATTERN.search(runtime_key)
    if not match:
        return None
    major = int(match.group(1))
    minor = int(match.group(2))
    patch = int(match.group(3) or 0)
    return (major, minor, patch)


def format_runtime_version(version: tuple[int, int, int]) -> str:
    major, minor, patch = version
    if patch:
        return f"{major}.{minor}.{patch}"
    return f"{major}.{minor}"


def select_simulator(data: dict[str, Any], min_major: int = DEFAULT_MIN_IOS) -> dict[str, Any]:
    devices = data.get("devices")
    if not isinstance(devices, dict):
        raise ValueError("simctl JSON is missing a 'devices' object")

    candidates: list[tuple[tuple[int, int, int], str, dict[str, Any]]] = []
    for runtime_key, runtime_devices in devices.items():
        version = parse_runtime_version(runtime_key)
        if version is None or version[0] < min_major:
            continue
        if not isinstance(runtime_devices, list):
            continue
        for device in runtime_devices:
            if not isinstance(device, dict):
                continue
            if device.get("isAvailable") is False:
                continue
            name = str(device.get("name", ""))
            udid = str(device.get("udid", ""))
            if not name.startswith("iPhone") or not udid:
                continue
            candidates.append((version, runtime_key, device))

    if not candidates:
        raise ValueError(f"No available iPhone simulator with iOS {min_major}+ was found")

    latest_version = max(version for version, _, _ in candidates)
    latest = [entry for entry in candidates if entry[0] == latest_version]
    # Prefer the shortest name so plain models ("iPhone 16") come before variants
    # such as "iPhone 16 Pro Max" or "iPhone SE (3rd generation)".
    latest.sort(key=lambda entry: (len(str(entry[2].get("name", ""))), str(entry[2].get("name", ""))))
    version, runtime_key, device = latest[0]
    return {
        "name": str(device.get("name", "")),
        "udid": str(device.get("udid", "")),
        "runtime": f"iOS {format_runtime_version(version)}",
        "runtime_version": format_runtime_version(version),
        "runtime_key": runtime_key,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", help="Path to simctl JSON output (defaults to stdin)")
    parser.add_argument("--min-ios", type=int, default=DEFAULT_MIN_IOS, help="Minimum iOS major version")
    parser.add_argument("--format", choices=["udid", "name", "json", "github-env"], default="udid")
    args = parser.parse_args(argv)

    try:
        raw = Path(args.input).read_text(encoding="utf-8") if args.input else sys.stdin.read()
        data = json.loads(raw)
        selected = select_simulator(data, min_major=args.min_ios)
    except (json.JSONDecodeError, ValueError, OSError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1

    if args.format == "udid":
        print(selected["udid"])
    elif args.format == "name":
        print(selected["name"])
    elif args.format == "json":
        print(json.dumps(selected, ensure_ascii=False))
    else:
        print(f"SIM_UDID={selected['udid']}")
        print(f"SIM_NAME={selected['name']}")
        print(f"SIM_RUNTIME={selected['runtime']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
