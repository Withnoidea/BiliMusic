import importlib.util
import io
import json
import sys
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path

SCRIPTS_DIR = Path(__file__).resolve().parents[2] / "Scripts"
SPEC = importlib.util.spec_from_file_location("ci_select_simulator", SCRIPTS_DIR / "ci-select-simulator.py")
assert SPEC is not None and SPEC.loader is not None
selector = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(selector)


def device(name, udid, available=True):
    return {"name": name, "udid": udid, "isAvailable": available, "state": "Shutdown"}


def sample_data():
    return {
        "devices": {
            "com.apple.CoreSimulator.SimRuntime.iOS-16-4": [device("iPhone 14", "UDID-16")],
            "com.apple.CoreSimulator.SimRuntime.iOS-17-5": [
                device("iPhone 15 Pro", "UDID-17-PRO"),
                device("iPhone 15", "UDID-17"),
                device("iPhone 15 Plus", "UDID-17-PLUS"),
                device("iPhone 14", "UDID-17-OFF", available=False),
                device("iPad mini (6th generation)", "UDID-IPAD"),
            ],
            "com.apple.CoreSimulator.SimRuntime.watchOS-10-0": [device("Apple Watch", "UDID-WATCH")],
            "com.apple.CoreSimulator.SimRuntime.iOS-18-0": [],
        }
    }


class SelectSimulatorTests(unittest.TestCase):
    def test_parse_runtime_version(self):
        self.assertEqual(selector.parse_runtime_version("com.apple.CoreSimulator.SimRuntime.iOS-17-2"), (17, 2, 0))
        self.assertEqual(selector.parse_runtime_version("com.apple.CoreSimulator.SimRuntime.iOS-18-4-1"), (18, 4, 1))
        self.assertIsNone(selector.parse_runtime_version("com.apple.CoreSimulator.SimRuntime.watchOS-10-0"))

    def test_selects_latest_eligible_iphone_with_shortest_name(self):
        data = sample_data()
        data["devices"]["com.apple.CoreSimulator.SimRuntime.iOS-18-2"] = [
            device("iPhone 18 Pro Max", "UDID-18-MAX"),
            device("iPhone 18", "UDID-18"),
            device("iPad Pro", "UDID-18-IPAD"),
        ]
        selected = selector.select_simulator(data)
        self.assertEqual(selected["udid"], "UDID-18")
        self.assertEqual(selected["name"], "iPhone 18")
        self.assertEqual(selected["runtime"], "iOS 18.2")
        self.assertEqual(selected["runtime_version"], "18.2")

    def test_falls_back_when_latest_runtime_has_no_devices(self):
        selected = selector.select_simulator(sample_data())
        self.assertEqual(selected["udid"], "UDID-17")
        self.assertEqual(selected["runtime"], "iOS 17.5")

    def test_skips_unavailable_devices(self):
        data = {
            "devices": {
                "com.apple.CoreSimulator.SimRuntime.iOS-17-5": [
                    device("iPhone 15", "UDID-OFF", available=False),
                    device("iPhone 15 Pro", "UDID-ON"),
                ]
            }
        }
        selected = selector.select_simulator(data)
        self.assertEqual(selected["udid"], "UDID-ON")

    def test_respects_min_ios(self):
        with self.assertRaises(ValueError):
            selector.select_simulator(sample_data(), min_major=18)

    def test_raises_when_only_ipads_or_old_ios(self):
        data = {
            "devices": {
                "com.apple.CoreSimulator.SimRuntime.iOS-16-4": [device("iPhone 14", "UDID-16")],
                "com.apple.CoreSimulator.SimRuntime.iOS-17-5": [device("iPad Air", "UDID-IPAD")],
            }
        }
        with self.assertRaises(ValueError):
            selector.select_simulator(data)

    def test_raises_on_malformed_payload(self):
        with self.assertRaises(ValueError):
            selector.select_simulator({})

    def test_cli_outputs(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "simulators.json"
            path.write_text(json.dumps(sample_data()), encoding="utf-8")

            out = io.StringIO()
            with redirect_stdout(out):
                code = selector.main(["--input", str(path), "--format", "udid"])
            self.assertEqual(code, 0)
            self.assertEqual(out.getvalue().strip(), "UDID-17")

            out = io.StringIO()
            with redirect_stdout(out):
                code = selector.main(["--input", str(path), "--format", "github-env"])
            self.assertEqual(code, 0)
            lines = out.getvalue().strip().splitlines()
            self.assertIn("SIM_UDID=UDID-17", lines)
            self.assertIn("SIM_NAME=iPhone 15", lines)
            self.assertIn("SIM_RUNTIME=iOS 17.5", lines)

            err = io.StringIO()
            with redirect_stderr(err):
                code = selector.main(["--input", str(path), "--min-ios", "99"])
            self.assertEqual(code, 1)
            self.assertIn("error:", err.getvalue())

            err = io.StringIO()
            with redirect_stderr(err):
                code = selector.main(["--input", str(Path(tmp) / "missing.json")])
            self.assertEqual(code, 1)


if __name__ == "__main__":
    unittest.main()
