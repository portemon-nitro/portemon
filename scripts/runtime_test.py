#!/usr/bin/env python3
"""Black-box checks for native runtime selection at existing entrypoints."""

from __future__ import annotations

import hashlib
import concurrent.futures
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import importlib.util
import json
from pathlib import Path
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import unittest
from unittest import mock
import zipfile


REPO_ROOT = Path(__file__).resolve().parents[1]
ENTRY_FILES = (
    "scripts/run.sh",
    "scripts/lib/dev.sh",
    "scripts/lib/love.sh",
    "scripts/lib/repo-setup.sh",
)
PRODUCER_ROOTS = (
    "romdump/src",
    "libs/assets/src",
    "libs/codec/src",
    "libs/errors/src",
    "libs/math/src",
    "libs/nds/src",
    "libs/script/src",
    "libs/storage/src",
    "gen4",
    "data/manifests",
)


def write_executable(path: Path, content: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content)
    path.chmod(0o755)


def load_runtime_module():
    module_path = REPO_ROOT / "scripts" / "runtime.py"
    spec = importlib.util.spec_from_file_location("portemon_runtime", module_path)
    if spec is None or spec.loader is None:
        raise AssertionError("runtime command module cannot be loaded")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def initialize_runtime_repo(root: Path) -> None:
    files = {
        "runtime/CMakeLists.txt": b"native target config",
        "runtime/digest_config.h": b"digest subset config",
        "runtime/src/decoder.cpp": b"original bytes",
        "runtime/src/decoder.hpp": b"header bytes",
        "runtime/tests/case.cpp": b"native acceptance test",
        "runtime/.clang-format": b"format policy",
        "scripts/runtime.py": b"native tool command",
        "scripts/runtime_test.py": b"native tool test",
        "scripts/packaging/pins.json": b"dependency pins",
        "scripts/packaging/runtime.patch": b"engine patch",
        "libs/assets/src/DerivedAssetContract.lua": b"schema bytes",
    }
    for relative, contents in files.items():
        target = root / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(contents)
    for relative in PRODUCER_ROOTS:
        tree = root / relative
        tree.mkdir(parents=True, exist_ok=True)
        if not any(tree.iterdir()):
            (tree / "fixture.lua").write_bytes(b"producer fixture\n")
    subprocess.run(["git", "init", "-q", str(root)], check=True, timeout=10)
    subprocess.run(["git", "-C", str(root), "config", "user.name", "Runtime Test"], check=True)
    subprocess.run(["git", "-C", str(root), "config", "user.email", "runtime@example.invalid"], check=True)
    subprocess.run(["git", "-C", str(root), "add", "-A"], check=True)
    subprocess.run(
        ["git", "-C", str(root), "commit", "-qm", "fixture"], check=True, timeout=10
    )


def runtime_artifact_fixture(
    root: Path,
    *,
    input_digest: str = "a" * 64,
    asset_digest: str = "b" * 64,
    target: str = "linux-x86_64",
    executable: str | None = "bin/love",
) -> tuple[bytes, bytes, dict[str, object]]:
    root.mkdir(parents=True, exist_ok=True)
    identity = {
        "protocol": 1,
        "inputDigest": input_digest,
        "assetContractSourceDigest": asset_digest,
        "loveCommit": "6eb8d546736d5915a8b5af30b2cf33456dfdcb1a",
        "target": target,
    }
    host_executable = (
        "#!/usr/bin/env python3\n"
        "import json, os, sys\n"
        "from pathlib import Path\n"
        "probe = os.environ.get('PORTEMON_RUNTIME_PROBE_OUTPUT')\n"
        f"identity = {json.dumps(identity)!r}\n"
        "if probe:\n"
        "  Path(probe).write_text(identity, encoding='utf-8')\n"
        "else:\n"
        "  record = os.environ.get('PORTEMON_TEST_EXEC_RECORD')\n"
        "  if record:\n"
        "    Path(record).write_text(json.dumps({'args': sys.argv[1:], 'producer': os.getenv('PORTEMON_PRODUCER_DIGEST'), 'asset': os.getenv('PORTEMON_ASSET_CONTRACT_DIGEST'), 'runtime': os.getenv('PORTEMON_RUNTIME_INPUT_DIGEST')}), encoding='utf-8')\n"
        "  raise SystemExit(int(os.environ.get('PORTEMON_TEST_EXIT', '0')))\n"
    ).encode()
    archive_path = root / "runtime.zip"
    with zipfile.ZipFile(archive_path, "w") as archive:
        if executable is None:
            info = zipfile.ZipInfo("lib/runtime.a")
            info.external_attr = 0o100644 << 16
            archive.writestr(info, b"native archive fixture\n")
        else:
            info = zipfile.ZipInfo(executable)
            info.external_attr = 0o100755 << 16
            archive.writestr(info, host_executable)
    archive_bytes = archive_path.read_bytes()
    target_record = {
        "target": target,
        "filename": "runtime.zip",
        "sizeBytes": len(archive_bytes),
        "sha256": hashlib.sha256(archive_bytes).hexdigest(),
        "executable": executable,
        "buildTools": {
            "cc": "clang 20.1.8",
            "cxx": "clang++ 20.1.8",
            "cmake": "3.30.0",
            "linker": "lld 20.1.8",
            "sdk": "linux-x86_64",
            "ndk": None,
        },
    }
    manifest = {
        "schema": 1,
        "inputDigest": input_digest,
        "protocol": 1,
        "assetContractSourceDigest": asset_digest,
        "loveCommit": identity["loveCommit"],
        "targets": [target_record],
    }
    return json.dumps(manifest).encode(), archive_bytes, identity


def start_artifact_server(files: dict[str, bytes]):
    requests: list[str] = []

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self) -> None:
            requests.append(self.path)
            contents = files.get(self.path)
            if contents is None:
                self.send_error(404)
                return
            self.send_response(200)
            self.send_header("Content-Length", str(len(contents)))
            self.end_headers()
            self.wfile.write(contents)

        def log_message(self, format: str, *args: object) -> None:
            _ = format, args

    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    return server, thread, f"http://127.0.0.1:{server.server_port}", requests


class RuntimeSelectionTests(unittest.TestCase):
    def test_stock_love_115_is_rejected_before_application_launch(self) -> None:
        with tempfile.TemporaryDirectory(prefix="portemon-runtime-selection-") as directory:
            root = Path(directory)
            repo = root / "repo"
            fake_bin = root / "bin"
            launch_record = root / "application-launches.txt"
            repo.mkdir()
            fake_bin.mkdir()

            for relative in ENTRY_FILES:
                destination = repo / relative
                destination.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(REPO_ROOT / relative, destination)

            runtime = REPO_ROOT / "scripts" / "runtime.py"
            if runtime.is_file():
                destination = repo / "scripts" / "runtime.py"
                destination.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(runtime, destination)

            git = shutil.which("git")
            self.assertIsNotNone(git, "the isolated fixture needs Git for the normal dev entrypoint")
            subprocess.run([git, "init", str(repo)], check=True, capture_output=True, text=True, timeout=10)

            write_executable(
                fake_bin / "love",
                "#!/bin/sh\n"
                'if [ "$#" -eq 1 ] && [ "$1" = "--version" ]; then\n'
                '  printf "%s\\n" "LOVE 11.5 (Mysterious Mysteries)"\n'
                "  exit 0\n"
                "fi\n"
                f'printf "%s\\n" "$*" >> "{launch_record}"\n'
                "exit 0\n",
            )
            write_executable(fake_bin / "curl", "#!/bin/sh\nexit 97\n")

            environment = os.environ.copy()
            environment["PATH"] = os.pathsep.join((str(fake_bin), os.defpath))
            environment["XDG_CACHE_HOME"] = str(root / "cache")
            result = subprocess.run(
                [str(repo / "scripts" / "run.sh")],
                cwd=repo,
                env=environment,
                check=False,
                capture_output=True,
                text=True,
                timeout=20,
            )

            self.assertFalse(
                launch_record.exists(),
                "a stock LÖVE 11.5 executable must not reach the application launch boundary",
            )
            self.assertNotEqual(
                result.returncode,
                0,
                "the entrypoint must refuse a host without the exact project runtime identity",
            )
            output = result.stdout + result.stderr
            self.assertIn("runtime.py build --target", output)

    def test_key_cli_works_without_native_compiler_tools(self) -> None:
        module = load_runtime_module()
        with tempfile.TemporaryDirectory(prefix="portemon-runtime-key-") as directory:
            root = Path(directory)
            initialize_runtime_repo(root)
            shutil.copyfile(REPO_ROOT / "scripts/runtime.py", root / "scripts/runtime.py")
            result = subprocess.run(
                [sys.executable, str(root / "scripts/runtime.py"), "key"],
                cwd=root,
                env={**os.environ, "PATH": os.defpath},
                check=False,
                capture_output=True,
                text=True,
                timeout=20,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout.strip(), module.input_digest(root))

    def test_exec_recomputes_receipts_preserves_arguments_and_exit_status(self) -> None:
        module = load_runtime_module()
        with tempfile.TemporaryDirectory(prefix="portemon-runtime-exec-") as directory:
            root = Path(directory)
            fixture_root = root / "repo"
            fixture_root.mkdir()
            initialize_runtime_repo(fixture_root)
            shutil.copyfile(REPO_ROOT / "scripts/runtime.py", fixture_root / "scripts/runtime.py")
            shutil.copyfile(
                REPO_ROOT / "scripts/packaging/producer_inputs.py",
                fixture_root / "scripts/packaging/producer_inputs.py",
            )
            input_digest = module.input_digest(fixture_root)
            producer_module = importlib.util.spec_from_file_location(
                "portemon_producer_inputs", REPO_ROOT / "scripts/packaging/producer_inputs.py"
            )
            self.assertIsNotNone(producer_module)
            self.assertIsNotNone(producer_module.loader)
            producer_inputs = importlib.util.module_from_spec(producer_module)
            producer_module.loader.exec_module(producer_inputs)
            producer_digest = producer_inputs.producer_digest(fixture_root)
            asset_digest = hashlib.sha256(
                (fixture_root / "libs/assets/src/DerivedAssetContract.lua").read_bytes()
            ).hexdigest()
            manifest, archive, _ = runtime_artifact_fixture(
                root / "artifacts",
                input_digest=input_digest,
                asset_digest=asset_digest,
            )
            manifest_path = root / "manifest.json"
            archive_path = root / "runtime.zip"
            record_path = root / "launch.json"
            manifest_path.write_bytes(manifest)
            archive_path.write_bytes(archive)
            environment = os.environ.copy()
            environment.update(
                {
                    "PORTEMON_RUNTIME_OVERRIDE_MANIFEST": str(manifest_path),
                    "PORTEMON_RUNTIME_OVERRIDE": str(archive_path),
                    "PORTEMON_RUNTIME_CACHE": str(root / "cache"),
                    "PORTEMON_RUNTIME_INPUT_DIGEST": "0" * 64,
                    "PORTEMON_PRODUCER_DIGEST": "d" + "0" * 64,
                    "PORTEMON_ASSET_CONTRACT_DIGEST": "0" * 64,
                    "PORTEMON_TEST_EXEC_RECORD": str(record_path),
                    "PORTEMON_TEST_EXIT": "37",
                }
            )
            result = subprocess.run(
                [
                    sys.executable,
                    str(fixture_root / "scripts/runtime.py"),
                    "exec",
                    "--",
                    "argument with spaces",
                    "--flag",
                ],
                cwd=fixture_root,
                env=environment,
                check=False,
                capture_output=True,
                text=True,
                timeout=30,
            )
            self.assertEqual(result.returncode, 37, result.stdout + result.stderr)
            self.assertEqual(
                json.loads(record_path.read_text(encoding="utf-8")),
                {
                    "args": ["argument with spaces", "--flag"],
                    "producer": producer_digest,
                    "asset": asset_digest,
                    "runtime": input_digest,
                },
            )


class RuntimeArtifactTests(unittest.TestCase):
    def test_resolver_downloads_verified_bytes_then_reuses_the_offline_install(self) -> None:
        module = load_runtime_module()
        with tempfile.TemporaryDirectory(prefix="portemon-runtime-resolve-") as directory:
            root = Path(directory)
            manifest, artifact, identity = runtime_artifact_fixture(root)
            server, thread, base_url, requests = start_artifact_server(
                {"/runtime-manifest.json": manifest, "/runtime.zip": artifact}
            )
            try:
                installed = module.resolve_runtime(
                    root / "cache",
                    str(identity["inputDigest"]),
                    str(identity["assetContractSourceDigest"]),
                    str(identity["target"]),
                    release_base_url=base_url,
                )
                self.assertTrue((installed / "bin/love").is_file())
                self.assertEqual(requests, ["/runtime-manifest.json", "/runtime.zip"])
            finally:
                server.shutdown()
                server.server_close()
                thread.join(timeout=5)

            offline = module.resolve_runtime(
                root / "cache",
                str(identity["inputDigest"]),
                str(identity["assetContractSourceDigest"]),
                str(identity["target"]),
                release_base_url="http://127.0.0.1:1",
            )
            self.assertEqual(offline, installed)
            (installed / ".runtime-artifact.zip").write_bytes(b"corrupt archive")
            with self.assertRaisesRegex(ValueError, "archive is missing or corrupt"):
                module.install_artifact(
                    root / "cache",
                    manifest,
                    None,
                    expected_input_digest=str(identity["inputDigest"]),
                    expected_asset_contract_digest=str(identity["assetContractSourceDigest"]),
                    target=str(identity["target"]),
                )

    def test_truncated_download_and_stale_local_override_do_not_install(self) -> None:
        module = load_runtime_module()
        with tempfile.TemporaryDirectory(prefix="portemon-runtime-resolve-") as directory:
            root = Path(directory)
            manifest, artifact, identity = runtime_artifact_fixture(root)
            server, thread, base_url, _ = start_artifact_server(
                {"/runtime-manifest.json": manifest, "/runtime.zip": artifact[:-8]}
            )
            cache = root / "truncated-cache"
            try:
                with self.assertRaises(ValueError):
                    module.resolve_runtime(
                        cache,
                        str(identity["inputDigest"]),
                        str(identity["assetContractSourceDigest"]),
                        str(identity["target"]),
                        release_base_url=base_url,
                    )
            finally:
                server.shutdown()
                server.server_close()
                thread.join(timeout=5)
            self.assertFalse((cache / str(identity["inputDigest"]) / str(identity["target"])).exists())

            stale_manifest = root / "stale-manifest.json"
            stale = json.loads(manifest)
            stale["inputDigest"] = "c" * 64
            stale_manifest.write_text(json.dumps(stale), encoding="utf-8")
            override = root / "override.zip"
            override.write_bytes(artifact)
            with self.assertRaises(ValueError):
                module.resolve_runtime(
                    root / "override-cache",
                    str(identity["inputDigest"]),
                    str(identity["assetContractSourceDigest"]),
                    str(identity["target"]),
                    override_manifest=stale_manifest,
                    override_archive=override,
                )
            self.assertFalse((root / "override-cache").exists())

    def test_verified_artifact_installs_offline_and_racing_resolvers_share_one_result(self) -> None:
        module = load_runtime_module()
        with tempfile.TemporaryDirectory(prefix="portemon-runtime-artifact-") as directory:
            root = Path(directory)
            manifest, artifact, identity = runtime_artifact_fixture(root)
            cache = root / "cache"
            installed = module.install_artifact(
                cache,
                manifest,
                artifact,
                expected_input_digest=str(identity["inputDigest"]),
                expected_asset_contract_digest=str(identity["assetContractSourceDigest"]),
                target=str(identity["target"]),
            )
            self.assertTrue((installed / "bin/love").is_file())
            self.assertTrue(os.access(installed / "bin/love", os.X_OK))

            offline = module.install_artifact(
                cache,
                manifest,
                None,
                expected_input_digest=str(identity["inputDigest"]),
                expected_asset_contract_digest=str(identity["assetContractSourceDigest"]),
                target=str(identity["target"]),
            )
            self.assertEqual(offline, installed)

            with concurrent.futures.ThreadPoolExecutor(max_workers=4) as workers:
                results = list(
                    workers.map(
                        lambda _: module.install_artifact(
                            cache,
                            manifest,
                            artifact,
                            expected_input_digest=str(identity["inputDigest"]),
                            expected_asset_contract_digest=str(identity["assetContractSourceDigest"]),
                            target=str(identity["target"]),
                        ),
                        range(4),
                    )
                )
            self.assertEqual(results, [installed] * 4)

    def test_mobile_archive_installs_without_host_probe_and_reuses_verified_archive(self) -> None:
        module = load_runtime_module()
        with tempfile.TemporaryDirectory(prefix="portemon-runtime-mobile-artifact-") as directory:
            root = Path(directory)
            manifest, artifact, identity = runtime_artifact_fixture(
                root, target="android-arm64-v8a", executable=None
            )
            installed = module.install_artifact(
                root / "cache",
                manifest,
                artifact,
                expected_input_digest=str(identity["inputDigest"]),
                expected_asset_contract_digest=str(identity["assetContractSourceDigest"]),
                target=str(identity["target"]),
            )
            self.assertEqual((installed / "lib/runtime.a").read_bytes(), b"native archive fixture\n")
            offline = module.install_artifact(
                root / "cache",
                manifest,
                None,
                expected_input_digest=str(identity["inputDigest"]),
                expected_asset_contract_digest=str(identity["assetContractSourceDigest"]),
                target=str(identity["target"]),
            )
            self.assertEqual(offline, installed)
            (installed / ".runtime-artifact.zip").write_bytes(b"corrupt archive")
            with self.assertRaisesRegex(ValueError, "archive is missing or corrupt"):
                module.install_artifact(
                    root / "cache",
                    manifest,
                    None,
                    expected_input_digest=str(identity["inputDigest"]),
                    expected_asset_contract_digest=str(identity["assetContractSourceDigest"]),
                    target=str(identity["target"]),
                )

    def test_bad_identity_checksum_protocol_and_archive_paths_never_publish(self) -> None:
        module = load_runtime_module()
        with tempfile.TemporaryDirectory(prefix="portemon-runtime-reject-") as directory:
            root = Path(directory)
            manifest_bytes, artifact, identity = runtime_artifact_fixture(root)
            valid_manifest = json.loads(manifest_bytes)
            invalid_cases: list[tuple[dict[str, object], bytes, str, str]] = []

            wrong_key = json.loads(json.dumps(valid_manifest))
            wrong_key["inputDigest"] = "c" * 64
            invalid_cases.append((wrong_key, artifact, str(identity["inputDigest"]), "linux-x86_64"))

            wrong_protocol = json.loads(json.dumps(valid_manifest))
            wrong_protocol["protocol"] = 2
            invalid_cases.append((wrong_protocol, artifact, str(identity["inputDigest"]), "linux-x86_64"))

            wrong_checksum = json.loads(json.dumps(valid_manifest))
            wrong_checksum["targets"][0]["sha256"] = "0" * 64
            invalid_cases.append((wrong_checksum, artifact, str(identity["inputDigest"]), "linux-x86_64"))

            invalid_cases.append((valid_manifest, artifact, str(identity["inputDigest"]), "windows-x86_64"))

            traversal_path = root / "traversal.zip"
            with zipfile.ZipFile(traversal_path, "w") as archive:
                archive.writestr("../escape", b"outside")
            traversal = traversal_path.read_bytes()
            bad_member = json.loads(json.dumps(valid_manifest))
            bad_member["targets"][0]["sizeBytes"] = len(traversal)
            bad_member["targets"][0]["sha256"] = hashlib.sha256(traversal).hexdigest()
            invalid_cases.append((bad_member, traversal, str(identity["inputDigest"]), "linux-x86_64"))

            for index, (bad_manifest, bad_archive, wanted_digest, target) in enumerate(invalid_cases):
                with self.subTest(case=index):
                    install_root = root / f"invalid-{index}"
                    with self.assertRaises(ValueError):
                        module.install_artifact(
                            install_root,
                            json.dumps(bad_manifest).encode(),
                            bad_archive,
                            expected_input_digest=wanted_digest,
                            expected_asset_contract_digest=str(identity["assetContractSourceDigest"]),
                            target=target,
                        )
                    self.assertFalse(install_root.exists())

            with self.assertRaises(ValueError):
                module.install_artifact(
                    root / "duplicate",
                    b'{"schema":1,"schema":1}',
                    artifact,
                    expected_input_digest=str(identity["inputDigest"]),
                    expected_asset_contract_digest=str(identity["assetContractSourceDigest"]),
                    target=str(identity["target"]),
                )

    def test_native_input_key_tracks_cpp_and_asset_contract_bytes(self) -> None:
        module = load_runtime_module()
        with tempfile.TemporaryDirectory(prefix="portemon-native-inputs-") as directory:
            root = Path(directory)
            initialize_runtime_repo(root)
            first = module.input_digest(root, view="worktree")

            (root / "runtime/tests/case.cpp").write_bytes(b"test-only bytes changed")
            (root / "runtime/.clang-format").write_bytes(b"format policy changed")
            self.assertEqual(module.input_digest(root, view="worktree"), first)

            (root / "runtime/src/decoder.cpp").write_bytes(b"new production source")
            second = module.input_digest(root, view="worktree")
            self.assertNotEqual(second, first)

            (root / "libs/assets/src/DerivedAssetContract.lua").write_bytes(b"schema changed")
            self.assertNotEqual(module.input_digest(root, view="worktree"), second)

    def test_native_index_worktree_and_base_views_are_distinct(self) -> None:
        module = load_runtime_module()
        with tempfile.TemporaryDirectory(prefix="portemon-native-inputs-") as directory:
            root = Path(directory)
            initialize_runtime_repo(root)
            source = root / "runtime/src/decoder.cpp"
            source.write_bytes(b"staged bytes")
            subprocess.run(["git", "-C", str(root), "add", str(source)], check=True)
            source.write_bytes(b"worktree bytes")

            index = module.native_inputs(root, view="index")
            worktree = module.native_inputs(root, view="worktree")
            base = module.native_inputs(root, view="base", base="HEAD")
            self.assertEqual(index.get("runtime/src/decoder.cpp"), b"staged bytes")
            self.assertEqual(worktree.get("runtime/src/decoder.cpp"), b"worktree bytes")
            self.assertEqual(base.get("runtime/src/decoder.cpp"), b"original bytes")
            self.assertNotEqual(module.input_digest(root, view="index"), module.input_digest(root, view="worktree"))
            self.assertNotEqual(module.input_digest(root, view="base", base="HEAD"), module.input_digest(root, view="index"))

    def test_gate_inputs_add_test_and_tool_rules_without_changing_native_key(self) -> None:
        module = load_runtime_module()
        with tempfile.TemporaryDirectory(prefix="portemon-native-inputs-") as directory:
            root = Path(directory)
            initialize_runtime_repo(root)
            native = module.native_inputs(root, view="worktree")
            gate = module.gate_inputs(root, view="worktree")
            self.assertEqual(gate.get("runtime/tests/case.cpp"), b"native acceptance test")
            self.assertEqual(gate.get("scripts/runtime_test.py"), b"native tool test")
            self.assertNotIn("runtime/tests/case.cpp", native)
            self.assertNotIn("runtime/.clang-format", native)
            self.assertIn("runtime/.clang-format", gate)

    def test_native_input_rename_and_delete_change_the_index_key(self) -> None:
        module = load_runtime_module()
        with tempfile.TemporaryDirectory(prefix="portemon-native-inputs-") as directory:
            root = Path(directory)
            initialize_runtime_repo(root)
            original = module.input_digest(root, view="index")
            old_path = root / "runtime/src/decoder.cpp"
            new_path = root / "runtime/src/renamed.cpp"
            old_path.rename(new_path)
            (root / "runtime/src/remaining.cpp").write_bytes(b"second source")
            subprocess.run(["git", "-C", str(root), "add", "-A"], check=True)
            renamed_inputs = module.native_inputs(root, view="index")
            renamed = module.input_digest(root, view="index")
            self.assertNotIn("runtime/src/decoder.cpp", renamed_inputs)
            self.assertEqual(renamed_inputs.get("runtime/src/renamed.cpp"), b"original bytes")
            self.assertNotEqual(renamed, original)

            new_path.unlink()
            subprocess.run(["git", "-C", str(root), "add", "-A"], check=True)
            deleted_inputs = module.native_inputs(root, view="index")
            deleted = module.input_digest(root, view="index")
            self.assertNotIn("runtime/src/renamed.cpp", deleted_inputs)
            self.assertNotEqual(deleted, renamed)

    def test_repaired_worktree_does_not_hide_staged_native_bytes(self) -> None:
        module = load_runtime_module()
        with tempfile.TemporaryDirectory(prefix="portemon-native-inputs-") as directory:
            root = Path(directory)
            initialize_runtime_repo(root)
            source = root / "runtime/src/decoder.cpp"
            source.write_bytes(b"int warning = 1;\n")
            subprocess.run(["git", "-C", str(root), "add", str(source)], check=True)
            source.write_bytes(b"int warning = 0;\n")

            selected = module.selected_gate_inputs(root)

            self.assertEqual(
                selected.get("worktree", {}).get("runtime/src/decoder.cpp"),
                b"int warning = 0;\n",
            )
            self.assertEqual(
                selected.get("index", {}).get("runtime/src/decoder.cpp"),
                b"int warning = 1;\n",
            )
            self.assertNotEqual(selected.get("worktree"), selected.get("index"))

    def test_producer_digest_uses_sorted_captured_bytes_and_excludes_stamp(self) -> None:
        module_path = REPO_ROOT / "scripts" / "packaging" / "producer_inputs.py"
        spec = importlib.util.spec_from_file_location("producer_inputs", module_path)
        self.assertIsNotNone(spec)
        self.assertIsNotNone(spec.loader)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)

        with tempfile.TemporaryDirectory(prefix="portemon-producer-inputs-") as directory:
            root = Path(directory)
            for relative in PRODUCER_ROOTS:
                (root / relative).mkdir(parents=True)
            (root / "romdump/src/b.lua").write_bytes(b"second")
            (root / "romdump/src/a.lua").write_bytes(b"first")
            (root / "data/manifests/producer_stamp.lua").write_bytes(b"stale stamp")
            expected_records = b"".join(
                f"{relative}\t{hashlib.sha256(data).hexdigest()}\n".encode()
                for relative, data in (
                    ("romdump/src/a.lua", b"first"),
                    ("romdump/src/b.lua", b"second"),
                )
            )
            expected = "d" + hashlib.sha256(expected_records).hexdigest()

            self.assertEqual(module.producer_digest(root), expected)
            (root / "data/manifests/producer_stamp.lua").write_bytes(b"changed stamp")
            self.assertEqual(module.producer_digest(root), expected)
            self.assertEqual(
                module.stamp_bytes(expected, "a" * 64),
                (
                    'return { schema = 1, luaDigest = "'
                    + expected
                    + '", assetContractSourceDigest = "'
                    + "a" * 64
                    + '" }\n'
                ).encode(),
            )
            with self.assertRaises(ValueError):
                module.stamp_bytes("d" + "A" * 64, "a" * 64)

    def test_producer_digest_changes_for_bytes_and_paths_and_rejects_bad_roots(self) -> None:
        module_path = REPO_ROOT / "scripts" / "packaging" / "producer_inputs.py"
        spec = importlib.util.spec_from_file_location("producer_inputs", module_path)
        self.assertIsNotNone(spec)
        self.assertIsNotNone(spec.loader)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)

        with tempfile.TemporaryDirectory(prefix="portemon-producer-inputs-") as directory:
            root = Path(directory)
            for relative in PRODUCER_ROOTS:
                (root / relative).mkdir(parents=True)
            source = root / "libs/codec/src/value.lua"
            source.write_bytes(b"value")
            original = module.producer_digest(root)
            source.write_bytes(b"changed")
            self.assertNotEqual(module.producer_digest(root), original)
            source.unlink()
            (root / "libs/codec/src/renamed.lua").write_bytes(b"value")
            self.assertNotEqual(module.producer_digest(root), original)

            (root / "romdump/src").rmdir()
            with self.assertRaises(ValueError):
                module.producer_digest(root)

    def test_producer_capture_rejects_symlinked_sources(self) -> None:
        module_path = REPO_ROOT / "scripts" / "packaging" / "producer_inputs.py"
        spec = importlib.util.spec_from_file_location("producer_inputs", module_path)
        self.assertIsNotNone(spec)
        self.assertIsNotNone(spec.loader)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)

        with tempfile.TemporaryDirectory(prefix="portemon-producer-inputs-") as directory:
            root = Path(directory)
            for relative in PRODUCER_ROOTS:
                (root / relative).mkdir(parents=True)
            outside = root / "outside.lua"
            outside.write_bytes(b"not part of the source roots")
            (root / "libs/storage/src/linked.lua").symlink_to(outside)
            with self.assertRaises(ValueError):
                module.capture_sources(root)


class RuntimeBuildSourceTests(unittest.TestCase):
    def test_linux_runtime_patch_uses_the_packaged_engine_filename(self) -> None:
        patch = (REPO_ROOT / "scripts/packaging/runtime.patch").read_text(encoding="utf-8")
        self.assertIn('PORTEMON_RUNTIME_TARGET STREQUAL "linux-x86_64"', patch)
        self.assertIn(
            'set_target_properties(${LOVE_LIB_NAME} PROPERTIES OUTPUT_NAME "liblove" PREFIX "")',
            patch,
        )

    def test_unpatched_build_copy_is_repaired_from_verified_source(self) -> None:
        module = load_runtime_module()
        with tempfile.TemporaryDirectory(prefix="portemon-runtime-source-") as directory:
            root = Path(directory)
            repository = root / "repo"
            cache = root / "cache"
            runtime_source = repository / "runtime"
            runtime_source.mkdir(parents=True)
            (repository / "libs/assets/src").mkdir(parents=True)
            (repository / "libs/assets/src/DerivedAssetContract.lua").write_text("contract")
            (runtime_source / "CMakeLists.txt").write_text("runtime target")

            love_source = root / "love-source"
            love_source.mkdir()
            (love_source / "CMakeLists.txt").write_text("cmake_minimum_required(VERSION 3.22)\n")
            (love_source / "src/modules/love").mkdir(parents=True)
            (love_source / "src/modules/love/love.cpp").write_text("source")
            (love_source / ".portemon-source-pin.json").write_text("verified source")
            patch_path = repository / "scripts/packaging/runtime.patch"
            patch_path.parent.mkdir(parents=True)
            patch_path.write_text(
                "diff --git a/CMakeLists.txt b/CMakeLists.txt\n"
                "--- a/CMakeLists.txt\n"
                "+++ b/CMakeLists.txt\n"
                "@@ -1 +1,2 @@\n"
                " cmake_minimum_required(VERSION 3.22)\n"
                "+# runtime source integration\n"
            )
            source_copy = cache / "build" / ("a" * 64) / "linux-x86_64/source"
            source_copy.parent.mkdir(parents=True)
            shutil.copytree(love_source, source_copy)
            self.assertNotIn("runtime source integration", (source_copy / "CMakeLists.txt").read_text())
            real_run_checked = module._run_checked

            def run_checked(arguments, **kwargs):
                if arguments[0] == "patch":
                    return real_run_checked(arguments, **kwargs)
                return ""

            with (
                mock.patch.object(module, "_cache_root", return_value=cache),
                mock.patch.object(module, "_target_id", return_value="linux-x86_64"),
                mock.patch.object(module, "_stage_runtime_dependencies", return_value={
                    "mbedtls_digest": root / "mbedtls",
                    "nlohmann_json": root / "json.hpp",
                }),
                mock.patch.object(module, "_stage_love_source", return_value=love_source),
                mock.patch.object(module, "_run_checked", side_effect=run_checked),
            ):
                module._build_linux_runtime(
                    repository,
                    test_host=True,
                    configuration="Debug",
                    runtime_digest="a" * 64,
                )

            self.assertIn("runtime source integration", (source_copy / "CMakeLists.txt").read_text())
            marker = json.loads((source_copy / ".portemon-runtime-source.json").read_text())
            self.assertEqual(marker["patchSha256"], hashlib.sha256(patch_path.read_bytes()).hexdigest())

            modified = source_copy / "src/modules/love/love.cpp"
            modified.write_text("unexpected cached modification")
            with self.assertRaisesRegex(ValueError, "does not match its source and patch"):
                module._prepare_patched_love_source_copy(love_source, source_copy, patch_path)
            self.assertEqual(modified.read_text(), "unexpected cached modification")


class RuntimeCommandTests(unittest.TestCase):
    def run_runtime(self, *arguments: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, str(REPO_ROOT / "scripts/runtime.py"), *arguments],
            cwd=REPO_ROOT,
            check=False,
            capture_output=True,
            text=True,
            timeout=20,
        )

    def test_build_target_reaches_capability_check(self) -> None:
        result = self.run_runtime("build", "--target", "linux-x86_64")
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("unrecognized arguments", result.stderr)

    def test_native_check_and_sanitizer_options_are_accepted(self) -> None:
        check = self.run_runtime("check", "--changed")
        sanitizer = self.run_runtime("test", "--sanitizers")
        self.assertNotIn("unrecognized arguments", check.stderr)
        self.assertNotIn("unrecognized arguments", sanitizer.stderr)

    def test_lua_only_changes_do_not_select_native_tools(self) -> None:
        module = load_runtime_module()
        with tempfile.TemporaryDirectory(prefix="portemon-runtime-check-scope-") as directory:
            root = Path(directory)
            initialize_runtime_repo(root)
            lua_change = root / "app/src/changed.lua"
            lua_change.parent.mkdir(parents=True, exist_ok=True)
            lua_change.write_text("return {}\n", encoding="utf-8")
            self.assertFalse(module._has_native_changes(root, base=None))
            native_change = root / "runtime/tests/changed.cpp"
            native_change.parent.mkdir(parents=True, exist_ok=True)
            native_change.write_text("// changed\n", encoding="utf-8")
            self.assertTrue(module._has_native_changes(root, base=None))


if __name__ == "__main__":
    unittest.main()
