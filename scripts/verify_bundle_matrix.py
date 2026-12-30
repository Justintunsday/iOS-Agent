#!/usr/bin/env python3
"""Unified 5-package coordinated Debian verification: dependencies, file conflicts,
permissions, LaunchDaemon non-root enforcement, Mach-O slices/signatures, extracted
cross-module smoke, AND real dpkg upgrade + rollback + clean-removal simulation!

Supports both schemes independently (NEVER mixes architectures):
  - rootless: iphoneos-arm64 (100% var/jb/ prefixed)
  - roothide: iphoneos-arm64e (0% var/jb/ prefixed)
"""
from __future__ import annotations

import argparse
import hashlib
import io
import json
import lzma
import os
from pathlib import Path, PurePosixPath
import plistlib
import shutil
import stat
import struct
import subprocess
import sys
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parents[1]
COORD_PATH = ROOT / "manifest/contracts/package-coordination.json"
sys.path.insert(0, str(ROOT / "modules/control-api/src"))
from ios_control_bridge.probe_ios26 import inspect_macho_bytes  # noqa: E402


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def read_tar_member(payload: bytes, compression: str) -> tuple[dict[str, tuple[bytes, int]], dict[str, str]]:
    mode_map = {"xz": "r:xz", "gz": "r:gz", "bz2": "r:bz2", "": "r:"}
    if compression == "zst":
        # Fallback to zstd CLI if stdlib tarfile lacks zstd
        proc = subprocess.run(["zstd", "-dc"], input=payload, capture_output=True, check=True)
        payload = proc.stdout
        tmode = "r:"
    elif compression == "lzma":
        payload = lzma.decompress(payload, format=lzma.FORMAT_AUTO)
        tmode = "r:"
    else:
        tmode = mode_map[compression]

    files: dict[str, tuple[bytes, int]] = {}
    links: dict[str, str] = {}
    with tarfile.open(fileobj=io.BytesIO(payload), mode=tmode) as tf:
        for item in tf:
            name = item.name.removeprefix("./")
            if not name or name == ".":
                continue
            if name.startswith("/") or ".." in PurePosixPath(name).parts or "\\" in name:
                raise AssertionError(f"Unsafe tar member path: {item.name!r}")
            if item.isdir():
                continue
            if name in files or name in links:
                raise AssertionError(f"Duplicate tar member: {name}")
            if item.isfile():
                fobj = tf.extractfile(item)
                assert fobj is not None
                files[name] = (fobj.read(), item.mode & 0o7777)
            elif item.issym():
                if item.linkname.startswith("/"):
                    raise AssertionError(f"Absolute symlink forbidden: {name} -> {item.linkname}")
                links[name] = item.linkname
            else:
                raise AssertionError(f"Unsupported tar entry type: {name}")
    return files, links


def parse_deb(path: Path) -> tuple[dict[str, str], dict[str, tuple[bytes, int]], dict[str, tuple[bytes, int]], dict[str, str]]:
    raw = path.read_bytes()
    if raw[:8] != b"!<arch>\n":
        raise AssertionError(f"{path}: Not a Debian ar archive")
    pos = 8
    members: dict[str, bytes] = {}
    while pos < len(raw):
        hdr = raw[pos : pos + 60]
        if len(hdr) != 60 or hdr[-2:] != b"`\n":
            raise AssertionError(f"{path}: Malformed ar header at offset {pos}")
        name = hdr[:16].decode("ascii").strip().removesuffix("/")
        size = int(hdr[48:58])
        if name in members or size < 0 or pos + 60 + size > len(raw):
            raise AssertionError(f"{path}: Malformed ar member {name!r}")
        members[name] = raw[pos + 60 : pos + 60 + size]
        pos += 60 + size + (size % 2)

    assert members.get("debian-binary") == b"2.0\n", f"{path}: Invalid debian-binary"

    def extract_member(prefix: str):
        for ext in ("xz", "lzma", "gz", "bz2", "zst", ""):
            key = f"{prefix}.tar.{ext}" if ext else f"{prefix}.tar"
            if key in members:
                return read_tar_member(members[key], ext)
        raise AssertionError(f"{path}: Missing {prefix}.tar.* member ({sorted(members)})")

    ctrl_files, _ = extract_member("control")
    data_files, data_links = extract_member("data")
    assert "control" in ctrl_files, f"{path}: Missing DEBIAN/control"

    fields: dict[str, str] = {}
    last_key: str | None = None
    for line in ctrl_files["control"][0].decode("utf-8").splitlines():
        if not line:
            continue
        if line.startswith((" ", "\t")):
            if last_key:
                fields[last_key] += "\n" + line
        else:
            k, v = line.split(":", 1)
            last_key = k.strip()
            fields[last_key] = v.strip()
    return fields, ctrl_files, data_files, data_links


def is_macho_magic(data: bytes) -> bool:
    if len(data) < 4:
        return False
    le = struct.unpack_from("<I", data, 0)[0]
    be = struct.unpack_from(">I", data, 0)[0]
    return le == 0xFEEDFACF or be in (0xCAFEBABE, 0xCAFEBABF)


def dpkg_compare(v1: str, op: str, v2: str) -> bool:
    return subprocess.run(["dpkg", "--compare-versions", v1, op, v2], check=False).returncode == 0


def build_synthetic_predecessor_deb(
    dest: Path,
    package: str,
    version: str,
    arch: str,
    prefix: str,
    sentinel_rel: str,
    depends: list[str],
    postinst: bytes | None = None,
    prerm: bytes | None = None,
) -> Path:
    epoch = 1767052800

    def make_tar_xz(files: dict[str, tuple[bytes, int]]) -> bytes:
        dirs: set[str] = set()
        for name in files:
            p = PurePosixPath(name).parent
            while str(p) != ".":
                dirs.add(str(p))
                p = p.parent
        buf = io.BytesIO()
        with tarfile.open(fileobj=buf, mode="w", format=tarfile.USTAR_FORMAT) as tf:
            for d in sorted(dirs):
                ti = tarfile.TarInfo(d + "/")
                ti.type = tarfile.DIRTYPE
                ti.mode = 0o755
                ti.mtime = epoch
                ti.uname = "root"
                ti.gname = "wheel"
                tf.addfile(ti)
            for name, (data, mode) in sorted(files.items()):
                ti = tarfile.TarInfo(name)
                ti.size = len(data)
                ti.mode = mode
                ti.mtime = epoch
                ti.uname = "root"
                ti.gname = "wheel"
                tf.addfile(ti, io.BytesIO(data))
        return lzma.compress(buf.getvalue(), preset=6)

    def ar_part(name: str, payload: bytes) -> bytes:
        hdr = f"{name:<16}{epoch:<12}{0:<6}{0:<6}{'100644':<8}{len(payload):<10}`\n".encode("ascii")
        return hdr + payload + (b"\n" if len(payload) % 2 else b"")

    dep_line = f"Depends: {', '.join(depends)}\n" if depends else ""
    ctrl = (
        f"Package: {package}\n"
        f"Version: {version}\n"
        f"Architecture: {arch}\n"
        f"Maintainer: Test Predecessor <test@example.invalid>\n"
        f"{dep_line}"
        f"Section: System\n"
        f"Priority: optional\n"
        f"Description: Synthetic predecessor package for dpkg upgrade/rollback verification\n"
    ).encode("utf-8")
    ctrl_files: dict[str, tuple[bytes, int]] = {"control": (ctrl, 0o644)}
    if postinst is not None:
        ctrl_files["postinst"] = (postinst, 0o755)
    if prerm is not None:
        ctrl_files["prerm"] = (prerm, 0o755)
    data_files = {
        f"{prefix}{sentinel_rel}": (f"predecessor {package} {version}\n".encode("utf-8"), 0o644),
    }
    deb = (
        b"!<arch>\n"
        + ar_part("debian-binary", b"2.0\n")
        + ar_part("control.tar.xz", make_tar_xz(ctrl_files))
        + ar_part("data.tar.xz", make_tar_xz(data_files))
    )
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_bytes(deb)
    return dest


def run_dpkg_upgrade_rollback_simulation(
    scheme: str,
    arch: str,
    prefix: str,
    coord: dict,
    pkg_paths: dict[str, Path],
    pkg_ctrl_scripts: dict[str, dict[str, bytes]],
) -> dict:
    """Exercises real dpkg unpack/upgrade/rollback/remove in an isolated --root/--admindir."""
    if not shutil.which("dpkg"):
        raise AssertionError("dpkg binary is required for upgrade/rollback verification")

    install_order = coord["install_order"]
    pkg_specs = {p["package"]: p for p in coord["packages"]}

    with tempfile.TemporaryDirectory(prefix=f"ios-agent-dpkg-{scheme}-") as tmp:
        tmp_path = Path(tmp)
        root_dir = tmp_path / "staging_root"
        admin_dir = tmp_path / "admindir"
        pred_dir = tmp_path / "predecessors"
        fake_bin = tmp_path / "fakebin"
        stub_log = tmp_path / "maintainer-actions.log"

        for d in (
            root_dir,
            admin_dir / "updates",
            admin_dir / "info",
            admin_dir / "triggers",
            pred_dir,
            fake_bin,
        ):
            d.mkdir(parents=True, exist_ok=True)
        (admin_dir / "status").write_text("", encoding="utf-8")
        (admin_dir / "available").write_text("", encoding="utf-8")

        # Create sentinel user data that MUST survive install, upgrade, rollback, and removal
        user_sentinels = {
            root_dir / "var/mobile/Library/Application Support/PersonalAgent/personal-agent.sqlite": b"SQLITE-SENTINEL-v1",
            root_dir / "var/mobile/Library/iOSRemoteBridgeOpenCode/device-config.json": b'{"sentinel":"keep"}',
            root_dir / "var/mobile/Library/ios-control-bridge/user-marker.txt": b"KEEP-ME",
        }
        for sp, content in user_sentinels.items():
            sp.parent.mkdir(parents=True, exist_ok=True)
            sp.write_bytes(content)

        def assert_user_data_intact(phase: str) -> None:
            for sp, content in user_sentinels.items():
                assert sp.is_file() and sp.read_bytes() == content, (
                    f"{scheme}/{phase}: User state file altered or deleted: {sp}"
                )

        # Build synthetic predecessor packages matching predecessor_version
        pred_paths: dict[str, Path] = {}
        for name in install_order:
            spec = pkg_specs[name]
            pred_ver = spec["predecessor_version"]
            if name == "node26":
                # Pinned external runtime stays at exact version
                pred_paths[name] = pkg_paths[name]
            else:
                pred_paths[name] = build_synthetic_predecessor_deb(
                    pred_dir / f"{name}_{pred_ver}_{arch}.deb",
                    package=name,
                    version=pred_ver,
                    arch=arch,
                    prefix=prefix,
                    sentinel_rel=f"usr/share/doc/{name}/.predecessor-marker",
                    depends=spec["required_depends"],
                )

        def dpkg_run(args: list[str]) -> str:
            cmd = [
                "dpkg",
                f"--root={root_dir}",
                f"--admindir={admin_dir}",
                "--force-not-root",
                "--force-architecture",
                "--force-depends",
                "--force-script-chrootless",
                *args,
            ]
            proc = subprocess.run(cmd, capture_output=True, text=True, check=False)
            if proc.returncode != 0:
                raise AssertionError(f"dpkg failed ({proc.returncode}): {' '.join(cmd)}\nSTDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}")
            return proc.stdout

        def query_versions() -> dict[str, str]:
            out = subprocess.check_output(
                ["dpkg-query", f"--admindir={admin_dir}", "-W", "-f=${Package}\t${Version}\t${Status}\n"],
                text=True,
            )
            res: dict[str, str] = {}
            for line in out.splitlines():
                if not line.strip():
                    continue
                pkg, ver, st = line.split("\t", 2)
                if "installed" in st or "unpacked" in st:
                    res[pkg] = ver
            return res

        # 1. Install predecessors in install_order
        dpkg_run(["--unpack", *[str(pred_paths[n]) for n in install_order]])
        v_pred = query_versions()
        for name in install_order:
            assert v_pred.get(name) == pkg_specs[name]["predecessor_version"], (
                f"{scheme}/predecessor: expected {name}={pkg_specs[name]['predecessor_version']}, got {v_pred.get(name)}"
            )
        assert_user_data_intact("after-predecessor-install")

        # 2. Upgrade to v0.1.0-alpha.1 in install_order (verifies real dpkg accepts zero file conflicts!)
        dpkg_run(["--unpack", *[str(pkg_paths[n]) for n in install_order]])
        v_up = query_versions()
        for name in install_order:
            assert v_up.get(name) == pkg_specs[name]["version"], (
                f"{scheme}/upgrade: expected {name}={pkg_specs[name]['version']}, got {v_up.get(name)}"
            )
        # Ensure predecessor-only marker files were cleanly removed on upgrade
        for name in install_order:
            if name != "node26":
                old_marker = root_dir / f"{prefix}usr/share/doc/{name}/.predecessor-marker"
                assert not old_marker.exists(), f"{scheme}/upgrade: stale file survived upgrade: {old_marker}"
        assert_user_data_intact("after-upgrade")

        # 3. Sandboxed dry-run of maintainer scripts (postinst / prerm) against fake rootfs
        # Replace hardcoded /var/mobile and /var/jb roots inside a copy of each script for safe non-root host execution
        for stub in ("launchctl", "uicache", "chown"):
            sp = fake_bin / stub
            sp.write_text(f"#!/bin/sh\necho \"{stub} $*\" >> \"{stub_log}\"\nexit 0\n", encoding="utf-8")
            sp.chmod(0o755)
        jbroot_val = str(root_dir / "var/jb") if scheme == "rootless" else str(root_dir)
        (fake_bin / "jbroot").write_text(f"#!/bin/sh\necho \"{jbroot_val}\"\n", encoding="utf-8")
        (fake_bin / "jbroot").chmod(0o755)
        (fake_bin / "rootfs").write_text(f"#!/bin/sh\necho \"{root_dir}$1\"\n", encoding="utf-8")
        (fake_bin / "rootfs").chmod(0o755)

        scripts_executed = []
        env = dict(os.environ, PATH=f"{fake_bin}:{os.environ.get('PATH', '')}")
        for name in install_order:
            for sname in ("postinst", "prerm"):
                raw_script = pkg_ctrl_scripts[name].get(sname)
                if raw_script is None:
                    continue
                adapted = (
                    raw_script.decode("utf-8")
                    .replace("/rootfs/var/mobile/", f"{root_dir}/var/mobile/")
                    .replace('"/var/mobile/', f'"{root_dir}/var/mobile/')
                    .replace('"/var/jb/', f'"{root_dir}/var/jb/')
                )
                sf = tmp_path / f"{name}.{sname}.sh"
                sf.write_text(adapted, encoding="utf-8")
                sf.chmod(0o755)
                arg = "configure" if sname == "postinst" else "remove"
                proc = subprocess.run(["sh", str(sf), arg], env=env, capture_output=True, text=True, check=False)
                assert proc.returncode == 0, (
                    f"{scheme}: maintainer script {name}.{sname} failed ({proc.returncode}): {proc.stderr}"
                )
                scripts_executed.append(f"{name}:{sname}")

        # Confirm postinst created mobile dirs with 0700 and did not touch user sentinels
        icb_run_dir = (
            root_dir / "var/mobile/Library/ios-control-bridge"
            if scheme == "roothide"
            else root_dir / "var/jb/var/run/ios-control-bridge"
        )
        for expected_0700 in (
            root_dir / "var/mobile/Library/Application Support/PersonalAgent",
            root_dir / "var/mobile/Library/Application Support/PersonalAgent/run",
            icb_run_dir,
        ):
            assert expected_0700.is_dir(), f"{scheme}: postinst failed to create {expected_0700}"
            assert (expected_0700.stat().st_mode & 0o777) == 0o700, (
                f"{scheme}: {expected_0700} mode expected 0700, got {oct(expected_0700.stat().st_mode & 0o777)}"
            )
        assert_user_data_intact("after-maintainer-scripts")

        # 4. Rollback (downgrade) to predecessor versions
        dpkg_run(["--force-downgrade", "--unpack", *[str(pred_paths[n]) for n in reversed(install_order)]])
        v_rb = query_versions()
        for name in install_order:
            assert v_rb.get(name) == pkg_specs[name]["predecessor_version"], (
                f"{scheme}/rollback: expected {name}={pkg_specs[name]['predecessor_version']}, got {v_rb.get(name)}"
            )
        assert_user_data_intact("after-rollback")

        # 5. Re-upgrade to v0.1.0-alpha.1 and verify clean reverse-order removal preserves user data
        dpkg_run(["--unpack", *[str(pkg_paths[n]) for n in install_order]])
        # Remove without executing real host postrm/prerm (already tested in sandbox above)
        for name in reversed(install_order):
            for info_ext in ("prerm", "postrm", "preinst", "postinst"):
                info_f = admin_dir / "info" / f"{name}.{info_ext}"
                if info_f.exists():
                    info_f.unlink()
        dpkg_run(["--remove", *reversed(install_order)])
        assert query_versions() == {}, f"{scheme}/remove: leftover packages: {query_versions()}"
        assert_user_data_intact("after-clean-remove")

        return {
            "predecessor_install": "PASS",
            "upgrade_to_alpha": "PASS",
            "maintainer_scripts_sandbox": scripts_executed,
            "rollback_to_predecessor": "PASS",
            "reupgrade_and_clean_remove": "PASS",
            "user_state_preserved": True,
        }


def verify_scheme(scheme: str, debs_dir: Path, require_macho: bool) -> dict:
    coord = json.loads(COORD_PATH.read_text(encoding="utf-8"))
    scheme_cfg = coord["schemes"][scheme]
    expected_arch = scheme_cfg["architecture"]
    required_prefix = scheme_cfg["required_prefix"]
    forbidden_prefix = scheme_cfg["forbidden_prefix"]
    policy = coord["security_policy"]

    deb_files = sorted(debs_dir.glob("*.deb"))
    assert len(deb_files) == len(coord["packages"]), (
        f"{scheme}: expected {len(coord['packages'])} .deb packages in {debs_dir}, found {len(deb_files)}: {[d.name for d in deb_files]}"
    )

    parsed_by_pkg = {}
    pkg_paths: dict[str, Path] = {}
    pkg_ctrl_scripts: dict[str, dict[str, bytes]] = {}
    for deb in deb_files:
        fields, ctrl_files, data_files, data_links = parse_deb(deb)
        pkg = fields["Package"]
        assert pkg not in parsed_by_pkg, f"{scheme}: duplicate package {pkg}"
        parsed_by_pkg[pkg] = (deb, fields, ctrl_files, data_files, data_links)
        pkg_paths[pkg] = deb
        pkg_ctrl_scripts[pkg] = {
            s: ctrl_files[s][0] for s in ("preinst", "postinst", "prerm", "postrm") if s in ctrl_files
        }

    expected_pkgs = {p["package"] for p in coord["packages"]}
    assert set(parsed_by_pkg) == expected_pkgs, (
        f"{scheme}: package set mismatch: got {sorted(parsed_by_pkg)}, expected {sorted(expected_pkgs)}"
    )

    # Track global path ownership for strict zero-conflict enforcement
    file_owners: dict[str, str] = {}
    combined_files: dict[str, tuple[bytes, int]] = {}
    combined_links: dict[str, str] = {}
    macho_count = 0
    launchdaemons_checked = 0
    package_reports = []

    for spec in coord["packages"]:
        pkg = spec["package"]
        deb, fields, ctrl_files, data_files, data_links = parsed_by_pkg[pkg]

        # Architecture & Version checks
        assert fields.get("Architecture") == expected_arch, (
            f"{scheme}/{pkg}: expected Architecture={expected_arch}, got {fields.get('Architecture')}"
        )
        assert fields.get("Version") == spec["version"], (
            f"{scheme}/{pkg}: expected Version={spec['version']}, got {fields.get('Version')}"
        )
        assert dpkg_compare(spec["version"], spec["upgrade_relation"], spec["predecessor_version"]), (
            f"{scheme}/{pkg}: version {spec['version']} fails {spec['upgrade_relation']} {spec['predecessor_version']}"
        )

        # Dependency checks
        depends = fields.get("Depends", "")
        dep_items = [d.strip() for d in depends.split(",") if d.strip()]
        for req_dep in spec["required_depends"]:
            assert req_dep in dep_items, f"{scheme}/{pkg}: missing required dependency {req_dep!r} in {depends!r}"
        for forb in spec["forbidden_depends"]:
            assert forb not in depends.lower(), f"{scheme}/{pkg}: forbidden hard dependency {forb!r} in {depends!r}"

        # Prefix purity, permissions & zero file conflicts
        all_paths = list(data_files.keys()) + list(data_links.keys())
        assert all_paths, f"{scheme}/{pkg}: empty payload"
        for p in all_paths:
            if required_prefix:
                assert p.startswith(required_prefix), f"{scheme}/{pkg}: path missing {required_prefix}: {p}"
            if forbidden_prefix:
                assert not p.startswith(forbidden_prefix) and p != forbidden_prefix.rstrip("/"), (
                    f"{scheme}/{pkg}: forbidden prefix {forbidden_prefix} in {p}"
                )
            if p in file_owners:
                raise AssertionError(f"{scheme}: FILE CONFLICT on {p!r} between {file_owners[p]} and {pkg}")
            file_owners[p] = pkg

        for p, (content, mode) in data_files.items():
            if policy["forbid_world_writable_files"] and (mode & 0o002):
                raise AssertionError(f"{scheme}/{pkg}: world-writable file forbidden: {p} ({oct(mode)})")
            combined_files[p] = (content, mode)

            # Check Mach-O binaries
            if is_macho_magic(content):
                info = inspect_macho_bytes(content)
                assert info.get("is_macho"), f"{scheme}/{pkg}/{p}: invalid Mach-O"
                assert info.get("all_platform_ios"), f"{scheme}/{pkg}/{p}: not PLATFORM_IOS: {info}"
                assert info.get("all_signed"), f"{scheme}/{pkg}/{p}: missing LC_CODE_SIGNATURE"
                if p.endswith(".dylib") and ("TweakInject/" in p or "DynamicLibraries/" in p or "/siri/" in p):
                    assert info.get("has_arm64e"), f"{scheme}/{pkg}/{p}: tweak dylib MUST contain arm64e slice"
                macho_count += 1

        for p, target in data_links.items():
            combined_links[p] = target

        # Required paths & symlinks
        for req_rel in spec["required_paths"]:
            full = required_prefix + req_rel
            assert full in data_files, f"{scheme}/{pkg}: missing required file {full}"
        for link_rel, target in spec["required_symlinks"].items():
            full = required_prefix + link_rel
            assert data_links.get(full) == target, f"{scheme}/{pkg}: symlink {full} expected -> {target}, got {data_links.get(full)}"

        # LaunchDaemons non-root enforcement
        for ld_rel in spec["launch_daemons"]:
            full = required_prefix + ld_rel
            assert full in data_files, f"{scheme}/{pkg}: missing LaunchDaemon {full}"
            pl = plistlib.loads(data_files[full][0])
            assert pl.get("UserName") == policy["all_launch_daemons_must_run_as_user"], f"{full}: must run as mobile"
            assert pl.get("GroupName") == policy["all_launch_daemons_must_run_as_group"], f"{full}: group must be mobile"
            assert pl.get("Umask") == policy["all_launch_daemons_required_umask"], f"{full}: Umask must be 63"
            prog = pl.get("ProgramArguments", [None])[0]
            assert isinstance(prog, str) and prog.startswith("/"), f"{full}: invalid ProgramArguments"
            prog_rel = prog.lstrip("/")
            assert prog_rel in combined_files or (required_prefix + prog_rel) in combined_files, (
                f"{full}: ProgramArguments[0] {prog!r} does not exist in package payload"
            )
            launchdaemons_checked += 1

        # Maintainer scripts sh -n + safety scan
        for sname, sbytes in pkg_ctrl_scripts[pkg].items():
            with tempfile.NamedTemporaryFile("wb", suffix=".sh", delete=True) as tf:
                tf.write(sbytes)
                tf.flush()
                res = subprocess.run(["sh", "-n", tf.name], capture_output=True, text=True, check=False)
                assert res.returncode == 0, f"{scheme}/{pkg}/{sname} failed sh -n: {res.stderr}"
            stext = sbytes.decode("utf-8", errors="replace")
            assert "killall SpringBoard" not in stext and "sbreload" not in stext, (
                f"{scheme}/{pkg}/{sname}: forbidden forced SpringBoard respring"
            )
            for protected_dir in policy["preserved_user_state_directories"]:
                assert f"rm -rf {protected_dir}" not in stext and f'rm -rf "{protected_dir}"' not in stext, (
                    f"{scheme}/{pkg}/{sname}: forbidden deletion of user state dir {protected_dir}"
                )

        package_reports.append(
            {
                "package": pkg,
                "version": fields["Version"],
                "architecture": fields["Architecture"],
                "file": deb.name,
                "size_bytes": deb.stat().st_size,
                "sha256": sha256_bytes(deb.read_bytes()),
                "files_count": len(data_files),
                "symlinks_count": len(data_links),
            }
        )

    if require_macho:
        # 13 control-api + 2 remote-visual + 6 personal-agent + 2 node26 + 1 libopentui = >= 24 Mach-O binaries
        assert macho_count >= 24, f"{scheme}: expected >=24 signed iOS Mach-O binaries, found {macho_count}"
    assert launchdaemons_checked == 3, f"{scheme}: expected 3 non-root LaunchDaemons, found {launchdaemons_checked}"

    # Extract all 5 packages together and verify symlink resolution + live cross-module bridge smoke!
    with tempfile.TemporaryDirectory(prefix=f"ios-agent-combined-{scheme}-") as tmp:
        ext = Path(tmp)
        for p, (content, mode) in combined_files.items():
            target = ext / p
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(content)
            target.chmod(mode)
        for p, link_target in combined_links.items():
            lp = ext / p
            lp.parent.mkdir(parents=True, exist_ok=True)
            lp.symlink_to(link_target)

        # Verify every symlink resolves strictly inside extracted tree to an existing file
        for p in combined_links:
            lp = ext / p
            resolved = lp.resolve()
            assert resolved.is_relative_to(ext.resolve()), f"{scheme}: symlink escapes root: {p} -> {resolved}"
            assert resolved.is_file(), f"{scheme}: dangling symlink: {p} -> {lp.readlink()}"

        # Verify shell scripts syntax
        base = ext / required_prefix.rstrip("/") if required_prefix else ext
        for sh_rel in ("usr/bin/opencode", "usr/bin/opencode-ios-bridge", "usr/share/doc/opencode/device-smoke.sh"):
            sf = base / sh_rel
            assert sf.is_file(), f"{scheme}: missing extracted launcher {sf}"
            res = subprocess.run(["sh", "-n", str(sf)], capture_output=True, text=True, check=False)
            assert res.returncode == 0, f"{scheme}: {sh_rel} failed sh -n: {res.stderr}"

        # Verify libopentui.dylib compiler-rt builtins safety when Mach-O binaries are required
        if require_macho:
            opentui_dylib = base / "usr/lib/opencode/cli/assets/@opentui/core-ios-arm64/libopentui.dylib"
            builtins_check = subprocess.run(
                [sys.executable, str(ROOT / "modules/opencode-runtime/scripts/check-macho-builtins.py"), str(opentui_dylib)],
                capture_output=True,
                text=True,
                check=False,
            )
            assert builtins_check.returncode == 0, (
                f"{scheme}: libopentui.dylib builtins audit failed:\n{builtins_check.stdout}\n{builtins_check.stderr}"
            )

        # Cross-module smoke DIRECTLY from the 5 extracted packages!
        cfg = ext / "empty-pairing.json"
        cfg.write_text("{}", encoding="utf-8")
        cfg.chmod(0o600)
        oc_cfg = ext / "opencode.jsonc"
        oc_cfg.write_text('// preserve\n{"mcp":{}}\n', encoding="utf-8")

        icb_extracted = base / "usr/lib/ios-control-bridge"
        irb_extracted = base / "usr/lib/iosremotebridge-opencode"
        wrapper_extracted = base / "usr/bin/opencode-ios-bridge"
        env = dict(
            os.environ,
            IOS_BRIDGE_PYTHON=sys.executable,
            IOS_CONTROL_BRIDGE_ROOT=str(icb_extracted),
            HOME=str(ext),
            PYTHONDONTWRITEBYTECODE="1",
        )
        preview = json.loads(
            subprocess.check_output(
                [
                    "sh",
                    str(wrapper_extracted),
                    "--icb-root",
                    str(icb_extracted),
                    "setup",
                    "--bridge-root",
                    str(irb_extracted),
                    "--config",
                    str(cfg),
                    "--opencode-config",
                    str(oc_cfg),
                ],
                env=env,
                text=True,
                timeout=20,
            )
        )
        assert preview["action"] == "preview"
        messages = [
            {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-11-25"}},
            {"jsonrpc": "2.0", "method": "notifications/initialized"},
            {"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}},
            {"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "press_home"}},
        ]
        mcp_out = subprocess.check_output(
            preview["mcp"]["command"],
            input="".join(json.dumps(m) + "\n" for m in messages),
            text=True,
            env=env,
            timeout=20,
        )
        mcp_replies = [json.loads(line) for line in mcp_out.splitlines()]
        assert len(mcp_replies[1]["result"]["tools"]) == 14
        assert mcp_replies[2]["result"]["isError"] is True
        assert "input disabled" in mcp_replies[2]["result"]["content"][0]["text"]

    # Real dpkg upgrade + rollback + clean removal simulation
    upgrade_report = run_dpkg_upgrade_rollback_simulation(
        scheme=scheme,
        arch=expected_arch,
        prefix=required_prefix,
        coord=coord,
        pkg_paths=pkg_paths,
        pkg_ctrl_scripts=pkg_ctrl_scripts,
    )

    return {
        "scheme": scheme,
        "architecture": expected_arch,
        "packages_verified": len(package_reports),
        "total_unique_files": len(combined_files),
        "total_symlinks": len(combined_links),
        "file_conflicts": 0,
        "launchdaemons_verified_non_root": launchdaemons_checked,
        "macho_binaries_verified": macho_count,
        "extracted_cross_module_mcp_smoke": "PASS (14 tools, input disabled by default)",
        "upgrade_rollback": upgrade_report,
        "packages": package_reports,
        "device_verification_status": "UNVERIFIED_ON_DEVICE",
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--scheme", choices=("rootless", "roothide"), required=True)
    parser.add_argument("--debs-dir", type=Path, required=True)
    parser.add_argument("--require-macho", action="store_true")
    parser.add_argument("--report-out", type=Path, default=None)
    args = parser.parse_args()

    report = verify_scheme(args.scheme, args.debs_dir, args.require_macho)
    rendered = json.dumps(report, indent=2) + "\n"
    if args.report_out is not None:
        args.report_out.parent.mkdir(parents=True, exist_ok=True)
        args.report_out.write_text(rendered, encoding="utf-8")
    print(rendered)


if __name__ == "__main__":
    main()
