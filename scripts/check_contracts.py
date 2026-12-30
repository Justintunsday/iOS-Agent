#!/usr/bin/env python3
"""Unified cross-module offline integration and contract verification for iOS-Agent.

Verifies without touching any real device, vPhone, network endpoint, or pairing credential:
  1. Manifest & contract consistency across apps/personal-agent, modules/control-api,
     modules/remote-visual, and modules/opencode-runtime.
  2. Byte-identical Control API schemas between manifest/contracts/ and modules/control-api/schemas/.
  3. Cross-language IRB1 wire protocol parity across C header, Python codec, and Swift codec.
  4. OpenCode isolation & non-root/no-secret-leak invariants in Swift + shell launchers.
  5. Live offline CLI/MCP stdio integration:
       opencode-ios-bridge -> iosctl opencode setup (preview) -> iosctl iosremote --stdlib
       -> automation.mcp_stdio (14 tools, read-only default, press_home refused).
  6. Live offline Control API JSON contract validation (`iosctl call device.info`).
  7. Loopback TLS disconnect non-replay test (`iOSRemoteBridge` `test_tls.py`).
  8. Optional Swift adapter contract test (`--with-swift`) exercising Swift `ControlAPIAdapter`
     and `IRB1WireCodec` against real `iosctl` and Python-packed IRB1 frames.
"""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
MANIFEST_PATH = ROOT / "manifest/release-manifest.json"
CONTRACTS_DIR = ROOT / "manifest/contracts"
PA_ROOT = ROOT / "apps/personal-agent"
CONTROL_ROOT = ROOT / "modules/control-api"
REMOTE_ROOT = ROOT / "modules/remote-visual"
OPENCODE_ROOT = ROOT / "modules/opencode-runtime"

RUN_SWIFT = False


def load_json(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


class MonorepoContractTests(unittest.TestCase):
    def test_release_manifest_and_version_parity(self):
        manifest = load_json(MANIFEST_PATH)
        version = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
        self.assertEqual(manifest["release_version"], version)
        self.assertEqual(manifest["release_tag"], f"v{version}")
        self.assertTrue(manifest["prerelease"])
        self.assertEqual(manifest["device_verification_status"], "UNVERIFIED_ON_DEVICE")

        coord = load_json(CONTRACTS_DIR / "package-coordination.json")
        self.assertEqual(coord["release_version"], version)

        # Verify every module directory & license record exists
        for mod_name, info in manifest["modules"].items():
            self.assertTrue((ROOT / info["path"]).is_dir(), f"Missing module dir: {mod_name}")
            self.assertTrue((ROOT / info["license_record"]).is_file(), f"Missing license record: {mod_name}")

        # Verify remote-visual ios/control matches manifest
        control_text = (REMOTE_ROOT / "ios/control").read_text(encoding="utf-8")
        expected_rv_ver = manifest["modules"]["remote-visual"]["package_version"]
        self.assertIn(f"Version: {expected_rv_ver}\n", control_text)

    def test_control_api_schemas_are_canonical(self):
        for canonical, mod_rel in (
            ("control-api.request.schema.json", "schemas/request.schema.json"),
            ("control-api.result.schema.json", "schemas/result.schema.json"),
        ):
            self.assertEqual(
                (CONTRACTS_DIR / canonical).read_bytes(),
                (CONTROL_ROOT / mod_rel).read_bytes(),
                f"Schema drift between manifest/contracts/{canonical} and modules/control-api/{mod_rel}",
            )

    def test_irb1_wire_parity_c_python_swift(self):
        contract = load_json(CONTRACTS_DIR / "irb1-wire-contract.json")

        # 1. Python codec
        sys.path.insert(0, str(REMOTE_ROOT))
        from automation import protocol as py_proto

        self.assertEqual(py_proto.HEADER.size, contract["header_bytes"])
        self.assertEqual(py_proto.HEADER.format, contract["struct_format"])
        sample = py_proto.Header(py_proto.CONTROL, 0, 16, 1, 0).pack()
        self.assertEqual(sample[:4], contract["magic"].encode("ascii"))
        self.assertEqual(sample[4], contract["version"])
        self.assertEqual(py_proto.AUTH, contract["frame_types"]["network_allowed"]["IRB_AUTH"])
        self.assertEqual(py_proto.CONTROL, contract["frame_types"]["network_allowed"]["IRB_CONTROL"])
        self.assertEqual(py_proto.RESPONSE, contract["frame_types"]["network_allowed"]["IRB_RESPONSE"])
        self.assertEqual(py_proto.VIDEO, contract["frame_types"]["network_allowed"]["IRB_VIDEO"])
        self.assertEqual(py_proto.PING, contract["frame_types"]["network_allowed"]["IRB_PING"])
        self.assertEqual(py_proto.PONG, contract["frame_types"]["network_allowed"]["IRB_PONG"])
        self.assertEqual(py_proto.BINARY_JPEG, contract["flags"]["IRB_BINARY_JPEG"])
        self.assertEqual(py_proto.MAX_CONTROL, contract["limits"]["max_control_bytes"])
        self.assertEqual(py_proto.MAX_RESPONSE, contract["limits"]["max_response_bytes"])
        self.assertEqual(py_proto.MAX_PAYLOAD, contract["limits"]["max_payload_bytes"])

        # 2. C header
        c_header = (REMOTE_ROOT / "shared/irb_protocol.h").read_text(encoding="utf-8")
        self.assertIn("#define IRB_HEADER_SIZE 24u", c_header)
        self.assertIn("p[4]=1;", c_header)
        self.assertIn("#define IRB_BINARY_JPEG 2u", c_header)
        self.assertIn("#define IRB_MAX_CONTROL 65536u", c_header)
        self.assertIn("#define IRB_MAX_RESPONSE (2u * 1024u * 1024u)", c_header)
        self.assertIn("#define IRB_MAX_PAYLOAD (8u * 1024u * 1024u)", c_header)

        # 3. Swift codec & contracts
        swift_contracts = (PA_ROOT / "Contracts/Tools/Phase4Contracts.swift").read_text(encoding="utf-8")
        swift_codec = (PA_ROOT / "Adapters/RemoteBridge/IRB1WireCodec.swift").read_text(encoding="utf-8")
        for needle in (
            "static let size = 24",
            "maxControlBytes: UInt32 = 65_536",
            "maxResponseBytes: UInt32 = 2 * 1024 * 1024",
            "maxPayloadBytes: UInt32 = 8 * 1024 * 1024",
            "flagBinaryJPEG: UInt8 = 2",
        ):
            self.assertIn(needle, swift_contracts, f"Missing IRB1 constant in Phase4Contracts.swift: {needle}")
        self.assertIn("IRB1", swift_codec)

    def test_opencode_isolation_and_runtime_health_paths(self):
        contract = load_json(CONTRACTS_DIR / "opencode-isolation-contract.json")

        supervisor = (PA_ROOT / "Adapters/OpenCode/OpenCodeSupervisor.swift").read_text(encoding="utf-8")
        runner = (PA_ROOT / "Adapters/ControlAPI/POSIXSubprocessRunner.swift").read_text(encoding="utf-8")
        health = (PA_ROOT / "Platform/RuntimeHealth/RuntimeHealthChecker.swift").read_text(encoding="utf-8")
        launcher = (OPENCODE_ROOT / "packaging/node26-dependent/opencode").read_text(encoding="utf-8")

        self.assertIn('"OPENCODE_CONFIG"', supervisor)
        self.assertIn('"OPENCODE_CONFIG_PROJECT_DISABLE": "1"', supervisor)
        for perm_key, perm_val in contract["supervisor"]["denied_permissions"].items():
            self.assertIn(f'"{perm_key}": "{perm_val}"', supervisor)
        self.assertIn("OPENCODE_CONFIG_PROJECT_DISABLE", runner)
        self.assertIn("0o700", supervisor)
        self.assertIn("0o600", supervisor)

        for flag in contract["runtime_package"]["required_node_flags"]:
            self.assertIn(flag, launcher)
        self.assertIn(contract["runtime_package"]["required_compat_dylib"], launcher)

        # Verify PersonalAgent RuntimeHealthChecker discovers packaged module helper paths
        for expected_rel in (
            "usr/libexec/ios-control-bridge/icb-settings",
            "usr/libexec/ios-control-bridge/icb-calendar",
            "usr/libexec/ios-control-bridge/icb-reminders",
            "usr/libexec/ios-control-bridge/icb-alarms",
            "usr/libexec/ios-control-bridge/icb-abi-probe",
            "usr/bin/iosremotebridge-opencoded",
        ):
            self.assertIn(expected_rel, health, f"RuntimeHealthChecker missing packaged path: {expected_rel}")

    def test_live_control_api_device_info_contract(self):
        env = dict(os.environ, PYTHONDONTWRITEBYTECODE="1")
        req_uuid = "11111111-2222-4333-8444-555555555555"
        proc = subprocess.run(
            [sys.executable, "-B", str(CONTROL_ROOT / "bin/iosctl"), "call", "device.info", "--request-id", req_uuid],
            capture_output=True,
            text=True,
            env=env,
            timeout=15,
            check=False,
        )
        payload = json.loads(proc.stdout)
        self.assertEqual(payload["schema"], "ios-control-bridge.result.v1")
        self.assertEqual(payload["request_id"], req_uuid)
        self.assertEqual(payload["operation"], "device.info")
        if sys.platform != "darwin" or not Path("/System/Library/CoreServices/SystemVersion.plist").is_file():
            self.assertEqual(payload["status"], "unavailable")
            self.assertEqual(proc.returncode, 3)

    def test_cross_module_opencode_bridge_and_mcp_stdio_offline(self):
        # Exercises opencode-runtime wrapper -> control-api private entry -> remote-visual stdlib MCP
        wrapper = OPENCODE_ROOT / "packaging/rootless/usr/bin/opencode-ios-bridge"
        with tempfile.TemporaryDirectory(prefix="ios-agent-contract-") as tmp:
            cfg = Path(tmp, "empty-pairing.json")
            cfg.write_text("{}", encoding="utf-8")
            cfg.chmod(0o600)
            target = Path(tmp, "opencode.jsonc")
            original = '// keep user comment\n{"mcp":{}}\n'
            target.write_text(original, encoding="utf-8")

            env = dict(os.environ, IOS_BRIDGE_PYTHON=sys.executable, HOME=tmp, PYTHONDONTWRITEBYTECODE="1")
            preview_raw = subprocess.check_output(
                [
                    "sh",
                    str(wrapper),
                    "--icb-root",
                    str(CONTROL_ROOT),
                    "setup",
                    "--bridge-root",
                    str(REMOTE_ROOT),
                    "--config",
                    str(cfg),
                    "--opencode-config",
                    str(target),
                ],
                env=env,
                text=True,
                timeout=20,
            )
            preview = json.loads(preview_raw)
            self.assertEqual(preview["action"], "preview")
            self.assertFalse(preview["device_connection_tested"])
            self.assertEqual(target.read_text(encoding="utf-8"), original)

            cmd = preview["mcp"]["command"]
            self.assertEqual(
                cmd,
                [
                    os.path.realpath(sys.executable),
                    "-B",
                    str(CONTROL_ROOT / "bin/iosctl"),
                    "iosremote",
                    "--bridge-root",
                    str(REMOTE_ROOT),
                    "--config",
                    str(cfg),
                    "--stdlib",
                ],
            )
            # Verify stdio MCP sessions across supported protocol versions with input disabled by default
            for version in ("2024-11-05", "2025-11-25", "unknown"):
                messages = [
                    {"jsonrpc": "2.0", "id": 1, "method": "tools/list", "params": {}},
                    {"jsonrpc": "2.0", "id": 2, "method": "initialize", "params": {"protocolVersion": version}},
                    {"jsonrpc": "2.0", "method": "notifications/initialized"},
                    {"jsonrpc": "2.0", "id": 3, "method": "tools/list", "params": {}},
                    {"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "get_connection_status"}},
                    {"jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": {"name": "press_home"}},
                    {"jsonrpc": "2.0", "id": 6, "method": "tools/call", "params": {"name": "disconnect"}},
                ]
                wire = "".join(json.dumps(m) + "\n" for m in messages)
                out = subprocess.check_output(cmd, input=wire, text=True, env=env, timeout=20)
                replies = [json.loads(line) for line in out.splitlines()]
                self.assertEqual([r["id"] for r in replies], [1, 2, 3, 4, 5, 6])
                self.assertEqual(replies[0]["error"]["code"], -32000)
                self.assertEqual(replies[1]["result"]["protocolVersion"], "2025-11-25" if version == "unknown" else version)
                self.assertEqual(len(replies[2]["result"]["tools"]), 14)
                status = json.loads(replies[3]["result"]["content"][0]["text"])
                self.assertFalse(status["connected"])
                self.assertFalse(status["input_requested"])
                denied = replies[4]["result"]
                self.assertTrue(denied["isError"])
                self.assertIn("input disabled", denied["content"][0]["text"])

    def test_remote_visual_tls_non_replay_on_disconnect(self):
        proc = subprocess.run(
            [
                sys.executable,
                "-S",
                "-m",
                "unittest",
                "automation.tests.test_tls.TLSTests.test_close_cancels_a_pending_operation_without_replay",
            ],
            cwd=REMOTE_ROOT,
            capture_output=True,
            text=True,
            timeout=30,
            check=False,
        )
        self.assertEqual(proc.returncode, 0, f"TLS non-replay test failed:\n{proc.stdout}\n{proc.stderr}")

    def test_swift_offline_bridge_adapters(self):
        if not RUN_SWIFT:
            self.skipTest("Pass --with-swift to invoke Swift OfflineBridgeContractTests")
        proc = subprocess.run(
            [sys.executable, str(PA_ROOT / "scripts/offline_bridge_contracts.py"), "-v"],
            cwd=PA_ROOT,
            capture_output=True,
            text=True,
            timeout=600,
            check=False,
        )
        self.assertEqual(proc.returncode, 0, f"Swift offline_bridge_contracts failed:\n{proc.stdout}\n{proc.stderr}")


def main() -> None:
    global RUN_SWIFT
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--with-swift", action="store_true", help="Also run Swift OfflineBridgeContractTests")
    args, remaining = parser.parse_known_args()
    RUN_SWIFT = args.with_swift
    suite = unittest.defaultTestLoader.loadTestsFromTestCase(MonorepoContractTests)
    runner = unittest.TextTestRunner(verbosity=2)
    result = runner.run(suite)
    sys.exit(0 if result.wasSuccessful() else 1)


if __name__ == "__main__":
    main()
