# Changelog

## v0.1.0-alpha.2

- TUTU persona v1, independent Flash event polling, conversation-safe drafts and stream handling, contextual retry and quote, local OCR, task and approval cards.
- Opt-in authenticated agent-sync v1 with durable delivery and scoped context. See [setup](docs/AGENT_SYNC.md).
- Host and fixture validation only. No vPhone, physical device or live Dot pairing.

## v0.1.0-alpha.1 (2026-12-30) — Alpha Pre-Release (`UNVERIFIED ON DEVICE`)

### Unified Monorepo Integration
- Integrated 4 verified source PR snapshots into a single versioned monorepo (`Justintunsday/iOS-Agent`) without modifying or deleting the original repositories:
  - `apps/personal-agent` from `personal-agent-ios` PR #1 (`4d556d8`)
  - `modules/control-api` from `ios-control-bridge` PR #2 (`6e2440b`)
  - `modules/remote-visual` from `iOSRemoteBridge` PR #3 (`2e3ff11`)
  - `modules/opencode-runtime` from `opencode-ios` PR #1 (`1bd423d`)
- Unified version coordination (`manifest/release-manifest.json`), cross-module contracts (`manifest/contracts/`), and preserved all upstream/third-party licenses (`LICENSE`, `NOTICE`, `THIRD_PARTY_NOTICES.md`, `LICENSES/`).
- Aligned `PersonalAgent` `RuntimeHealthChecker` to discover packaged `usr/libexec/ios-control-bridge/icb-*` helpers and `usr/bin/iosremotebridge-opencoded`.
- Added coordinated Debian `Recommends` metadata to `com.personalagent.ios` while keeping `Depends: firmware (>= 16.0)` free of heavy runtime hard dependencies (`node26`, `opencode`, `codex`).
- Updated `opencode-runtime` `NOTICE` and packaged `copyright` attribution for OpenCode v2.6.7, OpenTUI v0.9.18, Node 26.13.0-2, and sql.js 1.15.2; synced `remote-visual` packaged `THIRD_PARTY_NOTICES.md`.

### Unified CI & Verification
- Added unified `.github/workflows/ci.yml` and `.github/workflows/release.yml` building and verifying all components from source across `ubuntu-24.04`, `macos-26`, `macos-15-intel`, and `windows-2022`.
- Added `scripts/check_contracts.py` (cross-language IRB1 parity, OpenCode isolation, live offline `opencode-ios-bridge` -> `iosctl` -> `mcp_stdio` integration, Swift adapter contracts).
- Added `scripts/verify_bundle_matrix.py` (5-deb dependency, zero file-conflict, architecture homogeneity, LaunchDaemon non-root `mobile:mobile`/`Umask=63`, Mach-O signature/slice, extracted cross-module smoke, and real `dpkg` upgrade + rollback + clean-removal simulation for both Rootless `iphoneos-arm64` and RootHide `iphoneos-arm64e`).
- Added `scripts/audit_monorepo_compliance.py` (secrets, PII, personal path, and license compliance audit).

### Disclaimer
- **No vPhone or physical iPhone verification was performed in this Alpha release.**
