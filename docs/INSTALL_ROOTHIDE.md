# RootHide (`iphoneos-arm64e`) Installation, Upgrade & Rollback Guide

> **ALPHA WARNING (`v0.1.0-alpha.2` — `UNVERIFIED ON DEVICE`)**
> This bundle was built with Xcode 26.2 (`iPhoneOS 26.2 SDK`, `minos=16.1`) and verified offline in CI only. **iOS 26.6.2 / RootHide runtime behavior has NOT been verified on a real device or vPhone.** Do **NOT** mix `iphoneos-arm64e` (RootHide) packages with `iphoneos-arm64` (Rootless) packages.

## Target Environment
- Architecture: **`iphoneos-arm64e`** (RootHide prefix-free randomized `.jbroot` layout; **zero `/var/jb/` paths**)
- Supported iOS range: **iOS 16.1+ / iOS 26.6.2** (Liquid Glass + weak-linked `AlarmKit` active on iOS 26+; iOS 16–18 fallback preserved)
- Prerequisites from Sileo/Zebra (RootHide arm64e): `python3`, `ellekit` (or `mobilesubstrate`), optional `git`.

## 1. Verify Checksums Before Installation

```sh
shasum -a 256 -c SHA256SUMS.txt
```

## 2. Coordinated Installation Order (`debs/`)

Install all 5 `iphoneos-arm64e` packages via Sileo/Zebra or `dpkg -i` in dependency order:

```sh
dpkg -i \
  debs/node26_26.13.0-2_iphoneos-arm64e.deb \
  debs/opencode_2.6.7-2+iosagent0.1.0~alpha.1_iphoneos-arm64e.deb \
  debs/ios-control-bridge_0.13.0+iosagent0.1.0~alpha.1_iphoneos-arm64e.deb \
  debs/io.github.justintunsday.iosremotebridge.opencode_0.1.0+iosagent0.1.0~alpha.1_iphoneos-arm64e.deb \
  debs/com.personalagent.ios_0.7.1+iosagent0.1.0~alpha.2_iphoneos-arm64e.deb
```

Notes:
- Compiled C Mach-O launchers (`agentd-launcher`, `agent-execd-launcher`, `iosctl`) and dynamic `jbroot` / `libroot` lookup resolve the randomized RootHide bootstrap root automatically (surviving re-jailbreak `.jbroot-<hex>` rotations).
- All 3 LaunchDaemons run strictly as non-root `mobile` (`Umask 63`).
- `ios-control-bridge` defaults all unverified iOS 26 private APIs to `unavailable` until probed on device.
- Neither `ios-control-bridge` nor `io.github.justintunsday.iosremotebridge.opencode` forces a respring during `postinst`.

## 3. Read-Only Post-Install Diagnostics (Run as `mobile`)

```sh
JBROOT=$(jbroot /)
"$JBROOT/usr/libexec/personal-agent/agentd" --probe
iosctl probe-ios26
iosremotebridge-opencoded --probe
opencode --version
```

## 4. Upgrading & Rollback

- Upgrades monotonically from standalone RootHide predecessors (`0.7.0-ios26-native`, `0.13.0`, `0.1.0~dev`, `2.6.7-2`) while preserving `/var/mobile/Library/Application Support/PersonalAgent`, `/var/mobile/Library/iOSRemoteBridgeOpenCode`, and `/var/mobile/Library/ios-control-bridge`.
- Roll back to previous standalone `iphoneos-arm64e` `.deb`s via `dpkg --force-downgrade -i <previous_arm64e_debs...>`.
- Remove cleanly in reverse order without deleting user data:
  ```sh
  dpkg -r com.personalagent.ios io.github.justintunsday.iosremotebridge.opencode ios-control-bridge opencode node26
  ```
