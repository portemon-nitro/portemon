#!/usr/bin/env python3
"""Build one deterministic, ROM-independent LÖVE source payload."""

from __future__ import annotations

import argparse
import os
from pathlib import Path
import re
import sys
import tempfile
import zipfile


SOURCE_TREES = (
    "app/src",
    "game/src",
    "game/hgss/src",
    "romdump/src",
    "data/manifests",
    "data/scripts/manifests",
    "data/scripts/overrides",
)
FONT_FILES = (
    "assets/fonts/galmuri/Galmuri9.ttf",
    "assets/fonts/galmuri/Galmuri11.ttf",
    "assets/fonts/galmuri/Galmuri11-Bold.ttf",
    "assets/fonts/galmuri/LICENSE.txt",
)
AUDIO_FILES = tuple(
    f"assets/audio/launcher/{name}.ogg" for name in ("boot", "focus", "confirm", "back", "error")
) + ("assets/audio/launcher/README.md",)
MAIN_MENU_ICON_FILES = (
    "assets/ui/mainmenu/sign-out-left.png",
    "assets/ui/mainmenu/LICENSE.phosphor.txt",
)
INPUT_GLYPH_FILES = (
    "assets/ui/input/tilemap_white_packed.png",
    "assets/ui/input/LICENSE.kenney.txt",
)
BOOT_LOGO_FILE = "assets/logo.png"
REQUIRED_FILES = (
    "app/main.lua",
    "app/conf.lua",
    "LICENSE",
    "app/src/BuildInfo.lua",
    "gen4/script.lua",
    "gen4/battle.lua",
    *FONT_FILES,
    *AUDIO_FILES,
    BOOT_LOGO_FILE,
    *MAIN_MENU_ICON_FILES,
    *INPUT_GLYPH_FILES,
)
SEMVER_IDENTIFIER = r"[0-9A-Za-z-]+"
SEMVER_NUMBER = r"(?:0|[1-9][0-9]*)"
SEMVER_PRERELEASE = rf"(?:{SEMVER_NUMBER}|[0-9]*[A-Za-z-][0-9A-Za-z-]*)"
VERSION = re.compile(
    rf"{SEMVER_NUMBER}\.{SEMVER_NUMBER}\.{SEMVER_NUMBER}"
    rf"(?:-{SEMVER_PRERELEASE}(?:\.{SEMVER_PRERELEASE})*)?"
    rf"(?:\+{SEMVER_IDENTIFIER}(?:\.{SEMVER_IDENTIFIER})*)?"
)
COMMIT = re.compile(r"[0-9a-f]{40}")
FIXED_TIME = (1980, 1, 1, 0, 0, 0)

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from scripts.packaging import producer_inputs


def source_files(root: Path) -> list[str]:
    names = {"main.lua", "conf.lua"}
    for tree in SOURCE_TREES:
        base = root / tree
        if not base.is_dir():
            raise ValueError(f"required runtime source tree is missing: {tree}")
        for path in base.rglob("*"):
            if path.is_symlink():
                raise ValueError(f"runtime source must be a regular file: {path.relative_to(root).as_posix()}")
            if path.is_file():
                names.add(path.relative_to(root).as_posix())
    libraries = root / "libs"
    if not libraries.is_dir():
        raise ValueError("required runtime library tree is missing: libs")
    for library in sorted(libraries.glob("*/src")):
        if not library.is_dir():
            continue
        for path in library.rglob("*"):
            if path.is_symlink():
                raise ValueError(f"runtime source must be a regular file: {path.relative_to(root).as_posix()}")
            if path.is_file():
                names.add(path.relative_to(root).as_posix())
    names.update(REQUIRED_FILES[2:])
    names.difference_update(("app/main.lua", "app/conf.lua"))
    return sorted(names)


def validate_identity(version: str) -> None:
    if version != "dev" and VERSION.fullmatch(version) is None:
        raise ValueError("version must be dev or a complete semantic version")


def build_identity(
    version: str,
    runtime_protocol: int,
    runtime_input_digest: str,
    asset_contract_source_digest: str,
) -> bytes:
    if runtime_protocol != 1:
        raise ValueError("unsupported native runtime protocol")
    if re.fullmatch(r"[0-9a-f]{64}", runtime_input_digest) is None:
        raise ValueError("runtime input digest must be lowercase SHA-256")
    if re.fullmatch(r"[0-9a-f]{64}", asset_contract_source_digest) is None:
        raise ValueError("asset-contract source digest must be lowercase SHA-256")
    return (
        "-- Immutable installed source identity; release packaging stamps a staging copy.\n\n"
        + "return {\n"
        + f'  version = "{version}",\n'
        + f"  runtimeProtocol = {runtime_protocol},\n"
        + f'  runtimeInputDigest = "{runtime_input_digest}",\n'
        + f'  assetContractSourceDigest = "{asset_contract_source_digest}",\n'
        + "}\n"
    ).encode()


def atomic_write(path: Path, data: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temporary = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(descriptor, "wb") as handle:
            handle.write(data)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def build(
    root: Path,
    output: Path,
    listing: Path | None,
    version: str,
    runtime_protocol: int,
    runtime_input_digest: str,
    asset_contract_source_digest: str,
) -> None:
    validate_identity(version)
    if listing is not None and listing.resolve() == output.resolve():
        raise ValueError("payload output and listing must be different files")
    stamp_source = root / producer_inputs.STAMP_PATH
    if stamp_source.exists() or stamp_source.is_symlink():
        raise ValueError("producer receipt is generated for staging and must not exist in source")
    producer_inputs.validate_roots(root)
    names = source_files(root)
    for path in (root / "gen4").rglob("*"):
        if path.is_symlink():
            raise ValueError(f"runtime source must be a regular file: {path.relative_to(root).as_posix()}")
        if path.is_file():
            names.append(path.relative_to(root).as_posix())
    names = sorted(set(names) | {producer_inputs.STAMP_PATH})
    for relative in REQUIRED_FILES:
        path = root / relative
        if not path.is_file() or path.is_symlink():
            raise ValueError(f"required runtime source is missing: {relative}")
    producer_captured = producer_inputs.capture_sources(root)
    source_members: dict[str, str] = {
        relative: "app/" + relative if relative in ("main.lua", "conf.lua") else relative
        for relative in names
        if relative != producer_inputs.STAMP_PATH
    }
    packaged_sources = set(source_members.values())
    missing_producer_members = sorted(set(producer_captured) - packaged_sources)
    if missing_producer_members:
        raise ValueError(
            "producer inputs are not included in the runtime payload: "
            + ", ".join(missing_producer_members)
        )
    captured: dict[str, bytes] = {}
    for relative, source in source_members.items():
        if source in producer_captured:
            captured[relative] = producer_captured[source]
        else:
            captured[relative] = (root / source).read_bytes()
    captured_producer = {source: producer_captured[source] for source in producer_captured}
    lua_digest = producer_inputs.producer_digest_from_captured(captured_producer)
    asset_contract_digest = producer_inputs.source_digest(
        captured_producer, "libs/assets/src/DerivedAssetContract.lua"
    )
    if asset_contract_digest != asset_contract_source_digest:
        raise ValueError("asset-contract source digest does not match captured payload bytes")
    identity_bytes = build_identity(
        version, runtime_protocol, runtime_input_digest, asset_contract_source_digest
    )
    captured["app/src/BuildInfo.lua"] = identity_bytes
    captured[producer_inputs.STAMP_PATH] = producer_inputs.stamp_bytes(
        lua_digest, asset_contract_source_digest
    )

    output.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temporary_name = tempfile.mkstemp(prefix=f".{output.name}.", dir=output.parent)
    os.close(descriptor)
    temporary = Path(temporary_name)
    try:
        with zipfile.ZipFile(temporary, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
            for relative in names:
                data = captured[relative]
                info = zipfile.ZipInfo(relative, FIXED_TIME)
                info.compress_type = zipfile.ZIP_DEFLATED
                info.create_system = 3
                info.external_attr = 0o100644 << 16
                archive.writestr(info, data, compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
        with zipfile.ZipFile(temporary) as archive:
            if archive.namelist() != names or archive.testzip() is not None:
                raise ValueError("payload verification failed")
            for relative in ("main.lua", "conf.lua", *REQUIRED_FILES[2:]):
                if relative not in archive.namelist():
                    raise ValueError(f"payload verification omitted {relative}")
            identity = archive.read("app/src/BuildInfo.lua").decode("utf-8")
            if f'version = "{version}"' not in identity:
                raise ValueError("payload identity verification failed")
            if f'runtimeInputDigest = "{runtime_input_digest}"' not in identity:
                raise ValueError("payload runtime identity verification failed")
            if archive.read(producer_inputs.STAMP_PATH) != captured[producer_inputs.STAMP_PATH]:
                raise ValueError("producer receipt verification failed")
        os.replace(temporary, output)
        if listing is not None:
            listing.parent.mkdir(parents=True, exist_ok=True)
            atomic_write(listing, ("\n".join(names) + "\n").encode("utf-8"))
    finally:
        temporary.unlink(missing_ok=True)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", required=True)
    parser.add_argument("--runtime-protocol", required=True, type=int)
    parser.add_argument("--runtime-input-digest", required=True)
    parser.add_argument("--asset-contract-source-digest", required=True)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--listing", type=Path)
    args = parser.parse_args(argv)
    root = Path(__file__).resolve().parents[1]
    try:
        build(
            root,
            args.output.resolve(),
            args.listing.resolve() if args.listing else None,
            args.version,
            args.runtime_protocol,
            args.runtime_input_digest,
            args.asset_contract_source_digest,
        )
    except (OSError, ValueError, zipfile.BadZipFile) as error:
        print(f"pack_love: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
