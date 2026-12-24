#!/usr/bin/env python3
"""Producer source receipt generation."""

from __future__ import annotations

import hashlib
from pathlib import Path
import stat
from typing import Mapping


def _load_source_roots() -> tuple[str, ...]:
    roots_path = Path(__file__).resolve().parent / "producer-roots.txt"
    try:
        lines = roots_path.read_text(encoding="utf-8").splitlines()
    except (OSError, UnicodeDecodeError) as error:
        raise ValueError(f"producer roots list cannot be read: {error}") from error
    roots: list[str] = []
    for line in lines:
        if not line or "\r" in line or "\\" in line:
            raise ValueError(f"producer roots list contains an invalid entry: {line!r}")
        if line in roots:
            raise ValueError(f"producer roots list repeats a root: {line}")
        parts = line.split("/")
        if line.startswith("/") or any(part in {"", ".", ".."} for part in parts):
            raise ValueError(f"producer roots list contains an invalid entry: {line!r}")
        roots.append(line)
    if not roots:
        raise ValueError("producer roots list is empty")
    return tuple(roots)


SOURCE_ROOTS = _load_source_roots()


STAMP_PATH = "data/manifests/producer_stamp.lua"


def validate_roots(root: Path) -> None:
    """Require every existing producer tree and reject a linked tree."""
    for relative_root in SOURCE_ROOTS:
        base = root / relative_root
        if base.is_symlink() or not base.is_dir():
            raise ValueError(f"required producer source root is missing or not a directory: {relative_root}")


def capture_sources(root: Path) -> dict[str, bytes]:
    """Capture the producer files whose bytes define a generated-asset build."""
    captured: dict[str, bytes] = {}
    validate_roots(root)
    for relative_root in SOURCE_ROOTS:
        base = root / relative_root
        for path in base.rglob("*"):
            relative = path.relative_to(root).as_posix()
            if path.is_symlink():
                raise ValueError(f"producer source must not be a symlink: {relative}")
            mode = path.lstat().st_mode
            if stat.S_ISDIR(mode):
                continue
            if not stat.S_ISREG(mode):
                raise ValueError(f"producer source is not a regular file: {relative}")
            if relative == STAMP_PATH:
                continue
            if any(character in relative for character in ("\t", "\n", "\r", "\\", "\0")):
                raise ValueError(f"producer path contains a reserved character: {relative!r}")
            try:
                captured[relative] = path.read_bytes()
            except OSError as error:
                raise ValueError(f"cannot read producer source {relative}: {error}") from error
    return captured


def producer_digest(root: Path) -> str:
    """Hash sorted repository-relative paths and their captured raw bytes."""
    return producer_digest_from_captured(capture_sources(root))


def producer_digest_from_captured(captured: Mapping[str, bytes]) -> str:
    """Hash producer members from the same byte snapshot used by a packer."""
    records = bytearray()
    for relative in sorted(captured, key=lambda item: item.encode("utf-8")):
        data_digest = hashlib.sha256(captured[relative]).hexdigest()
        records.extend(relative.encode("utf-8"))
        records.extend(b"\t")
        records.extend(data_digest.encode("ascii"))
        records.extend(b"\n")
    return "d" + hashlib.sha256(records).hexdigest()


def source_digest(captured: Mapping[str, bytes], relative: str) -> str:
    """Hash one captured source member without rereading the worktree."""
    try:
        contents = captured[relative]
    except KeyError as error:
        raise ValueError(f"captured source is missing: {relative}") from error
    return hashlib.sha256(contents).hexdigest()


def stamp_bytes(lua_digest: str, asset_contract_source_digest: str) -> bytes:
    """Serialize the staging-only producer receipt as exact Lua data."""
    if len(lua_digest) != 65 or not lua_digest.startswith("d"):
        raise ValueError("Lua producer digest must be d-prefixed SHA-256")
    if any(character not in "0123456789abcdef" for character in lua_digest[1:]):
        raise ValueError("Lua producer digest must be lowercase hexadecimal")
    if len(asset_contract_source_digest) != 64 or any(
        character not in "0123456789abcdef" for character in asset_contract_source_digest
    ):
        raise ValueError("asset-contract source digest must be lowercase SHA-256")
    return (
        "return { schema = 1, luaDigest = \""
        + lua_digest
        + "\", assetContractSourceDigest = \""
        + asset_contract_source_digest
        + "\" }\n"
    ).encode("utf-8")
