# iOS-Agent

Unified native personal AI agent monorepo for jailbroken iOS — combining the native SwiftUI **PersonalAgent** application, authoritative non-root **`agentd`** / **`agent-execd`** daemons, **Control API** system bridge, **Remote Visual** (`IRB1` / `mobile-use`) automation module, and **OpenCode / Node.js 26** runtime packaging under one versioned codebase, contract suite, and GitHub Actions release pipeline.

> **Alpha Status (`v0.1.0-alpha.2` — `UNVERIFIED ON DEVICE`)**
> All modules are built from source and verified offline via host unit tests, fixture tests, cross-module contract tests, Mach-O/entitlement audits, and isolated `dpkg` dependency/conflict/upgrade/rollback simulations. **No vPhone or physical iPhone tests were executed in this release.**
[TUTU persona](apps/personal-agent/persona.md) · [iOS interaction notes](docs/IOS_INTERACTION.md) · [agent-sync v1](docs/AGENT_SYNC.md)


## Architecture Overview

1. **Single Native User Entry (`apps/personal-agent`)**
   - `PersonalAgent.app`: Native SwiftUI app (iOS 16.1+ compatibility + iOS 26 Liquid Glass, GFM/CommonMark Markdown rendering adapted from BridgeChat v0.5.0, `AppIntents`, and embedded `PersonalAgentWidgets.appex` with weak-linked `AlarmKit`).
   - `agentd` (`mobile`, UID 501): Sole authority for conversations, SQLite WAL/FTS5 state, task state machine & deduplication, risk-tiered permissions (`P0`–`P3`), approval tokens, pre-authorization rules, lockscreen enforcement, and privacy redaction.
   - `agent-execd` (`mobile`, UID 501): Restricted on-demand execution broker validating HMAC-signed single-use permits (`SingleUsePermit`).
2. **Internal Independent Modules (`modules/`)**
   - `modules/control-api` (`ios-control-bridge`): Client-neutral JSON CLI (`iosctl`), 9 native iOS helpers, `icbridge.dylib` SpringBoard ElleKit bridge, read-only `icb-abi-probe`, and default-unavailable gating on unverified iOS 26 private APIs.
   - `modules/remote-visual` (`io.github.justintunsday.iosremotebridge.opencode`): Paired TLS 1.2+ DER-pinned IRB1 visual observation & input service (`iosremotebridge-opencoded` + `IRBOpenCodeSpringBoard.dylib`), 14-tool Python 3.9+ stdlib MCP server, fail-closed lockscreen enforcement, plus optional Windows x64 remote client (`client/windows/`).
   - `modules/opencode-runtime` (`opencode` + external pinned `node26`): OpenCode v2.6.7 CLI Vite bundle, Apple clang-linked & signed `libopentui.dylib`, external `node26 (= 26.13.0-2)` dependency, and Node 18 fallback bundle verification.
3. **Unified Contracts & Packaging (`manifest/`, `scripts/`)**
   - Single source of truth: [`manifest/release-manifest.json`](manifest/release-manifest.json) and [`manifest/contracts/`](manifest/contracts/).
   - Strict separation of **Rootless (`iphoneos-arm64`, `/var/jb/`)** and **RootHide (`iphoneos-arm64e`, prefix-free)** builds — architectures are never mixed.

## Repository Layout

```text
iOS-Agent/
├── apps/personal-agent/        # PersonalAgent.app + PersonalAgentWidgets.appex + agentd + agent-execd
├── modules/
│   ├── control-api/            # ios-control-bridge (iosctl, native helpers, icbridge.dylib)
│   ├── remote-visual/          # iOSRemoteBridge mobile-use daemon/tweak, MCP stdio, Windows client
│   └── opencode-runtime/       # OpenCode v2.6.7 CLI, OpenTUI libopentui.dylib, Node 26/18 packaging
├── manifest/                   # release-manifest.json + unified cross-module contracts
├── scripts/                    # check_contracts.py, verify_bundle_matrix.py, assemble_release_bundles.py, audit_monorepo_compliance.py
├── docs/                       # Architecture, upstream provenance, Rootless/RootHide install guides, risks
├── LICENSES/                   # Preserved original upstream & third-party licenses
└── .github/workflows/          # Unified ci.yml & release.yml
```

## Documentation

- [Architecture](docs/ARCHITECTURE.md)
- [Upstream Sources, PR Decisions & Compatibility Branches](docs/UPSTREAM_SOURCES.md)
- [Rootless (`iphoneos-arm64`) Installation, Upgrade & Rollback Guide](docs/INSTALL_ROOTLESS.md)
- [RootHide (`iphoneos-arm64e`) Installation, Upgrade & Rollback Guide](docs/INSTALL_ROOTHIDE.md)
- [Compatibility Matrix, Known Risks & Unverified Capabilities](docs/COMPATIBILITY_AND_RISKS.md)
- [Third-Party Notices & License Compliance](THIRD_PARTY_NOTICES.md)

## Local Offline Verification

```bash
# 1. Cross-module offline integration & contract tests
python3 scripts/check_contracts.py

# 2. Module unit suites (Python + CMake C++17)
python3 -m unittest discover -s modules/control-api/tests -v
python3 -S -m unittest discover -s modules/remote-visual/automation/tests -v
python3 -B -m unittest discover -s modules/opencode-runtime/tests -v
python3 -m unittest discover -s apps/personal-agent/Tests/Fixtures -v

# 3. Pre-release secrets, PII & license compliance audit
python3 scripts/audit_monorepo_compliance.py
```

## License

MIT License (see [`LICENSE`](LICENSE)). Original upstream and third-party licenses are preserved verbatim in [`NOTICE`](NOTICE), [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md), and [`LICENSES/`](LICENSES/). Upstream source repositories are preserved untouched.
