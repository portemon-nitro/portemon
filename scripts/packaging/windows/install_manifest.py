#!/usr/bin/env python3
"""Windows install inventory: deterministic manifest generation and ZIP verification.

The manifest names every packaged regular file so the running updater can
tell release-owned files apart from user files beside the executable. Both
the Lua staging worker and the detached native helper parse this same
strict format; this module owns generation and raw package verification.

Schema (LF text, UTF-8 without BOM)::

    PORTEMON-INSTALL-1
    version<TAB><full version>
    file<TAB><decimal bytes><TAB><64 lowercase sha256><TAB><relative path>

Paths use ``/``, are sorted by casefold, are unique case-insensitively, and
never escape the package root. Only :mod:`pathlib`, :mod:`hashlib`, and
:mod:`zipfile` are used; nothing here runs on the player's machine.
"""

from __future__ import annotations

import argparse
import hashlib
import os
import re
import stat
import sys
import zipfile
from pathlib import Path


HEADER = "PORTEMON-INSTALL-1"
MANIFEST_NAME = "portemon-install.tsv"
PRODUCT_EXE = "Portemon Nitro.exe"
HELPER_EXE = "portemon-update.exe"
ROOT_NAME = "Portemon Nitro"

MAX_FILES = 4096
MAX_TOTAL_BYTES = 1024 * 1024 * 1024
MAX_MANIFEST_BYTES = 1024 * 1024

_VERSION_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9.+_-]*")
_DOS_DEVICES = frozenset(
    ["CON", "PRN", "AUX", "NUL"]
    + [f"COM{i}" for i in range(1, 10)]
    + [f"LPT{i}" for i in range(1, 10)]
)
_HEX = frozenset("0123456789abcdef")


class ManifestError(ValueError):
    """A hostile or malformed inventory, stage tree, or package."""


def check_entry_path(path: str) -> str:
    """Validate one manifest/package relative path, returning it unchanged."""
    if not isinstance(path, str) or path == "":
        raise ManifestError("inventory path is empty")
    if "\\" in path or ":" in path:
        raise ManifestError(f"inventory path uses a forbidden separator: {path!r}")
    if path.startswith("/"):
        raise ManifestError(f"inventory path is absolute: {path!r}")
    for character in path:
        code = ord(character)
        if code < 0x20 or code == 0x7F:
            raise ManifestError(f"inventory path holds a control character: {path!r}")
    parts = path.split("/")
    for part in parts:
        if part in ("", ".", ".."):
            raise ManifestError(f"inventory path escapes its root: {path!r}")
        if part.endswith(" ") or part.endswith("."):
            raise ManifestError(f"inventory path keeps a trailing space or dot: {path!r}")
        stem = part.split(".", 1)[0].upper()
        if stem in _DOS_DEVICES:
            raise ManifestError(f"inventory path uses a reserved device name: {path!r}")
        if len(part.encode("utf-8")) > 255:
            raise ManifestError(f"inventory path component is too long: {path!r}")
    return path


def check_executable_set(paths: list[str]) -> None:
    """Require exactly the product and helper executables, no stray binaries."""
    required = {PRODUCT_EXE.casefold(), HELPER_EXE.casefold()}
    actual = {path.casefold() for path in paths if path.lower().endswith(".exe")}
    if PRODUCT_EXE.casefold() not in {path.casefold() for path in paths}:
        raise ManifestError("inventory is missing the product executable")
    if HELPER_EXE.casefold() not in {path.casefold() for path in paths}:
        raise ManifestError("inventory is missing the detached helper executable")
    if actual != required:
        raise ManifestError("inventory carries an unexpected executable")


def parse_manifest(text: str, version: str) -> list[tuple[str, int, str]]:
    """Parse manifest text into ``(path, size, sha256)`` triples, strictly."""
    if not isinstance(text, str):
        raise ManifestError("inventory is not text")
    if "\r" in text:
        raise ManifestError("inventory must use LF line endings")
    lines = text.split("\n")
    if len(lines) < 3 or lines[-1] != "" or lines[-2] == "":
        raise ManifestError("inventory must end with exactly one newline")
    body = lines[:-1]
    if body[0] != HEADER:
        raise ManifestError("inventory header is wrong")
    version_fields = body[1].split("\t")
    if len(version_fields) != 2 or version_fields[0] != "version" or version_fields[1] != version:
        raise ManifestError("inventory version does not match the release")
    entries: list[tuple[str, int, str]] = []
    total = 0
    previous_fold: str | None = None
    for line in body[2:]:
        fields = line.split("\t")
        if len(fields) != 4 or fields[0] != "file":
            raise ManifestError(f"inventory line is malformed: {line!r}")
        _, size_text, sha, path = fields
        if not size_text.isdigit() or str(int(size_text)) != size_text:
            raise ManifestError(f"inventory size is not canonical decimal: {line!r}")
        size = int(size_text)
        if size > MAX_TOTAL_BYTES:
            raise ManifestError(f"inventory file is oversized: {line!r}")
        if len(sha) != 64 or any(character not in _HEX for character in sha):
            raise ManifestError(f"inventory digest is not lowercase hex: {line!r}")
        check_entry_path(path)
        fold = path.casefold()
        if previous_fold is not None and fold <= previous_fold:
            raise ManifestError("inventory entries must be sorted without duplicates")
        previous_fold = fold
        entries.append((path, size, sha))
        total += size
    if len(entries) > MAX_FILES:
        raise ManifestError("inventory names too many files")
    if total > MAX_TOTAL_BYTES:
        raise ManifestError("inventory is too large")
    check_executable_set([path for path, _, _ in entries])
    return entries


def render_manifest(version: str, hashed: list[tuple[str, int, str]]) -> str:
    """Render canonical manifest text for sorted ``(path, size, sha)`` rows."""
    lines = [HEADER, f"version\t{version}"]
    for path, size, sha in hashed:
        lines.append(f"file\t{size}\t{sha}\t{path}")
    return "\n".join(lines) + "\n"


def check_version(version: str) -> str:
    if not isinstance(version, str) or not _VERSION_RE.fullmatch(version):
        raise ManifestError(f"release version is malformed: {version!r}")
    return version


def build_manifest(root: Path | str, version: str) -> str:
    """Inventory the staged tree and write its manifest; return the text."""
    check_version(version)
    base = Path(os.fspath(root))
    if not base.is_dir():
        raise ManifestError(f"stage root is not a directory: {base}")
    hashed: list[tuple[str, int, str]] = []
    total = 0
    for member in sorted(base.rglob("*")):
        if member.is_symlink():
            raise ManifestError(f"stage tree holds a link: {member}")
        if member.is_dir():
            continue
        if not member.is_file():
            raise ManifestError(f"stage tree holds a non-regular file: {member}")
        relative = member.relative_to(base).as_posix()
        if relative == MANIFEST_NAME:
            continue
        check_entry_path(relative)
        payload = member.read_bytes()
        digest = hashlib.sha256(payload).hexdigest()
        hashed.append((relative, len(payload), digest))
        total += len(payload)
    folds = sorted(path.casefold() for path, _, _ in hashed)
    if len(set(folds)) != len(folds):
        raise ManifestError("stage tree collides case-insensitively")
    hashed.sort(key=lambda row: row[0].casefold())
    if len(hashed) > MAX_FILES:
        raise ManifestError("stage tree holds too many files")
    if total > MAX_TOTAL_BYTES:
        raise ManifestError("stage tree is too large")
    check_executable_set([path for path, _, _ in hashed])
    text = render_manifest(version, hashed)
    raw = text.encode("utf-8")
    if len(raw) > MAX_MANIFEST_BYTES:
        raise ManifestError("inventory exceeds its size bound")
    (base / MANIFEST_NAME).write_bytes(raw)
    return text


def _zip_entry_kind(info: zipfile.ZipInfo) -> str:
    mode = (info.external_attr >> 16) & 0o170000
    if mode == 0:
        return "unknown"
    if stat.S_ISLNK(mode):
        return "link"
    if stat.S_ISDIR(mode):
        return "directory"
    if stat.S_ISREG(mode):
        return "file"
    return "special"


def verify_zip(path: Path | str, version: str) -> bool:
    """Verify the raw package against its own inventory; True when exact."""
    check_version(version)
    package = Path(os.fspath(path))
    try:
        archive = zipfile.ZipFile(package)
    except zipfile.BadZipFile as failure:
        raise ManifestError(f"package is not a ZIP archive: {failure}") from failure
    with archive:
        if archive.testzip() is not None:
            raise ManifestError("package CRC verification failed")
        by_name: dict[str, zipfile.ZipInfo] = {}
        for info in archive.infolist():
            name = info.filename
            if (
                name == ""
                or name.startswith("/")
                or name.startswith("\\")
                or "\\" in name
                or re.match(r"^[A-Za-z]:", name) is not None
            ):
                raise ManifestError(f"package member escapes its root: {name!r}")
            parts = name.split("/")
            trailing = parts[-1] == ""
            components = parts[:-1] if trailing else parts
            if len(components) == 0 or components[0] != ROOT_NAME:
                raise ManifestError(f"package member is outside the product root: {name!r}")
            for part in components[1:]:
                if part in ("", ".", ".."):
                    raise ManifestError(f"package member escapes its root: {name!r}")
            if trailing:
                continue
            if _zip_entry_kind(info) in ("link", "special"):
                raise ManifestError(f"package member is not a regular file: {name!r}")
            relative = "/".join(components[1:])
            check_entry_path(relative)
            if name in by_name:
                raise ManifestError(f"package member is duplicated: {name!r}")
            by_name[name] = info
        manifest_name = ROOT_NAME + "/" + MANIFEST_NAME
        manifest_info = by_name.get(manifest_name)
        if manifest_info is None:
            raise ManifestError("package is missing its inventory")
        raw = archive.read(manifest_name)
        if len(raw) > MAX_MANIFEST_BYTES:
            raise ManifestError("inventory exceeds its size bound")
        try:
            text = raw.decode("utf-8")
        except UnicodeDecodeError as failure:
            raise ManifestError(f"inventory is not UTF-8: {failure}") from failure
        entries = parse_manifest(text, version)
        if text != render_manifest(version, [(path, size, sha) for path, size, sha in entries]):
            raise ManifestError("inventory is not in canonical form")
        folds = sorted(path.casefold() for path, _, _ in entries)
        if len(set(folds)) != len(folds):
            raise ManifestError("inventory collides case-insensitively")
        listed = {ROOT_NAME + "/" + path for path, _, _ in entries}
        if set(by_name) != listed | {manifest_name}:
            missing = sorted(listed | {manifest_name} - set(by_name))
            extra = sorted(set(by_name) - listed - {manifest_name})
            if missing:
                raise ManifestError(f"package is missing inventoried files: {missing[0]!r}")
            raise ManifestError(f"package holds unlisted files: {extra[0]!r}")
        for entry_path, size, sha in entries:
            info = by_name[ROOT_NAME + "/" + entry_path]
            if info.file_size != size:
                raise ManifestError(f"package file size differs: {entry_path!r}")
            digest = hashlib.sha256()
            with archive.open(info) as handle:
                for chunk in iter(lambda: handle.read(1024 * 1024), b""):
                    digest.update(chunk)
            if digest.hexdigest() != sha:
                raise ManifestError(f"package file hash differs: {entry_path!r}")
    return True


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Build or verify the Windows install inventory.")
    sub = parser.add_subparsers(dest="command", required=True)
    build = sub.add_parser("build", help="inventory a staged tree")
    build.add_argument("--root", required=True)
    build.add_argument("--version", required=True)
    verify = sub.add_parser("verify", help="verify a raw package ZIP")
    verify.add_argument("--zip", required=True)
    verify.add_argument("--version", required=True)
    arguments = parser.parse_args(argv)
    try:
        if arguments.command == "build":
            text = build_manifest(Path(arguments.root), arguments.version)
            sys.stdout.write(text)
        else:
            verify_zip(Path(arguments.zip), arguments.version)
            print("inventory verification passed")
    except ManifestError as failure:
        print(f"install_manifest: {failure}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
