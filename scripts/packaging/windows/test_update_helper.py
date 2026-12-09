"""Windows detached-helper and install-inventory fixtures for full-package replacement.

The manifest text corpus below is the shared strict-format fixture the Lua
staging worker and the native helper parser must agree on: one header line,
one version line, then one sorted file line per packaged regular file. The
builder under test lives next to this script (install_manifest.py) and owns
both inventory generation and raw ZIP verification. Native helper execution
is a manual release-host gate: CI only pins sources and the managed
inventory contract, while the parent-handshake negative case below executes
the compiled helper on a real Windows host. Remaining swap/rollback/relaunch
scenarios stay as explicit manual gates and never claim a pass from source
presence.
"""

from __future__ import annotations

import hashlib
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path


WINDOWS_DIR = Path(__file__).resolve().parent
REPO_ROOT = WINDOWS_DIR.parents[2]

try:
    sys.path.insert(0, str(WINDOWS_DIR))
    try:
        import install_manifest as builder
    finally:
        sys.path.remove(str(WINDOWS_DIR))
except ImportError:
    builder = None  # type: ignore[assignment]

HELPER_SOURCE = WINDOWS_DIR / "update_helper.cpp"
BUILDER_SOURCE = WINDOWS_DIR / "install_manifest.py"

HEADER = "PORTEMON-INSTALL-1"
PRODUCT_EXE = "Portemon Nitro.exe"
HELPER_EXE = "portemon-update.exe"


def manifest_text(version: str, entries: list[tuple[str, bytes]]) -> str:
    lines = [HEADER, f"version\t{version}"]
    for name, payload in sorted(entries, key=lambda item: item[0].casefold()):
        digest = hashlib.sha256(payload).hexdigest()
        lines.append(f"file\t{len(payload)}\t{digest}\t{name}")
    return "\n".join(lines) + "\n"


def good_entries() -> list[tuple[str, bytes]]:
    return [
        (PRODUCT_EXE, b"product-bytes-v2"),
        (HELPER_EXE, b"helper-bytes-v2"),
        ("love.dll", b"runtime-bytes-v2"),
    ]


def write_stage(root: Path, version: str, entries: list[tuple[str, bytes]]) -> Path:
    stage = root / "stage"
    stage.mkdir(parents=True)
    for name, payload in entries:
        target = stage / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(payload)
    (stage / "portemon-install.tsv").write_text(manifest_text(version, entries), encoding="utf-8")
    return stage


def zip_stage(stage: Path, path: Path) -> Path:
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as archive:
        for member in sorted(stage.rglob("*")):
            if member.is_file():
                archive.write(member, "Portemon Nitro/" + member.relative_to(stage).as_posix())
    return path


def require_builder(test: unittest.TestCase):
    if builder is None:
        test.fail(
            "the windows install inventory builder is missing: "
            "no manifest generation or raw package verification for the packaged root yet"
        )
    return builder


class InstallManifestFixtureTest(unittest.TestCase):
    def test_builder_round_trips_a_valid_stage(self) -> None:
        module = require_builder(self)
        with tempfile.TemporaryDirectory() as raw:
            stage = write_stage(Path(raw), "0.2.0", good_entries())
            text = module.build_manifest(stage, "0.2.0")
            self.assertEqual(text, manifest_text("0.2.0", good_entries()))
            written = (stage / "portemon-install.tsv").read_text(encoding="utf-8")
            self.assertEqual(written, manifest_text("0.2.0", good_entries()))
            package = zip_stage(stage, Path(raw) / "good.zip")
            self.assertTrue(module.verify_zip(package, "0.2.0"))

    def test_manifest_generation_is_byte_deterministic(self) -> None:
        module = require_builder(self)
        with tempfile.TemporaryDirectory() as raw:
            first = write_stage(Path(raw) / "a", "0.2.0", good_entries())
            second = write_stage(Path(raw) / "b", "0.2.0", good_entries())
            self.assertEqual(module.build_manifest(first, "0.2.0"), module.build_manifest(second, "0.2.0"))

    def test_hostile_manifests_and_trees_never_verify(self) -> None:
        module = require_builder(self)
        hostile = {
            "traversal member": [("../evil.exe", b"x")],
            "absolute member": [("C:/evil.exe", b"x")],
            "backslash member": [(r"sub\evil.exe", b"x")],
            "ads stream member": [("notes.txt:evil", b"x")],
            "dos device member": [("CON", b"x")],
            "trailing dot member": [("evil.", b"x")],
            "empty member": [("", b"x")],
            "case collision": [(PRODUCT_EXE, b"a"), (PRODUCT_EXE.upper(), b"b")],
            "duplicate lines": [(PRODUCT_EXE, b"a"), (PRODUCT_EXE, b"a")],
            "missing product exe": [(HELPER_EXE, b"h")],
            "missing helper exe": [(PRODUCT_EXE, b"p")],
        }
        for name, entries in hostile.items():
            with self.subTest(member=name):
                with tempfile.TemporaryDirectory() as raw:
                    stage = Path(raw) / "stage"
                    stage.mkdir()
                    payloads = [(entry_name, payload) for entry_name, payload in entries if entry_name]
                    for entry_name, payload in payloads:
                        target = stage / entry_name
                        target.parent.mkdir(parents=True, exist_ok=True)
                        target.write_bytes(payload)
                    (stage / "portemon-install.tsv").write_text(
                        manifest_text("0.2.0", payloads), encoding="utf-8"
                    )
                    package = zip_stage(stage, Path(raw) / "hostile.zip")
                    with self.assertRaises(Exception, msg=name):
                        module.verify_zip(package, "0.2.0")

    def test_wrong_version_and_tampered_bytes_never_verify(self) -> None:
        module = require_builder(self)
        with tempfile.TemporaryDirectory() as raw:
            stage = write_stage(Path(raw), "0.2.0", good_entries())
            package = zip_stage(stage, Path(raw) / "good.zip")
            self.assertRaises(Exception, module.verify_zip, package, "0.3.0")
            tampered = Path(raw) / "tampered"
            tampered.mkdir()
            for member in (Path(raw) / "stage").rglob("*"):
                if member.is_file() and member.name != "portemon-install.tsv":
                    target = tampered / member.relative_to(Path(raw) / "stage")
                    target.parent.mkdir(parents=True, exist_ok=True)
                    target.write_bytes(b"tampered")
            (tampered / "portemon-install.tsv").write_text(
                manifest_text("0.2.0", good_entries()), encoding="utf-8"
            )
            tampered_package = zip_stage(tampered, Path(raw) / "tampered.zip")
            self.assertRaises(Exception, module.verify_zip, tampered_package, "0.2.0")


class DetachedHelperNativeTest(unittest.TestCase):
    def test_helper_sources_are_pinned_for_the_windows_build(self) -> None:
        # Source pin only: presence never counts as native acceptance. Real
        # execution is gated below on a Windows host with the compiled helper.
        self.assertTrue(HELPER_SOURCE.is_file(), "the detached replacement helper source is missing")
        self.assertTrue(BUILDER_SOURCE.is_file(), "the windows install inventory builder is missing")

    def test_helper_rejects_a_foreign_parent_without_touching_the_install(self) -> None:
        import hashlib
        import os
        import shutil
        import subprocess
        if os.name != "nt" or sys.platform != "win32":
            self.skipTest(
                "manual release-host gate: run on Windows with a C++ toolchain to prove the parent handshake"
            )
        if shutil.which("cl.exe") is None:
            self.skipTest(
                "manual release-host gate: the Windows C++ toolchain (cl.exe) is required to compile the helper"
            )
        with tempfile.TemporaryDirectory(prefix="portemon-helper-parent-") as raw:
            # A valid A-to-B fixture with distinct helper bytes and distinct
            # versions: both trees verify, so only the parent handshake can
            # reject. The target helper differs from the installed helper,
            # proving the helper is validated against the installed
            # inventory, not the target inventory. Manifest bytes are written
            # canonically (LF) so the digest matches exactly what the helper
            # validates; text-mode CRLF translation would fail manifest
            # validation before the parent check and mask this contract.
            installed_entries = [
                (PRODUCT_EXE, b"product-bytes-v1"),
                (HELPER_EXE, b"installed-helper-bytes"),
                ("love.dll", b"runtime-bytes-v1"),
            ]
            target_entries = [
                (PRODUCT_EXE, b"product-bytes-v2"),
                (HELPER_EXE, b"target-helper-bytes-different"),
                ("love.dll", b"runtime-bytes-v2"),
            ]
            root = Path(raw) / "root"
            stage = Path(raw) / "stage"
            attempt_dir = Path(raw) / "attempt"
            root.mkdir()
            stage.mkdir()
            attempt_dir.mkdir()
            for name, payload in installed_entries:
                target = root / name
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(payload)
            installed_text = manifest_text("0.1.0", installed_entries)
            (root / "portemon-install.tsv").write_bytes(installed_text.encode("utf-8"))
            for name, payload in target_entries:
                target = stage / name
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(payload)
            stage_text = manifest_text("0.2.0", target_entries)
            (stage / "portemon-install.tsv").write_bytes(stage_text.encode("utf-8"))
            stage_sha = hashlib.sha256(stage_text.encode("utf-8")).hexdigest()
            helper_out = Path(raw) / "portemon-update.exe"
            compiled = subprocess.run(
                [
                    "cl.exe", "/nologo", "/std:c++17", "/EHsc", "/O2", "/MT",
                    str(HELPER_SOURCE), "User32.lib", f"/Fe{helper_out}",
                ],
                capture_output=True, text=True, timeout=180,
            )
            if compiled.returncode != 0 or not helper_out.is_file():
                self.fail(f"the helper must compile on its release host: {compiled.stderr[-2000:]}")
            before = (root / "portemon-install.tsv").read_bytes()
            completed = subprocess.run(
                [
                    str(helper_out),
                    "--attempt",
                    "aa01",
                    "--root",
                    str(root),
                    "--stage",
                    str(stage),
                    "--attempt-dir",
                    str(attempt_dir),
                    "--parent-pid",
                    "4",
                    "--parent-created",
                    "1",
                    "--current-version",
                    "0.1.0",
                    "--target-version",
                    "0.2.0",
                    "--stage-manifest-sha256",
                    stage_sha,
                ],
                capture_output=True,
                text=True,
                timeout=30,
            )
            self.assertNotEqual(completed.returncode, 0, "a foreign parent must never authorize a swap")
            diagnostics = (completed.stderr or "") + (completed.stdout or "")
            self.assertIn(
                "parent process",
                diagnostics,
                "the rejection must come from the parent handshake, not manifest validation",
            )
            self.assertNotIn("staged inventory", diagnostics)
            self.assertNotIn("installed inventory", diagnostics)
            self.assertEqual(
                (root / "portemon-install.tsv").read_bytes(),
                before,
                "a rejected handshake leaves the install untouched",
            )

    def test_failed_second_rename_restores_the_original_root(self) -> None:
        self.skipTest(
            "manual release-host gate (Windows A-to-B): needs fault-injected "
            "rename failures to prove rollback restores the original root"
        )

    def test_successful_swap_relaunches_the_new_executable(self) -> None:
        self.skipTest(
            "manual release-host gate (Windows A-to-B): needs Unicode install "
            "paths and a dummy product to prove swap and relaunch"
        )


if __name__ == "__main__":
    unittest.main()
