# Third-Party Notices & License Compliance

This document consolidates third-party notices across all modules in `Justintunsday/iOS-Agent`. Full license texts are preserved in [`LICENSES/`](LICENSES/).

## 1. Remote Visual Module (`modules/remote-visual`, from `iOSRemoteBridge`)

- **Original code**: MIT License — Copyright (c) 2026 坦德雷 ([`LICENSES/iOSRemoteBridge-MIT.txt`](LICENSES/iOSRemoteBridge-MIT.txt)).
- **ScreenMirror reference**: MIT License — Copyright (c) 2026 Eric Labrador Sainz ([`LICENSES/ScreenMirror-MIT.txt`](LICENSES/ScreenMirror-MIT.txt)); architecture/capture/IOHID reference (`e1abrador/ScreenMirror` @ `d8b801e9805e9946a96af57c8a99d65831d76854`).
- **ios-mcp reference**: MIT License — Copyright (c) 2026 witchan ([`LICENSES/ios-mcp-MIT.txt`](LICENSES/ios-mcp-MIT.txt)); Unicode HID C ABI cross-check only.
- **AMD FidelityFX Super Resolution 1 (Windows client)**: MIT License ([`LICENSES/AMD-FSR1-MIT.txt`](LICENSES/AMD-FSR1-MIT.txt)); unmodified `ffx_a.h` and `ffx_fsr1.h` headers from `GPUOpen-Effects/FidelityFX-FSR` @ `a21ffb8f6c13233ba336352bdff293894c706575` (AMD + Michal Drobot notices retained).
- **AMD FidelityFX SDK 2.4 runtime DLLs (Windows client, optional experimental DX12 path)**: Unmodified AMD-signed DLLs fetched with pinned SHA-256 + Authenticode signature verification under AMD's binary redistribution terms ([`LICENSES/AMD-FSR-SDK-2.4.txt`](LICENSES/AMD-FSR-SDK-2.4.txt)).
- **FFmpeg (Windows client — LGPL-2.1-or-later)**: Dynamically linked (`avcodec`, `avutil`, `swscale`), built without `gpl`, `version3`, or `nonfree` vcpkg features using pinned vcpkg baseline `9a5dfef5d1a0438a7d24856a85bd60f309d355e9`. Corresponding upstream FFmpeg source tarball (SHA-512 verified) plus overlay portfile and build config are published alongside the Windows client release asset. Users may replace the FFmpeg DLLs with compatible versions; no restriction on reverse engineering for debugging modifications is imposed.
- **OpenSSL 3 (Windows client)**: Apache-2.0.
- **nlohmann/json (Windows client)**: MIT.
- **Optional MCP Python SDK (`mcp==2.3.0`)**: MIT (optional; stdlib Python 3.9+ MCP server requires zero third-party packages).
- **GPL/BSD researched-only exclusions**: ZXTouch Rootless (GPL-3.0) and WebDriverAgent (BSD-3-Clause) were researched only; zero source, objects, or binaries are included or linked.

## 2. OpenCode Runtime Module (`modules/opencode-runtime`, from `opencode-ios`)

- **Port scripts, patches & verification**: MIT License — Copyright (c) 2026 OpenCode iOS port contributors ([`LICENSES/opencode-ios-LICENSE.txt`](LICENSES/opencode-ios-LICENSE.txt)).
- **OpenCode CLI (`anomalyco/opencode` v2.6.7 @ `e78283a2217c8c7501c5b45a4687ab1781f8e8c2`)**: MIT License — Copyright (c) 2025 anomalyco/opencode contributors. Fetched and patched at CI build time.
- **OpenTUI (`anomalyco/opentui` v0.9.18 @ `514532afbe14fa133a3ad3ec381d7d5053b72e52`)**: MIT License. Cross-compiled via Zig 0.17.1 and linked with Apple `clang++` into `libopentui.dylib`.
- **Node.js 26 runtime (`Justintunsday/nodejs26-ios` `v26.13.0-2`, SHA-256 pinned)**: MIT License (Node.js / `nodejs-mobile`), bundling V8 (BSD-3-Clause), OpenSSL (Apache-2.0), ICU (Unicode License), libuv (MIT), zlib (zlib License), c-ares / llhttp / nghttp2 / nghttp3 / ngtcp2 / undici (MIT).
- **sql.js (`1.15.2`, Node 18 fallback bundle only)**: MIT License.
- **Bun (`1.4.4`) & Zig (`0.17.1`)**: Build-time host tools only; never distributed on iOS.

## 3. PersonalAgent App & Daemons (`apps/personal-agent`, from `personal-agent-ios`)

- Owned by `Justintunsday` ([`LICENSES/personal-agent-ios.txt`](LICENSES/personal-agent-ios.txt)).
- Zero third-party Swift package dependencies (uses Apple system frameworks on Darwin and system `libsqlite3` on Linux).
- Retains source attributions to BridgeChat v0.5.0 (`ios-control-bridge` `codex/bridgechat-markdown`), `dots-bridge-client`, `owngoal-dev/codex` launcher pattern, and `opencode-ios` deterministic `.deb` format.

## 4. Control API Module (`modules/control-api`, from `ios-control-bridge`)

- Owned by `Justintunsday` ([`LICENSES/ios-control-bridge.txt`](LICENSES/ios-control-bridge.txt)).
- Zero third-party Python dependencies (`dependencies = []` in `pyproject.toml`) and zero third-party native libraries.
- Public online data providers invoked at runtime only on explicit user/tool calls: Open-Meteo (`https://api.open-meteo.com/v1/forecast`), DuckDuckGo HTML, Bing HTML.

## 5. Build Tooling (Not Redistributed)

- `roothide/theos` (pinned commit `2ca47f3a9f40a39fc0f0d4c582adf6b4ddf21b0e`), Apple Xcode / iPhoneOS SDKs, Swift toolchain, CMake, and vcpkg are used strictly at build time and are not redistributed.
