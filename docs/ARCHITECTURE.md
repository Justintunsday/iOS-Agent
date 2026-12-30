# iOS-Agent Unified Architecture

## 1. Core Architectural Invariants

1. **Single Native SwiftUI User Entry (`PersonalAgent.app`)**
   - `PersonalAgent.app` (`apps/personal-agent/App/`) is the sole user-facing iOS app entry point.
   - Built with Xcode 26.2 (`iPhoneOS 26.2 SDK`, `minos=16.1`): renders iOS 26 Liquid Glass chrome (`#if PERSONAL_AGENT_IOS26` + `#available(iOS 26.0, *)`) with clean fallback on iOS 16–18.
   - Embeds `PlugIns/PersonalAgentWidgets.appex` (`WidgetKit`, `ActivityKit`, weak-linked `AlarmKit`), `AppIntents`, and GFM/CommonMark Markdown rendering (adapted from BridgeChat v0.5.0).
   - Standalone BridgeChat (`ios-control-bridge` PR #3) is intentionally excluded as a second entry point.

2. **Authoritative State & Policy Daemon (`agentd`) + Restricted Broker (`agent-execd`)**
   - `agentd` runs strictly non-root (`UserName=mobile`, `GroupName=mobile`, `Umask=63`) and refuses `geteuid() == 0`.
   - Owns SQLite WAL + FTS5 storage (`personal-agent.sqlite`), conversation/task state machines, idempotent deduplication (`clientMessageID`, `idempotency_key`, `final_responses`), `PolicyEngine` (`P0`–`P3` tiers, 300 s `ApprovalRequestRecord`, bounded `P1`-only `PreAuthorizationRule`), `IPCAuthenticator` (peer UID + challenge/nonce + HMAC-SHA256 session tokens bound to `daemonGenerationID`), lockscreen write blocks, and `SecretRedactor`.
   - `agent-execd` runs non-root (`mobile`) on demand, serving only `ExecuteTool` over authenticated Unix socket and validating 60 s HMAC-signed `SingleUsePermit` replay protection.

3. **Three Independent Internal Modules (`modules/`)**
   - **`modules/control-api` (`ios-control-bridge`)**:
     - On-demand local JSON CLI (`iosctl` Mach-O launcher + private Python entry `usr/lib/ios-control-bridge/bin/iosctl`), 9 signed native helpers under `usr/libexec/ios-control-bridge/`, universal `arm64+arm64e` SpringBoard ElleKit tweak `icbridge.dylib`, staged Siri tweaks, and read-only `icb-abi-probe`.
     - Zero listening TCP/UDP ports. SpringBoard Unix socket enforces `0700`/`0600` `mobile` permissions, `getpeereid()`, per-boot nonce, and replay cache.
     - Verified baseline remains iOS `16.1.1 (20B101)`; unverified iOS 26 private APIs default to `status: "unavailable"` (exit code `3`).
   - **`modules/remote-visual` (`io.github.justintunsday.iosremotebridge.opencode`)**:
     - Non-root (`mobile`, `Umask=63`) `iosremotebridge-opencoded` + SpringBoard-only `IRBOpenCodeSpringBoard.dylib` (prefixed ObjC class names preventing collision with main-branch `IRBSpringBoard.dylib`).
     - Mandatory TLS 1.2+ with DER SHA-256 certificate pinning + constant-time `IRB_AUTH` token check; default port `7444` (forbids `7443`); opt-in loopback TLS mode for co-located `PersonalAgent`.
     - Exact-pixel `observation` tokens, `stale_observation` pre-input rejection, `IRB_BINARY_JPEG` wire flag, literal UTF-16 `insert_text` (`<= 1024` units), fail-closed lockscreen protection, and 14-tool stdlib Python 3.9+ MCP stdio server (input disabled unless `--control` passed).
     - Optional Windows x64 C++17 streaming receiver (`client/windows/`) targeting `iOSRemoteBridge` main-branch port `7443` H.264 server.
   - **`modules/opencode-runtime` (`opencode` + external pinned `node26`)**:
     - OpenCode v2.6.7 Vite ESM CLI bundle (`opencode.mjs`) + Apple clang-linked & ad-hoc `codesign`-signed `libopentui.dylib` (`aarch64-ios.15.0`).
     - Depends strictly on external `node26 (= 26.13.0-2)` (`Justintunsday/nodejs26-ios`, SHA-256 pinned, `libios-posix-compat.dylib`, `--single-threaded`).
     - `OpenCodeSupervisor` runs OpenCode strictly on-demand (`concurrency = 1`, `0` resident idle processes) inside an isolated `0700` workspace with `0600` `opencode.json` (`bash/edit/webfetch: deny`), `OPENCODE_CONFIG=<HOME>/opencode.json`, `OPENCODE_CONFIG_PROJECT_DISABLE=1`, and stripped secret env vars.

## 2. Cross-Module Contract Matrix

| Contract | Canonical File | Producer(s) | Consumer(s) |
|---|---|---|---|
| Release & Package Matrix | `manifest/release-manifest.json` | Monorepo CI | All modules & release assembler |
| Package Coordination | `manifest/contracts/package-coordination.json` | 5 `.deb` builders | `scripts/verify_bundle_matrix.py` |
| Control API v1 JSON | `manifest/contracts/control-api.{request,result}.schema.json` | `modules/control-api` (`iosctl`) | `apps/personal-agent` (`ControlAPIAdapter`) |
| IRB1 Wire & Mobile-Use | `manifest/contracts/irb1-wire-contract.json` | `modules/remote-visual` (`irb_protocol.h`, `protocol.py`, `mcp_stdio.py`) | `apps/personal-agent` (`IRB1WireCodec`, `VisualObservationGuard`), `modules/control-api` (`iosremote.py`) |
| OpenCode Isolation | `manifest/contracts/opencode-isolation-contract.json` | `apps/personal-agent` (`OpenCodeSupervisor`, `POSIXSubprocessRunner`) | `modules/opencode-runtime` (`opencode`, `opencode-ios-bridge`) |

## 3. Rootless vs RootHide Separation

- **Rootless (`iphoneos-arm64`)**: 100% of files staged under `var/jb/`; LaunchDaemons invoke `/var/jb/...`; targets iOS 16.1+ Dopamine compatibility.
- **RootHide (`iphoneos-arm64e`)**: 0% `var/jb/` paths (prefix-free); compiled C Mach-O launchers (`agentd-launcher`, `agent-execd-launcher`, `iosctl`) and dynamic `jbroot` / `libroot` resolvers locate the randomized bootstrap root at runtime; targets iOS 16.1+ / iOS 26.6.2 RootHide.
- All 5 `.deb` packages per scheme have completely disjoint file paths (0 overlaps verified by `dpkg --unpack` in CI).
