#!/usr/bin/env python3
"""Verifies the unsigned BiliMusic IPA: bundle structure, Info.plist, arm64 Mach-O and sidecars."""

from __future__ import annotations

import argparse
import hashlib
import plistlib
import re
import struct
import sys
import zipfile
from pathlib import Path, PurePosixPath

EXPECTED_BUNDLE_ID = "com.example.bilimusic"
EXPECTED_VERSION = "1.0.0"
EXPECTED_BUILD = "2"
EXPECTED_APP_NAME = "BiliMusic"
EXPECTED_EXECUTABLE = "BiliMusic"
EXPECTED_MIN_IOS = "17.0"
EXPECTED_BACKGROUND_MODES = ["audio"]
CPU_TYPE_ARM64 = 0x0100000C
MH_EXECUTE = 2
APP_DIR = "Payload/BiliMusic.app"
REQUIRED_ENTRIES = [
    f"{APP_DIR}/Info.plist",
    f"{APP_DIR}/{EXPECTED_EXECUTABLE}",
    f"{APP_DIR}/Assets.car",
    f"{APP_DIR}/PrivacyInfo.xcprivacy",
]
BUILD_INFO_REQUIRED_KEYS = [
    "APP_NAME",
    "BUNDLE_ID",
    "VERSION",
    "BUILD",
    "IPA_NAME",
    "IPA_SIZE_BYTES",
    "IPA_SHA256",
    "SIGNED",
    "PACKAGED_AT_UTC",
    "GIT_COMMIT",
    "GIT_REF",
    "RUN_ID",
    "XCODE",
]


def sha256_of(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _thin_macho_errors(data: bytes) -> list[str]:
    if len(data) < 28:
        return ["too small to be a Mach-O binary"]
    magic_le = struct.unpack_from("<I", data, 0)[0]
    magic_be = struct.unpack_from(">I", data, 0)[0]
    if magic_le == 0xFEEDFACF:
        cputype = struct.unpack_from("<I", data, 4)[0]
        filetype = struct.unpack_from("<I", data, 12)[0]
    elif magic_be == 0xFEEDFACF:
        cputype = struct.unpack_from(">I", data, 4)[0]
        filetype = struct.unpack_from(">I", data, 12)[0]
    else:
        return ["not a 64-bit Mach-O binary"]
    errors: list[str] = []
    if cputype != CPU_TYPE_ARM64:
        errors.append(f"unexpected cputype 0x{cputype:08x}, expected arm64")
    if filetype != MH_EXECUTE:
        errors.append(f"unexpected Mach-O filetype {filetype}, expected MH_EXECUTE (2)")
    return errors


def macho_errors(data: bytes) -> list[str]:
    if len(data) < 8:
        return ["too small to be a Mach-O binary"]
    magic_be = struct.unpack_from(">I", data, 0)[0]
    if magic_be in (0xCAFEBABE, 0xCAFEBABF):
        is64 = magic_be == 0xCAFEBABF
        entry_size = 32 if is64 else 20
        count = struct.unpack_from(">I", data, 4)[0]
        errors: list[str] = []
        found_arm64 = False
        for index in range(count):
            entry_offset = 8 + index * entry_size
            if entry_offset + entry_size > len(data):
                return ["truncated fat Mach-O header"]
            cputype = struct.unpack_from(">I", data, entry_offset)[0]
            if cputype != CPU_TYPE_ARM64:
                continue
            found_arm64 = True
            if is64:
                slice_offset = struct.unpack_from(">Q", data, entry_offset + 8)[0]
                slice_size = struct.unpack_from(">Q", data, entry_offset + 16)[0]
            else:
                slice_offset = struct.unpack_from(">I", data, entry_offset + 8)[0]
                slice_size = struct.unpack_from(">I", data, entry_offset + 12)[0]
            if slice_offset + slice_size > len(data):
                errors.append("arm64 slice extends past end of file")
                continue
            errors.extend(_thin_macho_errors(data[slice_offset:slice_offset + slice_size]))
        if not found_arm64:
            errors.append("fat binary has no arm64 slice")
        return errors
    return _thin_macho_errors(data)


def info_errors(info: dict) -> list[str]:
    errors: list[str] = []

    def expect(key: str, expected) -> None:
        actual = info.get(key)
        if actual != expected:
            errors.append(f"Info.plist {key}: expected {expected!r}, got {actual!r}")

    expect("CFBundleIdentifier", EXPECTED_BUNDLE_ID)
    expect("CFBundleShortVersionString", EXPECTED_VERSION)
    expect("CFBundleVersion", EXPECTED_BUILD)
    expect("CFBundleExecutable", EXPECTED_EXECUTABLE)
    expect("CFBundleName", EXPECTED_APP_NAME)
    expect("CFBundleDisplayName", EXPECTED_APP_NAME)
    expect("CFBundlePackageType", "APPL")
    expect("CFBundleSupportedPlatforms", ["iPhoneOS"])
    expect("DTPlatformName", "iphoneos")
    expect("MinimumOSVersion", EXPECTED_MIN_IOS)
    expect("UIDeviceFamily", [1])
    expect("LSRequiresIPhoneOS", True)
    expect("ITSAppUsesNonExemptEncryption", False)
    expect("UISupportedInterfaceOrientations", ["UIInterfaceOrientationPortrait"])

    modes = info.get("UIBackgroundModes")
    if not isinstance(modes, list) or not all(mode in modes for mode in EXPECTED_BACKGROUND_MODES):
        errors.append(f"Info.plist UIBackgroundModes must contain {EXPECTED_BACKGROUND_MODES!r}, got {modes!r}")
    if "UISupportedInterfaceOrientations~ipad" in info:
        errors.append("Info.plist must not declare iPad orientations")
    if "NSAppTransportSecurity" in info:
        errors.append("Info.plist must not declare NSAppTransportSecurity exceptions")

    icons = info.get("CFBundleIcons")
    primary = icons.get("CFBundlePrimaryIcon") if isinstance(icons, dict) else None
    if not isinstance(primary, dict):
        errors.append("Info.plist CFBundleIcons.CFBundlePrimaryIcon is missing")
    else:
        icon_name = primary.get("CFBundleIconName")
        icon_files = primary.get("CFBundleIconFiles")
        if icon_name != "AppIcon" and not (isinstance(icon_files, list) and icon_files):
            errors.append("Info.plist does not reference the AppIcon asset catalog icon")
    return errors


def parse_build_info(text: str) -> dict[str, str]:
    fields: dict[str, str] = {}
    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        fields[key.strip()] = value.strip()
    return fields


def verify_ipa(
    ipa_path: Path,
    sha256_path: Path | None = None,
    build_info_path: Path | None = None,
) -> list[str]:
    ipa_path = Path(ipa_path)
    errors: list[str] = []
    if not ipa_path.is_file():
        return [f"IPA not found: {ipa_path}"]
    actual_sha = sha256_of(ipa_path)
    actual_size = ipa_path.stat().st_size
    info: dict | None = None

    try:
        with zipfile.ZipFile(ipa_path) as archive:
            bad_entry = archive.testzip()
            if bad_entry is not None:
                errors.append(f"ZIP CRC check failed for entry: {bad_entry}")
            names: set[str] = set()
            for entry in archive.infolist():
                name = entry.filename
                if not name or name.startswith("/") or "\\" in name or ".." in PurePosixPath(name).parts:
                    errors.append(f"unsafe ZIP entry path: {name!r}")
                    continue
                if name.startswith("__MACOSX") or name.endswith(".DS_Store"):
                    errors.append(f"unexpected macOS metadata entry: {name}")
                    continue
                parts = PurePosixPath(name).parts
                if parts[0] != "Payload":
                    errors.append(f"unexpected entry outside Payload/: {name}")
                    continue
                if len(parts) >= 2 and parts[1] != "BiliMusic.app":
                    errors.append(f"unexpected payload entry: {name}")
                    continue
                if not entry.is_dir():
                    names.add(name)

            for required in REQUIRED_ENTRIES:
                if required not in names:
                    errors.append(f"missing IPA entry: {required}")

            info_entry = f"{APP_DIR}/Info.plist"
            if info_entry in names:
                try:
                    loaded = plistlib.loads(archive.read(info_entry))
                    if isinstance(loaded, dict):
                        info = loaded
                        errors.extend(info_errors(loaded))
                    else:
                        errors.append("Info.plist root is not a dictionary")
                except Exception as error:  # noqa: BLE001 - report any plist failure
                    errors.append(f"cannot parse Info.plist: {error}")

            exe_entry = f"{APP_DIR}/{EXPECTED_EXECUTABLE}"
            if exe_entry in names:
                exe_info = archive.getinfo(exe_entry)
                unix_mode = (exe_info.external_attr >> 16) & 0o7777
                if unix_mode == 0 or not (unix_mode & 0o111):
                    errors.append(f"executable is not marked executable in ZIP (mode {unix_mode:o})")
                for problem in macho_errors(archive.read(exe_entry)):
                    errors.append(f"executable: {problem}")
    except zipfile.BadZipFile as error:
        errors.append(f"not a valid ZIP/IPA archive: {error}")
        return errors

    if info is not None and info.get("CFBundleIdentifier") != EXPECTED_BUNDLE_ID:
        # Already reported by info_errors; BUILD_INFO comparison below still runs.
        pass

    if sha256_path is None:
        sha256_path = ipa_path.with_name(ipa_path.name + ".sha256")
    if build_info_path is None:
        build_info_path = ipa_path.with_name("BUILD_INFO.txt")
    sha256_path = Path(sha256_path)
    build_info_path = Path(build_info_path)

    if not sha256_path.is_file():
        errors.append(f"SHA256 sidecar not found: {sha256_path}")
    else:
        text = sha256_path.read_text(encoding="utf-8").strip()
        match = re.match(r"^([0-9a-fA-F]{64})(?:\s+\*?(\S+))?\s*$", text)
        if not match:
            errors.append(f"malformed SHA256 file: {sha256_path}")
        else:
            if match.group(1).lower() != actual_sha:
                errors.append(f"IPA SHA256 mismatch: sidecar has {match.group(1)}, actual is {actual_sha}")
            if match.group(2) and Path(match.group(2)).name != ipa_path.name:
                errors.append(f"SHA256 sidecar names a different file: {match.group(2)}")

    if not build_info_path.is_file():
        errors.append(f"BUILD_INFO not found: {build_info_path}")
    else:
        fields = parse_build_info(build_info_path.read_text(encoding="utf-8"))
        expected_fields = {
            "APP_NAME": EXPECTED_APP_NAME,
            "BUNDLE_ID": EXPECTED_BUNDLE_ID,
            "VERSION": EXPECTED_VERSION,
            "BUILD": EXPECTED_BUILD,
            "IPA_NAME": ipa_path.name,
            "IPA_SIZE_BYTES": str(actual_size),
            "IPA_SHA256": actual_sha,
            "SIGNED": "no",
        }
        for key, expected_value in expected_fields.items():
            if fields.get(key) != expected_value:
                errors.append(f"BUILD_INFO {key}: expected {expected_value!r}, got {fields.get(key)!r}")
        for key in BUILD_INFO_REQUIRED_KEYS:
            if not fields.get(key):
                errors.append(f"BUILD_INFO missing required key: {key}")
        if info is not None:
            if info.get("CFBundleIdentifier") != fields.get("BUNDLE_ID"):
                errors.append("BUILD_INFO BUNDLE_ID does not match Info.plist CFBundleIdentifier")
            if info.get("CFBundleShortVersionString") != fields.get("VERSION"):
                errors.append("BUILD_INFO VERSION does not match Info.plist CFBundleShortVersionString")
            if info.get("CFBundleVersion") != fields.get("BUILD"):
                errors.append("BUILD_INFO BUILD does not match Info.plist CFBundleVersion")

    return errors


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa", help="Path to BiliMusic-unsigned.ipa")
    parser.add_argument("--sha256", dest="sha256_path", help="Path to .sha256 sidecar")
    parser.add_argument("--build-info", dest="build_info_path", help="Path to BUILD_INFO.txt")
    args = parser.parse_args(argv)

    ipa_path = Path(args.ipa)
    errors = verify_ipa(
        ipa_path,
        Path(args.sha256_path) if args.sha256_path else None,
        Path(args.build_info_path) if args.build_info_path else None,
    )
    if errors:
        print(f"IPA verification failed ({len(errors)} error(s)): {ipa_path}", file=sys.stderr)
        for error in errors:
            print(f" - {error}", file=sys.stderr)
        return 1
    print(f"IPA verification passed: {ipa_path}")
    print(f"Size: {ipa_path.stat().st_size} bytes")
    print(f"SHA256: {sha256_of(ipa_path)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
