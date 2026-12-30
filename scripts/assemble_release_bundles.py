#!/usr/bin/env python3
"""Assemble verified v0.1.0-alpha.2 GitHub Release bundles, SHA-256 sums, source commit manifest, and release notes."""
from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import zipfile

ROOT = Path(__file__).resolve().parents[1]
MANIFEST_PATH = ROOT / "manifest/release-manifest.json"
COORD_PATH = ROOT / "manifest/contracts/package-coordination.json"


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def git_head_sha() -> str:
    env_sha = os.environ.get("GITHUB_SHA")
    if env_sha:
        return env_sha
    try:
        return subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    except Exception:
        return "unknown"


def write_deterministic_zip(dest_zip: Path, staging_dir: Path) -> None:
    dest_zip.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(dest_zip, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as zf:
        for item in sorted(staging_dir.rglob("*")):
            if item.is_file():
                rel = item.relative_to(staging_dir).as_posix()
                zi = zipfile.ZipInfo(rel, date_time=(2026, 12, 30, 0, 0, 0))
                zi.compress_type = zipfile.ZIP_DEFLATED
                zi.external_attr = (item.stat().st_mode & 0xFFFF) << 16
                zf.writestr(zi, item.read_bytes())


def assemble_ios_zip(
    scheme: str,
    release_tag: str,
    debs_dir: Path,
    ipa_path: Path | None,
    verify_report_path: Path | None,
    source_commits_json: bytes,
    out_dir: Path,
) -> Path:
    arch = "arm64e" if scheme == "roothide" else "arm64"
    label = "RootHide" if scheme == "roothide" else "Rootless"
    zip_name = f"iOS-Agent-{release_tag}-{label}-{arch}.zip"
    install_doc = ROOT / (f"docs/INSTALL_{scheme.upper()}.md")

    stage = out_dir / f"_stage_{scheme}"
    if stage.exists():
        shutil.rmtree(stage)
    (stage / "debs").mkdir(parents=True)

    deb_files = sorted(debs_dir.glob("*.deb"))
    if len(deb_files) != 5:
        raise RuntimeError(f"{scheme}: expected 5 coordinated .deb packages, found {len(deb_files)}")
    for d in deb_files:
        shutil.copy2(d, stage / "debs" / d.name)

    if ipa_path is not None and ipa_path.is_file():
        (stage / "ipa").mkdir(parents=True, exist_ok=True)
        shutil.copy2(ipa_path, stage / "ipa" / ipa_path.name)

    for src, dst_name in (
        (install_doc, install_doc.name),
        (ROOT / "docs/COMPATIBILITY_AND_RISKS.md", "COMPATIBILITY_AND_RISKS.md"),
        (ROOT / "docs/UPSTREAM_SOURCES.md", "UPSTREAM_SOURCES.md"),
        (ROOT / "LICENSE", "LICENSE"),
        (ROOT / "NOTICE", "NOTICE"),
        (ROOT / "THIRD_PARTY_NOTICES.md", "THIRD_PARTY_NOTICES.md"),
    ):
        if src.is_file():
            shutil.copy2(src, stage / dst_name)

    (stage / "SOURCE_COMMITS.json").write_bytes(source_commits_json)
    if verify_report_path is not None and verify_report_path.is_file():
        shutil.copy2(verify_report_path, stage / f"verification-{scheme}.json")

    # Inner SHA256SUMS.txt
    inner_lines = []
    for item in sorted(stage.rglob("*")):
        if item.is_file() and item.name != "SHA256SUMS.txt":
            rel = item.relative_to(stage).as_posix()
            inner_lines.append(f"{sha256_file(item)}  {rel}\n")
    (stage / "SHA256SUMS.txt").write_text("".join(inner_lines), encoding="utf-8")

    dest_zip = out_dir / zip_name
    write_deterministic_zip(dest_zip, stage)
    shutil.rmtree(stage)
    return dest_zip


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rootless-debs", type=Path, required=True)
    parser.add_argument("--roothide-debs", type=Path, required=True)
    parser.add_argument("--rootless-ipa", type=Path, default=None)
    parser.add_argument("--roothide-ipa", type=Path, default=None)
    parser.add_argument("--rootless-report", type=Path, default=None)
    parser.add_argument("--roothide-report", type=Path, default=None)
    parser.add_argument("--windows-client-dir", type=Path, default=None)
    parser.add_argument("--windows-ffmpeg-source-dir", type=Path, default=None)
    parser.add_argument("--output-dir", type=Path, required=True)
    args = parser.parse_args()

    manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
    coord = json.loads(COORD_PATH.read_text(encoding="utf-8"))
    tag = manifest["release_tag"]
    args.output_dir.mkdir(parents=True, exist_ok=True)

    source_commits = {
        "schema": "ios-agent.source-commits.v1",
        "release_tag": tag,
        "release_version": manifest["release_version"],
        "monorepo_repository": "Justintunsday/iOS-Agent",
        "monorepo_commit": git_head_sha(),
        "generated_at_utc": dt.datetime.now(dt.timezone.utc).isoformat(),
        "device_verification_status": "UNVERIFIED_ON_DEVICE",
        "device_verification_disclaimer": manifest["device_verification_note"],
        "modules": {
            k: {
                "path": v["path"],
                "package_id": v["package_id"],
                "package_version": v["package_version"],
                "source_repo": v["source_repo"],
                "source_pr": v["source_pr"],
                "source_branch": v["source_branch"],
                "source_commit": v["source_commit"],
                "source_base_main": v["source_base_main"],
                "excluded_refs": v.get("excluded_refs", []),
            }
            for k, v in manifest["modules"].items()
        },
        "external_pins": manifest["external_pins"],
        "install_order": coord["install_order"],
    }
    source_commits_bytes = (json.dumps(source_commits, indent=2) + "\n").encode("utf-8")
    source_commits_path = args.output_dir / f"SOURCE_COMMITS-{tag}.json"
    source_commits_path.write_bytes(source_commits_bytes)

    assets: list[Path] = [source_commits_path]

    rl_zip = assemble_ios_zip(
        "rootless",
        tag,
        args.rootless_debs,
        args.rootless_ipa,
        args.rootless_report,
        source_commits_bytes,
        args.output_dir,
    )
    rh_zip = assemble_ios_zip(
        "roothide",
        tag,
        args.roothide_debs,
        args.roothide_ipa,
        args.roothide_report,
        source_commits_bytes,
        args.output_dir,
    )
    assets.extend([rl_zip, rh_zip])

    # Standalone PersonalAgent IPAs for convenient direct download
    if args.rootless_ipa and args.rootless_ipa.is_file():
        dst = args.output_dir / f"PersonalAgent-{tag}-Rootless-arm64.ipa"
        shutil.copy2(args.rootless_ipa, dst)
        assets.append(dst)
    if args.roothide_ipa and args.roothide_ipa.is_file():
        dst = args.output_dir / f"PersonalAgent-{tag}-RootHide-arm64e.ipa"
        shutil.copy2(args.roothide_ipa, dst)
        assets.append(dst)

    # Optional Windows x64 remote client + LGPL FFmpeg corresponding source
    windows_included = False
    if args.windows_client_dir and args.windows_client_dir.is_dir() and any(args.windows_client_dir.rglob("iOSRemoteBridge.exe")):
        win_zip = args.output_dir / f"iOS-Agent-{tag}-Windows-Client-x64.zip"
        write_deterministic_zip(win_zip, args.windows_client_dir)
        assets.append(win_zip)
        windows_included = True
        if args.windows_ffmpeg_source_dir and args.windows_ffmpeg_source_dir.is_dir() and any(args.windows_ffmpeg_source_dir.iterdir()):
            ff_zip = args.output_dir / f"iOS-Agent-{tag}-Windows-FFmpeg-LGPL-Source.zip"
            write_deterministic_zip(ff_zip, args.windows_ffmpeg_source_dir)
            assets.append(ff_zip)

    # Top-level SHA256SUMS.txt
    sha_lines = [f"{sha256_file(p)}  {p.name}\n" for p in sorted(assets, key=lambda x: x.name)]
    sha_path = args.output_dir / "SHA256SUMS.txt"
    sha_path.write_text("".join(sha_lines), encoding="utf-8")

    # Release Notes
    notes = f"""# iOS-Agent {tag} (Alpha Pre-Release — UNVERIFIED ON DEVICE)

> **IMPORTANT ALPHA DISCLAIMER / 重要声明**
> 本次 `{tag}` 仅完成了完整的自动化构建、Host 单元测试、Fixture 测试、跨模块离线集成契约测试、5 包协同依赖/文件冲突/权限/Mach-O 签名审计及隔离环境 `dpkg` 升级/回滚验证。
> **本轮发布未进行任何 vPhone 或真实 iPhone 实机测试（`UNVERIFIED_ON_DEVICE`）**，请勿直接部署到主力生产设备。

## alpha.2 变更

TUTU 人格 v1、流式会话隔离、停止生成、引用与重试、照片本机识字、任务与协作卡片。可选 [agent-sync v1](https://github.com/Justintunsday/iOS-Agent/blob/{tag}/docs/AGENT_SYNC.md) 使用签名和独立游标。真实 Dot 配对、听写、相机、触觉和系统转场未经设备验证。

## 架构摘要

- **统一用户入口**：`PersonalAgent.app`（原生 SwiftUI，支持 iOS 16.1+ 兼容降级与 iOS 26 Liquid Glass、内置 Markdown 渲染及 `PersonalAgentWidgets.appex` + 弱链接 `AlarmKit`）。
- **唯一状态与策略权威**：非 root（`mobile`）`agentd` 守护进程统一管理对话、任务状态机、SQLite WAL/FTS5 存储、权限审批、锁屏保护、任务去重与隐私脱敏；`agent-execd` 负责受限执行。
- **内部独立模块**：
  - `modules/control-api`（`ios-control-bridge`）：系统服务 Control API CLI（`iosctl`）、9 个原生 helper、`icbridge.dylib`、iOS 26 只读 ABI 探测与默认未验证封闭策略。
  - `modules/remote-visual`（`io.github.justintunsday.iosremotebridge.opencode`）：配对 TLS 1.2+ DER 固定校验、IRB1 远程视觉观测与输入、`mobile-use` 14 工具 MCP stdio 服务及严格锁屏 fail-closed 保护。
  - `modules/opencode-runtime`（`opencode` + 外部固定 `node26`）：OpenCode v2.6.7 CLI、Apple clang 链接签名的 `libopentui.dylib`、独立 `node26 (= 26.13.0-2)` 依赖及 Node 18 fallback 兼容验证。

## 下载产物说明（严禁混用 Rootless 与 RootHide 架构）

| 产物 | 目标架构 | 说明 |
|---|---|---|
| `{rl_zip.name}` | **Rootless (`iphoneos-arm64`)** | 完整 5 个协调 `.deb`（全部位于 `/var/jb/`）、`PersonalAgent` `.ipa`、安装与回滚文档、内部 `SHA256SUMS.txt` 与源码 commit 清单 |
| `{rh_zip.name}` | **RootHide (`iphoneos-arm64e`)** | 完整 5 个协调 `.deb`（无 `/var/jb/` 前缀）、`PersonalAgent` `.ipa`、安装与回滚文档、内部 `SHA256SUMS.txt` 与源码 commit 清单 |
| `PersonalAgent-{tag}-Rootless-arm64.ipa` / `PersonalAgent-{tag}-RootHide-arm64e.ipa` | `arm64` / `arm64e` | 独立 `PersonalAgent.app` ad-hoc `.ipa`（仅前端 UI + Widget 扩展，完整功能仍需安装对应架构 `.deb` 中的 `agentd` / `agent-execd`） |
{"| `iOS-Agent-" + tag + "-Windows-Client-x64.zip` + `iOS-Agent-" + tag + "-Windows-FFmpeg-LGPL-Source.zip` | Windows x64 | 可选 Windows 远控客户端（目标为 `iOSRemoteBridge` 主分支 7443 H.264 服务，附 LGPL-2.1 FFmpeg 对应源码） |" if windows_included else ""}
| `SHA256SUMS.txt` | — | 所有 Release 产物的 SHA-256 校验清单 |
| `{source_commits_path.name}` | — | Monorepo commit、4 个源仓库 PR commit 与外部固定依赖清单 |

## 协调安装包清单（按安装顺序）

| 顺序 | Package ID | Version | Rootless (`arm64`) | RootHide (`arm64e`) |
|---|---|---|---|---|
| 1 | `node26` | `26.13.0-2` | `/var/jb` | prefix-free |
| 2 | `opencode` | `2.6.7-2+iosagent0.1.0~alpha.1` | `/var/jb` | prefix-free |
| 3 | `ios-control-bridge` | `0.13.0+iosagent0.1.0~alpha.1` | `/var/jb` | prefix-free |
| 4 | `io.github.justintunsday.iosremotebridge.opencode` | `0.1.0+iosagent0.1.0~alpha.1` | `/var/jb` | prefix-free |
| 5 | `com.personalagent.ios` | `0.7.1+iosagent0.1.0~alpha.2` | `/var/jb` | prefix-free |

## 源码来源 Commit 清单

- Monorepo `Justintunsday/iOS-Agent`: `{source_commits["monorepo_commit"]}`
- `Justintunsday/personal-agent-ios` PR #1 (`codex/offline-bridge-contracts`): `4d556d8df1e2b86ced05724ad160f4acf0c6fc60`
- `Justintunsday/ios-control-bridge` PR #2 (`codex/offline-bridge-contracts`): `6e2440bfd7c2ea8b12368c8fa6e7fd8946f99aec`（独立 BridgeChat PR #3 `b588a3e` 未作为第二个 App 合入，其 Markdown 与 Liquid Glass 组件已集成在 `PersonalAgent.app` 中）
- `Justintunsday/iOSRemoteBridge` PR #3 (`codex/offline-package-verification`): `2e3ff11bfabbb06ebb4d3763ce86907bad4e7930`（冲突分支 PR #1 `12afc69` 未合入以保持锁屏 fail-closed 安全边界）
- `Justintunsday/opencode-ios` PR #1 (`codex/integrate-tested-cli`): `1bd423d770870f9ad7ed96d5b639a53ac9324469`（`ios13-rootful` 实验分支保留于上游仓库）
- 外部固定运行时 `Justintunsday/nodejs26-ios` `v26.13.0-2`：`node26_26.13.0-2_iphoneos-arm64.deb` (`sha256:8e9979639645fb57262653c84dd705a0fab12acf3e8e4e8b9cb5f7ef793f63b9`)

## 已知风险与未验证能力

1. **所有 iOS 实机与 vPhone 运行行为均未验证**：包括 iOS 26.6.2 RootHide 下的 `libroot`/`jbroot` 解析、SpringBoard `icbridge.dylib` / `IRBOpenCodeSpringBoard.dylib` 注入、`AlarmKit` / `WidgetKit` / `AppIntents` / Liquid Glass 渲染、TCC 权限弹窗（`usr/libexec/ios-control-bridge/icb-{{calendar,reminders}}`）、`libopentui.dylib` 真机 `dlopen` 与 `node26` 内存压力。
2. **iOS 26 私有 API 默认关闭**：`ios-control-bridge` 在非 `16.1.1/20B101` 上所有私有设置/闹钟/提醒/应用管理操作默认返回 `unavailable`（需实机执行 `iosctl probe-ios26` 评估）。
3. **App 设置页与后台进程联动待后续迭代**：`PersonalAgent.app` 当前设置页写入 Keychain，而 `agentd` 启动配置仍主要经环境变量注入；`agent-execd` 需按需独立启动；Swift 侧尚无直连 `iosremotebridge-opencoded` 的 TLS 客户端（当前通过 `IRB1WireCodec` + `VisualObservationGuard` 与 Python/MCP 协同）。
4. **Windows 客户端协议定位**：Windows `iOSRemoteBridge.exe` 面向 `iOSRemoteBridge` 主分支端口 `7443` H.264 串流服务端，不直接连接本发布中 `7444` 端口的 JPEG-only `iosremotebridge-opencoded` 服务。
"""
    (args.output_dir / "RELEASE_NOTES.md").write_text(notes, encoding="utf-8")

    print(json.dumps({
        "release_tag": tag,
        "output_dir": str(args.output_dir),
        "assets": [p.name for p in sorted(assets + [sha_path], key=lambda x: x.name)],
        "windows_included": windows_included,
    }, indent=2))


if __name__ == "__main__":
    main()
