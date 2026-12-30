#!/usr/bin/env python3
"""Monorepo-wide pre-release security, privacy, personal-data, and license compliance audit."""
from __future__ import annotations

import json
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]

FORBIDDEN_SUFFIXES = (
    ".pem", ".key", ".p12", ".pfx", ".mobileprovision", ".secret",
    ".sqlite", ".sqlite3", ".sqlite-wal", ".sqlite-shm", ".db",
)
FORBIDDEN_NAMES = (".env", "device-config.json", "client-config.json")

SECRET_PATTERNS = (
    ("private_key", re.compile(r"-----BEGIN (?:RSA |EC |OPENSSH |DSA )?PRIVATE KEY-----")),
    ("github_pat", re.compile(r"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}\b")),
    ("aws_key", re.compile(r"\bAKIA[0-9A-Z]{16}\b")),
    ("google_api_key", re.compile(r"\bAIza[0-9A-Za-z_-]{35}\b")),
    ("openai_like_key", re.compile(r"\bsk-(?:live|proj|ant)-[A-Za-z0-9_-]{16,}\b")),
)

PERSONAL_PATH_PATTERNS = (
    ("macos_home", re.compile(r"/Users/[A-Za-z0-9._-]+/")),
    ("linux_antigravity_home", re.compile(r"/home/antigravity/")),
    ("windows_user_home", re.compile(r"C:\\Users\\[A-Za-z0-9._-]+\\")),
)

EMAIL_PATTERN = re.compile(r"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b")
ALLOWED_EMAIL_DOMAINS = (
    "users.noreply.github.com",
    "example.com",
    "example.invalid",
    "local",
)

# Directories where synthetic secret strings are intentionally used in negative security tests
TEST_FIXTURE_PATH_PARTS = ("Tests", "tests")
# Files that intentionally define secret detection regexes/patterns
DETECTOR_FILES = {
    "scripts/audit_monorepo_compliance.py",
    "apps/personal-agent/scripts/privacy_and_repo_audit.py",
    "apps/personal-agent/AgentCore/Events/RedactorAndEventBus.swift",
    "apps/personal-agent/App/WidgetShared/PersonalAgentWidgetShared.swift",
    "modules/opencode-runtime/packaging/verify/port_verify.py",
}


def iter_repo_files() -> list[Path]:
    # Prefer git ls-files when inside a git repo with tracked files; fallback to rglob
    try:
        out = subprocess.check_output(["git", "ls-files", "-z"], cwd=ROOT)
        tracked = [ROOT / p.decode("utf-8") for p in out.split(b"\x00") if p]
        if tracked:
            return [p for p in tracked if p.is_file()]
    except Exception:
        pass
    skip = {".git", ".build", "build", "dist", ".theos", ".vcpkg", "upstream-src", "__pycache__"}
    files = []
    for p in ROOT.rglob("*"):
        if any(part in skip for part in p.parts):
            continue
        if p.is_file():
            files.append(p)
    return sorted(files)


def main() -> None:
    findings: list[str] = []

    # 1. Verify required governance, license & manifest files exist
    required_root_files = (
        "VERSION",
        "LICENSE",
        "NOTICE",
        "THIRD_PARTY_NOTICES.md",
        "README.md",
        "manifest/release-manifest.json",
        "manifest/contracts/control-api.request.schema.json",
        "manifest/contracts/control-api.result.schema.json",
        "manifest/contracts/irb1-wire-contract.json",
        "manifest/contracts/opencode-isolation-contract.json",
        "manifest/contracts/package-coordination.json",
        "LICENSES/personal-agent-ios.txt",
        "LICENSES/ios-control-bridge.txt",
        "LICENSES/iOSRemoteBridge-MIT.txt",
        "LICENSES/opencode-ios-LICENSE.txt",
        "LICENSES/opencode-ios-NOTICE.txt",
        "LICENSES/AMD-FSR1-MIT.txt",
        "LICENSES/AMD-FSR-SDK-2.4.txt",
        "LICENSES/ScreenMirror-MIT.txt",
        "LICENSES/ios-mcp-MIT.txt",
    )
    for rel in required_root_files:
        if not (ROOT / rel).is_file():
            findings.append(f"MISSING_REQUIRED_FILE: {rel}")

    files = iter_repo_files()
    for p in files:
        rel = p.relative_to(ROOT).as_posix()
        lname = p.name.lower()
        if any(lname.endswith(suf) for suf in FORBIDDEN_SUFFIXES) or lname in FORBIDDEN_NAMES or lname.startswith(".env."):
            findings.append(f"FORBIDDEN_FILE: {rel}")
            continue

        # Skip binary files for text scans
        raw = p.read_bytes()
        if b"\x00" in raw[:8192]:
            continue
        text = raw.decode("utf-8", errors="replace")

        is_test = any(part in TEST_FIXTURE_PATH_PARTS for part in p.relative_to(ROOT).parts)
        is_detector = rel in DETECTOR_FILES

        if not is_test and not is_detector:
            for label, rx in SECRET_PATTERNS:
                if rx.search(text):
                    findings.append(f"SECRET_PATTERN({label}): {rel}")

        if not is_detector:
            for label, rx in PERSONAL_PATH_PATTERNS:
                if rx.search(text):
                    findings.append(f"PERSONAL_PATH({label}): {rel}")

        # Check for non-noreply personal email leaks outside third-party license/copyright notices
        if not rel.startswith("LICENSES/") and "LICENSE" not in p.name and "NOTICE" not in p.name and "copyright" not in p.name:
            for match in EMAIL_PATTERN.findall(text):
                domain = match.split("@", 1)[1].lower()
                # Ignore code/type/doc patterns like foo@2x.png or @opentui
                if domain.endswith((".png", ".jpg", ".svg", ".swift", ".py", ".md", ".txt", ".json")):
                    continue
                if any(domain == d or domain.endswith("." + d) for d in ALLOWED_EMAIL_DOMAINS):
                    continue
                # Allow well-known upstream project contact/placeholder emails in upstream docs/patches
                if rel.endswith(".patch") or rel.startswith("modules/opencode-runtime/docs/"):
                    continue
                findings.append(f"EMAIL_REVIEW({match}): {rel}")

    # 2. Run PersonalAgent's own privacy & repo audit script
    pa_audit = subprocess.run(
        [sys.executable, str(ROOT / "apps/personal-agent/scripts/privacy_and_repo_audit.py")],
        cwd=ROOT / "apps/personal-agent",
        capture_output=True,
        text=True,
        check=False,
    )
    if pa_audit.returncode != 0:
        findings.append(f"PA_PRIVACY_AUDIT_FAILED: {pa_audit.stdout}\n{pa_audit.stderr}")

    report = {
        "files_scanned": len(files),
        "findings_count": len(findings),
        "status": "PASS" if not findings else "FAIL",
        "findings": findings,
    }
    print(json.dumps(report, indent=2))
    sys.exit(0 if not findings else 1)


if __name__ == "__main__":
    main()
