# Upstream Sources, PR Selection & Compatibility Branch Policy

All four original repositories remain **untouched** on GitHub (no branches deleted, no PRs force-merged, no in-progress work overwritten). `Justintunsday/iOS-Agent` integrates the verified PR snapshots below into a single unified monorepo.

## Selected & Integrated Source Revisions

| Monorepo Path | Source Repository | Selected PR / Branch | Verified Commit SHA | Base `main` SHA | CI Status at Audit |
|---|---|---|---|---|---|
| `apps/personal-agent` | `Justintunsday/personal-agent-ios` | PR #1 (`codex/offline-bridge-contracts`) | `4d556d8df1e2b86ced05724ad160f4acf0c6fc60` | `a98911d0e8bdae78734a3c5057101a0e2610a73c` | PASS (Linux Swift 6 + macOS Xcode 26.2 RootHide & Rootless) |
| `modules/control-api` | `Justintunsday/ios-control-bridge` | PR #2 (`codex/offline-bridge-contracts`) | `6e2440bfd7c2ea8b12368c8fa6e7fd8946f99aec` | `518301528fd8bccac779ccf73c4e27bf623ab7fb` | PASS (Python 3.9/3.12 + macOS Xcode 26.2 RootHide/Rootless + Siri `workflow_dispatch` `52685711583`; PR `build-siri` job only cancelled due to hosted `macos-15` runner capacity) |
| `modules/remote-visual` | `Justintunsday/iOSRemoteBridge` | PR #3 (`codex/offline-package-verification`) | `2e3ff11bfabbb06ebb4d3763ce86907bad4e7930` | `886fc31457d91ef63468f095d73d09bacf2deb18` | PASS (`tests`, `build-ios` RootHide & Rootless, `build-client` Windows x64) |
| `modules/opencode-runtime` | `Justintunsday/opencode-ios` | PR #1 (`codex/integrate-tested-cli`) | `1bd423d770870f9ad7ed96d5b639a53ac9324469` | `4b081dc5b43a52ddd2644c0b94b2c1f22485bc8a` | PASS (`build-opencode` all 3 variants + `ios-toolchain-smoke`; accepted release pins preserved) |

## Audited & Intentionally Excluded Upstream PRs / Branches

1. **`Justintunsday/ios-control-bridge` PR #3 (`codex/bridgechat-markdown` @ `b588a3e2d93b23d340ef44fc990855749eed7ed0`)**
   - **Decision**: Excluded as a standalone application; branch preserved in `Justintunsday/ios-control-bridge`.
   - **Rationale**: `PersonalAgent.app` is the sole unified SwiftUI user entry point. BridgeChat v0.5.0's reusable `MarkdownDocument`, `MarkdownMessage`, and `PlatformAppearance` (iOS 26 Liquid Glass with iOS 16 fallback) components were already ported directly into `apps/personal-agent` (diff verified before import).
2. **`Justintunsday/ios-control-bridge` branch `codex/direct-ios-settings` @ `9f825c2eca65d08663f174027c36a8c06555390e`**
   - **Decision**: Excluded; branch preserved in upstream repo.
   - **Rationale**: Exploratory branch with no open PR; PR #2 intentionally retains default-unavailable gating on unverified private APIs and includes read-only ABI probes for `voiceover` and `flashlight`.
3. **`Justintunsday/iOSRemoteBridge` PR #1 (`codex/ios-controller-objc` @ `12afc69af7317482e40caa19e9f90794154402a6`)**
   - **Decision**: Excluded; branch preserved in upstream repo.
   - **Rationale**: 9 direct merge conflicts with PR #3; targets main-branch port `7443` H.264 streaming daemon rather than co-installable `7444` OpenCode mobile-use service; introduces `lockscreen_view=true` and `wake_screen` (`SBBacklightController`) which violate PR #3's strict lockscreen fail-closed security guarantee.
4. **`Justintunsday/opencode-ios` branch `ios13-rootful` @ `eb4af3dac9b5de57a332caeb5d7997e874cba37e`**
   - **Decision**: Excluded from `iOS-Agent` Rootless/RootHide builds; branch preserved in upstream repo.
   - **Rationale**: Separate experimental rootful (`iphoneos-arm`, iOS 13.0+) compatibility track; `iOS-Agent` targets Rootless (`iphoneos-arm64`, iOS 16.1+) and RootHide (`iphoneos-arm64e`, iOS 16.1+ / iOS 26.6.2).

## External Pinned Runtime & Toolchains

- **Node.js 26 iPhoneOS runtime**: `Justintunsday/nodejs26-ios` release `v26.13.0-2` (`node26_26.13.0-2_iphoneos-arm64.deb`, SHA-256 `8e9979639645fb57262653c84dd705a0fab12acf3e8e4e8b9cb5f7ef793f63b9`, inner `node` SHA-256 `84613100b3d31a747a55d1132906bfef9417b15a1e33a4088ff1da5956e61ef9`), converted deterministically to `iphoneos-arm64e` for RootHide.
- **`roothide/theos`**: `2ca47f3a9f40a39fc0f0d4c582adf6b4ddf21b0e`
- **`microsoft/vcpkg`**: `9a5dfef5d1a0438a7d24856a85bd60f309d355e9`
