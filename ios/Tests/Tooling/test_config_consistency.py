import json
import plistlib
import struct
import sys
import unittest
from pathlib import Path

IOS_ROOT = Path(__file__).resolve().parents[2]
REPO_ROOT = IOS_ROOT.parent
SCRIPTS_DIR = IOS_ROOT / "Scripts"
sys.path.insert(0, str(SCRIPTS_DIR))
import verify_ipa  # noqa: E402

try:
    import yaml  # type: ignore
except ImportError:  # pragma: no cover - optional on CI macOS system python
    yaml = None


def parse_xcconfig(path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    for raw_line in path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("//") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        values[key.strip()] = value.strip()
    return values


class ConfigConsistencyTests(unittest.TestCase):
    def test_xcconfig_matches_verify_ipa_constants(self):
        config = parse_xcconfig(IOS_ROOT / "Config" / "App.xcconfig")
        self.assertEqual(config["PRODUCT_BUNDLE_IDENTIFIER"], "com.example.bilimusic")
        self.assertEqual(config["MARKETING_VERSION"], "1.0.0")
        self.assertEqual(config["CURRENT_PROJECT_VERSION"], "2")
        self.assertEqual(config["IPHONEOS_DEPLOYMENT_TARGET"], "17.0")
        self.assertEqual(config["TARGETED_DEVICE_FAMILY"], "1")
        self.assertEqual(config["SWIFT_VERSION"], "6.0")
        self.assertEqual(config["SWIFT_STRICT_CONCURRENCY"], "complete")
        self.assertEqual(config.get("DEVELOPMENT_TEAM", ""), "")
        self.assertEqual(config["PRODUCT_BUNDLE_IDENTIFIER"], verify_ipa.EXPECTED_BUNDLE_ID)
        self.assertEqual(config["MARKETING_VERSION"], verify_ipa.EXPECTED_VERSION)
        self.assertEqual(config["CURRENT_PROJECT_VERSION"], verify_ipa.EXPECTED_BUILD)
        self.assertEqual(config["IPHONEOS_DEPLOYMENT_TARGET"], verify_ipa.EXPECTED_MIN_IOS)
        self.assertEqual(verify_ipa.EXPECTED_BACKGROUND_MODES, ["audio"])

    def test_info_plist_is_consistent_and_minimal(self):
        info_path = IOS_ROOT / "BiliMusic" / "Resources" / "Info.plist"
        raw = info_path.read_text(encoding="utf-8")
        info = plistlib.loads(raw.encode("utf-8"))
        self.assertEqual(info["CFBundleIdentifier"], "$(PRODUCT_BUNDLE_IDENTIFIER)")
        self.assertEqual(info["CFBundleShortVersionString"], "$(MARKETING_VERSION)")
        self.assertEqual(info["CFBundleVersion"], "$(CURRENT_PROJECT_VERSION)")
        self.assertEqual(info["CFBundleExecutable"], "$(EXECUTABLE_NAME)")
        self.assertEqual(info["CFBundleDisplayName"], "BiliMusic")
        self.assertEqual(info["CFBundlePackageType"], "APPL")
        self.assertEqual(info["UIBackgroundModes"], ["audio"])
        self.assertEqual(info["UISupportedInterfaceOrientations"], ["UIInterfaceOrientationPortrait"])
        self.assertNotIn("UISupportedInterfaceOrientations~ipad", info)
        self.assertIs(info["ITSAppUsesNonExemptEncryption"], False)
        self.assertIs(info["LSRequiresIPhoneOS"], True)
        self.assertIsInstance(info["UILaunchScreen"], dict)
        self.assertNotIn("NSAppTransportSecurity", info)
        self.assertNotIn("NSAllowsArbitraryLoads", raw)

    def test_privacy_manifest_declares_only_what_is_used(self):
        manifest_path = IOS_ROOT / "BiliMusic" / "Resources" / "PrivacyInfo.xcprivacy"
        manifest = plistlib.loads(manifest_path.read_bytes())
        self.assertIs(manifest["NSPrivacyTracking"], False)
        self.assertEqual(manifest["NSPrivacyTrackingDomains"], [])
        self.assertEqual(manifest["NSPrivacyCollectedDataTypes"], [])
        self.assertEqual(manifest["NSPrivacyAccessedAPITypes"], [])

    def test_app_icon_and_accent_assets_exist(self):
        assets = IOS_ROOT / "BiliMusic" / "Resources" / "Assets.xcassets"
        icon_dir = assets / "AppIcon.appiconset"
        contents = json.loads((icon_dir / "Contents.json").read_text(encoding="utf-8"))
        images = contents.get("images", [])
        self.assertTrue(any(image.get("filename") == "AppIcon-1024.png" for image in images))
        icon_file = icon_dir / "AppIcon-1024.png"
        data = icon_file.read_bytes()
        self.assertEqual(data[:8], b"\x89PNG\r\n\x1a\n")
        width, height = struct.unpack(">II", data[16:24])
        self.assertEqual((width, height), (1024, 1024))

        accent = assets / "AccentColor.colorset" / "Contents.json"
        accent_contents = json.loads(accent.read_text(encoding="utf-8"))
        colors = accent_contents["colors"]
        appearances = {
            ((color.get("appearances") or [{}])[0].get("value") or "light")
            for color in colors
        }
        self.assertIn("light", appearances)
        self.assertIn("dark", appearances)

        root_contents = json.loads((assets / "Contents.json").read_text(encoding="utf-8"))
        self.assertIn("info", root_contents)

    def test_swift_sources_exist_and_avoid_forbidden_network_flags(self):
        swift_files = sorted((IOS_ROOT / "BiliMusic").rglob("*.swift"))
        self.assertGreaterEqual(len(swift_files), 30)
        required = [
            "App/BiliMusicApp.swift",
            "App/RootView.swift",
            "App/AppModel.swift",
            "Features/Discover/DiscoverView.swift",
            "Features/Search/SearchView.swift",
            "Features/Library/LibraryView.swift",
            "Features/NowPlaying/NowPlayingView.swift",
            "Features/Lyrics/LyricsView.swift",
            "Features/Settings/SettingsView.swift",
            "Core/Networking/WBISigner.swift",
            "Core/Networking/BiliClient.swift",
            "Core/Player/PlayerService.swift",
            "Core/Lyrics/LRCParser.swift",
            "Core/Downloads/DownloadService.swift",
            "Core/Storage/VersionedJSONFile.swift",
        ]
        for relative in required:
            self.assertTrue((IOS_ROOT / "BiliMusic" / relative).is_file(), f"missing source: {relative}")
        for path in swift_files:
            text = path.read_text(encoding="utf-8")
            self.assertNotIn("NSAllowsArbitraryLoads", text, str(path))
        test_files = sorted((IOS_ROOT / "BiliMusicTests").glob("*.swift"))
        self.assertGreaterEqual(len(test_files), 8)
        self.assertTrue((IOS_ROOT / "BiliMusicUITests" / "BiliMusicUITests.swift").is_file())

    def test_project_yml_requires_no_third_party_packages(self):
        raw = (IOS_ROOT / "project.yml").read_text(encoding="utf-8")
        self.assertNotIn("packages:", raw)
        self.assertNotIn("package:", raw)
        self.assertIn("BiliMusicTests", raw)
        self.assertIn("BiliMusicUITests", raw)

    def test_workflow_file_has_required_guards(self):
        workflow_path = REPO_ROOT / ".github" / "workflows" / "ios-ci.yml"
        self.assertTrue(workflow_path.is_file())
        raw = workflow_path.read_text(encoding="utf-8")
        self.assertNotIn("continue-on-error", raw)
        self.assertNotIn("|| true", raw)
        self.assertIn("permissions:", raw)
        self.assertIn("contents: read", raw)
        self.assertIn("workflow_dispatch", raw)
        self.assertIn("pull_request", raw)
        self.assertIn("timeout-minutes: 60", raw)
        self.assertIn("vars.IOS_RUNNER", raw)
        self.assertIn("vars.IOS_XCODE_VERSION", raw)
        self.assertIn("ios/Scripts/install-xcodegen.sh", raw)
        self.assertIn("ios/Scripts/ci-select-simulator.py", raw)
        self.assertIn("ios/Scripts/package-unsigned-ipa.sh", raw)
        self.assertIn("ios/Scripts/verify_ipa.py", raw)
        self.assertIn("CODE_SIGNING_ALLOWED=NO", raw)
        self.assertIn("xcodebuild test", raw)
        self.assertIn("actions/upload-artifact@v4", raw)
        self.assertIn("BiliMusic-unsigned.ipa", raw)
        self.assertIn("failure()", raw)
        for script in ("install-xcodegen.sh", "ci-select-simulator.py", "package-unsigned-ipa.sh", "verify_ipa.py"):
            self.assertTrue((SCRIPTS_DIR / script).is_file(), f"missing script: {script}")

    def test_packaging_metadata_matches_verifier(self):
        package = (SCRIPTS_DIR / "package-unsigned-ipa.sh").read_text(encoding="utf-8")
        verifier = (SCRIPTS_DIR / "verify_ipa.py").read_text(encoding="utf-8")
        self.assertIn('APP_BUNDLE_NAME="$(basename "$APP_PATH")"', package)
        self.assertIn('APP_NAME="${APP_BUNDLE_NAME%.app}"', package)
        self.assertIn("printf 'APP_NAME=%s\\n' \"$APP_NAME\"", package)
        self.assertIn('EXPECTED_APP_NAME = "BiliMusic"', verifier)

    def test_readme_documents_delivery_and_limitations(self):
        readme = IOS_ROOT / "README.md"
        self.assertTrue(readme.is_file(), "ios/README.md is missing")
        text = readme.read_text(encoding="utf-8")
        for phrase in ("BiliMusic-unsigned.ipa", "com.example.bilimusic", "爱思", "未签名", "AVURLAssetHTTPHeaderFieldsKey"):
            self.assertIn(phrase, text)

    @unittest.skipIf(yaml is None, "PyYAML is not installed; YAML structure checks are skipped")
    def test_project_yml_structure(self):
        data = yaml.safe_load((IOS_ROOT / "project.yml").read_text(encoding="utf-8"))
        self.assertEqual(data["name"], "BiliMusic")
        self.assertEqual(data["options"]["deploymentTarget"]["iOS"], "17.0")
        self.assertEqual(data["configFiles"]["Debug"], "Config/App.xcconfig")
        self.assertEqual(data["configFiles"]["Release"], "Config/App.xcconfig")
        base = data["settings"]["base"]
        self.assertEqual(str(base["SWIFT_VERSION"]), "6.0")
        self.assertEqual(base["SWIFT_STRICT_CONCURRENCY"], "complete")
        self.assertEqual(str(base["IPHONEOS_DEPLOYMENT_TARGET"]), "17.0")
        self.assertEqual(str(base["TARGETED_DEVICE_FAMILY"]), "1")
        self.assertNotIn("packages", data)

        targets = data["targets"]
        self.assertEqual(targets["BiliMusic"]["type"], "application")
        self.assertEqual(targets["BiliMusic"]["platform"], "iOS")
        app_settings = targets["BiliMusic"]["settings"]["base"]
        self.assertEqual(app_settings["PRODUCT_BUNDLE_IDENTIFIER"], "com.example.bilimusic")
        self.assertEqual(app_settings["INFOPLIST_FILE"], "BiliMusic/Resources/Info.plist")
        self.assertEqual(app_settings["ASSETCATALOG_COMPILER_APPICON_NAME"], "AppIcon")
        self.assertEqual(targets["BiliMusicTests"]["type"], "bundle.unit-test")
        self.assertEqual(targets["BiliMusicUITests"]["type"], "bundle.ui-testing")

        scheme = data["schemes"]["BiliMusic"]
        self.assertIn("BiliMusic", scheme["build"]["targets"])
        test_targets = scheme["test"]["targets"]
        names = [target["name"] if isinstance(target, dict) else target for target in test_targets]
        self.assertEqual(names, ["BiliMusicTests", "BiliMusicUITests"])

    @unittest.skipIf(yaml is None, "PyYAML is not installed; YAML structure checks are skipped")
    def test_workflow_yml_structure(self):
        data = yaml.safe_load((REPO_ROOT / ".github" / "workflows" / "ios-ci.yml").read_text(encoding="utf-8"))
        triggers = data.get("on", data.get(True))
        self.assertIn("workflow_dispatch", triggers)
        self.assertIn("push", triggers)
        self.assertIn("pull_request", triggers)
        self.assertIn("ios/**", triggers["push"]["paths"])
        self.assertEqual(data["permissions"], {"contents": "read"})
        job = data["jobs"]["build-and-test"]
        self.assertIn("vars.IOS_RUNNER", job["runs-on"])
        self.assertEqual(job["timeout-minutes"], 60)
        step_names = [step.get("name", "") for step in job["steps"]]
        self.assertTrue(any("tests" in name for name in step_names))
        self.assertTrue(any("IPA" in name for name in step_names))


if __name__ == "__main__":
    unittest.main()
