# Compatibility Matrix, Known Risks & Unverified Capabilities (`v0.1.0-alpha.1`)

## Verification Status Boundary

- **Verified in CI**: Compilation from source (`swiftc`, `clang`, `clang++`, Zig/OpenTUI, Theos, MSVC/CMake), host unit suites (Swift 6, Python 3.9/3.12, C++17 CTest, ObjC host validator, Bun TUI checks), fixture & security adversarial suites, cross-module offline contract & MCP stdio integration, Mach-O/entitlement/codesign inspection, and real `dpkg` dependency/file-conflict/upgrade/rollback simulation for both Rootless (`iphoneos-arm64`) and RootHide (`iphoneos-arm64e`).
- **NOT Verified in This Round (`UNVERIFIED ON DEVICE`)**: No vPhone and no physical iPhone testing was performed for `v0.1.0-alpha.1`.

## Platform Compatibility Matrix

| Capability | iOS 16.1+ Rootless (`iphoneos-arm64`) | iOS 26.6.2 RootHide (`iphoneos-arm64e`) | Status in `v0.1.0-alpha.1` |
|---|---|---|---|
| `PersonalAgent.app` SwiftUI UI + Markdown | Fallback chrome (`.safeAreaInset`, `.regularMaterial`) | Native Liquid Glass (`.safeAreaBar`, `.glassEffect`, `.buttonStyle(.glass)`) | `BUILD_PASSED` (`nm`/`vtool`/`otool` verified), **unverified on device** |
| `PersonalAgentWidgets.appex` + `AppIntents` | Legacy bundle (`StatusWidget` + `TaskLiveActivity`); `AlarmKit` weak-linked | iOS 26 bundle adding `AlarmKit` Live Activity | `BUILD_PASSED`, **unverified on device** |
| `agentd` / `agent-execd` (non-root `mobile`) | `/var/jb` Mach-O launcher + Unix socket IPC | Dynamic `libroot`/`.jbroot` Mach-O launcher + Unix socket IPC | `HOST_TESTED` + `BUILD_PASSED`, **unverified on device** |
| Control API public ops (`device.info`, `weather`, `files`, `browser.search/read`, `calendar`) | Runnable (`EventKit` updated for iOS 17–26 `FullAccess`) | Runnable (TCC behavior from `usr/libexec/ios-control-bridge/` needs device check) | `HOST_TESTED` + `BUILD_PASSED`, **unverified on device** |
| Control API private APIs (`settings`, `alarms`, `reminders`, `apps`, `activities`, `icbridge.dylib`) | Verified on legacy `16.1.1 / 20B101` baseline | **Fail-closed `unavailable` by default** until probed with `iosctl probe-ios26` | `BUILD_PASSED`, **unverified on iOS 26** |
| Remote Visual (`iosremotebridge-opencoded`, `IRBOpenCodeSpringBoard.dylib`) | `arm64` daemon + `arm64+arm64e` dylib, port `7444`, fail-closed lockscreen | `arm64e` daemon + `arm64e` dylib, dynamic `jbroot`, opt-in loopback TLS | `HOST_TESTED` + `BUILD_PASSED`, **unverified on iOS 26** |
| OpenCode v2.6.7 + `libopentui.dylib` + `node26 (= 26.13.0-2)` | `/var/jb` layout, Apple `codesign` dylib, `--single-threaded` | Prefix-free relocated RootHide layout with rewritten `#!/bin/sh` `jbroot` wrappers | `HOST_SMOKE_PASSED` + `BUILD_PASSED`, **unverified on iOS 26** |
| Windows Remote Client (`iOSRemoteBridge.exe`) | Connects to `iOSRemoteBridge` main-branch port `7443` H.264 server | Same (not compatible with port `7444` JPEG-only OpenCode daemon) | `HOST_SMOKE_PASSED` on `windows-2022` |

## Known Engineering Gaps & Risks to Track Post-Alpha

1. **On-Device Runtime Risks (Unverified)**:
   - iOS 26.6.2 RootHide sandbox behavior for `iosremotebridge-opencoded` (minimal 2-key entitlements without `no-sandbox`), `icb-calendar`/`icb-reminders` TCC authorization from `usr/libexec/ios-control-bridge/`, `SpringBoard` injection of both `icbridge.dylib` and `IRBOpenCodeSpringBoard.dylib`, and `libopentui.dylib` / `node26` W^X + Jetsam memory pressure.
2. **PersonalAgent App <-> Daemon Wiring Incomplete Items**:
   - `SettingsAndModelsView` stores API keys in `AgentKeychainStore`, whereas `agentd` currently initializes `FlashDirectHTTPClient` from environment variables and does not yet expose an IPC method to push Flash/Dot settings from the UI.
   - `AgentOrchestrator.submitMessage` currently delegates to Flash and Dot; wiring `OpenCodeSupervisor` and `VisualObservationGuard` directly from `submitMessage`, spawning `agent-execd` on demand, and adding a native Swift TLS client for `iosremotebridge-opencoded` remain post-Alpha work.
   - `RestrictedMCPProxy` is currently an in-process actor without a stdio/UDS transport shim wired back from spawned `opencode` subprocesses.
3. **Security Hardening Follow-Ups (Non-Blocking)**:
   - `modules/control-api` `browser.read` validates `http`/`https` and 2 MiB size cap, but does not yet block loopback/RFC-1918 SSRF targets if invoked with untrusted URLs; `files.*` relies on non-root `mobile` UID permissions rather than a path jail (PersonalAgent's `PolicyEngine` + `ExecutionBrokerEngine` enforce `authorizedFileRoots` independently).
4. **Windows Client Protocol Separation**:
   - `iOSRemoteBridge.exe` (Windows x64) pairs with the H.264 streaming server on port `7443` (upstream `iOSRemoteBridge` `main` branch), not the port `7444` JPEG-only OpenCode mobile-use daemon shipped in this Alpha's iOS bundles.
