"""Windows detached-helper and install-inventory fixtures for full-package replacement.

The manifest text corpus below is the shared strict-format fixture the Lua
staging worker and the native helper parser must agree on: one header line,
one version line, then one sorted file line per packaged regular file. The
builder under test lives next to this script (install_manifest.py) and owns
both inventory generation and raw ZIP verification. Native helper execution
tests stay gated on a real Windows host with the compiled helper; elsewhere
they record the block explicitly instead of claiming a pass.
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
    def test_helper_sources_are_present_for_the_windows_build(self) -> None:
        self.assertTrue(HELPER_SOURCE.is_file(), "the detached replacement helper source is missing")
        self.assertTrue(BUILDER_SOURCE.is_file(), "the windows install inventory builder is missing")

    def test_helper_waits_for_the_exact_parent_before_any_swap(self) -> None:
        if not HELPER_SOURCE.is_file():
            self.fail("the detached replacement helper source is missing: no parent-handle handshake yet")
        self.skipTest("blocked: needs a native Windows host and the compiled helper with a dummy parent image")

    def test_failed_second_rename_restores_the_original_root(self) -> None:
        if not HELPER_SOURCE.is_file():
            self.fail("the detached replacement helper source is missing: no rollback path yet")
        self.skipTest("blocked: needs a native Windows host with fault-injected rename failures")

    def test_successful_swap_relaunches_the_new_executable(self) -> None:
        if not HELPER_SOURCE.is_file():
            self.fail("the detached replacement helper source is missing: no relaunch path yet")
        self.skipTest("blocked: needs a native Windows host with Unicode install paths and a dummy product")


if __name__ == "__main__":
    unittest.main()
