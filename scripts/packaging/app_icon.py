#!/usr/bin/env python3
"""Build-only native shell icon conversion."""

from __future__ import annotations

import argparse
import json
import os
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
    atomic_replace(target, lambda handle: image.save(handle, format="PNG"))


def build_windows(source: Image.Image, output: Path) -> None:
    atomic_replace(
        output,
        lambda handle: source.save(handle, format="ICO", sizes=[(size, size) for size in WINDOWS_ICON_SIZES]),
    )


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


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Build-only native shell icon conversion.")
    parser.add_argument("--source", default=None)
    parser.add_argument("--platform", default=None)
    parser.add_argument("--output", default=None)
    parser.add_argument("--validate-only", action="store_true")
    args = parser.parse_args(argv)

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
