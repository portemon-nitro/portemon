#!/usr/bin/env python3
"""Resolve and validate the immutable embedded LÖVE runtime."""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import tarfile
import tempfile
import urllib.error
import urllib.parse
import urllib.request
import zipfile
from io import BytesIO
from pathlib import PurePosixPath

if os.name == "nt":
    import msvcrt
else:
    import fcntl


LOVE_COMMIT = "6eb8d546736d5915a8b5af30b2cf33456dfdcb1a"
MANIFEST_FIELDS = {
    "schema",
    "inputDigest",
    "protocol",
    "assetContractSourceDigest",
    "loveCommit",
    "targets",
}
TARGET_FIELDS = {"target", "filename", "sizeBytes", "sha256", "executable", "buildTools"}
BUILD_TOOL_FIELDS = {"cc", "cxx", "cmake", "linker", "sdk", "ndk"}


NATIVE_PATHS = frozenset(
    {
        "runtime/CMakeLists.txt",
        "runtime/digest_config.h",
        "scripts/runtime.py",
        "scripts/packaging/pins.json",
        "scripts/packaging/runtime.patch",
        "libs/assets/src/DerivedAssetContract.lua",
    }
)
GATE_PATHS = frozenset(
    {
        "runtime/.clang-format",
        "runtime/.clang-tidy",
        "runtime/AGENTS.md",
        "runtime/api.lua",
        "scripts/runtime_test.py",
        "scripts/test_packaging.py",
        "scripts/lint.sh",
        "scripts/lib/scope.sh",
        "scripts/ci/source_scope.py",
        "scripts/ci/source_scope_test.py",
        ".github/workflows/runtime.yml",
        "Containerfile",
        "app/tests/runtime_module_test.lua",
        "app/tests/build_info_test.lua",
    }
)


def _run_git(repository_root: Path, *arguments: str, input_bytes: bytes | None = None) -> bytes:
    try:
        result = subprocess.run(
            ["git", "-C", str(repository_root), *arguments],
            input=input_bytes,
            check=True,
            capture_output=True,
        )
    except (OSError, subprocess.CalledProcessError) as error:
        raise ValueError(f"cannot inspect repository input view: {error}") from error
    return result.stdout


def _relative_paths(raw: bytes) -> list[str]:
    paths = []
    for item in raw.split(b"\0"):
        if not item:
            continue
        try:
            path = item.decode("utf-8")
        except UnicodeDecodeError as error:
            raise ValueError("repository input path is not valid UTF-8") from error
        if path.startswith("/") or "\\" in path or ".." in path.split("/"):
            raise ValueError(f"repository input path is not portable: {path!r}")
        paths.append(path)
    return paths


def _is_native_path(path: str) -> bool:
    if path in NATIVE_PATHS:
        return True
    return path.startswith("runtime/src/") and Path(path).suffix in {".cpp", ".hpp"}


def _is_gate_path(path: str) -> bool:
    if _is_native_path(path) or path in GATE_PATHS:
        return True
    return path.startswith("runtime/tests/") and Path(path).suffix in {".cpp", ".hpp"}


def _paths_for_view(repository_root: Path, view: str, base: str | None) -> list[str]:
    if view == "worktree":
        raw = _run_git(
            repository_root,
            "ls-files",
            "--cached",
            "--others",
            "--exclude-standard",
            "-z",
        )
    elif view == "index":
        raw = _run_git(repository_root, "ls-files", "--cached", "-z")
    elif view == "base":
        if not base:
            raise ValueError("base view requires a Git ref")
        raw = _run_git(repository_root, "ls-tree", "-rz", "--name-only", base)
    else:
        raise ValueError(f"unknown repository input view: {view!r}")
    return _relative_paths(raw)


def _view_bytes(repository_root: Path, path: str, view: str, base: str | None) -> bytes | None:
    if view == "worktree":
        source = repository_root / path
        try:
            if source.is_symlink() or not source.is_file():
                return None
            return source.read_bytes()
        except OSError as error:
            raise ValueError(f"cannot read native input {path}: {error}") from error
    revision_path = f":{path}" if view == "index" else f"{base}:{path}"
    try:
        return _run_git(repository_root, "show", revision_path)
    except ValueError as error:
        raise ValueError(f"cannot read native input {path} from {view}: {error}") from error


def native_inputs(
    repository_root: Path, *, view: str = "worktree", base: str | None = None
) -> dict[str, bytes]:
    """Return native artifact inputs for one repository view."""
    root = repository_root.resolve(strict=True)
    top = Path(_run_git(root, "rev-parse", "--show-toplevel").decode().strip()).resolve()
    if top != root:
        raise ValueError("repository root must be the Git worktree top level")
    paths = sorted(
        {path for path in _paths_for_view(root, view, base) if _is_native_path(path)},
        key=lambda path: path.encode("utf-8"),
    )
    selected: dict[str, bytes] = {}
    for path in paths:
        contents = _view_bytes(root, path, view, base)
        if contents is not None:
            selected[path] = contents
    required = NATIVE_PATHS
    missing = sorted(required - selected.keys())
    if missing:
        raise ValueError("native input view is missing required files: " + ", ".join(missing))
    if not any(path.startswith("runtime/src/") and path.endswith(".cpp") for path in selected):
        raise ValueError("native input view has no runtime implementation sources")
    return selected


def gate_inputs(
    repository_root: Path, *, view: str = "worktree", base: str | None = None
) -> dict[str, bytes]:
    """Return native inputs plus their tests and tool policy."""
    root = repository_root.resolve(strict=True)
    selected = native_inputs(root, view=view, base=base)
    paths = sorted(
        {path for path in _paths_for_view(root, view, base) if _is_gate_path(path)},
        key=lambda path: path.encode("utf-8"),
    )
    for path in paths:
        if path in selected:
            continue
        contents = _view_bytes(root, path, view, base)
        if contents is not None:
            selected[path] = contents
    return dict(sorted(selected.items(), key=lambda item: item[0].encode("utf-8")))


def input_digest(
    repository_root: Path, *, view: str = "worktree", base: str | None = None
) -> str:
    """Return the identity of the native runtime source and configuration."""
    files = native_inputs(repository_root, view=view, base=base)
    records = bytearray()
    for path, contents in files.items():
        records.extend(path.encode("utf-8"))
        records.extend(b"\t")
        records.extend(hashlib.sha256(contents).hexdigest().encode("ascii"))
        records.extend(b"\n")
    return hashlib.sha256(records).hexdigest()


def selected_gate_inputs(repository_root: Path, *, base: str | None = None) -> dict[str, dict[str, bytes]]:
    """Return each distinct worktree, index and requested base gate input set."""
    candidates = [("worktree", gate_inputs(repository_root, view="worktree"))]
    staged_paths = _relative_paths(
        _run_git(repository_root, "diff", "--cached", "--name-only", "-z")
    )
    if any(_is_gate_path(path) for path in staged_paths):
        candidates.append(("index", gate_inputs(repository_root, view="index")))
    if base is not None:
        candidates.append(("base", gate_inputs(repository_root, view="base", base=base)))
    selected: dict[str, dict[str, bytes]] = {}
    seen: set[str] = set()
    for name, files in candidates:
        digest = _mapping_digest(files)
        if digest in seen:
            continue
        seen.add(digest)
        selected[name] = files
    return selected


def _has_native_changes(repository_root: Path, *, base: str | None) -> bool:
    if base is None:
        changed = _run_git(repository_root, "diff", "--name-only", "-z")
        staged = _run_git(repository_root, "diff", "--cached", "--name-only", "-z")
        untracked = _run_git(
            repository_root,
            "ls-files",
            "--others",
            "--exclude-standard",
            "-z",
        )
        paths = _relative_paths(changed + b"\0" + staged + b"\0" + untracked)
    else:
        changed = _run_git(repository_root, "diff", "--name-only", "-z", base)
        untracked = _run_git(
            repository_root,
            "ls-files",
            "--others",
            "--exclude-standard",
            "-z",
        )
        paths = _relative_paths(changed + b"\0" + untracked)
    return any(_is_gate_path(path) for path in paths)


def install_artifact(
    cache_root: Path,
    manifest_bytes: bytes,
    archive_bytes: bytes | None,
    *,
    expected_input_digest: str,
    expected_asset_contract_digest: str,
    target: str,
) -> Path:
    """Verify and atomically install one immutable native runtime artifact."""
    manifest = _strict_json_object(manifest_bytes, "runtime manifest")
    if set(manifest) != MANIFEST_FIELDS:
        raise ValueError("runtime manifest has missing or unknown fields")
    if type(manifest["schema"]) is not int or manifest["schema"] != 1:
        raise ValueError("unsupported runtime manifest schema")
    if type(manifest["protocol"]) is not int or manifest["protocol"] != 1:
        raise ValueError("unsupported runtime protocol")
    _require_digest(manifest["inputDigest"], "runtime input digest", prefix=None)
    _require_digest(
        manifest["assetContractSourceDigest"], "asset-contract source digest", prefix=None
    )
    if manifest["inputDigest"] != expected_input_digest:
        raise ValueError("runtime manifest input digest does not match current sources")
    if manifest["assetContractSourceDigest"] != expected_asset_contract_digest:
        raise ValueError("runtime manifest asset-contract digest does not match current source")
    if manifest["loveCommit"] != LOVE_COMMIT:
        raise ValueError("runtime manifest uses a different LÖVE source commit")
    records = manifest["targets"]
    if not isinstance(records, list) or not records:
        raise ValueError("runtime manifest targets must be a nonempty array")
    if any(not isinstance(record, dict) for record in records):
        raise ValueError("runtime manifest target must be an object")
    for item in records:
        if set(item) != TARGET_FIELDS:
            raise ValueError("runtime target record has missing or unknown fields")
        if not isinstance(item["target"], str) or re.fullmatch(r"[a-z0-9_-]+", item["target"]) is None:
            raise ValueError("runtime target name is invalid")
        _validate_relative_path(item["filename"], "runtime artifact filename")
        _require_digest(item["sha256"], "runtime archive SHA-256", prefix=None)
        if type(item["sizeBytes"]) is not int or item["sizeBytes"] < 0:
            raise ValueError("runtime archive size must be a nonnegative integer")
        if not isinstance(item["buildTools"], dict) or set(item["buildTools"]) != BUILD_TOOL_FIELDS:
            raise ValueError("runtime target buildTools has missing or unknown fields")
        if any(value is not None and not isinstance(value, str) for value in item["buildTools"].values()):
            raise ValueError("runtime build tool provenance must contain strings or null")
        if item["executable"] is not None:
            _validate_relative_path(item["executable"], "runtime executable")
    if len({record["target"] for record in records}) != len(records):
        raise ValueError("runtime manifest contains duplicate targets")
    record = next((item for item in records if item.get("target") == target), None)
    if record is None:
        raise ValueError(f"runtime manifest does not contain target {target}")
    executable = record["executable"]
    if executable is not None:
        _validate_relative_path(executable, "runtime executable")
    if manifest["inputDigest"] != expected_input_digest or manifest["protocol"] != 1:
        raise ValueError("runtime artifact identity mismatch")

    destination = cache_root / expected_input_digest / target
    manifest_text = json.dumps(manifest, sort_keys=True, separators=(",", ":")).encode("utf-8")
    lock_path = cache_root / expected_input_digest / f".{target}.lock"
    if archive_bytes is not None:
        if len(archive_bytes) != record["sizeBytes"]:
            raise ValueError("runtime archive size does not match its manifest")
        if hashlib.sha256(archive_bytes).hexdigest() != record["sha256"]:
            raise ValueError("runtime archive digest does not match its manifest")
        archive_members = _zip_members(archive_bytes)
        if not archive_members:
            raise ValueError("runtime archive is empty")
        if executable is not None and executable not in archive_members:
            raise ValueError("runtime archive omits its executable")
    else:
        archive_members = set()

    lock_path.parent.mkdir(parents=True, exist_ok=True)
    with lock_path.open("a+b") as lock_file:
        _lock_file(lock_file, acquire=True)
        try:
            if destination.exists():
                installed_manifest = destination / "runtime-manifest.json"
                if not installed_manifest.is_file() or installed_manifest.read_bytes() != manifest_text:
                    raise ValueError("existing runtime installation identity is invalid")
                installed_archive = destination / ".runtime-artifact.zip"
                if (
                    not installed_archive.is_file()
                    or installed_archive.is_symlink()
                    or installed_archive.stat().st_size != record["sizeBytes"]
                    or hashlib.sha256(installed_archive.read_bytes()).hexdigest() != record["sha256"]
                ):
                    raise ValueError("existing runtime artifact archive is missing or corrupt")
                if executable is not None:
                    executable_path = destination / executable
                    if not executable_path.is_file() or executable_path.is_symlink():
                        raise ValueError("existing runtime executable is missing or unsafe")
                    _probe_runtime(executable_path, manifest, target)
                return destination
            if archive_bytes is None:
                raise ValueError("runtime artifact is not available offline")

            stage = Path(tempfile.mkdtemp(prefix=f".{target}.new.", dir=destination.parent))
            try:
                _extract_runtime_archive(archive_bytes, stage)
                if executable is not None:
                    executable_path = stage / executable
                    if not executable_path.is_file() or executable_path.is_symlink():
                        raise ValueError("runtime executable is missing or unsafe")
                    if os.name != "nt":
                        executable_path.chmod(executable_path.stat().st_mode | stat.S_IXUSR)
                    _probe_runtime(executable_path, manifest, target)
                (stage / ".runtime-artifact.zip").write_bytes(archive_bytes)
                (stage / "runtime-manifest.json").write_bytes(manifest_text)
                os.replace(stage, destination)
                return destination
            except BaseException:
                if stage.exists():
                    import shutil

                    shutil.rmtree(stage)
                raise
        finally:
            _lock_file(lock_file, acquire=False)


def resolve_runtime(
    cache_root: Path,
    expected_input_digest: str,
    expected_asset_contract_digest: str,
    target: str,
    *,
    release_base_url: str | None = None,
    override_manifest: Path | None = None,
    override_archive: Path | None = None,
) -> Path:
    """Resolve one exact runtime identity, using only verified artifacts."""
    _require_digest(expected_input_digest, "runtime input digest", prefix=None)
    _require_digest(
        expected_asset_contract_digest, "asset-contract source digest", prefix=None
    )
    destination = cache_root / expected_input_digest / target
    if (override_manifest is None) != (override_archive is None):
        raise ValueError("runtime override requires both a manifest and an archive")
    if override_manifest is not None and override_archive is not None:
        if override_manifest.is_symlink() or override_archive.is_symlink():
            raise ValueError("runtime override files must not be symlinks")
        manifest_bytes = override_manifest.read_bytes()
        archive_bytes = override_archive.read_bytes()
        return install_artifact(
            cache_root,
            manifest_bytes,
            archive_bytes,
            expected_input_digest=expected_input_digest,
            expected_asset_contract_digest=expected_asset_contract_digest,
            target=target,
        )

    cached_manifest = destination / "runtime-manifest.json"
    if destination.exists():
        if not cached_manifest.is_file() or cached_manifest.is_symlink():
            raise ValueError("existing runtime cache entry has no valid manifest")
        return install_artifact(
            cache_root,
            cached_manifest.read_bytes(),
            None,
            expected_input_digest=expected_input_digest,
            expected_asset_contract_digest=expected_asset_contract_digest,
            target=target,
        )

    base_url = release_base_url or (
        "https://github.com/portemon-nitro/portemon/releases/download/"
        f"runtime-{expected_input_digest}"
    )
    manifest_url = urllib.parse.urljoin(base_url.rstrip("/") + "/", "runtime-manifest.json")
    manifest_bytes = _download(manifest_url, 1024 * 1024)
    manifest = _strict_json_object(manifest_bytes, "runtime manifest")
    if set(manifest) != MANIFEST_FIELDS or not isinstance(manifest["targets"], list):
        raise ValueError("runtime manifest has invalid fields or target list")
    records = [record for record in manifest["targets"] if isinstance(record, dict)]
    record = next((item for item in records if item.get("target") == target), None)
    if record is None:
        raise ValueError(f"runtime manifest does not contain target {target}")
    filename = _validate_relative_path(record.get("filename"), "runtime artifact filename")
    archive_url = urllib.parse.urljoin(base_url.rstrip("/") + "/", filename)
    size = record.get("sizeBytes")
    if type(size) is not int or size < 0:
        raise ValueError("runtime archive size must be a nonnegative integer")
    archive_bytes = _download(archive_url, size)
    return install_artifact(
        cache_root,
        manifest_bytes,
        archive_bytes,
        expected_input_digest=expected_input_digest,
        expected_asset_contract_digest=expected_asset_contract_digest,
        target=target,
    )


def _mapping_digest(files: dict[str, bytes]) -> str:
    records = bytearray()
    for path, contents in sorted(files.items(), key=lambda item: item[0].encode("utf-8")):
        records.extend(path.encode("utf-8"))
        records.extend(b"\0")
        records.extend(contents)
        records.extend(b"\0")
    return hashlib.sha256(records).hexdigest()


def _download(url: str, maximum_size: int) -> bytes:
    request = urllib.request.Request(url, headers={"User-Agent": "portemon-runtime"})
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            contents = response.read(maximum_size + 1)
            declared_length = response.headers.get("Content-Length")
    except (OSError, urllib.error.URLError, TimeoutError) as error:
        raise ValueError(f"could not download verified runtime input: {error}") from error
    if len(contents) > maximum_size:
        raise ValueError("downloaded runtime input exceeds its declared bound")
    if declared_length is not None:
        try:
            if int(declared_length) != len(contents):
                raise ValueError("downloaded runtime input is incomplete")
        except ValueError as error:
            if str(error) == "downloaded runtime input is incomplete":
                raise
            raise ValueError("runtime server returned an invalid content length") from error
    return contents


def _strict_json_object(data: bytes, label: str) -> dict[str, object]:
    def reject_duplicates(pairs: list[tuple[str, object]]) -> dict[str, object]:
        result: dict[str, object] = {}
        for key, value in pairs:
            if key in result:
                raise ValueError(f"{label} contains duplicate field {key!r}")
            result[key] = value
        return result

    try:
        value = json.loads(data, object_pairs_hook=reject_duplicates)
    except (json.JSONDecodeError, UnicodeDecodeError) as error:
        raise ValueError(f"{label} is not valid JSON: {error}") from error
    if not isinstance(value, dict):
        raise ValueError(f"{label} must be an object")
    return value


def _require_digest(value: object, label: str, *, prefix: str | None) -> str:
    pattern = r"[0-9a-f]{64}" if prefix is None else re.escape(prefix) + r"[0-9a-f]{64}"
    if not isinstance(value, str) or re.fullmatch(pattern, value) is None:
        raise ValueError(f"{label} must be lowercase SHA-256")
    return value


def _validate_relative_path(value: object, label: str) -> str:
    if not isinstance(value, str) or not value or "\0" in value or "\\" in value:
        raise ValueError(f"{label} must be a confined archive-relative path")
    path = PurePosixPath(value)
    if path.is_absolute() or any(part in {"", ".", ".."} for part in path.parts):
        raise ValueError(f"{label} must be a confined archive-relative path")
    if re.match(r"^[A-Za-z]:", value):
        raise ValueError(f"{label} must not contain a drive prefix")
    return path.as_posix()


def _zip_members(archive_bytes: bytes) -> set[str]:
    try:
        with zipfile.ZipFile(BytesIO(archive_bytes)) as archive:
            members: set[str] = set()
            for info in archive.infolist():
                name = info.filename[:-1] if info.is_dir() else info.filename
                normalized = _validate_relative_path(name, "runtime archive member")
                if normalized in members:
                    raise ValueError(f"runtime archive contains duplicate member {normalized}")
                mode = info.external_attr >> 16
                if stat.S_ISLNK(mode) or (mode and not (stat.S_ISREG(mode) or stat.S_ISDIR(mode))):
                    raise ValueError(f"runtime archive contains a non-regular member {normalized}")
                if info.flag_bits & 1:
                    raise ValueError("runtime archive contains an encrypted member")
                if not info.is_dir():
                    members.add(normalized)
            return members
    except zipfile.BadZipFile as error:
        raise ValueError("runtime artifact is not a valid ZIP archive") from error


def _extract_runtime_archive(archive_bytes: bytes, destination: Path) -> None:
    with zipfile.ZipFile(BytesIO(archive_bytes)) as archive:
        for info in archive.infolist():
            normalized = info.filename[:-1] if info.is_dir() else info.filename
            relative = _validate_relative_path(normalized, "runtime archive member")
            output = destination.joinpath(*PurePosixPath(relative).parts)
            if info.is_dir():
                output.mkdir(parents=True, exist_ok=True)
                continue
            output.parent.mkdir(parents=True, exist_ok=True)
            with archive.open(info) as source, output.open("xb") as target:
                while chunk := source.read(1024 * 1024):
                    target.write(chunk)
            mode = info.external_attr >> 16
            output.chmod((mode & 0o777) if mode else 0o644)


def _probe_runtime(executable: Path, manifest: dict[str, object], target: str) -> None:
    with tempfile.TemporaryDirectory(prefix="portemon-runtime-probe-") as directory:
        project = Path(directory)
        output = project / "runtime-info.json"
        (project / "conf.lua").write_text(
            "function love.conf(t)\n"
            "  t.modules.graphics = false\n"
            "  t.modules.window = false\n"
            "  t.modules.audio = false\n"
            "  t.modules.joystick = false\n"
            "  t.modules.physics = false\n"
            "  t.modules.video = false\n"
            "end\n",
            encoding="utf-8",
        )
        (project / "main.lua").write_text(
            "local info = assert(require('portemon.runtime').info())\n"
            "local output = assert(io.open(assert(os.getenv('PORTEMON_RUNTIME_PROBE_OUTPUT')), 'wb'))\n"
            "output:write(string.format('{\\\"protocol\\\":%d,\\\"inputDigest\\\":\\\"%s\\\",' ..\n"
            "  '\\\"assetContractSourceDigest\\\":\\\"%s\\\",\\\"loveCommit\\\":\\\"%s\\\",' ..\n"
            "  '\\\"target\\\":\\\"%s\\\"}', info.protocol, info.inputDigest,\n"
            "  info.assetContractSourceDigest, info.loveCommit, info.target))\n"
            "output:close()\n"
            "love.event.quit(0)\n",
            encoding="utf-8",
        )
        environment = os.environ.copy()
        environment["PORTEMON_RUNTIME_PROBE_OUTPUT"] = str(output)
        try:
            result = subprocess.run(
                [str(executable), str(project)],
                cwd=project,
                env=environment,
                check=False,
                capture_output=True,
                text=True,
                timeout=20,
            )
        except (OSError, subprocess.TimeoutExpired) as error:
            raise ValueError(f"runtime identity probe failed: {error}") from error
        if result.returncode != 0 or not output.is_file():
            raise ValueError("runtime identity probe did not produce a successful result")
        info = _strict_json_object(output.read_bytes(), "runtime identity probe")
        wanted = {
            "protocol": manifest["protocol"],
            "inputDigest": manifest["inputDigest"],
            "assetContractSourceDigest": manifest["assetContractSourceDigest"],
            "loveCommit": manifest["loveCommit"],
            "target": target,
        }
        if set(info) != set(wanted) or info != wanted:
            raise ValueError("runtime identity probe does not match the requested artifact")


def _lock_file(handle, *, acquire: bool) -> None:
    if os.name == "nt":
        import msvcrt

        handle.seek(0)
        if acquire:
            msvcrt.locking(handle.fileno(), msvcrt.LK_LOCK, 1)
        else:
            msvcrt.locking(handle.fileno(), msvcrt.LK_UNLCK, 1)
    else:
        fcntl.flock(handle.fileno(), fcntl.LOCK_EX if acquire else fcntl.LOCK_UN)


def _repository_root() -> Path:
    return Path(__file__).resolve().parents[1]


def _target_id() -> str:
    import platform

    if platform.system() == "Linux" and platform.machine().lower() in {"x86_64", "amd64"}:
        return "linux-x86_64"
    if platform.system() == "Windows" and platform.machine().lower() in {"x86_64", "amd64"}:
        return "windows-x86_64"
    if platform.system() == "Darwin":
        return "macos-universal"
    raise ValueError(f"unsupported runtime target: {platform.system()} {platform.machine()}")


def _producer_receipts(repository_root: Path) -> tuple[str, str]:
    module_path = repository_root / "scripts/packaging/producer_inputs.py"
    spec = importlib.util.spec_from_file_location("portemon_producer_inputs", module_path)
    if spec is None or spec.loader is None:
        raise ValueError("producer receipt implementation cannot be loaded")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    producer_digest = module.producer_digest(repository_root)
    asset_digest = hashlib.sha256(
        (repository_root / "libs/assets/src/DerivedAssetContract.lua").read_bytes()
    ).hexdigest()
    return producer_digest, asset_digest


def _cache_root() -> Path:
    base = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache"))
    return Path(os.environ.get("PORTEMON_RUNTIME_CACHE", base / "portemon/runtime"))


def _run_checked(
    arguments: list[str], *, cwd: Path | None = None, environment: dict[str, str] | None = None
) -> str:
    try:
        result = subprocess.run(
            arguments,
            cwd=cwd,
            env=environment,
            check=False,
            capture_output=True,
            text=True,
            timeout=1800,
        )
    except (OSError, subprocess.TimeoutExpired) as error:
        raise ValueError(f"could not run {arguments[0]}: {error}") from error
    if result.returncode != 0:
        detail = result.stderr.strip() or result.stdout.strip()
        raise ValueError(f"{arguments[0]} failed ({result.returncode}): {detail}")
    return result.stdout


def _love_source_pin(repository_root: Path) -> tuple[str, str, str]:
    pins = _strict_json_object((repository_root / "scripts/packaging/pins.json").read_bytes(), "pins")
    love = pins.get("love")
    if not isinstance(love, dict) or love.get("commit") != LOVE_COMMIT:
        raise ValueError("LÖVE source pin does not match the runtime engine commit")
    archive = love.get("archive")
    if not isinstance(archive, dict) or archive.get("algorithm") != "sha256":
        raise ValueError("LÖVE source archive pin is incomplete")
    digest = _require_digest(archive.get("value"), "LÖVE source archive digest", prefix=None)
    url = love.get("url")
    if not isinstance(url, str):
        raise ValueError("LÖVE source URL pin is missing")
    return LOVE_COMMIT, url, digest


def _stage_runtime_dependencies(repository_root: Path, *, target: str) -> dict[str, Path]:
    pins = _strict_json_object(
        (repository_root / "scripts/packaging/pins.json").read_bytes(), "pins"
    )
    dependencies = pins.get("runtime_dependencies")
    if not isinstance(dependencies, dict):
        raise ValueError("runtime dependency pins are missing")
    required = ["nlohmann_json", "mbedtls_digest"]
    if target == "windows-x86_64":
        required.append("love_windows_megasource")
    staged: dict[str, Path] = {}
    source_root = _cache_root() / "sources"
    source_root.mkdir(parents=True, exist_ok=True)
    for name in required:
        record = dependencies.get(name)
        if not isinstance(record, dict):
            raise ValueError(f"runtime dependency pin is missing: {name}")
        url = record.get("url")
        archive = record.get("archive")
        size = record.get("bytes")
        if not isinstance(url, str) or not isinstance(archive, dict):
            raise ValueError(f"runtime dependency pin is malformed: {name}")
        if archive.get("algorithm") != "sha256" or type(size) is not int or size < 0:
            raise ValueError(f"runtime dependency identity is incomplete: {name}")
        digest = _require_digest(archive.get("value"), f"{name} SHA-256", prefix=None)
        suffix = Path(urllib.parse.urlparse(url).path).name
        destination = source_root / f"{name}-{suffix}"
        if destination.is_file():
            contents = destination.read_bytes()
        else:
            contents = _download(url, size)
        if len(contents) != size or hashlib.sha256(contents).hexdigest() != digest:
            destination.unlink(missing_ok=True)
            raise ValueError(f"runtime dependency does not match its pin: {name}")
        if not destination.is_file():
            temporary = destination.with_name(f".{destination.name}.new")
            temporary.write_bytes(contents)
            os.replace(temporary, destination)
        if name == "nlohmann_json":
            include_dir = source_root / name
            include_dir.mkdir(parents=True, exist_ok=True)
            header = include_dir / "json.hpp"
            if header.is_symlink():
                raise ValueError("cached nlohmann/json header must not be a symbolic link")
            if not header.is_file() or header.read_bytes() != contents:
                temporary = header.with_name(".json.hpp.new")
                temporary.write_bytes(contents)
                os.replace(temporary, header)
            staged[name] = header
            continue
        if name == "mbedtls_digest":
            source_root_path = source_root / "mbedtls-3.6.8"
            marker = source_root_path / ".portemon-pin.json"
            if source_root_path.exists():
                metadata = _strict_json_object(marker.read_bytes(), "cached Mbed TLS marker")
                if metadata != {"archiveSha256": digest, "treeSha256": _tree_digest(source_root_path)}:
                    raise ValueError("cached Mbed TLS source differs from its verified pin")
            else:
                stage = Path(tempfile.mkdtemp(prefix=".mbedtls-3.6.8.new.", dir=source_root))
                try:
                    with tarfile.open(destination, "r:bz2") as archive:
                        roots = {
                            PurePosixPath(member.name).parts[0]
                            for member in archive.getmembers()
                            if member.name
                        }
                        if len(roots) != 1 or not next(iter(roots)).endswith("mbedtls-3.6.8"):
                            raise ValueError("pinned Mbed TLS archive has an unexpected root")
                        archive_root = next(iter(roots))
                        for member in archive.getmembers():
                            parts = PurePosixPath(member.name).parts
                            if not parts or parts[0] != archive_root or any(part in {".", ".."} for part in parts):
                                raise ValueError("pinned Mbed TLS archive contains an unsafe path")
                            relative = parts[1:]
                            if not relative:
                                continue
                            output = stage.joinpath(*relative)
                            if member.isdir():
                                output.mkdir(parents=True, exist_ok=True)
                            elif member.isfile():
                                output.parent.mkdir(parents=True, exist_ok=True)
                                content = archive.extractfile(member)
                                if content is None:
                                    raise ValueError("pinned Mbed TLS source cannot be read")
                                with content, output.open("xb") as target_file:
                                    shutil.copyfileobj(content, target_file)
                            else:
                                raise ValueError("pinned Mbed TLS archive has a non-regular path")
                    if not (stage / "library/sha1.c").is_file():
                        raise ValueError("pinned Mbed TLS omitted the digest source subset")
                    (stage / ".portemon-pin.json").write_text(
                        json.dumps(
                            {"archiveSha256": digest, "treeSha256": _tree_digest(stage)},
                            sort_keys=True,
                            separators=(",", ":"),
                        )
                        + "\n",
                        encoding="ascii",
                    )
                    os.replace(stage, source_root_path)
                except BaseException:
                    if stage.exists():
                        shutil.rmtree(stage)
                    raise
            staged[name] = source_root_path
            continue
        staged[name] = destination
    return staged


def _stage_love_source(repository_root: Path) -> Path:
    commit, url, digest = _love_source_pin(repository_root)
    sources = _cache_root() / "sources"
    destination = sources / f"love-{commit}"
    if (destination / "CMakeLists.txt").is_file() and (
        destination / "src/modules/love/love.cpp"
    ).is_file():
        marker = destination / ".portemon-source-pin.json"
        if marker.is_file():
            metadata = _strict_json_object(marker.read_bytes(), "cached LÖVE source marker")
            if (
                metadata == {"archiveSha256": digest, "treeSha256": _tree_digest(destination)}
            ):
                return destination
        if marker.is_file():
            raise ValueError("cached LÖVE source content does not match its verified marker")
        raise ValueError("cached LÖVE source is missing its verified pin marker")

    sources.mkdir(parents=True, exist_ok=True)
    archive_path = sources / f"love-{commit}.tar.gz"
    if archive_path.is_file() and hashlib.sha256(archive_path.read_bytes()).hexdigest() != digest:
        archive_path.unlink()
    if not archive_path.is_file():
        archive_path.write_bytes(_download(url, 128 * 1024 * 1024))
    if hashlib.sha256(archive_path.read_bytes()).hexdigest() != digest:
        archive_path.unlink(missing_ok=True)
        raise ValueError("downloaded LÖVE source does not match its pinned SHA-256")

    stage = Path(tempfile.mkdtemp(prefix=f".love-{commit}.new.", dir=sources))
    try:
        with tarfile.open(archive_path, "r:gz") as archive:
            members = archive.getmembers()
            roots = {PurePosixPath(member.name).parts[0] for member in members if member.name}
            if len(roots) != 1:
                raise ValueError("pinned LÖVE archive has an unexpected root")
            root_name = next(iter(roots))
            for member in members:
                parts = PurePosixPath(member.name).parts
                if not parts or parts[0] != root_name or any(part in {".", ".."} for part in parts):
                    raise ValueError("pinned LÖVE archive contains an unsafe path")
                relative_parts = parts[1:]
                if not relative_parts:
                    continue
                output = stage.joinpath(*relative_parts)
                if member.isdir():
                    output.mkdir(parents=True, exist_ok=True)
                elif member.isfile():
                    output.parent.mkdir(parents=True, exist_ok=True)
                    source = archive.extractfile(member)
                    if source is None:
                        raise ValueError("pinned LÖVE archive member cannot be read")
                    with source, output.open("xb") as target:
                        shutil.copyfileobj(source, target)
                    output.chmod(member.mode & 0o777)
                else:
                    raise ValueError("pinned LÖVE archive contains a non-regular member")
        if not (stage / "CMakeLists.txt").is_file():
            raise ValueError("pinned LÖVE source omitted its CMake project")
        marker = {
            "archiveSha256": digest,
            "treeSha256": _tree_digest(stage),
        }
        (stage / ".portemon-source-pin.json").write_text(
            json.dumps(marker, sort_keys=True, separators=(",", ":")) + "\n",
            encoding="ascii",
        )
        os.replace(stage, destination)
    except BaseException:
        if stage.exists():
            shutil.rmtree(stage)
        raise
    return destination


def _stage_love_android_source(repository_root: Path) -> Path:
    pins = _strict_json_object(
        (repository_root / "scripts/packaging/pins.json").read_bytes(), "pins"
    )
    pin = pins.get("love_android")
    if not isinstance(pin, dict) or not isinstance(pin.get("commit"), str):
        raise ValueError("pinned LÖVE Android source is missing its commit")
    commit = pin["commit"]
    url = pin.get("url")
    archive = pin.get("archive")
    if not isinstance(url, str) or not isinstance(archive, dict):
        raise ValueError("pinned LÖVE Android source is malformed")
    digest = _require_digest(archive.get("value"), "LÖVE Android source SHA-256", prefix=None)
    sources = _cache_root() / "sources"
    destination = sources / f"love-android-{commit}"
    lua_headers = destination / "love/src/jni/LuaJIT-2.1/src/lua.h"
    marker = destination / ".portemon-source-pin.json"
    if lua_headers.is_file():
        if not marker.is_file():
            raise ValueError("cached LÖVE Android source is missing its verified pin marker")
        metadata = _strict_json_object(marker.read_bytes(), "cached LÖVE Android source marker")
        if metadata != {"archiveSha256": digest, "treeSha256": _tree_digest(destination)}:
            raise ValueError("cached LÖVE Android source differs from its verified pin")
        return destination

    sources.mkdir(parents=True, exist_ok=True)
    archive_path = sources / f"love-android-{commit}.tar.gz"
    if archive_path.is_file() and hashlib.sha256(archive_path.read_bytes()).hexdigest() != digest:
        archive_path.unlink()
    if not archive_path.is_file():
        archive_path.write_bytes(_download(url, 128 * 1024 * 1024))
    if hashlib.sha256(archive_path.read_bytes()).hexdigest() != digest:
        archive_path.unlink(missing_ok=True)
        raise ValueError("downloaded LÖVE Android source does not match its pinned SHA-256")

    stage = Path(tempfile.mkdtemp(prefix=f".love-android-{commit}.new.", dir=sources))
    try:
        with tarfile.open(archive_path, "r:gz") as source_archive:
            members = source_archive.getmembers()
            roots = {PurePosixPath(member.name).parts[0] for member in members if member.name}
            if roots != {f"love-android-{commit}"}:
                raise ValueError("pinned LÖVE Android archive has an unexpected root")
            for member in members:
                parts = PurePosixPath(member.name).parts
                if not parts or parts[0] != f"love-android-{commit}" or any(
                    part in {".", ".."} for part in parts
                ):
                    raise ValueError("pinned LÖVE Android archive contains an unsafe path")
                relative = parts[1:]
                if not relative:
                    continue
                output = stage.joinpath(*relative)
                if member.isdir():
                    output.mkdir(parents=True, exist_ok=True)
                elif member.isfile():
                    output.parent.mkdir(parents=True, exist_ok=True)
                    source = source_archive.extractfile(member)
                    if source is None:
                        raise ValueError("pinned LÖVE Android source cannot be read")
                    with source, output.open("xb") as target_file:
                        shutil.copyfileobj(source, target_file)
                    output.chmod(member.mode & 0o777)
                else:
                    raise ValueError("pinned LÖVE Android archive contains a non-regular path")
        if not (stage / "love/src/jni/LuaJIT-2.1/src/lua.h").is_file():
            raise ValueError("pinned LÖVE Android source omitted its LuaJIT headers")
        (stage / ".portemon-source-pin.json").write_text(
            json.dumps(
                {"archiveSha256": digest, "treeSha256": _tree_digest(stage)},
                sort_keys=True,
                separators=(",", ":"),
            )
            + "\n",
            encoding="ascii",
        )
        os.replace(stage, destination)
    except BaseException:
        if stage.exists():
            shutil.rmtree(stage)
        raise
    return destination


def _stage_windows_megasource(repository_root: Path, archive_path: Path) -> Path:
    pins = _strict_json_object(
        (repository_root / "scripts/packaging/pins.json").read_bytes(), "pins"
    )
    dependency = pins["runtime_dependencies"]["love_windows_megasource"]
    commit = dependency["commit"]
    digest = dependency["archive"]["value"]
    sources = _cache_root() / "sources"
    destination = sources / f"love-windows-megasource-{commit}"
    marker = destination / ".portemon-source-pin.json"
    if (destination / "CMakeLists.txt").is_file():
        metadata = _strict_json_object(marker.read_bytes(), "cached Windows megasource marker")
        if metadata != {"archiveSha256": digest, "treeSha256": _tree_digest(destination)}:
            raise ValueError("cached Windows megasource differs from its verified pin")
        return destination
    if hashlib.sha256(archive_path.read_bytes()).hexdigest() != digest:
        raise ValueError("Windows megasource archive does not match its pin")
    stage = Path(tempfile.mkdtemp(prefix=f".love-windows-megasource-{commit}.new.", dir=sources))
    try:
        with tarfile.open(archive_path, "r:gz") as source_archive:
            members = source_archive.getmembers()
            roots = {PurePosixPath(member.name).parts[0] for member in members if member.name}
            if len(roots) != 1:
                raise ValueError("pinned Windows megasource archive has an unexpected root")
            root_name = next(iter(roots))
            for member in members:
                parts = PurePosixPath(member.name).parts
                if not parts or parts[0] != root_name or any(part in {".", ".."} for part in parts):
                    raise ValueError("pinned Windows megasource archive contains an unsafe path")
                relative = parts[1:]
                if not relative:
                    continue
                output = stage.joinpath(*relative)
                if member.isdir():
                    output.mkdir(parents=True, exist_ok=True)
                elif member.isfile():
                    output.parent.mkdir(parents=True, exist_ok=True)
                    source = source_archive.extractfile(member)
                    if source is None:
                        raise ValueError("pinned Windows megasource source cannot be read")
                    with source, output.open("xb") as target:
                        shutil.copyfileobj(source, target)
                    output.chmod(member.mode & 0o777)
                else:
                    raise ValueError("pinned Windows megasource has a non-regular member")
        if not (stage / "CMakeLists.txt").is_file() or not (stage / "libs").is_dir():
            raise ValueError("pinned Windows megasource omitted its CMake source layout")
        (stage / ".portemon-source-pin.json").write_text(
            json.dumps(
                {"archiveSha256": digest, "treeSha256": _tree_digest(stage)},
                sort_keys=True,
                separators=(",", ":"),
            )
            + "\n",
            encoding="ascii",
        )
        os.replace(stage, destination)
    except BaseException:
        if stage.exists():
            shutil.rmtree(stage)
        raise
    return destination


def _tree_digest(root: Path) -> str:
    records = bytearray()
    for path in sorted(root.rglob("*"), key=lambda item: item.relative_to(root).as_posix().encode()):
        if path.name in {
            ".portemon-source-pin.json",
            ".portemon-pin.json",
            ".portemon-runtime-source.json",
        }:
            continue
        relative = path.relative_to(root).as_posix()
        if path.is_symlink():
            raise ValueError(f"pinned source contains a symbolic link: {relative}")
        if path.is_file():
            records.extend(relative.encode("utf-8"))
            records.extend(b"\0")
            records.extend(hashlib.sha256(path.read_bytes()).hexdigest().encode("ascii"))
            records.extend(b"\n")
    return hashlib.sha256(records).hexdigest()


def _run_host_fixture(executable: Path, *, sanitizers: bool = False) -> None:
    with tempfile.TemporaryDirectory(prefix="portemon-runtime-host-test-") as directory:
        project = Path(directory)
        (project / "conf.lua").write_text(
            "function love.conf(t)\n"
            "  t.identity = 'portemon-runtime-test'\n"
            "  t.modules.graphics = false\n"
            "  t.modules.window = false\n"
            "  t.modules.audio = false\n"
            "  t.modules.joystick = false\n"
            "  t.modules.physics = false\n"
            "  t.modules.video = false\n"
            "end\n",
            encoding="utf-8",
        )
        (project / "main.lua").write_text(
            "function love.load()\n"
            "  assert(love.filesystem.createDirectory('runtime-host-tests'))\n"
            "  love.event.quit(0)\n"
            "end\n",
            encoding="utf-8",
        )
        environment = os.environ.copy()
        environment["PORTEMON_RUNTIME_RUN_HOST_TESTS"] = "1"
        data_home = project / "xdg-data"
        data_home.mkdir()
        environment["XDG_DATA_HOME"] = str(data_home)
        if sanitizers:
            environment["ASAN_OPTIONS"] = "detect_leaks=1:halt_on_error=1"
            environment["UBSAN_OPTIONS"] = "halt_on_error=1"
        try:
            result = subprocess.run(
                [str(executable), str(project)],
                cwd=project,
                env=environment,
                check=False,
                timeout=60,
            )
        except (OSError, subprocess.TimeoutExpired) as error:
            raise ValueError(f"actual LÖVE host fixture could not run: {error}") from error
        if result.returncode != 0:
            raise ValueError(f"actual LÖVE host fixture failed with status {result.returncode}")


def _build_linux_runtime(
    repository_root: Path,
    *,
    test_host: bool = False,
    configuration: str = "Release",
    sanitizers: bool = False,
    runtime_digest: str | None = None,
    build_identity: str | None = None,
) -> Path:
    target = "linux-x86_64"
    if _target_id() != target:
        raise ValueError("the local source-build recipe is available only on linux-x86_64")
    dependencies = _stage_runtime_dependencies(repository_root, target=target)
    love_source = _stage_love_source(repository_root)
    digest = runtime_digest or input_digest(repository_root)
    asset_digest = hashlib.sha256(
        (repository_root / "libs/assets/src/DerivedAssetContract.lua").read_bytes()
    ).hexdigest()
    build_root = _cache_root() / "build" / (build_identity or digest) / target
    source_copy = build_root / "source"
    build_dir = build_root / (
        f"host-tests-{configuration.lower()}" if test_host else "release"
    )
    build_root.mkdir(parents=True, exist_ok=True)
    _prepare_patched_love_source_copy(
        love_source,
        source_copy,
        repository_root / "scripts/packaging/runtime.patch",
    )

    configure = [
        "cmake",
        "-S",
        str(source_copy),
        "-B",
        str(build_dir),
        f"-DCMAKE_C_COMPILER={shutil.which('clang')}",
        f"-DCMAKE_CXX_COMPILER={shutil.which('clang++')}",
        f"-DPORTEMON_RUNTIME_SOURCE_DIR={repository_root / 'runtime'}",
        f"-DPORTEMON_RUNTIME_INPUT_DIGEST={digest}",
        f"-DPORTEMON_ASSET_CONTRACT_SOURCE_DIGEST={asset_digest}",
        f"-DPORTEMON_RUNTIME_TARGET={target}",
        f"-DPORTEMON_LOVE_SOURCE_DIR={source_copy}",
        f"-DPORTEMON_MBEDTLS_SOURCE_DIR={dependencies['mbedtls_digest']}",
        f"-DPORTEMON_JSON_INCLUDE_DIR={dependencies['nlohmann_json'].parent}",
        f"-DPORTEMON_RUNTIME_BUILD_TEST_HOST={'ON' if test_host else 'OFF'}",
        f"-DPORTEMON_RUNTIME_SANITIZERS={'ON' if sanitizers else 'OFF'}",
        f"-DBUILD_TESTING={'ON' if test_host else 'OFF'}",
        f"-DCMAKE_BUILD_TYPE={configuration}",
        "-DCMAKE_POSITION_INDEPENDENT_CODE=ON",
        "-DCMAKE_EXPORT_COMPILE_COMMANDS=ON",
    ]
    _run_checked(configure)
    if test_host:
        _run_checked(
            ["cmake", "--build", str(build_dir), "--target", "love", "portemon_runtime_tests", "-j2"]
        )
        test_environment = None
        if sanitizers:
            test_environment = os.environ.copy()
            test_environment["ASAN_OPTIONS"] = "detect_leaks=1:halt_on_error=1"
            test_environment["UBSAN_OPTIONS"] = "halt_on_error=1"
        _run_checked(
            ["ctest", "--test-dir", str(build_dir / "portemon-runtime"), "--output-on-failure"],
            environment=test_environment,
        )
        executable = build_dir / "love"
        if configuration == "Release":
            _run_host_fixture(executable, sanitizers=sanitizers)
        return executable

    _run_checked(["cmake", "--build", str(build_dir), "--target", "love", "-j2"])
    executable = build_dir / "love"
    library = build_dir / "liblove.so"
    if not executable.is_file() or not library.is_file():
        raise ValueError("source-built LÖVE omitted its executable or shared engine")
    package_root = build_root / "package"
    if package_root.exists():
        shutil.rmtree(package_root)
    (package_root / "bin").mkdir(parents=True)
    (package_root / "libexec").mkdir()
    (package_root / "lib").mkdir()
    shutil.copy2(executable, package_root / "libexec/love")
    shutil.copy2(library, package_root / "lib/liblove.so")
    wrapper = package_root / "bin/love"
    wrapper.write_text(
        "#!/bin/sh\n"
        'root="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"\n'
        'LD_LIBRARY_PATH="$root/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" '
        'exec "$root/libexec/love" "$@"\n',
        encoding="utf-8",
    )
    wrapper.chmod(0o755)
    archive_path = build_root / f"runtime-{target}.zip"
    with zipfile.ZipFile(
        archive_path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9
    ) as archive:
        for path in sorted(package_root.rglob("*")):
            if path.is_file():
                relative = path.relative_to(package_root).as_posix()
                archive.write(path, relative)
    archive_bytes = archive_path.read_bytes()
    manifest = {
        "schema": 1,
        "inputDigest": digest,
        "protocol": 1,
        "assetContractSourceDigest": asset_digest,
        "loveCommit": LOVE_COMMIT,
        "targets": [
            {
                "target": target,
                "filename": archive_path.name,
                "sizeBytes": len(archive_bytes),
                "sha256": hashlib.sha256(archive_bytes).hexdigest(),
                "executable": "bin/love",
                "buildTools": {
                    "cc": shutil.which(os.environ.get("CC", "cc")),
                    "cxx": shutil.which(os.environ.get("CXX", "clang++")),
                    "cmake": shutil.which("cmake"),
                    "linker": shutil.which("ld"),
                    "sdk": "linux-system",
                    "ndk": None,
                },
            }
        ],
    }
    manifest_bytes = json.dumps(manifest, sort_keys=True, separators=(",", ":")).encode("utf-8")
    manifest_path = build_root / "runtime-manifest.json"
    manifest_path.write_bytes(manifest_bytes)
    return install_artifact(
        _cache_root(),
        manifest_bytes,
        archive_bytes,
        expected_input_digest=digest,
        expected_asset_contract_digest=asset_digest,
        target=target,
    ) / "bin/love"


def _prepare_patched_love_source_copy(
    verified_source: Path, destination: Path, patch_path: Path
) -> None:
    """Prepare a private patched LÖVE tree, repairing only an exact pristine copy."""
    source_digest = _tree_digest(verified_source)
    patch_digest = hashlib.sha256(patch_path.read_bytes()).hexdigest()
    marker_path = destination / ".portemon-runtime-source.json"
    replace_pristine_copy = False
    if destination.is_symlink():
        raise ValueError("cached LÖVE build source must not be a symbolic link")
    if destination.exists():
        if not destination.is_dir():
            raise ValueError("cached LÖVE build source is not a directory")
        destination_digest = _tree_digest(destination)
        if destination_digest == source_digest:
            replace_pristine_copy = True
        else:
            if marker_path.is_symlink() or not marker_path.is_file():
                raise ValueError("cached LÖVE build source has no valid source marker")
            metadata = _strict_json_object(
                marker_path.read_bytes(), "cached LÖVE build source marker"
            )
            if set(metadata) != {"sourceTreeSha256", "patchSha256", "treeSha256"}:
                raise ValueError("cached LÖVE build source marker has invalid fields")
            if (
                metadata["sourceTreeSha256"] != source_digest
                or metadata["treeSha256"] != destination_digest
            ):
                raise ValueError("cached LÖVE build source does not match its source and patch")
            if metadata["patchSha256"] == patch_digest:
                _check_runtime_patch_applied(destination, patch_path)
                return
            replace_pristine_copy = True

    stage = Path(tempfile.mkdtemp(prefix=".love-runtime-source.new.", dir=destination.parent))
    shutil.rmtree(stage)
    try:
        shutil.copytree(verified_source, stage)
        _apply_runtime_patch(stage, patch_path)
        metadata = {
            "sourceTreeSha256": source_digest,
            "patchSha256": patch_digest,
            "treeSha256": _tree_digest(stage),
        }
        (stage / ".portemon-runtime-source.json").write_text(
            json.dumps(metadata, sort_keys=True, separators=(",", ":")) + "\n",
            encoding="ascii",
        )
        if replace_pristine_copy:
            shutil.rmtree(destination)
        os.replace(stage, destination)
    except BaseException:
        if stage.exists():
            shutil.rmtree(stage)
        raise


def _apply_runtime_patch(source: Path, patch_path: Path) -> None:
    _run_checked(
        [
            "patch",
            "--dry-run",
            "--batch",
            "--forward",
            "--fuzz=0",
            "-p1",
            "-i",
            str(patch_path),
        ],
        cwd=source,
    )
    _run_checked(
        ["patch", "--batch", "--forward", "--fuzz=0", "-p1", "-i", str(patch_path)],
        cwd=source,
    )
    _check_runtime_patch_applied(source, patch_path)


def _check_runtime_patch_applied(source: Path, patch_path: Path) -> None:
    _run_checked(
        [
            "patch",
            "--dry-run",
            "--batch",
            "--reverse",
            "--fuzz=0",
            "-p1",
            "-i",
            str(patch_path),
        ],
        cwd=source,
    )


def _publish_static_runtime(
    repository_root: Path,
    *,
    target: str,
    library: Path,
    library_path: str,
    build_tools: dict[str, str | None],
    build_identity: str,
) -> Path:
    runtime_digest = input_digest(repository_root)
    asset_digest = hashlib.sha256(
        (repository_root / "libs/assets/src/DerivedAssetContract.lua").read_bytes()
    ).hexdigest()
    build_root = _cache_root() / "build" / build_identity / target
    archive_path = build_root / f"runtime-{target}.zip"
    archive_path.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(archive_path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        info = zipfile.ZipInfo(library_path, date_time=(1980, 1, 1, 0, 0, 0))
        info.external_attr = 0o100644 << 16
        archive.writestr(info, library.read_bytes())
    archive_bytes = archive_path.read_bytes()
    manifest = {
        "schema": 1,
        "inputDigest": runtime_digest,
        "protocol": 1,
        "assetContractSourceDigest": asset_digest,
        "loveCommit": LOVE_COMMIT,
        "targets": [
            {
                "target": target,
                "filename": archive_path.name,
                "sizeBytes": len(archive_bytes),
                "sha256": hashlib.sha256(archive_bytes).hexdigest(),
                "executable": None,
                "buildTools": build_tools,
            }
        ],
    }
    manifest_bytes = json.dumps(manifest, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return install_artifact(
        _cache_root(),
        manifest_bytes,
        archive_bytes,
        expected_input_digest=runtime_digest,
        expected_asset_contract_digest=asset_digest,
        target=target,
    )


def _build_android_runtime(repository_root: Path, *, target: str) -> Path:
    abi = {
        "android-armeabi-v7a": "armeabi-v7a",
        "android-arm64-v8a": "arm64-v8a",
        "android-x86_64": "x86_64",
    }[target]
    ndk_root = Path(os.environ.get("ANDROID_NDK_HOME") or os.environ["ANDROID_NDK_ROOT"]).resolve()
    ndk_bin = ndk_root / "toolchains/llvm/prebuilt/linux-x86_64/bin"
    compiler = {
        "armeabi-v7a": ("armv7a-linux-androideabi21-clang", "armv7a-linux-androideabi21-clang++"),
        "arm64-v8a": ("aarch64-linux-android21-clang", "aarch64-linux-android21-clang++"),
        "x86_64": ("x86_64-linux-android21-clang", "x86_64-linux-android21-clang++"),
    }[abi]
    if not (ndk_bin / compiler[0]).is_file() or not (ndk_bin / compiler[1]).is_file():
        raise ValueError(f"Android NDK r28c omitted compilers for {abi}")

    dependencies = _stage_runtime_dependencies(repository_root, target=target)
    love_source = _stage_love_source(repository_root)
    android_source = _stage_love_android_source(repository_root)
    lua_include = android_source / "love/src/jni/LuaJIT-2.1/src"
    runtime_digest = input_digest(repository_root)
    build_identity = _mapping_digest(native_inputs(repository_root))
    build_dir = _cache_root() / "build" / build_identity / target / "release"
    configure = [
        "cmake",
        "-S",
        str(repository_root / "runtime"),
        "-B",
        str(build_dir),
        f"-DCMAKE_TOOLCHAIN_FILE={ndk_root / 'build/cmake/android.toolchain.cmake'}",
        f"-DANDROID_ABI={abi}",
        "-DANDROID_PLATFORM=android-21",
        "-DANDROID_STL=c++_shared",
        f"-DPORTEMON_LOVE_SOURCE_DIR={love_source}",
        f"-DPORTEMON_LUA_INCLUDE_DIR={lua_include}",
        f"-DPORTEMON_RUNTIME_INPUT_DIGEST={runtime_digest}",
        f"-DPORTEMON_ASSET_CONTRACT_SOURCE_DIGEST={hashlib.sha256((repository_root / 'libs/assets/src/DerivedAssetContract.lua').read_bytes()).hexdigest()}",
        f"-DPORTEMON_RUNTIME_TARGET={target}",
        f"-DPORTEMON_MBEDTLS_SOURCE_DIR={dependencies['mbedtls_digest']}",
        f"-DPORTEMON_JSON_INCLUDE_DIR={dependencies['nlohmann_json'].parent}",
        "-DCMAKE_BUILD_TYPE=Release",
        "-DCMAKE_POSITION_INDEPENDENT_CODE=ON",
    ]
    _run_checked(configure)
    _run_checked(["cmake", "--build", str(build_dir), "--target", "portemon_runtime", "-j2"])
    library = build_dir / "libportemon_runtime.a"
    if not library.is_file():
        raise ValueError(f"Android runtime build omitted its static archive for {abi}")
    build_tools = {
        "cc": str(ndk_bin / compiler[0]),
        "cxx": str(ndk_bin / compiler[1]),
        "cmake": shutil.which("cmake"),
        "linker": str(ndk_bin / "ld.lld"),
        "sdk": "android-21",
        "ndk": "28.2.13676358",
    }
    return _publish_static_runtime(
        repository_root,
        target=target,
        library=library,
        library_path=f"lib/{abi}/libportemon_runtime.a",
        build_tools=build_tools,
        build_identity=build_identity,
    )


def _build_apple_runtime(repository_root: Path, *, target: str) -> Path:
    configurations = {
        "macos-universal": ("macos", "macosx", "arm64;x86_64", "12.0", "macosx"),
        "ios-arm64": ("ios", "iphoneos", "arm64", "15.0", "iphoneos"),
        "ios-simulator-arm64": (
            "ios",
            "iphonesimulator",
            "arm64",
            "15.0",
            "iphonesimulator",
        ),
        "ios-simulator-x86_64": (
            "ios",
            "iphonesimulator",
            "x86_64",
            "15.0",
            "iphonesimulator",
        ),
    }
    platform, sdk, architectures, deployment, sdk_name = configurations[target]
    dependencies = _stage_runtime_dependencies(repository_root, target=target)
    runtime_digest = input_digest(repository_root)
    build_identity = _mapping_digest(native_inputs(repository_root))
    build_dir = _cache_root() / "build" / build_identity / target / "release"
    with tempfile.TemporaryDirectory(prefix="portemon-runtime-apple-source-") as temporary:
        love_source = Path(temporary) / "love-source"
        _run_checked(
            [
                "bash",
                str(repository_root / "scripts/packaging/stage_apple.sh"),
                "--platform",
                platform,
                "--output",
                str(love_source),
            ],
            cwd=repository_root,
        )
        patch_path = repository_root / "scripts/packaging/runtime.patch"
        _apply_runtime_patch(love_source, patch_path)
        lua_include = love_source / "platform/xcode"
        if platform == "macos":
            lua_include /= "macosx/Frameworks/Lua.framework/Headers"
        else:
            lua_include /= "ios/libraries/Lua.xcframework/ios-arm64/Headers"
        if not (lua_include / "lua.h").is_file():
            raise ValueError(f"pinned Apple dependencies omitted Lua headers for {target}")
        configure = [
            "cmake",
            "-G",
            "Xcode",
            "-S",
            str(repository_root / "runtime"),
            "-B",
            str(build_dir),
            f"-DCMAKE_OSX_SYSROOT={sdk}",
            f"-DCMAKE_OSX_ARCHITECTURES={architectures}",
            f"-DCMAKE_OSX_DEPLOYMENT_TARGET={deployment}",
            f"-DPORTEMON_LOVE_SOURCE_DIR={love_source}",
            f"-DPORTEMON_LUA_INCLUDE_DIR={lua_include}",
            f"-DPORTEMON_RUNTIME_INPUT_DIGEST={runtime_digest}",
            f"-DPORTEMON_ASSET_CONTRACT_SOURCE_DIGEST={hashlib.sha256((repository_root / 'libs/assets/src/DerivedAssetContract.lua').read_bytes()).hexdigest()}",
            f"-DPORTEMON_RUNTIME_TARGET={target}",
            f"-DPORTEMON_MBEDTLS_SOURCE_DIR={dependencies['mbedtls_digest']}",
            f"-DPORTEMON_JSON_INCLUDE_DIR={dependencies['nlohmann_json'].parent}",
            "-DCMAKE_BUILD_TYPE=Release",
            "-DCMAKE_POSITION_INDEPENDENT_CODE=ON",
        ]
        _run_checked(configure)
        _run_checked(
            ["cmake", "--build", str(build_dir), "--target", "portemon_runtime", "--config", "Release", "-j2"]
        )
        libraries = list(build_dir.rglob("libportemon_runtime.a"))
        if len(libraries) != 1:
            raise ValueError(f"Apple runtime build produced {len(libraries)} static archives for {target}")
        products = build_dir / "love-products"
        objects = build_dir / "love-objects"
        love_target = "love-macosx" if platform == "macos" else "love-ios"
        build_settings = [
            "xcodebuild",
            "-project",
            str(love_source / "platform/xcode/love.xcodeproj"),
            "-target",
            love_target,
            "-configuration",
            "Release",
            "-sdk",
            sdk,
            f"ARCHS={architectures}",
            f"ONLY_ACTIVE_ARCH={'NO' if platform == 'macos' else 'YES'}",
            f"OTHER_CPLUSPLUSFLAGS=$(inherited) -I{repository_root}",
            f"OTHER_LDFLAGS=$(inherited) -Wl,-force_load,{libraries[0]}",
            "CODE_SIGNING_ALLOWED=NO",
            "CODE_SIGNING_REQUIRED=NO",
            "CODE_SIGN_IDENTITY=",
            f"SYMROOT={products}",
            f"OBJROOT={objects}",
            "build",
        ]
        _run_checked(build_settings, cwd=repository_root)
        linked_apps = list(products.rglob("love.app"))
        if len(linked_apps) != 1:
            raise ValueError(f"Xcode did not produce one linked {target} application")
        linked_host = (
            linked_apps[0] / "Contents/MacOS/love"
            if platform == "macos"
            else linked_apps[0] / "love"
        )
        if not linked_host.is_file():
            raise ValueError(f"Xcode linked application omitted its host executable for {target}")
    cc = _run_checked(["xcrun", "--sdk", sdk_name, "--find", "clang"]).strip()
    cxx = _run_checked(["xcrun", "--sdk", sdk_name, "--find", "clang++"]).strip()
    linker = _run_checked(["xcrun", "--sdk", sdk_name, "--find", "ld"]).strip()
    sdk_version = _run_checked(["xcrun", "--sdk", sdk_name, "--show-sdk-version"]).strip()
    return _publish_static_runtime(
        repository_root,
        target=target,
        library=libraries[0],
        library_path="lib/libportemon_runtime.a",
        build_tools={
            "cc": cc,
            "cxx": cxx,
            "cmake": shutil.which("cmake"),
            "linker": linker,
            "sdk": f"{sdk_name}-{sdk_version}",
            "ndk": None,
        },
        build_identity=build_identity,
    )


def _build_windows_runtime(repository_root: Path) -> Path:
    target = "windows-x86_64"
    dependencies = _stage_runtime_dependencies(repository_root, target=target)
    love_source = _stage_love_source(repository_root)
    megasource = _stage_windows_megasource(repository_root, dependencies["love_windows_megasource"])
    runtime_digest = input_digest(repository_root)
    asset_digest = hashlib.sha256(
        (repository_root / "libs/assets/src/DerivedAssetContract.lua").read_bytes()
    ).hexdigest()
    build_identity = _mapping_digest(native_inputs(repository_root))
    build_root = _cache_root() / "build" / build_identity / target
    source_copy = build_root / "source"
    build_dir = build_root / "release"
    love_copy = source_copy / "libs/love"
    build_root.mkdir(parents=True, exist_ok=True)
    if source_copy.is_symlink():
        raise ValueError("cached Windows LÖVE build source must not be a symbolic link")
    if not source_copy.exists():
        shutil.copytree(
            megasource,
            source_copy,
            ignore=shutil.ignore_patterns(".portemon-source-pin.json"),
        )
    elif not source_copy.is_dir():
        raise ValueError("cached Windows LÖVE build source is not a directory")
    _prepare_patched_love_source_copy(
        love_source,
        love_copy,
        repository_root / "scripts/packaging/runtime.patch",
    )

    configure = [
        "cmake",
        "-G",
        "Visual Studio 17 2022",
        "-A",
        "x64",
        "-S",
        str(source_copy),
        "-B",
        str(build_dir),
        "-DMEGA=ON",
        f"-DPORTEMON_RUNTIME_SOURCE_DIR={repository_root / 'runtime'}",
        f"-DPORTEMON_RUNTIME_INPUT_DIGEST={runtime_digest}",
        f"-DPORTEMON_ASSET_CONTRACT_SOURCE_DIGEST={asset_digest}",
        f"-DPORTEMON_RUNTIME_TARGET={target}",
        f"-DPORTEMON_MBEDTLS_SOURCE_DIR={dependencies['mbedtls_digest']}",
        f"-DPORTEMON_JSON_INCLUDE_DIR={dependencies['nlohmann_json'].parent}",
        "-DCMAKE_POSITION_INDEPENDENT_CODE=ON",
        "-DCMAKE_EXPORT_COMPILE_COMMANDS=ON",
    ]
    _run_checked(configure)
    _run_checked(
        [
            "cmake",
            "--build",
            str(build_dir),
            "--target",
            "love/love",
            "love/lovec",
            "--config",
            "Release",
            "-j2",
        ]
    )
    install_root = build_root / "install"
    if install_root.exists():
        shutil.rmtree(install_root)
    _run_checked(
        ["cmake", "--install", str(build_dir), "--config", "Release", "--prefix", str(install_root)]
    )
    executables = list(install_root.rglob("love.exe"))
    if len(executables) != 1:
        raise ValueError("Windows MEGASOURCE install omitted its unique GUI host executable")
    package_root = build_root / "package"
    if package_root.exists():
        shutil.rmtree(package_root)
    binary_root = package_root / "bin"
    binary_root.mkdir(parents=True)
    for path in sorted(install_root.rglob("*")):
        if path.is_file() and (
            path.name == "love.exe" or path.suffix.lower() in {".dll", ".txt"}
        ):
            relative = path.relative_to(install_root)
            destination = binary_root / relative
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(path, destination)
    runtime_executable = binary_root / executables[0].relative_to(install_root)
    if runtime_executable.name != "love.exe":
        raise ValueError("Windows MEGASOURCE host executable has an unexpected install path")

    archive_path = build_root / f"runtime-{target}.zip"
    with zipfile.ZipFile(archive_path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for path in sorted(package_root.rglob("*")):
            if path.is_file():
                archive.write(path, path.relative_to(package_root).as_posix())
    archive_bytes = archive_path.read_bytes()
    manifest = {
        "schema": 1,
        "inputDigest": runtime_digest,
        "protocol": 1,
        "assetContractSourceDigest": asset_digest,
        "loveCommit": LOVE_COMMIT,
        "targets": [
            {
                "target": target,
                "filename": archive_path.name,
                "sizeBytes": len(archive_bytes),
                "sha256": hashlib.sha256(archive_bytes).hexdigest(),
                "executable": "bin/love.exe",
                "buildTools": {
                    "cc": shutil.which("cl"),
                    "cxx": shutil.which("cl"),
                    "cmake": shutil.which("cmake"),
                    "linker": shutil.which("link"),
                    "sdk": os.environ.get("WindowsSDKVersion", "windows-sdk-selected-by-vs"),
                    "ndk": None,
                },
            }
        ],
    }
    manifest_bytes = json.dumps(manifest, sort_keys=True, separators=(",", ":")).encode("utf-8")
    installed = install_artifact(
        _cache_root(),
        manifest_bytes,
        archive_bytes,
        expected_input_digest=runtime_digest,
        expected_asset_contract_digest=asset_digest,
        target=target,
    )
    return installed / "bin/love.exe"


# Bounded check-gate concurrency: the measured worst translation unit
# peaks near 0.85 GiB under clang-tidy, so four concurrent checks stay
# near 3.5 GiB even when every worker hits a worst-case file. Builds
# keep their separate -j2 discipline; this cap only bounds the
# independent format/tidy subprocesses.
_CHECK_PARALLELISM = 4


def _format_gate_inputs(files: dict[str, bytes], *, cwd: Path) -> None:
    paths = [path for path in files if Path(path).suffix in {".cpp", ".hpp"}]

    def check_one(path: str) -> str | None:
        try:
            result = subprocess.run(
                ["clang-format", "--dry-run", "--Werror", f"--assume-filename={path}"],
                input=files[path],
                check=False,
                capture_output=True,
                timeout=30,
                cwd=cwd,
            )
        except (OSError, subprocess.TimeoutExpired) as error:
            return f"clang-format could not check {path}: {error}"
        if result.returncode != 0:
            detail = result.stderr.decode("utf-8", errors="replace").strip()
            return f"clang-format rejected {path}: {detail}"
        return None

    with ThreadPoolExecutor(max_workers=_CHECK_PARALLELISM) as executor:
        failures = list(executor.map(check_one, paths))
    for failure in failures:
        if failure is not None:
            raise ValueError(failure)


def _export_index(repository_root: Path, destination: Path) -> None:
    destination.mkdir(parents=True, exist_ok=True)
    prefix = str(destination.resolve()) + os.sep
    _run_checked(["git", "-C", str(repository_root), "checkout-index", "--all", "--prefix", prefix])


def _export_revision(repository_root: Path, revision: str, destination: Path) -> None:
    destination.mkdir(parents=True, exist_ok=True)
    archive_bytes = _run_git(repository_root, "archive", "--format=tar", revision)
    with tarfile.open(fileobj=BytesIO(archive_bytes), mode="r:") as archive:
        for member in archive.getmembers():
            relative = PurePosixPath(member.name)
            if relative.is_absolute() or any(part in {"", ".", ".."} for part in relative.parts):
                raise ValueError("Git base archive contains an unsafe path")
            output = destination.joinpath(*relative.parts)
            if member.isdir():
                output.mkdir(parents=True, exist_ok=True)
            elif member.isfile():
                output.parent.mkdir(parents=True, exist_ok=True)
                source = archive.extractfile(member)
                if source is None:
                    raise ValueError("Git base archive member cannot be read")
                with source, output.open("xb") as target:
                    shutil.copyfileobj(source, target)
                output.chmod(member.mode & 0o777)
            else:
                raise ValueError("Git base archive contains a non-regular path")


def _run_clang_tidy(repository_root: Path, build_directory: Path) -> None:
    compile_database = build_directory / "compile_commands.json"
    if not compile_database.is_file():
        raise ValueError("CMake did not emit the native compilation database")
    commands = json.loads(compile_database.read_text(encoding="utf-8"))
    compiled = {Path(record["file"]).resolve() for record in commands}
    sources = sorted(
        list((repository_root / "runtime/src").rglob("*.cpp"))
        + list((repository_root / "runtime/tests").rglob("*.cpp"))
    )
    missing = [source for source in sources if source.resolve() not in compiled]
    if missing:
        raise ValueError(
            "native compilation database omits owned sources: "
            + ", ".join(str(source.relative_to(repository_root)) for source in missing)
        )
    def tidy_one(source: Path) -> str | None:
        try:
            _run_checked(["clang-tidy", "-p", str(build_directory), str(source)])
        except ValueError as error:
            return str(error)
        return None

    with ThreadPoolExecutor(max_workers=_CHECK_PARALLELISM) as executor:
        failures = list(executor.map(tidy_one, sources))
    for failure in failures:
        if failure is not None:
            raise ValueError(failure)


def _native_check(repository_root: Path, *, changed: bool, base: str | None) -> None:
    selected = (
        selected_gate_inputs(repository_root, base=base)
        if changed or base is not None
        else {"worktree": gate_inputs(repository_root)}
    )
    for name, files in selected.items():
        temporary_snapshot: Path | None = None
        if name == "worktree":
            snapshot = repository_root
            digest = input_digest(repository_root)
        elif name == "index":
            temporary_snapshot = Path(tempfile.mkdtemp(prefix="portemon-runtime-index-check-"))
            snapshot = temporary_snapshot
            _export_index(repository_root, snapshot)
            digest = input_digest(repository_root, view="index")
        elif name == "base":
            temporary_snapshot = Path(tempfile.mkdtemp(prefix="portemon-runtime-base-check-"))
            snapshot = temporary_snapshot
            assert base is not None
            _export_revision(repository_root, base, snapshot)
            digest = input_digest(repository_root, view="base", base=base)
        else:
            raise ValueError(f"unknown native check snapshot: {name}")
        try:
            _format_gate_inputs(files, cwd=snapshot)
            identity = _mapping_digest(files)
            _build_linux_runtime(
                snapshot,
                test_host=True,
                configuration="Release",
                runtime_digest=digest,
                build_identity=identity,
            )
            _run_clang_tidy(
                snapshot,
                _cache_root() / "build" / identity / _target_id() / "host-tests-release",
            )
        finally:
            if temporary_snapshot is not None:
                shutil.rmtree(temporary_snapshot)


def _resolve_for_root(repository_root: Path, target: str) -> Path:
    runtime_digest = input_digest(repository_root)
    _, asset_digest = _producer_receipts(repository_root)
    override_manifest = os.environ.get("PORTEMON_RUNTIME_OVERRIDE_MANIFEST")
    override_archive = os.environ.get("PORTEMON_RUNTIME_OVERRIDE")
    installed = resolve_runtime(
        _cache_root(),
        runtime_digest,
        asset_digest,
        target,
        override_manifest=Path(override_manifest) if override_manifest else None,
        override_archive=Path(override_archive) if override_archive else None,
    )
    manifest = _strict_json_object((installed / "runtime-manifest.json").read_bytes(), "runtime manifest")
    record = next(item for item in manifest["targets"] if item["target"] == target)
    executable = record["executable"]
    if not isinstance(executable, str):
        raise ValueError(f"runtime target {target} contains libraries but no runnable host")
    return installed / executable


def _require_native_tools(target: str | None = None, *, native_gates: bool = True) -> None:
    target = target or _target_id()
    required = ["cmake"]
    if native_gates:
        required.extend(("clang-format", "clang-tidy"))
    if target == "linux-x86_64":
        required.extend(("clang", "clang++"))
    elif target == "windows-x86_64":
        required.append("cl")
    elif target in {"macos-universal", "ios-arm64", "ios-simulator-arm64", "ios-simulator-x86_64"}:
        required.append("xcrun")
    elif target.startswith("android-"):
        ndk = os.environ.get("ANDROID_NDK_HOME") or os.environ.get("ANDROID_NDK_ROOT")
        if not ndk:
            raise ValueError("native setup requires Android NDK r28c via ANDROID_NDK_HOME")
        properties = Path(ndk) / "source.properties"
        if not properties.is_file() or "Pkg.Revision = 28.2.13676358" not in properties.read_text(
            encoding="utf-8"
        ):
            raise ValueError("native setup requires Android NDK r28c (28.2.13676358)")
    else:
        raise ValueError(f"unsupported runtime build target: {target}")
    missing = [name for name in required if shutil.which(name) is None]
    if missing:
        raise ValueError("native setup requires missing tools: " + ", ".join(missing))
    for name in required[1:]:
        try:
            arguments = [name] if name == "cl" else [name, "--version"]
            result = subprocess.run(
                arguments, check=False, capture_output=True, text=True, timeout=10
            )
        except (OSError, subprocess.TimeoutExpired) as error:
            raise ValueError(f"cannot inspect required tool {name}: {error}") from error
        expected = (
            "20.1.8"
            if name in {"clang-format", "clang-tidy", "clang", "clang++"}
            else None
        )
        if result.returncode != 0 or (expected is not None and expected not in result.stdout):
            if expected is not None:
                raise ValueError(f"native setup requires pinned LLVM 20.1.8 {name}")
            raise ValueError(f"native setup could not verify platform compiler {name}")
    try:
        cmake = subprocess.run(
            ["cmake", "--version"], check=False, capture_output=True, text=True, timeout=10
        )
    except (OSError, subprocess.TimeoutExpired) as error:
        raise ValueError(f"cannot inspect required tool cmake: {error}") from error
    if cmake.returncode != 0 or re.search(r"cmake version (\d+)\.(\d+)", cmake.stdout) is None:
        raise ValueError("native setup requires CMake 3.20 or newer")
    version = re.search(r"cmake version (\d+)\.(\d+)", cmake.stdout)
    assert version is not None
    if (int(version.group(1)), int(version.group(2))) < (3, 20):
        raise ValueError("native setup requires CMake 3.20 or newer")


def main(arguments: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Build, resolve and verify the embedded LÖVE runtime")
    subparsers = parser.add_subparsers(dest="command", required=True)
    subparsers.add_parser("key", help="print the current native runtime input digest")
    resolve_parser = subparsers.add_parser("resolve", help="resolve and print the verified runtime executable")
    resolve_parser.add_argument("--target", default=None)
    exec_parser = subparsers.add_parser("exec", help="run the verified project runtime")
    exec_parser.add_argument("--target", default=None)
    exec_parser.add_argument("arguments", nargs=argparse.REMAINDER)
    build_parser = subparsers.add_parser("build")
    build_parser.add_argument(
        "--target",
        required=True,
        choices=(
            "linux-x86_64",
            "windows-x86_64",
            "macos-universal",
            "ios-arm64",
            "ios-simulator-arm64",
            "ios-simulator-x86_64",
            "android-armeabi-v7a",
            "android-arm64-v8a",
            "android-x86_64",
        ),
    )
    subparsers.add_parser("setup")
    check_parser = subparsers.add_parser("check")
    check_selection = check_parser.add_mutually_exclusive_group()
    check_selection.add_argument("--changed", action="store_true")
    check_selection.add_argument("--base")
    test_parser = subparsers.add_parser("test")
    test_parser.add_argument("--sanitizers", action="store_true")
    options = parser.parse_args(arguments)
    root = _repository_root()
    try:
        if options.command == "key":
            print(input_digest(root))
            return 0
        if options.command in {"resolve", "exec"}:
            target = options.target or _target_id()
            try:
                executable = _resolve_for_root(root, target)
            except (OSError, ValueError, StopIteration) as error:
                raise ValueError(
                    f"{error}; build this native runtime explicitly with "
                    f"scripts/runtime.py build --target {target}"
                ) from error
            if options.command == "resolve":
                print(executable)
                return 0
            producer_digest, asset_digest = _producer_receipts(root)
            environment = os.environ.copy()
            environment.update(
                {
                    "PORTEMON_RUNTIME_INPUT_DIGEST": input_digest(root),
                    "PORTEMON_PRODUCER_DIGEST": producer_digest,
                    "PORTEMON_ASSET_CONTRACT_DIGEST": asset_digest,
                }
            )
            command_arguments = options.arguments
            if command_arguments[:1] == ["--"]:
                command_arguments = command_arguments[1:]
            return subprocess.run([str(executable), *command_arguments], env=environment, check=False).returncode
        if options.command == "setup":
            target = _target_id()
            _require_native_tools(target)
            source = _stage_love_source(root)
            dependencies = _stage_runtime_dependencies(root, target=target)
            if target.startswith("android-"):
                dependencies["love_android"] = _stage_love_android_source(root)
            elif target == "windows-x86_64":
                dependencies["love_windows_megasource"] = _stage_windows_megasource(
                    root, dependencies["love_windows_megasource"]
                )
            print(source)
            for dependency in dependencies.values():
                print(dependency)
            return 0
        if options.command == "build":
            _require_native_tools(options.target, native_gates=False)
            if options.target == "windows-x86_64":
                print(_build_windows_runtime(root))
                return 0
            if options.target.startswith("android-"):
                print(_build_android_runtime(root, target=options.target))
                return 0
            if options.target in {
                "macos-universal",
                "ios-arm64",
                "ios-simulator-arm64",
                "ios-simulator-x86_64",
            }:
                print(_build_apple_runtime(root, target=options.target))
                return 0
            if options.target != "linux-x86_64":
                raise ValueError(
                    f"source build recipe for {options.target} requires its platform SDK runner"
                )
            print(_build_linux_runtime(root))
            return 0
        if options.command == "check":
            if (options.changed or options.base) and not _has_native_changes(root, base=options.base):
                print("no native runtime or gate inputs changed")
                return 0
            _require_native_tools(_target_id())
            _native_check(root, changed=options.changed, base=options.base)
            return 0
        if options.command == "test":
            _require_native_tools(_target_id())
            if _target_id() != "linux-x86_64":
                raise ValueError("native tests require the Linux x86_64 host fixture runner")
            if options.sanitizers:
                _build_linux_runtime(root, test_host=True, configuration="Release", sanitizers=True)
            else:
                _build_linux_runtime(root, test_host=True, configuration="Debug")
                _build_linux_runtime(root, test_host=True, configuration="Release")
            return 0
    except (OSError, ValueError, StopIteration) as error:
        print(f"runtime: {error}", file=__import__("sys").stderr)
        return 2
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
