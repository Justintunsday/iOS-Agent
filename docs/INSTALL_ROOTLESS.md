# Rootless (`iphoneos-arm64`) Installation, Upgrade & Rollback Guide

> **ALPHA WARNING (`v0.1.0-alpha.1` — `UNVERIFIED ON DEVICE`)**
> This bundle was verified offline in CI only. Do **NOT** mix `iphoneos-arm64` (Rootless) packages with `iphoneos-arm64e` (RootHide) packages on the same device.

## Target Environment
- Architecture: **`iphoneos-arm64`** (Dopamine / Rootless `/var/jb` layout)
- Supported iOS range: **iOS 16.1+** (verified legacy private-API baseline: iOS `16.1.1 / 20B101`)
- Prerequisites from jailbreak package manager (Sileo/Zebra): `python3`, `ellekit` (or `mobilesubstrate`), optional `git`.

## 1. Verify Checksums Before Installation

```sh
shasum -a 256 -c SHA256SUMS.txt
```

## 2. Coordinated Installation Order (`debs/`)

Install all 5 packages in dependency order (all files reside strictly under `/var/jb/`):

```sh
dpkg -i \
  debs/node26_26.13.0-2_iphoneos-arm64.deb \
  debs/opencode_2.6.7-2+iosagent0.1.0~alpha.1_iphoneos-arm64.deb \
  debs/ios-control-bridge_0.13.0+iosagent0.1.0~alpha.1_iphoneos-arm64.deb \
  debs/io.github.justintunsday.iosremotebridge.opencode_0.1.0+iosagent0.1.0~alpha.1_iphoneos-arm64.deb \
  debs/com.personalagent.ios_0.7.1+iosagent0.1.0~alpha.1_iphoneos-arm64.deb
```

Notes:
- `com.personalagent.ios` runs `agentd` and `agent-execd` strictly as non-root `mobile` (`Umask 63`). It can also be installed standalone without `node26`/`opencode` if you do not need OpenCode L3 tasks.
- `ios-control-bridge` and `io.github.justintunsday.iosremotebridge.opencode` do **not** automatically respring SpringBoard during `postinst`. Respring manually after reviewing installed tweaks (`icbridge.dylib`, `IRBOpenCodeSpringBoard.dylib`).
- Load the `mobile-use` daemon manually only after provisioning pairing credentials (`device-config.json` / `server.p12`, mode `0600` in `/var/mobile/Library/iOSRemoteBridgeOpenCode`):
  ```sh
  launchctl bootstrap system /var/jb/Library/LaunchDaemons/io.github.justintunsday.iosremotebridge.opencode.plist
  ```

## 3. Read-Only Post-Install Self-Checks (Run as `mobile`)

```sh
/var/jb/usr/libexec/personal-agent/agentd --probe
/var/jb/usr/bin/iosctl call device.info
/var/jb/usr/bin/iosremotebridge-opencoded --probe
/var/jb/usr/bin/opencode --version
```

## 4. Upgrading from Standalone Upstream Releases

All `v0.1.0-alpha.1` package versions sort strictly higher than their standalone predecessors (`0.7.0-ios26-native`, `0.13.0`, `0.1.0~dev`, `2.6.7-2`) while keeping `node26 (= 26.13.0-2)` pinned. User SQLite databases, memory, Keychain credentials, and pairing configs under `/var/mobile/Library/...` are preserved across upgrades.

## 5. Rollback / Removal

To roll back to previous standalone `.deb` versions:

```sh
dpkg --force-downgrade -i <previous_arm64_debs...>
```

To remove the suite cleanly while preserving user data under `/var/mobile/Library/Application Support/PersonalAgent`, `/var/mobile/Library/iOSRemoteBridgeOpenCode`, and `/var/mobile/Library/ios-control-bridge`:

```sh
dpkg -r com.personalagent.ios io.github.justintunsday.iosremotebridge.opencode ios-control-bridge opencode node26
```
