#!/usr/bin/env python3
"""Build-only native shell icon conversion and Windows resource inspection."""

from __future__ import annotations

import argparse
import json
import os
import struct
import sys
import tempfile
import warnings
from fractions import Fraction
from pathlib import Path
from typing import NoReturn


try:
    from PIL import Image
except ImportError:
    print("app_icon: Pillow is required (install scripts/packaging/icon-requirements.txt)", file=sys.stderr)
    raise SystemExit(1)


REPO_ROOT = Path(__file__).resolve().parents[2]
WINDOWS_ICON_SIZES = (16, 24, 32, 48, 64, 128, 256)
ANDROID_DENSITIES = (
    ("drawable-mdpi", 48),
    ("drawable-hdpi", 72),
    ("drawable-xhdpi", 96),
    ("drawable-xxhdpi", 144),
    ("drawable-xxxhdpi", 192),
)
MINIMUM_SOURCE_SIZE = 256


def fail(message: str, code: int = 1) -> NoReturn:
    print(f"app_icon: {message}", file=sys.stderr)
    raise SystemExit(code)


def resolve_source(raw: str) -> Path:
    candidate = Path(raw)
    if not candidate.is_absolute():
        candidate = REPO_ROOT / candidate
    return candidate


def validate_source(path: Path) -> Image.Image:
    if not path.is_file():
        fail(f"source image does not exist: {path}")
    try:
        raw = path.read_bytes()
    except OSError as error:
        fail(f"cannot read source image {path}: {error}")
    if raw[:8] != b"\x89PNG\r\n\x1a\n":
        fail(f"source image is not a PNG: {path}")
    if b"acTL" in raw:
        fail(f"source image must be a single still frame: {path}")
    try:
        with warnings.catch_warnings():
            warnings.simplefilter("error", Image.DecompressionBombWarning)
            probe = Image.open(path)
            if probe.format != "PNG":
                fail(f"source image is not a PNG: {path}")
            if getattr(probe, "is_animated", False) or getattr(probe, "n_frames", 1) != 1:
                fail(f"source image must be a single still frame: {path}")
            probe.verify()
        with warnings.catch_warnings():
            warnings.simplefilter("error", Image.DecompressionBombWarning)
            image = Image.open(path)
            image.load()
    except SystemExit:
        raise
    except (Image.DecompressionBombWarning, Image.DecompressionBombError) as error:
        fail(f"source image exceeds safe decode limits: {error}")
    except Exception as error:
        fail(f"source image is corrupt or truncated: {error}")
    if image.format != "PNG":
        fail(f"source image is not a PNG: {path}")
    if getattr(image, "is_animated", False) or getattr(image, "n_frames", 1) != 1:
        fail(f"source image must be a single still frame: {path}")
    width, height = image.size
    if width != height:
        fail(f"source image must be square, found {width}x{height}: {path}")
    if width < MINIMUM_SOURCE_SIZE:
        fail(f"source image must be at least {MINIMUM_SOURCE_SIZE}x{MINIMUM_SOURCE_SIZE}, found {width}x{height}: {path}")
    rgba = image.convert("RGBA")
    alpha = rgba.getchannel("A")
    if alpha.getextrema() == (0, 0):
        fail(f"source image is completely transparent and unusable: {path}")
    return rgba


def render_variant(image: Image.Image, size: int, opaque: bool) -> Image.Image:
    if size >= image.size[0]:
        resample = Image.Resampling.NEAREST
    else:
        resample = Image.Resampling.LANCZOS
    resized = image.resize((size, size), resample)
    if not opaque:
        return resized
    background = Image.new("RGBA", resized.size, (255, 255, 255, 255))
    return Image.alpha_composite(background, resized).convert("RGB")


def atomic_replace(target: Path, writer) -> None:
    target.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temporary_name = tempfile.mkstemp(
        prefix=target.name + ".", suffix=".tmp", dir=str(target.parent)
    )
    try:
        with os.fdopen(descriptor, "wb") as handle:
            writer(handle)
        os.replace(temporary_name, target)
    except BaseException:
        try:
            os.unlink(temporary_name)
        except OSError:
            pass
        raise


def write_png(image: Image.Image, target: Path) -> None:
    def _write(handle) -> None:
        with tempfile.NamedTemporaryFile(suffix=".png", delete=False) as staged:
            staged_name = staged.name
        try:
            image.save(staged_name, format="PNG")
            with open(staged_name, "rb") as source:
                handle.write(source.read())
        finally:
            try:
                os.unlink(staged_name)
            except OSError:
                pass

    atomic_replace(target, _write)


def build_windows(source: Image.Image, output: Path) -> None:
    def _write(handle) -> None:
        with tempfile.NamedTemporaryFile(suffix=".ico", delete=False) as staged:
            staged_name = staged.name
        try:
            source.save(
                staged_name,
                format="ICO",
                sizes=[(size, size) for size in WINDOWS_ICON_SIZES],
            )
            with open(staged_name, "rb") as ico:
                handle.write(ico.read())
        finally:
            try:
                os.unlink(staged_name)
            except OSError:
                pass

    atomic_replace(output, _write)


def build_linux(source: Image.Image, output: Path) -> None:
    write_png(render_variant(source, 256, opaque=False), output)


def build_android(source: Image.Image, output: Path) -> None:
    for qualifier, size in ANDROID_DENSITIES:
        target = output / "app" / "src" / "main" / "res" / qualifier / "love.png"
        write_png(render_variant(source, size, opaque=False), target)


def parse_catalog_entry(entry: object, index: int) -> tuple[int, str, str, dict]:
    if not isinstance(entry, dict):
        fail(f"catalog entry {index} must be an object")
    assert isinstance(entry, dict)
    try:
        raw_size = str(entry["size"])
        raw_scale = str(entry["scale"])
    except KeyError:
        fail(f"catalog entry {index} is missing its size or scale")
    parts = raw_size.split("x")
    if len(parts) != 2:
        fail(f"catalog entry {index} has an unexpected size {raw_size!r}")
    try:
        width_points = Fraction(parts[0])
        height_points = Fraction(parts[1])
    except (ValueError, ZeroDivisionError):
        fail(f"catalog entry {index} has an unexpected size {raw_size!r}")
    if width_points != height_points or width_points <= 0:
        fail(f"catalog entry {index} has a non-square size {raw_size!r}")
    if not raw_scale.endswith("x"):
        fail(f"catalog entry {index} has an unexpected scale {raw_scale!r}")
    try:
        scale = int(raw_scale[:-1])
    except ValueError:
        fail(f"catalog entry {index} has an unexpected scale {raw_scale!r}")
    pixels = width_points * scale
    if pixels.denominator != 1 or pixels <= 0:
        fail(f"catalog entry {index} has a non-integral pixel size {raw_size!r} at {raw_scale!r}")
    return int(pixels), parts[0], raw_scale, entry


def check_filename(name: object, index: int) -> str:
    if not isinstance(name, str) or not name:
        fail(f"catalog entry {index} has an unsafe filename {name!r}")
    assert isinstance(name, str)
    if "/" in name or "\\" in name or name in (".", "..") or Path(name).name != name:
        fail(f"catalog entry {index} has an unsafe filename {name!r}")
    return name


def build_apple(source: Image.Image, output: Path, *, opaque: bool) -> None:
    contents_path = output / "Contents.json"
    if not contents_path.is_file():
        fail(f"catalog is missing its Contents.json: {output}")
    try:
        catalog = json.loads(contents_path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        fail(f"catalog Contents.json is unreadable: {error}")
    if not isinstance(catalog, dict) or not isinstance(catalog.get("images"), list):
        fail(f"catalog Contents.json has no image table: {contents_path}")
    parsed: list[tuple[int, str, dict]] = []
    for index, entry in enumerate(catalog["images"]):
        pixels, raw_points, raw_scale, mapping = parse_catalog_entry(entry, index)
        filename = mapping.get("filename")
        if filename is None or filename == "":
            filename = f"icon-{raw_points}pt@{raw_scale}.png"
            mapping["filename"] = filename
        else:
            check_filename(filename, index)
        parsed.append((pixels, str(filename), mapping))
    by_name: dict[str, int] = {}
    for pixels, filename, _ in parsed:
        if filename in by_name and by_name[filename] != pixels:
            fail(f"catalog filename {filename!r} maps to conflicting pixel sizes")
        by_name[filename] = pixels
    rendered: dict[str, Image.Image] = {}
    for filename, pixels in by_name.items():
        rendered[filename] = render_variant(source, pixels, opaque=opaque)
    for filename, image in rendered.items():
        write_png(image, output / filename)
    contents_path.write_text(json.dumps(catalog, indent=2) + "\n", encoding="utf-8")
    for filename in by_name:
        if not (output / filename).is_file():
            fail(f"catalog entry has no image file: {filename}")


def parse_ico_frames(data: bytes) -> dict[int, bytes]:
    if len(data) < 6:
        fail("expected icon file is not an ICO image")
    _reserved, kind, count = struct.unpack("<HHH", data[:6])
    if kind != 1 or count == 0 or len(data) < 6 + count * 16:
        fail("expected icon file is not an ICO image")
    frames: dict[int, bytes] = {}
    for index in range(count):
        entry = data[6 + index * 16:6 + (index + 1) * 16]
        width_byte, height_byte, _, _, _, _, size, offset = struct.unpack("<BBBBHHII", entry)
        declared = width_byte if width_byte != 0 else 256
        if (height_byte if height_byte != 0 else 256) != declared:
            fail("expected icon file has a non-square frame")
        if offset + size > len(data) or size == 0:
            fail("expected icon file has a truncated frame")
        frames[declared] = data[offset:offset + size]
    return frames


def verify_windows(executable: Path, expected_ico: Path) -> None:
    if not executable.is_file():
        fail(f"executable does not exist: {executable}")
    if not expected_ico.is_file():
        fail(f"expected icon does not exist: {expected_ico}")
    if os.name != "nt":
        fail("Windows resource verification requires a Windows host")
    try:
        expected = parse_ico_frames(expected_ico.read_bytes())
    except OSError as error:
        fail(f"cannot read expected icon: {error}")
    if sorted(expected) != sorted(WINDOWS_ICON_SIZES):
        fail("expected icon must carry the full multiresolution frame set")
    import ctypes
    from ctypes import wintypes

    kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel32.LoadLibraryExW.argtypes = [wintypes.LPCWSTR, wintypes.HANDLE, wintypes.DWORD]
    kernel32.LoadLibraryExW.restype = wintypes.HMODULE
    kernel32.FreeLibrary.argtypes = [wintypes.HMODULE]
    kernel32.FreeLibrary.restype = wintypes.BOOL
    kernel32.FindResourceW.argtypes = [wintypes.HMODULE, ctypes.c_void_p, ctypes.c_void_p]
    kernel32.FindResourceW.restype = wintypes.HRSRC
    kernel32.LoadResource.argtypes = [wintypes.HMODULE, wintypes.HRSRC]
    kernel32.LoadResource.restype = wintypes.HGLOBAL
    kernel32.LockResource.argtypes = [wintypes.HGLOBAL]
    kernel32.LockResource.restype = ctypes.c_void_p
    kernel32.SizeofResource.argtypes = [wintypes.HMODULE, wintypes.HRSRC]
    kernel32.SizeofResource.restype = wintypes.DWORD

    LOAD_LIBRARY_AS_DATAFILE = 0x00000002
    LOAD_LIBRARY_AS_IMAGE_RESOURCE = 0x00000020
    RT_GROUP_ICON = 14
    RT_ICON = 3

    handle = kernel32.LoadLibraryExW(
        str(executable), None, LOAD_LIBRARY_AS_DATAFILE | LOAD_LIBRARY_AS_IMAGE_RESOURCE
    )
    if not handle:
        fail(f"cannot map executable resources: {executable}")
    try:
        groups = _read_resource_group(
            kernel32, handle, RT_GROUP_ICON, wintypes, ctypes
        )
        if not groups:
            fail("executable carries no icon group resource")
        for group_name, group_data in groups:
            _verify_group(
                kernel32, handle, group_name, group_data, expected, RT_ICON, wintypes, ctypes
            )
    finally:
        kernel32.FreeLibrary(handle)


def _read_resource_group(kernel32, handle, group_type, wintypes, ctypes) -> list[tuple[int, bytes]]:
    found: list[tuple[int, bytes]] = []

    @ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HMODULE, ctypes.c_void_p, wintypes.LPARAM)
    def callback(_module, name, _parameter):  # noqa: ANN001, ANN202
        identifier = ctypes.cast(name, ctypes.c_void_p).value
        if identifier is None or identifier >> 16 != 0:
            fail("executable uses string icon group names, which this verifier does not accept")
        resource = kernel32.FindResourceW(handle, identifier, group_type)
        if not resource:
            fail("cannot locate executable icon group resource")
        loaded = kernel32.LoadResource(handle, resource)
        size = kernel32.SizeofResource(handle, resource)
        address = kernel32.LockResource(loaded)
        if not address or not size:
            fail("cannot read executable icon group resource")
        found.append((identifier, ctypes.string_at(address, size)))
        return True

    kernel32.EnumResourceNamesW.argtypes = [
        wintypes.HMODULE, ctypes.c_void_p, ctypes.c_void_p, wintypes.LPARAM
    ]
    kernel32.EnumResourceNamesW.restype = wintypes.BOOL
    if not kernel32.EnumResourceNamesW(handle, group_type, callback, 0):
        fail("executable carries no icon group resource")
    return found


def _resource_bytes(kernel32, handle, name: int, resource_type: int, wintypes) -> bytes:
    import ctypes

    resource = kernel32.FindResourceW(handle, name, resource_type)
    if not resource:
        fail(f"executable icon group references a missing icon resource {name}")
    loaded = kernel32.LoadResource(handle, resource)
    size = kernel32.SizeofResource(handle, resource)
    address = kernel32.LockResource(loaded)
    if not address or not size:
        fail(f"cannot read executable icon resource {name}")
    return ctypes.string_at(address, size)


def _verify_group(kernel32, handle, group_name: int, group_data: bytes, expected, icon_type, wintypes, ctypes) -> None:
    if len(group_data) < 6:
        fail(f"executable icon group {group_name} is truncated")
    _reserved, kind, count = struct.unpack("<HHH", group_data[:6])
    if kind != 1 or count == 0 or len(group_data) < 6 + count * 14:
        fail(f"executable icon group {group_name} is not an icon group")
    seen: set[int] = set()
    for index in range(count):
        entry = group_data[6 + index * 14:6 + (index + 1) * 14]
        width_byte, height_byte, _, _, _, _, _, icon_id = struct.unpack("<BBBBHHIH", entry)
        declared = width_byte if width_byte != 0 else 256
        if (height_byte if height_byte != 0 else 256) != declared:
            fail(f"executable icon group {group_name} has a non-square entry")
        seen.add(declared)
        actual = _resource_bytes(kernel32, handle, icon_id, icon_type, wintypes)
        wanted = expected.get(declared)
        if wanted is None:
            fail(f"executable icon group {group_name} carries an unexpected {declared}px entry")
        if actual[:8] == b"\x89PNG\r\n\x1a\n":
            if actual != wanted:
                fail(f"executable {declared}px icon bytes differ from the generated frame")
        else:
            _compare_dib_pixels(actual, wanted, declared, group_name)
    if seen != set(expected):
        fail(
            f"executable icon group {group_name} covers {sorted(seen)}, "
            f"expected {sorted(expected)}"
        )


def _compare_dib_pixels(actual: bytes, wanted_png: bytes, declared: int, group_name: int) -> None:
    import io

    if len(actual) < 40:
        fail(f"executable icon group {group_name} has a truncated {declared}px entry")
    images = Image.open(io.BytesIO(wanted_png)).convert("RGBA")
    header = struct.pack("<H", 0x4D42) + struct.pack("<I", 14 + len(actual)) + b"\x00\x00\x00\x00" + struct.pack("<I", 14 + 40)
    candidate = Image.open(io.BytesIO(header + actual)).convert("RGBA")
    if candidate.size != (declared, declared) or candidate.tobytes() != images.tobytes():
        fail(f"executable {declared}px icon pixels differ from the generated frame")


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Build-only native shell icon conversion.")
    parser.add_argument("--source", default=None)
    parser.add_argument("--platform", default=None)
    parser.add_argument("--output", default=None)
    parser.add_argument("--validate-only", action="store_true")
    parser.add_argument("--verify-windows", default=None)
    parser.add_argument("--expected-ico", default=None)
    args = parser.parse_args(argv)

    if args.verify_windows is not None or args.expected_ico is not None:
        if (
            args.verify_windows is None
            or args.expected_ico is None
            or args.source is not None
            or args.platform is not None
            or args.output is not None
            or args.validate_only
        ):
            fail("resource verification needs exactly --verify-windows EXE --expected-ico ICO", code=2)
        verify_windows(Path(args.verify_windows), Path(args.expected_ico))
        return 0

    if args.validate_only:
        if args.source is None or args.platform is not None or args.output is not None:
            fail("validation mode needs exactly --validate-only --source PATH", code=2)
        validate_source(resolve_source(args.source))
        return 0

    if args.source is None or args.platform is None or args.output is None:
        fail("generation needs exactly --source PATH --platform NAME --output PATH", code=2)
    if args.platform not in ("windows", "linux", "android", "macos", "ios"):
        fail(f"unknown platform {args.platform!r}", code=2)
    source_path = resolve_source(args.source)
    output_path = Path(args.output)
    if not output_path.is_absolute():
        output_path = (Path.cwd() / output_path).resolve()
    else:
        output_path = output_path.resolve()
    if output_path == source_path.resolve() if source_path.exists() else False:
        fail("output must not alias the source image", code=2)
    try:
        inside = output_path in source_path.resolve().parents
    except OSError:
        inside = False
    if inside:
        fail("output must not alias the source image", code=2)
    image = validate_source(source_path)
    if args.platform == "windows":
        build_windows(image, output_path)
    elif args.platform == "linux":
        build_linux(image, output_path)
    elif args.platform == "android":
        build_android(image, output_path)
    elif args.platform == "macos":
        build_apple(image, output_path, opaque=False)
    else:
        build_apple(image, output_path, opaque=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
