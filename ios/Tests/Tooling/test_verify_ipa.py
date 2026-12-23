import hashlib
import io
import plistlib
import struct
import sys
import tempfile
import unittest
import zipfile
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path

SCRIPTS_DIR = Path(__file__).resolve().parents[2] / "Scripts"
sys.path.insert(0, str(SCRIPTS_DIR))
import verify_ipa  # noqa: E402

CPU_TYPE_X86_64 = 0x01000007


def arm64_macho(cputype=verify_ipa.CPU_TYPE_ARM64, filetype=2):
    return struct.pack("<IIIIIIII", 0xFEEDFACF, cputype, 0, filetype, 0, 0, 0, 0)


def fat_macho(slices):
    header = struct.pack(">II", 0xCAFEBABE, len(slices))
    data_offset = 4096
    entries = b""
    body = b""
    for cputype, data in slices:
        entries += struct.pack(">IIIII", cputype, 0, data_offset + len(body), len(data), 12)
        body += data
    padding = b"\x00" * (data_offset - len(header) - len(entries))
    return header + entries + padding + body


def make_info(**overrides):
    info = {
        "CFBundleIdentifier": "com.example.bilimusic",
        "CFBundleShortVersionString": "1.0.0",
        "CFBundleVersion": "2",
        "CFBundleExecutable": "BiliMusic",
        "CFBundleName": "BiliMusic",
        "CFBundleDisplayName": "BiliMusic",
        "CFBundlePackageType": "APPL",
        "CFBundleSupportedPlatforms": ["iPhoneOS"],
        "DTPlatformName": "iphoneos",
        "MinimumOSVersion": "17.0",
        "UIDeviceFamily": [1],
        "LSRequiresIPhoneOS": True,
        "ITSAppUsesNonExemptEncryption": False,
        "UISupportedInterfaceOrientations": ["UIInterfaceOrientationPortrait"],
        "UIBackgroundModes": ["audio"],
        "CFBundleIcons": {
            "CFBundlePrimaryIcon": {
                "CFBundleIconName": "AppIcon",
                "CFBundleIconFiles": ["AppIcon60x60"],
            }
        },
    }
    info.update(overrides)
    return info


def add_entry(archive, name, data, mode=0o644):
    info = zipfile.ZipInfo(name)
    info.create_system = 3
    info.external_attr = (0o100000 | mode) << 16
    info.compress_type = zipfile.ZIP_DEFLATED
    archive.writestr(info, data)


def build_ipa(directory, *, info=None, exe_bytes=None, include_executable=True, exec_mode=0o755, extra_entries=None):
    ipa_path = Path(directory) / "BiliMusic-unsigned.ipa"
    exe_bytes = exe_bytes if exe_bytes is not None else arm64_macho()
    info = info if info is not None else make_info()
    with zipfile.ZipFile(ipa_path, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        add_entry(archive, "Payload/BiliMusic.app/Info.plist", plistlib.dumps(info, fmt=plistlib.FMT_XML))
        if include_executable:
            add_entry(archive, "Payload/BiliMusic.app/BiliMusic", exe_bytes, mode=exec_mode)
        add_entry(archive, "Payload/BiliMusic.app/Assets.car", b"car-catalog")
        add_entry(
            archive,
            "Payload/BiliMusic.app/PrivacyInfo.xcprivacy",
            plistlib.dumps({"NSPrivacyTracking": False, "NSPrivacyCollectedDataTypes": []}),
        )
        for name, data in (extra_entries or {}).items():
            add_entry(archive, name, data)
    return ipa_path


def write_sidecars(directory, ipa_path, *, bundle_id="com.example.bilimusic", version="1.0.0", build="1"):
    directory = Path(directory)
    digest = hashlib.sha256(ipa_path.read_bytes()).hexdigest()
    (directory / (ipa_path.name + ".sha256")).write_text(f"{digest}  {ipa_path.name}\n", encoding="utf-8")
    fields = {
        "APP_NAME": "BiliMusic",
        "BUNDLE_ID": bundle_id,
        "VERSION": version,
        "BUILD": build,
        "IPA_NAME": ipa_path.name,
        "IPA_SIZE_BYTES": str(ipa_path.stat().st_size),
        "IPA_SHA256": digest,
        "SIGNED": "no",
        "PACKAGED_AT_UTC": "2026-01-01T00:00:00Z",
        "GIT_COMMIT": "deadbeef",
        "GIT_REF": "codex/ios-mvp",
        "RUN_ID": "1",
        "RUN_URL": "",
        "XCODE": "Xcode 26.0",
    }
    lines = [f"{key}={value}" for key, value in fields.items()]
    (directory / "BUILD_INFO.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")


class VerifyIPATests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self._tmp.name)

    def tearDown(self):
        self._tmp.cleanup()

    def make(self, **kwargs):
        info = kwargs.pop("info", None)
        ipa = build_ipa(self.dir, info=info, **kwargs)
        write_sidecars(
            self.dir,
            ipa,
            bundle_id=(info or {}).get("CFBundleIdentifier", "com.example.bilimusic"),
            version=(info or {}).get("CFBundleShortVersionString", "1.0.0"),
            build=(info or {}).get("CFBundleVersion", "2"),
        )
        return ipa

    def errors_for(self, ipa):
        return verify_ipa.verify_ipa(ipa)

    def test_valid_ipa_passes(self):
        ipa = self.make()
        self.assertEqual(self.errors_for(ipa), [])

    def test_main_prints_success(self):
        ipa = self.make()
        out = io.StringIO()
        err = io.StringIO()
        with redirect_stdout(out), redirect_stderr(err):
            code = verify_ipa.main([str(ipa)])
        self.assertEqual(code, 0)
        self.assertIn("passed", out.getvalue())

    def test_main_returns_nonzero_on_failure(self):
        ipa = self.make(include_executable=False)
        out = io.StringIO()
        err = io.StringIO()
        with redirect_stdout(out), redirect_stderr(err):
            code = verify_ipa.main([str(ipa)])
        self.assertEqual(code, 1)
        self.assertIn("missing IPA entry", err.getvalue())

    def test_missing_executable_fails(self):
        errors = self.errors_for(self.make(include_executable=False))
        self.assertTrue(any("missing IPA entry: Payload/BiliMusic.app/BiliMusic" in error for error in errors))

    def test_wrong_bundle_id_fails(self):
        errors = self.errors_for(self.make(info=make_info(CFBundleIdentifier="com.example.other")))
        self.assertTrue(any("CFBundleIdentifier" in error for error in errors))

    def test_wrong_version_fails(self):
        errors = self.errors_for(self.make(info=make_info(CFBundleShortVersionString="1.0.1")))
        self.assertTrue(any("CFBundleShortVersionString" in error for error in errors))

    def test_missing_audio_background_mode_fails(self):
        errors = self.errors_for(self.make(info=make_info(UIBackgroundModes=["fetch"])))
        self.assertTrue(any("UIBackgroundModes" in error for error in errors))

    def test_wrong_device_family_fails(self):
        errors = self.errors_for(self.make(info=make_info(UIDeviceFamily=[1, 2])))
        self.assertTrue(any("UIDeviceFamily" in error for error in errors))

    def test_wrong_minimum_os_fails(self):
        errors = self.errors_for(self.make(info=make_info(MinimumOSVersion="16.0")))
        self.assertTrue(any("MinimumOSVersion" in error for error in errors))

    def test_wrong_orientation_fails(self):
        errors = self.errors_for(
            self.make(info=make_info(UISupportedInterfaceOrientations=["UIInterfaceOrientationPortrait", "UIInterfaceOrientationLandscapeLeft"]))
        )
        self.assertTrue(any("UISupportedInterfaceOrientations" in error for error in errors))

    def test_ipad_orientation_fails(self):
        errors = self.errors_for(
            self.make(info=make_info(**{"UISupportedInterfaceOrientations~ipad": ["UIInterfaceOrientationPortrait"]}))
        )
        self.assertTrue(any("iPad orientations" in error for error in errors))

    def test_missing_icon_reference_fails(self):
        errors = self.errors_for(self.make(info=make_info(CFBundleIcons={})))
        self.assertTrue(any("CFBundleIcons" in error for error in errors))

    def test_ats_exception_fails(self):
        errors = self.errors_for(self.make(info=make_info(NSAppTransportSecurity={"NSAllowsArbitraryLoads": True})))
        self.assertTrue(any("NSAppTransportSecurity" in error for error in errors))

    def test_x86_64_executable_fails(self):
        errors = self.errors_for(self.make(exe_bytes=arm64_macho(cputype=CPU_TYPE_X86_64)))
        self.assertTrue(any("arm64" in error for error in errors))

    def test_fat_binary_with_arm64_passes(self):
        fat = fat_macho([
            (CPU_TYPE_X86_64, arm64_macho(cputype=CPU_TYPE_X86_64)),
            (verify_ipa.CPU_TYPE_ARM64, arm64_macho()),
        ])
        self.assertEqual(self.errors_for(self.make(exe_bytes=fat)), [])

    def test_fat_binary_without_arm64_fails(self):
        fat = fat_macho([(CPU_TYPE_X86_64, arm64_macho(cputype=CPU_TYPE_X86_64))])
        errors = self.errors_for(self.make(exe_bytes=fat))
        self.assertTrue(any("no arm64 slice" in error for error in errors))

    def test_non_executable_mode_fails(self):
        errors = self.errors_for(self.make(exec_mode=0o644))
        self.assertTrue(any("not marked executable" in error for error in errors))

    def test_macos_metadata_entry_fails(self):
        errors = self.errors_for(self.make(extra_entries={"__MACOSX/._BiliMusic": b"junk"}))
        self.assertTrue(any("__MACOSX" in error for error in errors))

    def test_unexpected_top_level_entry_fails(self):
        errors = self.errors_for(self.make(extra_entries={"README.txt": b"hello"}))
        self.assertTrue(any("outside Payload/" in error for error in errors))

    def test_unexpected_payload_entry_fails(self):
        errors = self.errors_for(self.make(extra_entries={"Payload/Other.app/Info.plist": b"x"}))
        self.assertTrue(any("unexpected payload entry" in error for error in errors))

    def test_sha256_mismatch_fails(self):
        ipa = self.make()
        (self.dir / (ipa.name + ".sha256")).write_text("0" * 64 + f"  {ipa.name}\n", encoding="utf-8")
        errors = self.errors_for(ipa)
        self.assertTrue(any("SHA256 mismatch" in error for error in errors))

    def test_sha256_sidecar_names_other_file_fails(self):
        ipa = self.make()
        digest = hashlib.sha256(ipa.read_bytes()).hexdigest()
        (self.dir / (ipa.name + ".sha256")).write_text(f"{digest}  Other.ipa\n", encoding="utf-8")
        errors = self.errors_for(ipa)
        self.assertTrue(any("different file" in error for error in errors))

    def test_build_info_mismatch_fails(self):
        ipa = self.make()
        build_info = self.dir / "BUILD_INFO.txt"
        text = build_info.read_text(encoding="utf-8").replace(
            next(line for line in build_info.read_text(encoding="utf-8").splitlines() if line.startswith("IPA_SHA256=")),
            "IPA_SHA256=" + "0" * 64,
        )
        build_info.write_text(text, encoding="utf-8")
        errors = self.errors_for(ipa)
        self.assertTrue(any("BUILD_INFO IPA_SHA256" in error for error in errors))

    def test_missing_sidecars_fail(self):
        ipa = self.make()
        (self.dir / (ipa.name + ".sha256")).unlink()
        (self.dir / "BUILD_INFO.txt").unlink()
        errors = self.errors_for(ipa)
        self.assertEqual(len([error for error in errors if "not found" in error]), 2)

    def test_bad_zip_fails(self):
        bad = self.dir / "BiliMusic-unsigned.ipa"
        bad.write_text("this is not a zip", encoding="utf-8")
        write_sidecars(self.dir, bad)
        errors = self.errors_for(bad)
        self.assertTrue(any("not a valid ZIP" in error for error in errors))

    def test_missing_ipa_fails(self):
        errors = self.errors_for(self.dir / "nope.ipa")
        self.assertTrue(any("IPA not found" in error for error in errors))

    def test_build_info_parser_ignores_comments_and_blanks(self):
        fields = verify_ipa.parse_build_info("# comment\n\nA=1\nB=two=words\n")
        self.assertEqual(fields, {"A": "1", "B": "two=words"})


if __name__ == "__main__":
    unittest.main()
