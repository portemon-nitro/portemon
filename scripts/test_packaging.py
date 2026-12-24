#!/usr/bin/env python3
"""Black-box portable payload and release packaging contracts."""

from __future__ import annotations

from pathlib import Path
import argparse
import hashlib
import importlib.util
import json
import os
import plistlib
import re
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import textwrap
import time
import unittest
from unittest import mock
import zipfile
import zlib


REPO_ROOT = Path(__file__).resolve().parents[1]
PACKER = REPO_ROOT / "scripts" / "pack_love.py"
ANDROID_BUILDER = REPO_ROOT / "scripts" / "build_android.sh"
MACOS_METADATA = REPO_ROOT / "scripts" / "packaging" / "macos_metadata.py"
SMOKE_ENVIRONMENT = REPO_ROOT / "scripts" / "packaging" / "smoke_environment.py"
SMOKE_ENVIRONMENT_SPEC = importlib.util.spec_from_file_location(
    "portemon_smoke_environment", SMOKE_ENVIRONMENT
)
assert SMOKE_ENVIRONMENT_SPEC is not None and SMOKE_ENVIRONMENT_SPEC.loader is not None
SMOKE_ENVIRONMENT_MODULE = importlib.util.module_from_spec(SMOKE_ENVIRONMENT_SPEC)
SMOKE_ENVIRONMENT_SPEC.loader.exec_module(SMOKE_ENVIRONMENT_MODULE)
SMOKE_RUNNER = REPO_ROOT / "scripts" / "packaging" / "smoke.sh"
UPDATE_HELPER_TESTS = REPO_ROOT / "scripts" / "packaging" / "windows" / "test_update_helper.py"
UPDATE_HELPER_TESTS_SPEC = importlib.util.spec_from_file_location(
    "portemon_update_helper_tests", UPDATE_HELPER_TESTS
)
assert UPDATE_HELPER_TESTS_SPEC is not None and UPDATE_HELPER_TESTS_SPEC.loader is not None
UPDATE_HELPER_TESTS_MODULE = importlib.util.module_from_spec(UPDATE_HELPER_TESTS_SPEC)
UPDATE_HELPER_TESTS_SPEC.loader.exec_module(UPDATE_HELPER_TESTS_MODULE)
InstallManifestFixtureTest = UPDATE_HELPER_TESTS_MODULE.InstallManifestFixtureTest
DetachedHelperNativeTest = UPDATE_HELPER_TESTS_MODULE.DetachedHelperNativeTest
NFD_BUILDER = REPO_ROOT / "scripts" / "packaging" / "build_nfd.py"
APPLE_STAGE = REPO_ROOT / "scripts" / "packaging" / "stage_apple.sh"
MACOS_BUILDER = REPO_ROOT / "scripts" / "build_macos.sh"
IOS_BUILDER = REPO_ROOT / "scripts" / "build_ios.sh"
IOS_SMOKE_DRIVER = REPO_ROOT / "scripts" / "packaging" / "ios" / "smoke.sh"
RELEASE_WORKFLOW = REPO_ROOT / ".github" / "workflows" / "release.yml"
RUNTIME_WORKFLOW = REPO_ROOT / ".github" / "workflows" / "runtime.yml"
CI_WORKFLOW = REPO_ROOT / ".github" / "workflows" / "ci.yml"
RUNTIME_TARGETS = (
    "android-arm64-v8a",
    "android-armeabi-v7a",
    "android-x86_64",
    "ios-arm64",
    "ios-simulator-arm64",
    "ios-simulator-x86_64",
    "linux-x86_64",
    "macos-universal",
    "windows-x86_64",
)
MACOS_JIT_PROBE_MARKER = "MACOS_JIT_SMOKE_OK"
RELEASE_VERSION = "0.1.0-alpha.1"
RUNTIME_INPUT_DIGEST = "1" * 64
ASSET_CONTRACT_SOURCE_DIGEST = hashlib.sha256(
    (REPO_ROOT / "libs/assets/src/NativeAssetContract.lua").read_bytes()
).hexdigest()
PRODUCER_INPUTS_SPEC = importlib.util.spec_from_file_location(
    "portemon_producer_inputs", REPO_ROOT / "scripts" / "packaging" / "producer_inputs.py"
)
assert PRODUCER_INPUTS_SPEC is not None and PRODUCER_INPUTS_SPEC.loader is not None
PRODUCER_INPUTS_MODULE = importlib.util.module_from_spec(PRODUCER_INPUTS_SPEC)
PRODUCER_INPUTS_SPEC.loader.exec_module(PRODUCER_INPUTS_MODULE)
APPIMAGE_HEADER = b"#!/bin/sh\n" + bytes(4096)
ANDROID_SIGNING_VARIABLES = (
    "PORTEMON_ANDROID_KEYSTORE",
    "PORTEMON_ANDROID_KEYSTORE_PASSWORD",
    "PORTEMON_ANDROID_KEY_ALIAS",
    "PORTEMON_ANDROID_KEY_PASSWORD",
)

SOURCE_FILES = (
    "app/main.lua",
    "app/conf.lua",
    "app/src/BuildInfo.lua",
    "gen4/script.lua",
    "gen4/battle.lua",
    "app/src/App.lua",
    "app/src/launcher/NativeRomPicker.lua",
    "game/src/WindowConfig.lua",
    "libs/storage/src/RepoFs.lua",
    "libs/nds/src/love/shaders/map.glsl",
    "romdump/src/source/RomImporter.lua",
    "data/manifests/field_presentation.lua",
    "data/scripts/manifests/overrides.lua",
    "data/scripts/overrides/common.pokecenter_pc.lua",
    "LICENSE",
)

FONT_FILES = (
    "assets/fonts/galmuri/Galmuri9.ttf",
    "assets/fonts/galmuri/Galmuri11.ttf",
    "assets/fonts/galmuri/Galmuri11-Bold.ttf",
    "assets/fonts/galmuri/LICENSE.txt",
)

LAUNCHER_FONT_FILES = (
    "assets/fonts/galmuri/Galmuri11-Bold.ttf",
    "assets/fonts/galmuri/Galmuri9.ttf",
)

LAUNCHER_ICON_FILES: tuple[str, ...] = ()
BOOT_LOGO_FILE = "assets/logo.png"
MAIN_MENU_ICON_FILES = (
    "assets/ui/mainmenu/sign-out-left.png",
    "assets/ui/mainmenu/LICENSE.phosphor.txt",
)
MAIN_MENU_ICON_SOURCE = "assets/ui/mainmenu/sign-out.svg"
INPUT_GLYPH_FILES = (
    "assets/ui/input/tilemap_white_packed.png",
    "assets/ui/input/LICENSE.kenney.txt",
)
OBSOLETE_LAUNCHER_FILES = tuple(
    f"assets/ui/launcher/icons/{name}.png"
    for name in ("add-game", "back", "check", "close", "play", "warning")
) + ("assets/ui/launcher/LICENSE.txt",)

CUSTOM_BRANDING_FILES = (
    "assets/branding/portemon-nitro.png",
    "assets/branding/portemon-nitro.ico",
    "assets/branding/portemon-nitro.icns",
)

AUDIO_FILES = tuple(
    f"assets/audio/launcher/{name}.ogg"
    for name in ("boot", "focus", "confirm", "back", "error")
) + ("assets/audio/launcher/README.md",)

EXCLUDED_FILES = (
    "assets/ui/launcher/icons-src/source.svg",
    "assets/not-allowlisted/private.txt",
    "references/ds/crop.png",
    "tests/unit.lua",
    ".agents/tmp/private.txt",
    ".git/config",
    "app/native/linux/x64/libnfd.so",
    "data/generated/catalog.lua",
    "roms/0123456789abcdef0123456789abcdef01234567.zip",
    "saves/heartgold/field-session.lua",
    "cache/heartgold/cache.zip",
)


def write_file(root: Path, relative: str, data: bytes) -> None:
    target = root / relative
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(data)


def fixture_png(width: int, height: int) -> bytes:
    """A decodable RGBA fixture so the archive probe can exercise real image decode."""

    def chunk(kind: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + kind + data + struct.pack(
            ">I", zlib.crc32(kind + data) & 0xFFFFFFFF
        )

    scanlines = b"".join(b"\x00" + b"\x00\x00\x00\x00" * width for _ in range(height))
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(scanlines))
        + chunk(b"IEND", b"")
    )


def make_fixture(root: Path) -> None:
    for tree in (
        "app/src", "game/src", "game/hgss/src", "romdump/src", "data/manifests",
        "data/scripts/manifests", "data/scripts/overrides", "libs/assets/src",
        "libs/codec/src", "libs/errors/src", "libs/math/src", "libs/nds/src",
        "libs/script/src", "libs/storage/src", "gen4",
    ):
        (root / tree).mkdir(parents=True, exist_ok=True)
    for relative in SOURCE_FILES:
        target = root / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(REPO_ROOT / relative, target)
    shutil.copyfile(
        REPO_ROOT / "libs/assets/src/NativeAssetContract.lua",
        root / "libs/assets/src/NativeAssetContract.lua",
    )
    for relative in FONT_FILES + OBSOLETE_LAUNCHER_FILES + CUSTOM_BRANDING_FILES:
        write_file(root, relative, b"isolated packaging fixture\n")
    write_file(root, BOOT_LOGO_FILE, fixture_png(451, 115))
    for relative in MAIN_MENU_ICON_FILES:
        write_file(root, relative, fixture_png(20, 20) if relative.endswith(".png") else b"MIT fixture notice\n")
    for relative in INPUT_GLYPH_FILES:
        write_file(
            root,
            relative,
            fixture_png(544, 384) if relative.endswith(".png") else b"CC0 fixture notice\n",
        )
    write_file(root, MAIN_MENU_ICON_SOURCE, b"source-only fixture\n")
    for relative in AUDIO_FILES:
        write_file(root, relative, b"TEST FIXTURE; synthetic bytes; not release provenance\n")
    for relative in EXCLUDED_FILES:
        write_file(root, relative, b"must not ship\n")
    if PACKER.is_file():
        target = root / "scripts" / "pack_love.py"
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(PACKER, target)
        producer_inputs = root / "scripts" / "packaging" / "producer_inputs.py"
        producer_inputs.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(REPO_ROOT / "scripts" / "packaging" / "producer_inputs.py", producer_inputs)
        shutil.copyfile(
            REPO_ROOT / "scripts" / "packaging" / "producer-roots.txt",
            producer_inputs.parent / "producer-roots.txt",
        )


def make_payload(root: Path, *, version: str = RELEASE_VERSION) -> Path:
    source = root / "source"
    make_fixture(source)
    output = root / f"portemon-nitro-{version}.love"
    listing = root / "listing.txt"
    result = run_packer(source, output, listing, version=version)
    if result.returncode != 0:
        raise RuntimeError(f"packaging fixture could not build its payload: {result.stderr}")
    return output


def run_android(
    payload: Path,
    output: Path,
    *,
    version: str = RELEASE_VERSION,
    version_code: str | None = "1",
    release: bool = False,
    environment: dict[str, str] | None = None,
    timeout: int | None = 30,
) -> subprocess.CompletedProcess[str]:
    command = ["bash", str(ANDROID_BUILDER)]
    if release:
        command.append("--release")
    command.extend(
        [
            "--love",
            str(payload),
            "--version",
            version,
            "--output",
            str(output),
        ]
    )
    if version_code is not None:
        command.extend(["--version-code", version_code])
    env = os.environ.copy()
    for name in ANDROID_SIGNING_VARIABLES:
        env.pop(name, None)
    env.update(environment or {})
    return subprocess.run(command, cwd=REPO_ROOT, env=env, check=False, capture_output=True, text=True, timeout=timeout)


def run_packer(
    root: Path,
    output: Path,
    listing: Path,
    *,
    version: str = "1.2.3",
    asset_contract_source_digest: str = ASSET_CONTRACT_SOURCE_DIGEST,
) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [
            sys.executable,
            str(root / "scripts" / "pack_love.py"),
            "--version",
            version,
            "--runtime-protocol",
            "1",
            "--runtime-input-digest",
            RUNTIME_INPUT_DIGEST,
            "--asset-contract-source-digest",
            asset_contract_source_digest,
            "--output",
            str(output),
            "--listing",
            str(listing),
        ],
        cwd=root,
        check=False,
        capture_output=True,
        text=True,
    )


def member_digest(archive: zipfile.ZipFile) -> dict[str, str]:
    return {name: hashlib.sha256(archive.read(name)).hexdigest() for name in archive.namelist()}


def stop_process(process: subprocess.Popen[bytes]) -> None:
    if process.poll() is None:
        os.killpg(process.pid, signal.SIGTERM)
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            os.killpg(process.pid, signal.SIGKILL)
            process.wait(timeout=5)


def host_smoke_platform() -> str:
    if sys.platform == "win32":
        return "windows"
    if sys.platform == "darwin":
        return "macos"
    if sys.platform.startswith("linux"):
        return "linux"
    raise RuntimeError(f"archive smoke has no owned user-data environment for {sys.platform}")


def archive_probe_conf(original: bytes) -> bytes:
    return original + b"\n" + textwrap.dedent(
        """\
        local packagedConf = love.conf
        function love.conf(t)
          packagedConf(t)
          t.modules.audio = false
        end
        """
    ).encode("utf-8")


def smoke_payload(payload: Path, listing: Path | None = None) -> None:
    love = os.environ.get("LOVE_BIN") or ""
    if not love:
        smoke_targets = {
            "linux": ("linux-x86_64", "bin/love"),
            "windows": ("windows-x86_64", "bin/love.exe"),
            "macos": ("macos-universal", "love.app/Contents/MacOS/love"),
        }
        smoke_target, smoke_executable = smoke_targets[host_smoke_platform()]
        ensure_result = subprocess.run(
            ["bash", str(REPO_ROOT / "scripts" / "runtime.sh"), "ensure", "--target", smoke_target],
            check=True,
            capture_output=True,
            text=True,
        )
        love = str(Path(ensure_result.stdout.strip()) / smoke_executable)
    if not love:
        raise RuntimeError("LÖVE 11.5 is required for archive smoke")
    version_result = subprocess.run([love, "--version"], check=True, capture_output=True, text=True)
    if "11.5" not in version_result.stdout:
        raise RuntimeError(f"archive smoke requires LÖVE 11.5, found: {version_result.stdout.strip()}")

    original_hash = hashlib.sha256(payload.read_bytes()).hexdigest()
    with zipfile.ZipFile(payload) as archive:
        names = archive.namelist()
        if names != sorted(names) or len(names) != len(set(names)):
            raise RuntimeError("archive members must be unique and sorted")
        required = {
            "main.lua",
            "conf.lua",
            "LICENSE",
            "app/src/App.lua",
            "app/src/BuildInfo.lua",
            "gen4/script.lua",
            "gen4/battle.lua",
            "app/src/launcher/NativeRomPicker.lua",
            "data/scripts/overrides/common.pokecenter_pc.lua",
            "libs/nds/src/love/shaders/map.glsl",
            *FONT_FILES,
            *AUDIO_FILES,
            BOOT_LOGO_FILE,
            *MAIN_MENU_ICON_FILES,
            *INPUT_GLYPH_FILES,
        }
        missing = sorted(required.difference(names))
        if missing:
            raise RuntimeError("archive is missing required members: " + ", ".join(missing))
        forbidden = ("tests/", ".agents/", ".git/", "references/", "icons-src/", "roms/", "saves/", "cache/")
        if any(name.startswith(forbidden) for name in names):
            raise RuntimeError("archive contains test, private, reference, or user data")
        if archive.testzip() is not None:
            raise RuntimeError("archive CRC verification failed")
        identity = archive.read("app/src/BuildInfo.lua").decode("utf-8")
        version_match = re.search(r'version\s*=\s*"([^"]+)"', identity)
        if version_match is None:
            raise RuntimeError("archive has no valid stamped identity")
        version = version_match.group(1)
        if listing is not None and listing.read_text().splitlines() != names:
            raise RuntimeError("listing does not match archive members")
        before = member_digest(archive)

    with tempfile.TemporaryDirectory(prefix="portemon-archive-smoke-") as directory:
        root = Path(directory)
        untouched_dir = root / "untouched"
        probe_dir = root / "probe"
        cwd = root / "unrelated-cwd"
        for path in (untouched_dir, probe_dir, cwd):
            path.mkdir()
        untouched = untouched_dir / "portemon.love"
        shutil.copyfile(payload, untouched)
        owned_roots = SMOKE_ENVIRONMENT_MODULE.environment(host_smoke_platform(), root)
        for name, owned_root in owned_roots.items():
            if name != "ALSOFT_DRIVERS":
                Path(owned_root).mkdir(parents=True, exist_ok=True)
        environment = os.environ.copy()
        environment.update(owned_roots)
        environment.update(
            {
                "SDL_VIDEODRIVER": "offscreen",
                "LIBGL_ALWAYS_SOFTWARE": "1",
                "PORTEMON_SMOKE_VERSION": version,
            }
        )
        environment.pop("LUA_PATH", None)
        environment.pop("LUA_CPATH", None)
        process = subprocess.Popen(
            [love, str(untouched)], cwd=cwd, env=environment, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            start_new_session=True,
        )
        try:
            time.sleep(3)
            if process.poll() is not None:
                stdout, stderr = process.communicate()
                raise RuntimeError(f"untouched payload exited during boot ({process.returncode}): {stdout!r} {stderr!r}")
        finally:
            stop_process(process)
        if {path.name for path in untouched_dir.iterdir()} != {"portemon.love"}:
            raise RuntimeError("untouched payload wrote beside its archive")

        probe = probe_dir / "probe.love"
        shutil.copyfile(payload, probe)
        wrapper = (REPO_ROOT / "scripts" / "packaging" / "smoke.lua").read_bytes()
        wrapped = probe_dir / "wrapped.love"
        with zipfile.ZipFile(probe) as source_archive, zipfile.ZipFile(wrapped, "w") as archive:
            for info in source_archive.infolist():
                if info.filename not in ("main.lua", "conf.lua"):
                    archive.writestr(info, source_archive.read(info.filename))
            archive.writestr("main.lua", wrapper)
            archive.writestr("conf.lua", archive_probe_conf(source_archive.read("conf.lua")))
        wrapped.replace(probe)
        result = subprocess.run(
            [love, str(probe)], cwd=cwd, env=environment, capture_output=True, text=True, timeout=45,
        )
        if result.returncode != 0 or "ARCHIVE_SMOKE_OK" not in result.stdout:
            raise RuntimeError(f"archive probe failed ({result.returncode}):\n{result.stdout}\n{result.stderr}")
        marker = next(line for line in result.stdout.splitlines() if line.startswith("ARCHIVE_SMOKE_OK "))
        if {path.name for path in probe_dir.iterdir()} != {"probe.love"}:
            raise RuntimeError("archive probe wrote beside its payload")

    if hashlib.sha256(payload.read_bytes()).hexdigest() != original_hash:
        raise RuntimeError("archive smoke mutated the original payload")
    with zipfile.ZipFile(payload) as archive:
        if member_digest(archive) != before:
            raise RuntimeError("archive smoke mutated packaged members")
    print(f"archive smoke passed: {version} {original_hash}; {marker}")


ANDROID_JAVA_STUBS = {
    "android/content/Context.java": """
        package android.content;
        public class Context {
            private final ContentResolver resolver;
            public Context(ContentResolver resolver) { this.resolver = resolver; }
            public ContentResolver getContentResolver() { return resolver; }
        }
    """,
    "android/app/Activity.java": """
        package android.app;
        import android.content.ContentResolver;
        import android.content.Context;
        import android.content.Intent;
        public class Activity extends Context {
            public static final int RESULT_OK = -1;
            public static final int RESULT_CANCELED = 0;
            public Activity(ContentResolver resolver) { super(resolver); }
            public Context getApplicationContext() { return this; }
            public boolean isFinishing() { return false; }
            public void runOnUiThread(Runnable action) { action.run(); }
            public void startActivityForResult(Intent intent, int requestCode) {}
        }
    """,
    "android/content/ContentResolver.java": """
        package android.content;
        import android.database.Cursor;
        import android.net.Uri;
        import java.io.IOException;
        import java.io.InputStream;
        public class ContentResolver {
            public Cursor query(Uri uri, String[] projection, Object selection, String[] selectionArgs, Object order) {
                throw new UnsupportedOperationException();
            }
            public InputStream openInputStream(Uri uri) throws IOException {
                throw new UnsupportedOperationException();
            }
        }
    """,
    "android/content/Intent.java": """
        package android.content;
        import android.net.Uri;
        public class Intent {
            public static final String ACTION_OPEN_DOCUMENT = "android.intent.action.OPEN_DOCUMENT";
            public static final String CATEGORY_OPENABLE = "android.intent.category.OPENABLE";
            public static final String EXTRA_ALLOW_MULTIPLE = "android.intent.extra.ALLOW_MULTIPLE";
            private Uri data;
            public Intent(String action) {}
            public Intent addCategory(String category) { return this; }
            public Intent setType(String type) { return this; }
            public Intent putExtra(String name, boolean value) { return this; }
            public Intent setData(Uri data) { this.data = data; return this; }
            public Uri getData() { return data; }
        }
    """,
    "android/database/Cursor.java": """
        package android.database;
        public interface Cursor {
            boolean moveToFirst();
            int getColumnIndex(String name);
            String getString(int index);
            void close();
        }
    """,
    "android/net/Uri.java": """
        package android.net;
        public class Uri {}
    """,
    "android/os/Bundle.java": """
        package android.os;
        import java.util.HashMap;
        import java.util.Map;
        public class Bundle {
            private final Map<String, String> values = new HashMap<>();
            public void putString(String key, String value) { values.put(key, value); }
            public boolean containsKey(String key) { return values.containsKey(key); }
            public String getString(String key) { return values.get(key); }
        }
    """,
    "android/provider/OpenableColumns.java": """
        package android.provider;
        public class OpenableColumns { public static final String DISPLAY_NAME = "_display_name"; }
    """,
    "androidx/annotation/Keep.java": """
        package androidx.annotation;
        public @interface Keep {}
    """,
    "org/love2d/android/GameActivity.java": """
        package org.love2d.android;
        import android.app.Activity;
        import android.content.ContentResolver;
        import android.content.Context;
        import android.content.Intent;
        public class GameActivity extends Activity {
            private final Context application;
            private int launches;
            public GameActivity(Context application) { super(null); this.application = application; }
            @Override public Context getApplicationContext() { return application; }
            @Override public ContentResolver getContentResolver() {
                throw new AssertionError("the copy worker used a recreatable Activity resolver");
            }
            @Override public void startActivityForResult(Intent intent, int requestCode) { launches++; }
            public int launches() { return launches; }
        }
    """,
}

ROM_PICKER_HOST_HARNESS = """
    package org.love2d.android;

    import android.app.Activity;
    import android.content.ContentResolver;
    import android.content.Context;
    import android.content.Intent;
    import android.database.Cursor;
    import android.net.Uri;
    import android.os.Bundle;
    import android.provider.OpenableColumns;
    import java.io.ByteArrayInputStream;
    import java.io.InputStream;
    import java.nio.charset.StandardCharsets;
    import java.nio.file.Files;
    import java.nio.file.Path;
    import java.util.Arrays;
    import org.love2d.android.GameActivity;
    import org.love2d.android.RomPicker;

    public final class RomPickerHostHarness {
        private static final int REQUEST_CODE = 0x5041;
        private static final byte[] CONTENT = "TEST FIXTURE ROM BYTES".getBytes(StandardCharsets.US_ASCII);

        private static final class FixtureResolver extends ContentResolver {
            int queries;
            int opens;
            boolean cursorClosed;
            @Override public Cursor query(Uri uri, String[] projection, Object selection, String[] args, Object order) {
                queries++;
                return new Cursor() {
                    public boolean moveToFirst() { return true; }
                    public int getColumnIndex(String name) { return OpenableColumns.DISPLAY_NAME.equals(name) ? 0 : -1; }
                    public String getString(int index) { return "Rotated fixture.NDS"; }
                    public void close() { cursorClosed = true; }
                };
            }
            @Override public InputStream openInputStream(Uri uri) {
                opens++;
                return new ByteArrayInputStream(CONTENT);
            }
        }

        private static void check(boolean condition, String message) {
            if (!condition) throw new AssertionError(message);
        }

        private static void run(String directory) throws Exception {
            Path save = Path.of(directory);
            Files.createDirectories(save);
            FixtureResolver resolver = new FixtureResolver();
            Context application = new Context(resolver);
            GameActivity original = new GameActivity(application);
            String[] opened = RomPicker.open(original, save.toString());
            check(opened.length == 1 && opened[0] != null, "picker did not reserve a request");
            check(original.launches() == 1, "picker did not launch exactly once");

            Bundle state = new Bundle();
            RomPicker.saveState(state);
            GameActivity recreated = new GameActivity(application);
            RomPicker.restore(recreated, state);
            check(recreated.launches() == 0, "recreation reopened the document picker");

            Intent data = new Intent(Intent.ACTION_OPEN_DOCUMENT).setData(new Uri());
            RomPicker.onActivityResult(REQUEST_CODE, Activity.RESULT_OK, data);
            String[] result = null;
            long deadline = System.nanoTime() + 5_000_000_000L;
            while (System.nanoTime() < deadline && result == null) {
                result = RomPicker.poll();
                if (result == null) Thread.sleep(10);
            }
            check(result != null, "copy did not finish after Activity recreation");
            String relative = "imports/" + opened[0] + ".nds";
            check(Arrays.equals(result, new String[] {
                opened[0], "path", relative, "Rotated fixture.NDS", null
            }), "unexpected picker result: " + Arrays.toString(result));
            check(Arrays.equals(Files.readAllBytes(save.resolve(relative)), CONTENT), "copied bytes differ");
            check(resolver.queries == 1 && resolver.opens == 1 && resolver.cursorClosed,
                "copy did not use and close the application ContentResolver");
            check(RomPicker.poll() == null, "terminal result was not consumed exactly once");
            System.out.println("ROMPICKER_HOST_OK");
        }

        public static void main(String[] args) {
            int status = 1;
            try {
                check(args.length == 1, "save directory argument is required");
                run(args[0]);
                status = 0;
            } catch (Throwable error) {
                error.printStackTrace();
            } finally {
                System.exit(status);
            }
        }
    }
"""


def host_java_tool(name: str) -> str | None:
    java_home = os.environ.get("JAVA_HOME")
    candidate = Path(java_home) / "bin" / name if java_home else None
    if candidate is not None and candidate.is_file():
        return str(candidate)
    return shutil.which(name)


def compile_rom_picker(root: Path, *, harness: bool = False) -> Path:
    classes = root / "classes"
    classes.mkdir()
    sources = dict(ANDROID_JAVA_STUBS)
    if harness:
        sources["org/love2d/android/RomPickerHostHarness.java"] = ROM_PICKER_HOST_HARNESS
    paths = []
    for relative, content in sources.items():
        target = root / "stubs" / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(textwrap.dedent(content).lstrip(), encoding="utf-8")
        paths.append(target)
    paths.append(REPO_ROOT / "scripts" / "packaging" / "android" / "RomPicker.java")
    result = subprocess.run(
        [host_java_tool("javac"), "--release", "17", "-d", str(classes), *map(str, paths)],
        check=False, capture_output=True, text=True,
    )
    if result.returncode != 0:
        raise AssertionError(f"host javac smoke failed:\n{result.stdout}\n{result.stderr}")
    return classes


class AndroidRomPickerHostTest(unittest.TestCase):
    def test_rom_picker_compiles_against_temporary_android_stubs(self) -> None:
        if host_java_tool("javac") is None:
            self.skipTest("host javac is required for the Android Java smoke")
        with tempfile.TemporaryDirectory(prefix="portemon-rom-picker-compile-") as directory:
            compile_rom_picker(Path(directory))

    def test_copy_survives_activity_recreation_using_application_context(self) -> None:
        javac = host_java_tool("javac")
        java = host_java_tool("java")
        if javac is None or java is None:
            self.skipTest("host javac and java are required for the Android picker lifecycle smoke")
        with tempfile.TemporaryDirectory(prefix="portemon-rom-picker-recreation-") as directory:
            root = Path(directory)
            classes = compile_rom_picker(root, harness=True)
            result = subprocess.run(
                [java, "-cp", str(classes), "org.love2d.android.RomPickerHostHarness", str(root / "save")],
                check=False, capture_output=True, text=True, timeout=15,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("ROMPICKER_HOST_OK", result.stdout)


ANDROID_INSTALLER_STUBS = {
    **ANDROID_JAVA_STUBS,
    "android/content/Context.java": """
        package android.content;
        import android.content.pm.PackageManager;
        import java.io.File;
        public class Context {
            public static final int MODE_PRIVATE = 0;
            private final String packageName;
            private final PackageManager manager;
            public Context() { this.packageName = ""; this.manager = null; }
            public Context(String packageName, PackageManager manager) {
                this.packageName = packageName;
                this.manager = manager;
            }
            public Context getApplicationContext() { return this; }
            public String getPackageName() { return packageName; }
            public PackageManager getPackageManager() { return manager; }
            public android.content.SharedPreferences getSharedPreferences(String name, int mode) {
                throw new UnsupportedOperationException();
            }
            public File getFilesDir() { throw new UnsupportedOperationException(); }
            public android.content.ContentResolver getContentResolver() {
                throw new UnsupportedOperationException();
            }
        }
    """,
    "android/app/Activity.java": """
        package android.app;
        import android.content.Context;
        import android.content.Intent;
        import android.content.pm.PackageManager;
        public class Activity extends Context {
            public static final int RESULT_OK = -1;
            public static final int RESULT_CANCELED = 0;
            public Activity(String packageName, PackageManager manager) { super(packageName, manager); }
            public boolean isFinishing() { return false; }
            public void runOnUiThread(Runnable action) { action.run(); }
            public void startActivity(Intent intent) {}
        }
    """,
    "android/content/Intent.java": """
        package android.content;
        import android.net.Uri;
        import android.os.Bundle;
        public class Intent {
            public static final String ACTION_OPEN_DOCUMENT = "android.intent.action.OPEN_DOCUMENT";
            public static final String CATEGORY_OPENABLE = "android.intent.category.OPENABLE";
            public static final String EXTRA_ALLOW_MULTIPLE = "android.intent.extra.ALLOW_MULTIPLE";
            public static final String EXTRA_INTENT = "android.intent.extra.INTENT";
            private String action;
            private Uri data;
            public Intent(String action) { this.action = action; }
            public Intent(String action, Uri uri) { this.action = action; this.data = uri; }
            public Intent(Context context, Class<?> cls) {}
            public Intent(Intent other) { this.action = other.action; this.data = other.data; }
            public Intent setAction(String action) { this.action = action; return this; }
            public String getAction() { return action; }
            public Intent setData(Uri data) { this.data = data; return this; }
            public Uri getData() { return data; }
            public Intent addCategory(String category) { return this; }
            public Intent setType(String type) { return this; }
            public Intent putExtra(String name, boolean value) { return this; }
            public Intent putExtra(String name, String value) { return this; }
            public Intent putExtra(String name, int value) { return this; }
            public String getStringExtra(String name) { return null; }
            public int getIntExtra(String name, int fallback) { return fallback; }
            @SuppressWarnings("unchecked")
            public <T> T getParcelableExtra(String name) { return null; }
        }
    """,
    "android/app/PendingIntent.java": """
        package android.app;
        import android.content.Context;
        import android.content.Intent;
        import android.content.IntentSender;
        public class PendingIntent {
            public static final int FLAG_UPDATE_CURRENT = 134217728;
            public static final int FLAG_MUTABLE = 33554432;
            public static PendingIntent getBroadcast(Context context, int requestCode, Intent intent, int flags) {
                return new PendingIntent();
            }
            public IntentSender getIntentSender() { return new IntentSender(); }
        }
    """,
    "android/content/IntentSender.java": """
        package android.content;
        public class IntentSender {}
    """,
    "android/content/SharedPreferences.java": """
        package android.content;
        public class SharedPreferences {
            public interface Editor {
                Editor putInt(String key, int value);
                Editor putLong(String key, long value);
                Editor putString(String key, String value);
                Editor putBoolean(String key, boolean value);
                Editor clear();
                boolean commit();
            }
            public Editor edit() { throw new UnsupportedOperationException(); }
            public int getInt(String key, int fallback) { return fallback; }
            public long getLong(String key, long fallback) { return fallback; }
            public String getString(String key, String fallback) { return fallback; }
            public boolean getBoolean(String key, boolean fallback) { return fallback; }
        }
    """,
    "android/content/BroadcastReceiver.java": """
        package android.content;
        public abstract class BroadcastReceiver {
            public abstract void onReceive(Context context, Intent intent);
        }
    """,
    "android/content/pm/PackageManager.java": """
        package android.content.pm;
        public class PackageManager {
            public static final int GET_SIGNATURES = 64;
            public static final int GET_SIGNING_CERTIFICATES = 134217728;
            public PackageInfo getPackageInfo(String packageName, int flags) throws Exception {
                throw new UnsupportedOperationException();
            }
            public PackageInfo getPackageArchiveInfo(String archivePath, int flags) {
                throw new UnsupportedOperationException();
            }
            public PackageInstaller getPackageInstaller() {
                throw new UnsupportedOperationException();
            }
            public boolean canRequestPackageInstalls() { return true; }
        }
    """,
    "android/content/pm/PackageInfo.java": """
        package android.content.pm;
        public class PackageInfo {
            public String packageName;
            public String versionName;
            public int versionCode;
            public Signature[] signatures;
            public SigningInfo signingInfo;
            public long getLongVersionCode() { return versionCode; }
        }
    """,
    "android/content/pm/Signature.java": """
        package android.content.pm;
        public class Signature {
            public byte[] toByteArray() { return new byte[0]; }
        }
    """,
    "android/content/pm/SigningInfo.java": """
        package android.content.pm;
        public class SigningInfo {
            public boolean hasMultipleSigners() { return false; }
            public Signature[] getApkContentsSigners() { return new Signature[0]; }
            public Signature[] getSigningCertificateHistory() { return new Signature[0]; }
        }
    """,
    "android/content/pm/PackageInstaller.java": """
        package android.content.pm;
        import android.content.IntentSender;
        import java.io.OutputStream;
        import java.util.Collections;
        import java.util.List;
        public class PackageInstaller {
            public static final int STATUS_PENDING_USER_ACTION = -1;
            public static final int STATUS_SUCCESS = 0;
            public static final int STATUS_FAILURE = 1;
            public static final int STATUS_FAILURE_BLOCKED = 2;
            public static final int STATUS_FAILURE_ABORTED = 3;
            public static final int STATUS_FAILURE_INVALID = 4;
            public static final int STATUS_FAILURE_CONFLICT = 5;
            public static final int STATUS_FAILURE_STORAGE = 6;
            public static final int STATUS_FAILURE_INCOMPATIBLE = 7;
            public static final int STATUS_FAILURE_TIMEOUT = 8;
            public static final String EXTRA_STATUS = "android.content.pm.extra.STATUS";
            public static final String EXTRA_STATUS_MESSAGE = "android.content.pm.extra.STATUS_MESSAGE";
            public static class SessionParams {
                public static final int MODE_FULL_INSTALL = 1;
                public static final int USER_ACTION_REQUIRED = 1;
                public static final int USER_ACTION_NOT_REQUIRED = 2;
                public SessionParams(int mode) {}
                public void setAppPackageName(String packageName) {}
                public void setSize(long size) {}
                public void setRequireUserAction(int action) {}
            }
            public static class Session {
                public OutputStream openWrite(String name, long offsetBytes, long lengthBytes) {
                    throw new UnsupportedOperationException();
                }
                public void fsync(OutputStream out) {}
                public void commit(IntentSender statusReceiver) {}
                public void close() {}
            }
            public static class SessionInfo {
                public int getSessionId() { return -1; }
                public String getAppPackageName() { return ""; }
            }
            public int createSession(SessionParams params) throws Exception {
                throw new UnsupportedOperationException();
            }
            public Session openSession(int sessionId) throws Exception {
                throw new UnsupportedOperationException();
            }
            public void abandonSession(int sessionId) {}
            public SessionInfo getSessionInfo(int sessionId) { return null; }
            public List<SessionInfo> getMySessions() { return Collections.emptyList(); }
        }
    """,
    "android/net/Uri.java": """
        package android.net;
        public class Uri {
            public static Uri parse(String value) { return new Uri(); }
        }
    """,
    "android/os/Build.java": """
        package android.os;
        public class Build {
            public static final class VERSION {
                public static final int SDK_INT = 36;
            }
            public static final class VERSION_CODES {
                public static final int O = 26;
                public static final int P = 28;
                public static final int S = 31;
            }
        }
    """,
    "android/provider/Settings.java": """
        package android.provider;
        public class Settings {
            public static final String ACTION_MANAGE_UNKNOWN_APP_SOURCES =
                "android.settings.MANAGE_UNKNOWN_APP_SOURCES";
        }
    """,
    "org/love2d/android/GameActivity.java": """
        package org.love2d.android;
        import android.app.Activity;
        public class GameActivity extends Activity {
            public GameActivity(String packageName) { super(packageName, null); }
        }
    """,
}

UPDATE_INSTALLER_HOST_HARNESS = """
    package org.love2d.android;

    import android.app.PendingIntent;
    import android.content.pm.PackageInstaller;

    public final class UpdateInstallerHostHarness {
        private static void check(boolean condition, String message) {
            if (!condition) throw new AssertionError(message);
        }

        private static void run() {
            check(UpdateInstaller.mapStatus(PackageInstaller.STATUS_PENDING_USER_ACTION).equals("confirm"),
                "pending user action must surface as an explicit confirmation");
            check(UpdateInstaller.mapStatus(PackageInstaller.STATUS_SUCCESS).equals("complete"),
                "success must read as complete");
            check(UpdateInstaller.mapStatus(PackageInstaller.STATUS_FAILURE_ABORTED).equals("aborted"),
                "an aborted install must read as an explicit cancellation");
            check(UpdateInstaller.mapStatus(PackageInstaller.STATUS_FAILURE_BLOCKED).equals("blocked"),
                "a blocked install must keep its policy reason");
            check(UpdateInstaller.mapStatus(PackageInstaller.STATUS_FAILURE_CONFLICT).equals("conflict"),
                "a conflicting install must keep its signing reason");
            check(UpdateInstaller.mapStatus(PackageInstaller.STATUS_FAILURE_INCOMPATIBLE).equals("incompatible"),
                "an incompatible install must keep its device reason");
            check(UpdateInstaller.mapStatus(PackageInstaller.STATUS_FAILURE_INVALID).equals("invalid"),
                "an invalid install must keep its package reason");
            check(UpdateInstaller.mapStatus(PackageInstaller.STATUS_FAILURE_STORAGE).equals("storage"),
                "a storage failure must keep its capacity reason");
            check(UpdateInstaller.mapStatus(PackageInstaller.STATUS_FAILURE).equals("failure"),
                "a generic failure must stay a failure");
            check(UpdateInstaller.mapStatus(PackageInstaller.STATUS_FAILURE_TIMEOUT).equals("failure"),
                "a timed-out install must fail closed");
            check(UpdateInstaller.mapStatus(999).equals("failure"), "an unknown status must fail closed");
            int plain = UpdateInstaller.pendingIntentFlags(30);
            check((plain & PendingIntent.FLAG_UPDATE_CURRENT) != 0, "the callback must stay current");
            check((plain & PendingIntent.FLAG_MUTABLE) == 0, "the callback must stay plain below 31");
            for (int sdk : new int[] { 31, 35, 36 }) {
                int mutable = UpdateInstaller.pendingIntentFlags(sdk);
                check((mutable & PendingIntent.FLAG_MUTABLE) != 0,
                    "the commit callback must be mutable on 31 and above");
            }
            check(!UpdateInstaller.requestsNoUserAction(30), "user action stays required below 31");
            check(UpdateInstaller.requestsNoUserAction(31), "user action may be waived on 31 and above");
            System.out.println("UPDATEINSTALLER_HOST_OK");
        }

        public static void main(String[] args) {
            int status = 1;
            try {
                run();
                status = 0;
            } catch (Throwable error) {
                error.printStackTrace();
            } finally {
                System.exit(status);
            }
        }
    }
"""


def compile_update_installer(root: Path, *, harness: bool = False) -> Path:
    classes = root / "classes"
    classes.mkdir()
    sources = dict(ANDROID_INSTALLER_STUBS)
    if harness:
        sources["org/love2d/android/UpdateInstallerHostHarness.java"] = UPDATE_INSTALLER_HOST_HARNESS
    paths = []
    for relative, content in sources.items():
        target = root / "stubs" / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(textwrap.dedent(content).lstrip(), encoding="utf-8")
        paths.append(target)
    for name in ("UpdateInstaller.java", "UpdateInstallReceiver.java"):
        paths.append(REPO_ROOT / "scripts" / "packaging" / "android" / name)
    result = subprocess.run(
        [host_java_tool("javac"), "--release", "17", "-d", str(classes), *map(str, paths)],
        check=False, capture_output=True, text=True,
    )
    if result.returncode != 0:
        raise AssertionError(f"host javac smoke failed:\n{result.stdout}\n{result.stderr}")
    return classes


def compile_update_download(root: Path) -> Path:
    classes = root / "classes"
    classes.mkdir()
    sources = dict(ANDROID_INSTALLER_STUBS)
    paths = []
    for relative, content in sources.items():
        target = root / "stubs" / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(textwrap.dedent(content).lstrip(), encoding="utf-8")
        paths.append(target)
    paths.append(REPO_ROOT / "scripts" / "packaging" / "android" / "UpdateDownload.java")
    result = subprocess.run(
        [host_java_tool("javac"), "--release", "17", "-d", str(classes), *map(str, paths)],
        check=False, capture_output=True, text=True,
    )
    if result.returncode != 0:
        raise AssertionError(f"host javac smoke failed:\n{result.stdout}\n{result.stderr}")
    return classes


class AndroidUpdateDownloaderHostTest(unittest.TestCase):
    def test_download_bridge_compiles_against_temporary_android_stubs(self) -> None:
        if host_java_tool("javac") is None:
            self.skipTest("host javac is required for the Android Java smoke")
        with tempfile.TemporaryDirectory(prefix="portemon-update-download-compile-") as directory:
            compile_update_download(Path(directory))

    def test_build_script_wires_the_download_bridge_after_the_picker(self) -> None:
        builder = (REPO_ROOT / "scripts" / "build_android.sh").read_text()
        picker = builder.index("rom-picker.patch")
        download = builder.index("update-download.patch")
        self.assertLess(picker, download, "the download bridge patch applies after the picker patch")
        self.assertIn(
            'cp scripts/packaging/android/UpdateDownload.java "$shell/love/src/main/java/org/love2d/android/UpdateDownload.java"',
            builder,
        )

    def test_download_patch_declares_only_the_transfer_surface(self) -> None:
        patch = (REPO_ROOT / "scripts" / "packaging" / "android" / "update-download.patch").read_text()
        for required in ("startUpdateDownload", "pollUpdateDownload", "cancelUpdateDownload"):
            with self.subTest(fragment=required):
                self.assertIn(required, patch)


class PokewalkerPackagingContractTest(unittest.TestCase):
    def test_android_bridge_declares_the_step_and_launch_surface(self) -> None:
        helper = REPO_ROOT / "scripts" / "packaging" / "android" / "PokewalkerBridge.java"
        self.assertTrue(helper.is_file(), "the Android walker bridge helper must ship beside the other bridges")
        source = helper.read_text(encoding="utf-8")
        for required in (
            "FitnessLocal",
            "TYPE_STEP_COUNT_DELTA",
            "ACTIVITY_RECOGNITION",
            "pokewalker",
            "onNewIntent",
            # The documented Recording API surface (LocalRecordingClient):
            # data-package LocalField, result-package read response, the
            # FIELD_STEPS field, the minimum-version gate, and the
            # generation-aware cancel export.
            "com.google.android.gms.fitness.data.LocalField",
            "com.google.android.gms.fitness.result.LocalDataReadResponse",
            "LocalField.FIELD_STEPS",
            "LOCAL_RECORDING_CLIENT_MIN_VERSION_CODE",
            "getDataSet(LocalDataType.TYPE_STEP_COUNT_DELTA)",
            "cancelQuery",
        ):
            with self.subTest(fragment=required):
                self.assertIn(required, source)
        for forbidden in (
            "fitness.field.LocalField",
            "fitness.request.LocalDataResult",
            "LocalField.STEP_COUNT",
        ):
            with self.subTest(fragment=forbidden):
                self.assertNotIn(forbidden, source)
        patch = REPO_ROOT / "scripts" / "packaging" / "android" / "pokewalker.patch"
        self.assertTrue(patch.is_file(), "the Android walker patch must wire the helper into the pinned shell")
        patch_text = patch.read_text(encoding="utf-8")
        for required in (
            "walkerStepStatus",
            "requestWalkerStepPermission",
            "beginWalkerStepQuery",
            "pollWalkerStepQuery",
            "walkerCancelStepQuery",
            "takeWalkerLaunch",
            "canPinWalkerShortcut",
            "requestPinWalkerShortcut",
        ):
            with self.subTest(fragment=required):
                self.assertIn(required, patch_text)

    def test_android_builder_wires_the_bridge_after_the_picker(self) -> None:
        builder = (REPO_ROOT / "scripts" / "build_android.sh").read_text(encoding="utf-8")
        self.assertIn("pokewalker.patch", builder, "the Android builder must apply the walker patch")
        picker = builder.index("rom-picker.patch")
        walker = builder.index("pokewalker.patch")
        self.assertLess(picker, walker, "the walker bridge patch applies after the picker patch")
        self.assertIn(
            'cp scripts/packaging/android/PokewalkerBridge.java "$shell/love/src/main/java/org/love2d/android/PokewalkerBridge.java"',
            builder,
        )
        # The bridge compiles in the love library module, so the fitness
        # dependency must land in that module's Gradle file.
        self.assertIn('"$shell/love/build.gradle"', builder)
        self.assertNotIn('"$shell/app/build.gradle"', builder)

    def test_ios_bridge_declares_coremotion_and_launch_routes(self) -> None:
        patch = REPO_ROOT / "scripts" / "packaging" / "ios" / "pokewalker.patch"
        self.assertTrue(patch.is_file(), "the iOS walker patch must wire Core Motion into the pinned shell")
        patch_text = patch.read_text(encoding="utf-8")
        for required in ("CMPedometer", "pokewalker", "portemon"):
            with self.subTest(fragment=required):
                self.assertIn(required, patch_text)
        builder = IOS_BUILDER.read_text(encoding="utf-8")
        self.assertIn("pokewalker.patch", builder, "the iOS builder applies the walker patch")
        self.assertIn("NSMotionUsageDescription", builder, "the iOS builder declares the motion usage description")

    def test_packaged_smoke_exercises_the_walker_bridge_safely(self) -> None:
        smoke = (REPO_ROOT / "scripts" / "packaging" / "smoke.lua").read_text(encoding="utf-8")
        for required in ("walkerStepStatus", "takeWalkerLaunch"):
            with self.subTest(fragment=required):
                self.assertTrue(required in smoke, f"packaged smoke must exercise {required} safely")


class AndroidUpdateInstallerHostTest(unittest.TestCase):
    def test_installer_and_receiver_compile_against_temporary_android_stubs(self) -> None:
        if host_java_tool("javac") is None:
            self.skipTest("host javac is required for the Android Java smoke")
        with tempfile.TemporaryDirectory(prefix="portemon-update-installer-compile-") as directory:
            compile_update_installer(Path(directory))

    def test_status_mapping_and_commit_flags_match_the_bridge_contract(self) -> None:
        javac = host_java_tool("javac")
        java = host_java_tool("java")
        if javac is None or java is None:
            self.skipTest("host javac and java are required for the Android installer mapping smoke")
        with tempfile.TemporaryDirectory(prefix="portemon-update-installer-mapping-") as directory:
            classes = compile_update_installer(Path(directory), harness=True)
            result = subprocess.run(
                [java, "-cp", str(classes), "org.love2d.android.UpdateInstallerHostHarness"],
                check=False, capture_output=True, text=True, timeout=60,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("UPDATEINSTALLER_HOST_OK", result.stdout)


class AndroidInstallerPackagingContractTest(unittest.TestCase):
    def test_install_patch_declares_only_the_installer_surface(self) -> None:
        patch = (REPO_ROOT / "scripts" / "packaging" / "android" / "update-install.patch").read_text()
        for required in (
            "REQUEST_INSTALL_PACKAGES",
            "UPDATE_PACKAGES_WITHOUT_USER_ACTION",
            "UpdateInstallReceiver",
            'android:exported="false"',
        ):
            with self.subTest(fragment=required):
                self.assertIn(required, patch)
        for forbidden in (
            "FileProvider",
            "ACTION_INSTALL_PACKAGE",
            "android.permission.INSTALL_PACKAGES",
            "REQUEST_DELETE_PACKAGES",
            "android.permission.WRITE_EXTERNAL_STORAGE",
            "READ_EXTERNAL_STORAGE",
            "MANAGE_EXTERNAL_STORAGE",
        ):
            with self.subTest(fragment=forbidden):
                self.assertNotIn(forbidden, patch)

    def test_installer_keeps_the_production_identity_and_signer_contract(self) -> None:
        installer = (REPO_ROOT / "scripts" / "packaging" / "android" / "UpdateInstaller.java").read_text()
        self.assertIn('PRODUCTION_ID = "io.github.portemonnitro.portemon"', installer)
        self.assertNotIn(".dev", installer)
        for required in ("GET_SIGNING_CERTIFICATES", "SigningInfo", "getApkContentsSigners", "GET_SIGNATURES"):
            with self.subTest(fragment=required):
                self.assertIn(required, installer)
        self.assertIn("setRequireUserAction", installer)
        receiver = (REPO_ROOT / "scripts" / "packaging" / "android" / "UpdateInstallReceiver.java").read_text()
        self.assertNotIn("startActivity", receiver)

    def test_build_script_wires_the_installer_after_the_download_bridge(self) -> None:
        builder = (REPO_ROOT / "scripts" / "build_android.sh").read_text()
        download = builder.index("update-download.patch")
        install = builder.index("update-install.patch")
        self.assertLess(download, install, "the installer patch applies after the download bridge")
        for java in ("UpdateInstaller.java", "UpdateInstallReceiver.java"):
            with self.subTest(java=java):
                self.assertTrue((REPO_ROOT / "scripts" / "packaging" / "android" / java).is_file())
                self.assertIn(
                    f"cp scripts/packaging/android/{java} "
                    f"\"$shell/love/src/main/java/org/love2d/android/{java}\"",
                    builder,
                )

    def test_release_workflow_rejects_out_of_order_drafts(self) -> None:
        workflow = RELEASE_WORKFLOW.read_text()
        sections = workflow_job_sections(workflow)
        self.assertIn("draft", sections)
        draft = sections["draft"]
        gate = draft.index("check_release_order.py")
        create = draft.index('gh release create')
        self.assertLess(gate, create, "the order gate runs before the draft is created")
        self.assertIn("releases", draft)
        comparator = (REPO_ROOT / "scripts" / "packaging" / "check_release_order.py").read_text()
        self.assertIn("strict", comparator.lower())

    def test_release_order_gate_enforces_strict_precedence(self) -> None:
        sys.path.insert(0, str(REPO_ROOT / "scripts" / "packaging"))
        try:
            import check_release_order
        finally:
            sys.path.remove(str(REPO_ROOT / "scripts" / "packaging"))
        self.assertEqual(check_release_order.main(["--version", "0.2.0", "--tag", "v0.1.0", "--tag", "v0.2.0-alpha.1"]), 0)
        for candidate, tags in (
            ("0.1.0", ["v0.2.0"]),
            ("0.2.0", ["v0.2.0"]),
            ("0.2.0+b1", ["v0.2.0"]),
            ("0.2.0-alpha.1", ["v0.2.0"]),
            ("dev", []),
            ("1.2", ["v0.1.0"]),
        ):
            with self.subTest(candidate=candidate):
                arguments = ["--version", candidate]
                for tag in tags:
                    arguments += ["--tag", tag]
                self.assertNotEqual(check_release_order.main(arguments), 0)
        self.assertEqual(
            check_release_order.main(["--version", "0.3.0", "--tag", "not-a-version", "--tag", "v0.2.0"]), 0
        )


class DesktopPackageReplacementContractTest(unittest.TestCase):
    def test_windows_smoke_never_contacts_the_release_network(self) -> None:
        builder = (REPO_ROOT / "scripts" / "build_windows.ps1").read_text()
        self.assertIn("PORTEMON_DISABLE_UPDATE_CHECK", builder)
        environment = (REPO_ROOT / "scripts" / "packaging" / "smoke_environment.py").read_text()
        self.assertIn("PORTEMON_DISABLE_UPDATE_CHECK", environment)

    def test_windows_builder_ships_the_detached_helper_and_inventory(self) -> None:
        helper = REPO_ROOT / "scripts" / "packaging" / "windows" / "update_helper.cpp"
        inventory = REPO_ROOT / "scripts" / "packaging" / "windows" / "install_manifest.py"
        self.assertTrue(helper.is_file(), "the detached windows replacement helper is missing")
        self.assertTrue(inventory.is_file(), "the windows install inventory builder is missing")
        builder = (REPO_ROOT / "scripts" / "build_windows.ps1").read_text()
        for required in ("update_helper", "install_manifest", "portemon-install.tsv", "portemon-update.exe"):
            with self.subTest(fragment=required):
                self.assertIn(required, builder)

    def test_windows_builder_validates_the_raw_package_against_its_inventory(self) -> None:
        builder = (REPO_ROOT / "scripts" / "build_windows.ps1").read_text()
        for required in ("portemon-install.tsv", "portemon-update.exe", "Portemon Nitro.exe"):
            with self.subTest(fragment=required):
                self.assertIn(required, builder)

    def test_linux_builder_keeps_the_single_appimage_product(self) -> None:
        builder = (REPO_ROOT / "scripts" / "build_linux.sh").read_text()
        self.assertIn(".AppImage", builder)
        self.assertIn("smoke appimage", builder)


class PackagingContractTest(unittest.TestCase):
    def test_payload_is_complete_deterministic_and_free_of_editable_or_user_inputs(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            make_fixture(root)
            source_identity = (root / "app" / "src" / "BuildInfo.lua").read_bytes()
            first = root / "first.love"
            second = root / "second.love"
            first_listing = root / "first.txt"
            second_listing = root / "second.txt"

            result = run_packer(root, first, first_listing)
            self.assertEqual(result.returncode, 0, result.stderr)
            result = run_packer(root, second, second_listing)
            self.assertEqual(result.returncode, 0, result.stderr)

            self.assertEqual(first.read_bytes(), second.read_bytes(), "repeated inputs must produce identical ZIP bytes")
            self.assertEqual(first_listing.read_bytes(), second_listing.read_bytes())
            self.assertEqual(
                (root / "app" / "src" / "BuildInfo.lua").read_bytes(),
                source_identity,
                "stamping must never mutate checkout identity",
            )

            with zipfile.ZipFile(first) as archive:
                names = archive.namelist()
                self.assertEqual(names, sorted(names), "archive order must be stable and sorted")
                self.assertEqual(len(names), len(set(names)), "archive members must be unique")
                self.assertIn("main.lua", names)
                self.assertIn("conf.lua", names)
                self.assertNotIn("app/main.lua", names)
                self.assertNotIn("app/conf.lua", names)
                for relative in (
                    SOURCE_FILES[2:]
                    + FONT_FILES
                    + AUDIO_FILES
                    + (BOOT_LOGO_FILE,)
                    + MAIN_MENU_ICON_FILES
                    + INPUT_GLYPH_FILES
                ):
                    self.assertIn(relative, names)
                self.assertNotIn(MAIN_MENU_ICON_SOURCE, names, "source artwork is not a runtime member")
                self.assertEqual(
                    [name for name in names if name.startswith("assets/ui/launcher/icons/")],
                    list(LAUNCHER_ICON_FILES),
                )
                self.assertFalse(any(name.startswith("assets/branding/") for name in names))
                self.assertNotIn("assets/ui/launcher/LICENSE.txt", names)
                for relative in EXCLUDED_FILES:
                    self.assertNotIn(relative, names)
                self.assertFalse(any("icons-src/" in name for name in names))
                self.assertFalse(any(name.startswith(("tests/", ".agents/", ".git/")) for name in names))
                self.assertFalse(any("\\" in name for name in names))
                self.assertFalse(
                    any(name.startswith("gen4/") and name not in ("gen4/battle.lua", "gen4/script.lua") for name in names),
                    "only the required generation-IV facade modules may be packaged",
                )

                identity = archive.read("app/src/BuildInfo.lua").decode("utf-8")
                self.assertRegex(identity, r'version\s*=\s*"1\.2\.3"')
                self.assertIn(f'runtimeProtocol = 1', identity)
                self.assertIn(f'runtimeInputDigest = "{RUNTIME_INPUT_DIGEST}"', identity)
                self.assertIn(
                    f'assetContractSourceDigest = "{ASSET_CONTRACT_SOURCE_DIGEST}"', identity
                )
                self.assertNotIn("commit", identity)
                self.assertIn("data/manifests/producer_stamp.lua", names)
                receipt = archive.read("data/manifests/producer_stamp.lua")
                self.assertEqual(
                    receipt,
                    (
                        'return { schema = 1, luaDigest = "'
                        + PRODUCER_INPUTS_MODULE.producer_digest(root)
                        + '", assetContractSourceDigest = "'
                        + ASSET_CONTRACT_SOURCE_DIGEST
                        + '" }\n'
                    ).encode(),
                )
                self.assertNotIn("development", identity)

                timestamps = {info.date_time for info in archive.infolist()}
                attributes = {info.external_attr for info in archive.infolist()}
                self.assertEqual(len(timestamps), 1, "ZIP timestamps must be fixed")
                self.assertNotIn(0, attributes, "archive permissions must be explicit")
                with zipfile.ZipFile(second) as repeated:
                    self.assertEqual(
                        [(info.filename, info.external_attr) for info in archive.infolist()],
                        [(info.filename, info.external_attr) for info in repeated.infolist()],
                    )

            self.assertEqual(first_listing.read_text().splitlines(), names)
            self.assertIn("assets/audio/launcher/README.md", names)
            self.assertFalse(any(name.endswith("/boot.txt") for name in names))

            development = root / "development.love"
            development_listing = root / "development.txt"
            result = run_packer(root, development, development_listing, version="dev")
            self.assertEqual(result.returncode, 0, result.stderr)
            with zipfile.ZipFile(development) as archive:
                identity = archive.read("app/src/BuildInfo.lua").decode("utf-8")
                self.assertRegex(identity, r'version\s*=\s*"dev"')
                self.assertNotIn("commit", identity)

    def test_source_receipt_and_contract_mismatch_preserve_last_good_payload(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            make_fixture(root)
            output = root / "payload.love"
            listing = root / "payload.txt"
            result = run_packer(root, output, listing)
            self.assertEqual(result.returncode, 0, result.stderr)
            previous_payload = output.read_bytes()
            previous_listing = listing.read_bytes()

            result = run_packer(
                root,
                output,
                listing,
                asset_contract_source_digest="3" * 64,
            )
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("asset-contract source digest", result.stderr)
            self.assertEqual(output.read_bytes(), previous_payload)
            self.assertEqual(listing.read_bytes(), previous_listing)

            write_file(root, "data/manifests/producer_stamp.lua", b"untrusted source stamp\n")
            result = run_packer(root, output, listing)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("generated for staging", result.stderr)
            self.assertEqual(output.read_bytes(), previous_payload)
            self.assertEqual(listing.read_bytes(), previous_listing)

    def test_native_shell_art_is_excluded_from_the_runtime_payload(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            make_fixture(root)
            write_file(root, "assets/branding/nested/unreviewed.icns", b"unapproved shell artwork fixture\n")
            output = root / "runtime.love"

            result = run_packer(root, output, root / "listing.txt")

            self.assertEqual(result.returncode, 0, result.stderr)
            with zipfile.ZipFile(output) as archive:
                names = archive.namelist()
            self.assertFalse(any(name.startswith("assets/branding/") for name in names))

    def test_obsolete_art_is_not_required_and_unreviewed_shell_art_is_never_packaged(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            make_fixture(root)
            for relative in OBSOLETE_LAUNCHER_FILES + CUSTOM_BRANDING_FILES:
                (root / relative).unlink()
            write_file(root, "assets/branding/unreviewed.png", b"unapproved shell artwork fixture\n")
            write_file(root, "assets/branding/unreviewed.ico", b"unapproved shell artwork fixture\n")
            output = root / "runtime-only.love"

            result = run_packer(root, output, root / "listing.txt")

            self.assertEqual(result.returncode, 0, result.stderr)
            with zipfile.ZipFile(output) as archive:
                names = archive.namelist()
            self.assertFalse(any(name.startswith("assets/branding/") for name in names))
            self.assertFalse(any(name.startswith("assets/ui/launcher/icons/") for name in names))

    def test_missing_required_source_or_asset_preserves_the_previous_payload_and_listing(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            output = root / "portemon.love"
            listing = root / "listing.txt"
            for relative in (
                "gen4/battle.lua",
                "assets/fonts/galmuri/Galmuri11.ttf",
                "assets/fonts/galmuri/Galmuri11-Bold.ttf",
                "assets/audio/launcher/boot.ogg",
                "assets/audio/launcher/focus.ogg",
                "assets/audio/launcher/README.md",
            ):
                with self.subTest(missing=relative):
                    make_fixture(root)
                    result = run_packer(root, output, listing)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    previous_payload = output.read_bytes()
                    previous_listing = listing.read_bytes()
                    (root / relative).unlink()

                    result = run_packer(root, output, listing)

                    self.assertNotEqual(result.returncode, 0, "missing required runtime input must fail the build")
                    self.assertIn(relative, result.stderr + result.stdout)
                    self.assertEqual(output.read_bytes(), previous_payload)
                    self.assertEqual(listing.read_bytes(), previous_listing)

    def test_launcher_font_members_are_required_before_publication(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            output = root / "portemon.love"
            listing = root / "listing.txt"
            for relative in LAUNCHER_FONT_FILES:
                with self.subTest(member=relative):
                    make_fixture(root)
                    for present in LAUNCHER_FONT_FILES:
                        write_file(root, present, b"isolated packaging fixture\n")
                    result = run_packer(root, output, listing)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    with zipfile.ZipFile(output) as archive:
                        self.assertIn(relative, archive.namelist(), "the licensed font must join the payload")
                    previous_payload = output.read_bytes()
                    previous_listing = listing.read_bytes()

                    (root / relative).unlink()

                    result = run_packer(root, output, listing)

                    self.assertNotEqual(result.returncode, 0, "a missing launcher font must fail the build")
                    self.assertIn(relative, result.stderr + result.stdout)
                    self.assertEqual(output.read_bytes(), previous_payload)
                    self.assertEqual(listing.read_bytes(), previous_listing)

    def test_boot_logo_member_is_required_before_publication(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            output = root / "portemon.love"
            listing = root / "listing.txt"
            make_fixture(root)
            result = run_packer(root, output, listing)
            self.assertEqual(result.returncode, 0, result.stderr)
            with zipfile.ZipFile(output) as archive:
                self.assertIn(BOOT_LOGO_FILE, archive.namelist(), "the boot logo must join the payload")
            previous_payload = output.read_bytes()
            previous_listing = listing.read_bytes()

            (root / BOOT_LOGO_FILE).unlink()

            result = run_packer(root, output, listing)

            self.assertNotEqual(result.returncode, 0, "a missing boot logo must fail the build")
            self.assertIn(BOOT_LOGO_FILE, result.stderr + result.stdout)
            self.assertEqual(output.read_bytes(), previous_payload)
            self.assertEqual(listing.read_bytes(), previous_listing)

    def test_main_menu_icon_members_are_required_before_publication(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            output = root / "portemon.love"
            listing = root / "listing.txt"
            for relative in MAIN_MENU_ICON_FILES:
                with self.subTest(member=relative):
                    make_fixture(root)
                    result = run_packer(root, output, listing)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    with zipfile.ZipFile(output) as archive:
                        self.assertIn(relative, archive.namelist(), "the licensed icon must join the payload")
                    previous_payload = output.read_bytes()
                    previous_listing = listing.read_bytes()

                    (root / relative).unlink()

                    result = run_packer(root, output, listing)

                    self.assertNotEqual(result.returncode, 0, "a missing icon member must fail the build")
                    self.assertIn(relative, result.stderr + result.stdout)
                    self.assertEqual(output.read_bytes(), previous_payload)
                    self.assertEqual(listing.read_bytes(), previous_listing)

    def test_missing_source_tree_or_aliased_listing_cannot_publish_a_payload(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / "source"
            make_fixture(source)
            output = root / "portemon.love"
            result = run_packer(source, output, None)
            self.assertEqual(result.returncode, 0, result.stderr)
            previous = output.read_bytes()

            aliased = run_packer(source, output, output)
            self.assertNotEqual(aliased.returncode, 0, "a listing cannot overwrite its own payload")
            self.assertEqual(output.read_bytes(), previous)

            shutil.rmtree(source / "game/hgss/src")
            missing = run_packer(source, output, None)
            self.assertNotEqual(missing.returncode, 0, "a missing required source tree must fail before publication")
            self.assertIn("game/hgss/src", missing.stderr + missing.stdout)
            self.assertEqual(output.read_bytes(), previous)

    def test_invalid_build_identity_is_rejected_without_replacing_valid_output(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            make_fixture(root)
            output = root / "portemon.love"
            listing = root / "listing.txt"
            result = run_packer(root, output, listing)
            self.assertEqual(result.returncode, 0, result.stderr)
            previous_payload = output.read_bytes()
            previous_listing = listing.read_bytes()
            for version in ("1.2", "v0.1.0", "0.1.0-01"):
                with self.subTest(version=version):
                    result = run_packer(root, output, listing, version=version)
                    self.assertNotEqual(result.returncode, 0, "invalid build identity must fail before publication")
                    self.assertEqual(output.read_bytes(), previous_payload)
                    self.assertEqual(listing.read_bytes(), previous_listing)

    def test_shared_payload_ignores_branding_bytes(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            first_source = root / "first"
            second_source = root / "second"
            make_fixture(first_source)
            make_fixture(second_source)
            first_master = first_source / BRANDING_MASTER
            second_master = second_source / BRANDING_MASTER
            _write_rgba_png(first_master, 512, 512, lambda x, y: (10, 20, 30, 255))
            _write_rgba_png(second_master, 512, 512, lambda x, y: (200, 210, 220, 255))
            first_output = root / "first.love"
            second_output = root / "second.love"
            result = run_packer(first_source, first_output, root / "first.txt")
            self.assertEqual(result.returncode, 0, result.stderr)
            result = run_packer(second_source, second_output, root / "second.txt")
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(first_output.read_bytes(), second_output.read_bytes(), "branding bytes must not alter the payload")
            with zipfile.ZipFile(first_output) as archive:
                self.assertFalse(any(name.startswith("assets/branding/") for name in archive.namelist()))


def android_build_blocker() -> str | None:
    if not sys.platform.startswith("linux") or os.uname().machine != "x86_64":
        return "Android packaging requires a Linux x86_64 host"
    for command in ("python3", "curl", "tar", "patch", "make", "gcc", "luajit", "keytool"):
        if shutil.which(command) is None:
            return f"required Android packaging tool is missing: {command}"
    java = os.environ.get("JAVA_HOME")
    java_bin = Path(java) / "bin" / "java" if java else Path(shutil.which("java") or "")
    if not java_bin.is_file():
        return "JDK 17 is required for Android packaging"
    result = subprocess.run([str(java_bin), "-version"], check=False, capture_output=True, text=True)
    match = re.search(r'version "(\d+)"', result.stdout + result.stderr)
    if match is None or match.group(1) != "17":
        return "JDK 17 is required for Android packaging"
    sdk = os.environ.get("ANDROID_SDK_ROOT") or os.environ.get("ANDROID_HOME")
    if not sdk:
        return "ANDROID_SDK_ROOT is required for Android packaging"
    sdk_root = Path(sdk)
    ndk = Path(os.environ.get("ANDROID_NDK_ROOT", sdk_root / "ndk" / "28.2.13676358"))
    build_tools = sdk_root / "build-tools" / "36.0.0"
    required = (
        ndk / "toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android21-clang",
        ndk / "toolchains/llvm/prebuilt/linux-x86_64/bin/armv7a-linux-androideabi21-clang",
        ndk / "toolchains/llvm/prebuilt/linux-x86_64/bin/x86_64-linux-android21-clang",
        build_tools / "zipalign",
        build_tools / "aapt2",
        build_tools / "apksigner",
        sdk_root / "platforms/android-36/android.jar",
    )
    missing = [str(path) for path in required if not path.exists()]
    if missing:
        return "locked Android tool is missing: " + missing[0]
    return None


def apk_badging(apk: Path) -> str:
    sdk = Path(os.environ.get("ANDROID_SDK_ROOT") or os.environ["ANDROID_HOME"])
    aapt2 = sdk / "build-tools" / "36.0.0" / "aapt2"
    return subprocess.run(
        [str(aapt2), "dump", "badging", str(apk)], check=True, capture_output=True, text=True
    ).stdout


class ReleaseVersionContractTest(unittest.TestCase):
    def test_semver_prerelease_and_build_metadata_are_preserved_exactly(self) -> None:
        version = "0.1.0-alpha.1+build.007"
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            payload = make_payload(root, version=version)
            with zipfile.ZipFile(payload) as archive:
                identity = archive.read("app/src/BuildInfo.lua").decode("utf-8")
            self.assertIn(f'version = "{version}"', identity)
            self.assertNotIn("commit", identity)

    def test_invalid_semver_never_replaces_a_valid_payload(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / "source"
            make_fixture(source)
            output = root / "release.love"
            listing = root / "release.txt"
            result = run_packer(source, output, listing, version=RELEASE_VERSION)
            self.assertEqual(result.returncode, 0, result.stderr)
            previous = (output.read_bytes(), listing.read_bytes())
            for version in (
                "v0.1.0",
                "00.1.0",
                "0.1",
                "0.1.0-01",
                "0.1.0-alpha.01",
                "0.1.0-alpha..1",
                "0.1.0+",
                "0.1.0-alpha_1",
                "0.1.0\n",
            ):
                with self.subTest(version=version):
                    output.write_bytes(previous[0])
                    listing.write_bytes(previous[1])
                    result = run_packer(source, output, listing, version=version)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn("version", result.stderr + result.stdout)
                    self.assertEqual((output.read_bytes(), listing.read_bytes()), previous)

    def test_android_version_code_is_explicit_and_must_match_payload_identity(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            payload = make_payload(root)
            output = root / "previous.apk"
            output.write_bytes(b"previous validated APK\n")
            result = run_android(payload, output, version_code=None)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("version-code", result.stdout + result.stderr)
            self.assertEqual(output.read_bytes(), b"previous validated APK\n")
            result = run_android(payload, output, version="0.1.0-alpha.2")
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("identity", result.stdout + result.stderr)
            self.assertEqual(output.read_bytes(), b"previous validated APK\n")

    def test_android_version_code_must_be_a_positive_integer_before_host_build(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            payload = make_payload(root)
            output = root / "previous.apk"
            output.write_bytes(b"previous validated APK\n")
            for version_code in ("0", "-1", "+1", "01", "1.0", "one", " 1", "1 "):
                with self.subTest(version_code=version_code):
                    result = run_android(payload, output, version_code=version_code)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn("version code", result.stderr + result.stdout)
                    self.assertEqual(output.read_bytes(), b"previous validated APK\n")

    def test_native_runtime_tag_never_blocks_product_version_order(self) -> None:
        sys.path.insert(0, str(REPO_ROOT / "scripts" / "packaging"))
        try:
            import check_release_order
        finally:
            sys.path.remove(str(REPO_ROOT / "scripts" / "packaging"))
        self.assertEqual(
            check_release_order.main(["--version", "0.2.0", "--tag", "runtime-v9", "--tag", "v0.1.0"]),
            0,
            "a native runtime release tag must never block a product release",
        )
        self.assertEqual(
            check_release_order.main(
                ["--version", "0.2.0-alpha.1", "--tag", "runtime-v9", "--tag", "v0.1.0"]
            ),
            0,
        )
        self.assertEqual(check_release_order.blocking_tags("0.2.0", ["runtime-v9"]), [])
        self.assertNotEqual(
            check_release_order.main(["--version", "0.2.0", "--tag", "runtime-v9", "--tag", "v0.2.0"]),
            0,
            "an actual product tag at the same precedence still blocks",
        )


class MacosMetadataContractTest(unittest.TestCase):
    def test_builder_metadata_sets_and_verifies_the_renamed_product_executable(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            plist = Path(directory) / "Info.plist"
            plist.write_bytes(plistlib.dumps({"CFBundleExecutable": "love", "LSMinimumSystemVersion": "10.11"}))
            result = subprocess.run(
                [sys.executable, str(MACOS_METADATA), "--plist", str(plist), "--version", "0.1.0"],
                cwd=REPO_ROOT, check=False, capture_output=True, text=True,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            info = plistlib.loads(plist.read_bytes())
            self.assertEqual(info["CFBundleExecutable"], "portemon")
            self.assertEqual(info["CFBundleIdentifier"], "io.github.portemonnitro.portemon")
            self.assertEqual(info["CFBundleName"], "Portémon Nitro")
            self.assertEqual(info["CFBundleDisplayName"], "Portémon Nitro")
            self.assertEqual(info["CFBundleShortVersionString"], "0.1.0")
            self.assertEqual(info["CFBundleVersion"], "0.1.0")
            self.assertEqual(info["CFBundleIconFile"], "portemon")
            self.assertEqual(info["LSMinimumSystemVersion"], "10.11")
            self.assertEqual(info["UTExportedTypeDeclarations"][0]["UTTypeIdentifier"], "io.github.portemonnitro.nds-rom")

            verified = subprocess.run(
                [sys.executable, str(MACOS_METADATA), "--plist", str(plist), "--version", "0.1.0", "--verify"],
                cwd=REPO_ROOT, check=False, capture_output=True, text=True,
            )
            self.assertEqual(verified.returncode, 0, verified.stdout + verified.stderr)
            info["CFBundleExecutable"] = "love"
            info["CFBundleIconFile"] = "love"
            plist.write_bytes(plistlib.dumps(info))
            verified = subprocess.run(
                [sys.executable, str(MACOS_METADATA), "--plist", str(plist), "--version", "0.1.0", "--verify"],
                cwd=REPO_ROOT, check=False, capture_output=True, text=True,
            )
            self.assertNotEqual(verified.returncode, 0)
            self.assertIn("CFBundleExecutable", verified.stdout + verified.stderr)


class PackagedSmokeEnvironmentTest(unittest.TestCase):
    def test_every_desktop_smoke_environment_selects_the_null_audio_backend(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for platform in ("linux", "macos", "windows"):
                with self.subTest(platform=platform):
                    environment = SMOKE_ENVIRONMENT_MODULE.environment(platform, root)
                    self.assertEqual(environment["ALSOFT_DRIVERS"], "null")
                    self.assertEqual(environment["PORTEMON_DISABLE_UPDATE_CHECK"], "1")
                    self.assertTrue(all(Path(value).is_absolute() for name, value in environment.items() if name not in ("ALSOFT_DRIVERS", "PORTEMON_DISABLE_UPDATE_CHECK")))

    def test_posix_smoke_process_receives_owned_roots_without_mutating_its_parent(self) -> None:
        sentinels = {
            "HOME": str(REPO_ROOT / "real-home"),
            "XDG_DATA_HOME": str(REPO_ROOT / "real-data"),
            "XDG_CACHE_HOME": str(REPO_ROOT / "real-cache"),
            "PORTEMON_SAVE_DIR": str(REPO_ROOT / "real-save"),
            "ALSOFT_DRIVERS": "pulse",
        }
        expected = {
            "linux": {
                "HOME": "home",
                "XDG_DATA_HOME": "data",
                "XDG_CACHE_HOME": "cache",
                "PORTEMON_SAVE_DIR": "data",
            },
            "macos": {"HOME": "home", "PORTEMON_SAVE_DIR": "data"},
        }
        probe = (
            "import json, os, pathlib, sys; "
            "pathlib.Path(sys.argv[1]).write_text(json.dumps(dict(os.environ)))"
        )
        with mock.patch.dict(os.environ, sentinels):
            for platform, roots in expected.items():
                with self.subTest(platform=platform), tempfile.TemporaryDirectory() as directory:
                    root = Path(directory) / "smoke root é"
                    root.mkdir()
                    captured = root / "environment.json"
                    result = subprocess.run(
                        ["bash", str(SMOKE_RUNNER), platform, str(root), sys.executable, "-c", probe, str(captured)],
                        cwd=REPO_ROOT, check=False, capture_output=True, text=True,
                    )
                    self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                    environment = json.loads(captured.read_text())
                    self.assertEqual(environment["ALSOFT_DRIVERS"], "null")
                    for name, relative in roots.items():
                        self.assertEqual(environment[name], str(root / relative))
                    for name, value in sentinels.items():
                        self.assertEqual(os.environ[name], value, "smoke setup must not mutate the builder environment")

    def test_smoke_runner_fails_closed_when_environment_generation_fails(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            tools = root / "tools"
            tools.mkdir()
            python = tools / "python3"
            python.write_text("#!/bin/sh\nexit 1\n")
            python.chmod(0o755)
            marker = root / "launched"
            environment = os.environ.copy()
            environment["PATH"] = str(tools) + os.pathsep + environment.get("PATH", "")
            result = subprocess.run(
                ["bash", str(SMOKE_RUNNER), "linux", str(root), "touch", str(marker)],
                cwd=REPO_ROOT, env=environment, check=False, capture_output=True, text=True,
            )
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(marker.exists(), "a smoke process must never launch without its isolated environment")

    def test_windows_smoke_environment_owns_every_native_user_root(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory) / "smoke root é"
            root.mkdir()
            result = subprocess.run(
                [sys.executable, str(SMOKE_ENVIRONMENT), "--platform", "windows", "--root", str(root)],
                cwd=REPO_ROOT, check=False, capture_output=True, text=True,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(
                json.loads(result.stdout),
                {
                    "APPDATA": str(root / "roaming"),
                    "LOCALAPPDATA": str(root / "local"),
                    "USERPROFILE": str(root / "home"),
                    "PORTEMON_SAVE_DIR": str(root / "data"),
                    "ALSOFT_DRIVERS": "null",
                    "PORTEMON_DISABLE_UPDATE_CHECK": "1",
                },
            )

    def test_archive_smoke_uses_owned_platform_roots_for_every_child(self) -> None:
        expected = {
            "linux": {"HOME": "home", "XDG_DATA_HOME": "data", "XDG_CACHE_HOME": "cache", "PORTEMON_SAVE_DIR": "data"},
            "windows": {
                "APPDATA": "roaming",
                "LOCALAPPDATA": "local",
                "USERPROFILE": "home",
                "PORTEMON_SAVE_DIR": "data",
            },
            "macos": {"HOME": "home", "PORTEMON_SAVE_DIR": "data"},
        }
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            payload = make_payload(root)
            with zipfile.ZipFile(payload) as archive:
                original_conf = archive.read("conf.lua")
            environment_module = SMOKE_ENVIRONMENT_MODULE
            packaged_environment = environment_module.environment

            def environment_with_audio(platform, owned_root):
                values = packaged_environment(platform, owned_root)
                values["ALSOFT_DRIVERS"] = "null"
                return values

            for platform, roots in expected.items():
                with self.subTest(platform=platform):
                    launches = []

                    def check_environment(environment):
                        root = Path(environment["PORTEMON_SAVE_DIR"]).parent
                        self.assertEqual(environment["PORTEMON_SMOKE_PARENT_SENTINEL"], "preserved")
                        self.assertEqual(environment["ALSOFT_DRIVERS"], "null")
                        for name, relative in roots.items():
                            owned = root / relative
                            self.assertEqual(environment[name], str(owned))
                            self.assertTrue(owned.is_dir(), f"{name} root must exist before launch")
                        self.assertNotIn("LUA_PATH", environment)
                        self.assertNotIn("LUA_CPATH", environment)
                        launches.append(environment.copy())

                    def run(command, **kwargs):
                        if "--version" in command:
                            return subprocess.CompletedProcess(command, 0, "LOVE 11.5 (fixture)\n", "")
                        check_environment(kwargs["env"])
                        with zipfile.ZipFile(Path(command[1])) as archive:
                            self.assertEqual(archive.read("conf.lua"), archive_probe_conf(original_conf))
                        return subprocess.CompletedProcess(command, 0, "ARCHIVE_SMOKE_OK version=fixture frames=2\n", "")

                    def popen(command, **kwargs):
                        check_environment(kwargs["env"])
                        with zipfile.ZipFile(Path(command[1])) as archive:
                            self.assertEqual(archive.read("conf.lua"), original_conf)
                        return process

                    process = mock.Mock()
                    process.poll.return_value = None
                    parent = os.environ.copy()
                    parent.update({
                        "LOVE_BIN": "/fixture/love",
                        "PORTEMON_SMOKE_PARENT_SENTINEL": "preserved",
                        "LUA_PATH": "/real/lua/path",
                        "LUA_CPATH": "/real/lua/cpath",
                        "ALSOFT_DRIVERS": "pulse",
                    })
                    with (
                        mock.patch.dict(os.environ, parent, clear=True),
                        mock.patch(f"{__name__}.host_smoke_platform", return_value=platform),
                        mock.patch.object(environment_module, "environment", side_effect=environment_with_audio),
                        mock.patch(f"{__name__}.subprocess.run", side_effect=run),
                        mock.patch(f"{__name__}.subprocess.Popen", side_effect=popen),
                        mock.patch(f"{__name__}.stop_process"),
                        mock.patch(f"{__name__}.time.sleep"),
                    ):
                        smoke_payload(payload)
                        self.assertEqual(os.environ["ALSOFT_DRIVERS"], "pulse")

                    self.assertEqual(len(launches), 2, "untouched and probe launches must use the same owned environment")
                    self.assertEqual(launches[0], launches[1])
                    self.assertFalse((root / "null").exists(), "the audio backend value is not an owned directory")


ICON_HELPER = REPO_ROOT / "scripts" / "packaging" / "app_icon.py"
EXPECTED_WINDOWS_ICON_SIZES = (16, 24, 32, 48, 64, 128, 256)
EXPECTED_ANDROID_DENSITIES = {
    "drawable-mdpi": 48,
    "drawable-hdpi": 72,
    "drawable-xhdpi": 96,
    "drawable-xxhdpi": 144,
    "drawable-xxxhdpi": 192,
}
BRANDING_MASTER = "assets/branding/icon.png"


def _png_chunk(kind: bytes, data: bytes) -> bytes:
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)


def _write_rgba_png(path: Path, width: int, height: int, pixel) -> None:
    rows = b"".join(
        b"\x00" + b"".join(struct.pack("BBBB", *pixel(x, y)) for x in range(width))
        for y in range(height)
    )
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(
        b"\x89PNG\r\n\x1a\n"
        + _png_chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
        + _png_chunk(b"IDAT", zlib.compress(rows))
        + _png_chunk(b"IEND", b"")
    )


def _quadrant_pixel(opaque: bool):
    def pixel(x: int, y: int) -> tuple[int, int, int, int]:
        left = x < 256
        top = y < 256
        if top and left:
            return (220, 30, 30, 255)
        if top and not left:
            return (30, 200, 60, 255)
        if not top and left:
            return (40, 80, 220, 255 if opaque else 128)
        return (230, 200, 40, 255 if opaque else 0)
    return pixel


def _write_synthetic_master(path: Path, *, opaque: bool) -> None:
    _write_rgba_png(path, 512, 512, _quadrant_pixel(opaque))


def _read_png(path: Path) -> tuple[int, int, int, list[bytes]]:
    data = path.read_bytes()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", f"not a PNG: {path}"
    offset = 8
    width = height = 0
    color_type = 0
    bit_depth = 0
    idat = b""
    while offset < len(data):
        (length,) = struct.unpack(">I", data[offset:offset + 4])
        kind = data[offset + 4:offset + 8]
        chunk = data[offset + 8:offset + 8 + length]
        if kind == b"IHDR":
            width, height, bit_depth, color_type, _, _, _ = struct.unpack(">IIBBBBB", chunk)
        elif kind == b"IDAT":
            idat += chunk
        offset += 12 + length
    assert bit_depth == 8, f"unexpected bit depth in {path}"
    if color_type not in (2, 6):
        raise AssertionError(f"unexpected color type {color_type} in {path}")
    channels = 4 if color_type == 6 else 3
    raw = zlib.decompress(idat)
    stride = width * channels
    rows: list[bytes] = []
    previous = bytearray(stride)
    position = 0
    for _ in range(height):
        filter_type = raw[position]
        position += 1
        current = bytearray(raw[position:position + stride])
        position += stride
        if filter_type == 1:
            for i in range(channels, stride):
                current[i] = (current[i] + current[i - channels]) & 0xFF
        elif filter_type == 2:
            for i in range(stride):
                current[i] = (current[i] + previous[i]) & 0xFF
        elif filter_type == 3:
            for i in range(stride):
                left = current[i - channels] if i >= channels else 0
                current[i] = (current[i] + ((left + previous[i]) >> 1)) & 0xFF
        elif filter_type == 4:
            for i in range(stride):
                left = current[i - channels] if i >= channels else 0
                up = previous[i]
                upper_left = previous[i - channels] if i >= channels else 0
                predictor = left + up - upper_left
                distances = (abs(predictor - left), abs(predictor - up), abs(predictor - upper_left))
                paeth = (left, up, upper_left)[distances.index(min(distances))]
                current[i] = (current[i] + paeth) & 0xFF
        elif filter_type != 0:
            raise AssertionError(f"unsupported PNG filter {filter_type} in {path}")
        rows.append(bytes(current))
        previous = current
    return width, height, color_type, rows


def _sample(rows: list[bytes], channels: int, x: int, y: int) -> tuple[int, ...]:
    base = x * channels
    return tuple(rows[y][base:base + channels])


def _parse_ico_frames(path: Path) -> list[tuple[int, int, bytes]]:
    data = path.read_bytes()
    reserved, kind, count = struct.unpack("<HHH", data[:6])
    assert reserved == 0 and kind == 1, f"not an ICO file: {path}"
    frames = []
    for index in range(count):
        entry = data[6 + index * 16:6 + (index + 1) * 16]
        width_byte, height_byte, _, _, _, _, size, offset = struct.unpack("<BBBBHHII", entry)
        declared = width_byte if width_byte != 0 else 256
        assert (height_byte if height_byte != 0 else 256) == declared
        frames.append((declared, size, data[offset:offset + size]))
    return frames


def _png_dimensions(data: bytes) -> tuple[int, int]:
    assert data[:8] == b"\x89PNG\r\n\x1a\n"
    offset = 8
    while offset < len(data):
        (length,) = struct.unpack(">I", data[offset:offset + 4])
        kind = data[offset + 4:offset + 8]
        if kind == b"IHDR":
            width, height = struct.unpack(">II", data[offset + 8:offset + 16])
            return width, height
        offset += 12 + length
    raise AssertionError("ICO frame has no IHDR")


def _run_icon_helper(arguments: list[str], *, timeout: int = 180) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [sys.executable, str(ICON_HELPER), *arguments],
        cwd=REPO_ROOT,
        check=False,
        capture_output=True,
        text=True,
        timeout=timeout,
    )


def _write_apple_catalog(directory: Path, images: list[dict[str, object]]) -> None:
    directory.mkdir(parents=True, exist_ok=True)
    contents = {
        "images": images,
        "info": {"version": 1, "author": "synthetic packaging fixture"},
    }
    (directory / "Contents.json").write_text(json.dumps(contents, indent=2) + "\n", encoding="utf-8")


def _mac_fixture_images() -> list[dict[str, object]]:
    images: list[dict[str, object]] = []
    for size, scale in ((16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)):
        images.append({"size": f"{size}x{size}", "scale": f"{scale}x", "idiom": "mac", "filename": f"icon-{size}x{size}@{scale}x.png"})
    return images


def _phone_fixture_images() -> list[dict[str, object]]:
    return [
        {"size": "20x20", "scale": "2x", "idiom": "iphone"},
        {"size": "20x20", "scale": "3x", "idiom": "iphone", "filename": "icon-20pt@3x.png"},
        {"size": "29x29", "scale": "2x", "idiom": "iphone", "filename": "icon-29pt@2x.png"},
        {"size": "29x29", "scale": "3x", "idiom": "iphone", "filename": "icon-29pt@3x.png"},
        {"size": "40x40", "scale": "2x", "idiom": "iphone", "filename": "icon-40pt@2x.png"},
        {"size": "40x40", "scale": "3x", "idiom": "iphone", "filename": "icon-40pt@3x.png"},
        {"size": "60x60", "scale": "2x", "idiom": "iphone", "filename": "icon-60pt@2x.png"},
        {"size": "60x60", "scale": "3x", "idiom": "iphone", "filename": "icon-60pt@3x.png"},
        {"size": "76x76", "scale": "1x", "idiom": "ipad", "filename": "icon-76pt@1x.png"},
        {"size": "76x76", "scale": "2x", "idiom": "ipad", "filename": "icon-76pt@2x.png"},
        {"size": "83.5x83.5", "scale": "2x", "idiom": "ipad"},
        {"size": "1024x1024", "scale": "1x", "idiom": "ios-marketing", "filename": "icon-1024.png"},
    ]

class NativeAppIconContractTest(unittest.TestCase):
    def test_one_valid_master_drives_every_platform_variant(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            master = root / "master.png"
            _write_synthetic_master(master, opaque=True)
            before = master.read_bytes()

            windows_output = root / "product.ico"
            result = _run_icon_helper(["--source", str(master), "--platform", "windows", "--output", str(windows_output)])
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            frames = _parse_ico_frames(windows_output)
            self.assertEqual(sorted(size for size, _, _ in frames), sorted(EXPECTED_WINDOWS_ICON_SIZES))
            for declared, _, payload in frames:
                self.assertTrue(payload.startswith(b"\x89PNG\r\n\x1a\n"), "icon frames must carry PNG data")
                self.assertEqual(_png_dimensions(payload), (declared, declared))

            linux_output = root / "product.png"
            result = _run_icon_helper(["--source", str(master), "--platform", "linux", "--output", str(linux_output)])
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            width, height, color_type, rows = _read_png(linux_output)
            self.assertEqual((width, height), (256, 256))
            self.assertEqual(color_type, 6, "desktop artwork must retain its alpha channel")
            self.assertEqual(_sample(rows, 4, 64, 64)[:3], (220, 30, 30))
            self.assertEqual(_sample(rows, 4, 192, 64)[:3], (30, 200, 60))

            shell = root / "shell"
            result = _run_icon_helper(["--source", str(master), "--platform", "android", "--output", str(shell)])
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            for qualifier, size in EXPECTED_ANDROID_DENSITIES.items():
                candidate = shell / "app" / "src" / "main" / "res" / qualifier / "love.png"
                self.assertTrue(candidate.is_file(), f"missing density resource: {qualifier}")
                width, height, color_type, _ = _read_png(candidate)
                self.assertEqual((width, height), (size, size))
                self.assertEqual(color_type, 6)

            mac_catalog = root / "mac.xcassets" / "MacIcon.appiconset"
            _write_apple_catalog(mac_catalog, _mac_fixture_images())
            result = _run_icon_helper(["--source", str(master), "--platform", "macos", "--output", str(mac_catalog)])
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            contents = json.loads((mac_catalog / "Contents.json").read_text(encoding="utf-8"))
            for entry in contents["images"]:
                self.assertIn("filename", entry)
                candidate = mac_catalog / str(entry["filename"])
                self.assertTrue(candidate.is_file(), f"missing catalog image: {entry['filename']}")
                size = int(str(entry["size"]).split("x")[0])
                scale = int(str(entry["scale"]).rstrip("x"))
                width, height, _, _ = _read_png(candidate)
                self.assertEqual((width, height), (size * scale, size * scale))

            phone_catalog = root / "phone.xcassets" / "PhoneIcon.appiconset"
            _write_apple_catalog(phone_catalog, _phone_fixture_images())
            result = _run_icon_helper(["--source", str(master), "--platform", "ios", "--output", str(phone_catalog)])
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            contents = json.loads((phone_catalog / "Contents.json").read_text(encoding="utf-8"))
            by_name = {str(entry.get("filename")): entry for entry in contents["images"]}
            self.assertNotIn("None", by_name)
            self.assertNotIn("", by_name)
            marketing = phone_catalog / "icon-1024.png"
            self.assertTrue(marketing.is_file(), "the marketing slot must resolve to a real file")
            width, height, color_type, _ = _read_png(marketing)
            self.assertEqual((width, height), (1024, 1024))
            self.assertEqual(color_type, 2, "phone artwork must be flattened without an alpha channel")

            self.assertEqual(master.read_bytes(), before, "generation must never mutate its source image")

    def test_desktop_keeps_transparency_while_phone_flattens_over_white(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            master = root / "translucent.png"
            _write_synthetic_master(master, opaque=False)

            linux_output = root / "desktop.png"
            result = _run_icon_helper(["--source", str(master), "--platform", "linux", "--output", str(linux_output)])
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            width, height, color_type, rows = _read_png(linux_output)
            self.assertEqual((width, height), (256, 256))
            self.assertEqual(color_type, 6)
            translucent = _sample(rows, 4, 64, 192)
            self.assertTrue(100 <= translucent[3] <= 156, f"desktop alpha must survive conversion: {translucent}")
            vanished = _sample(rows, 4, 192, 192)
            self.assertEqual(vanished[3], 0, "a fully transparent quadrant must stay transparent on desktop")

            phone_catalog = root / "phone.xcassets" / "PhoneIcon.appiconset"
            _write_apple_catalog(phone_catalog, _phone_fixture_images())
            result = _run_icon_helper(["--source", str(master), "--platform", "ios", "--output", str(phone_catalog)])
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            contents = json.loads((phone_catalog / "Contents.json").read_text(encoding="utf-8"))
            candidates = [phone_catalog / str(entry["filename"]) for entry in contents["images"] if entry.get("filename")]
            self.assertTrue(candidates)
            for candidate in candidates:
                _, _, color_type, _ = _read_png(candidate)
                self.assertEqual(color_type, 2, f"phone artwork must carry no alpha channel: {candidate.name}")
            marketing = phone_catalog / "icon-1024.png"
            _, _, _, rows = _read_png(marketing)
            corner = _sample(rows, 3, 1023, 1023)
            self.assertTrue(all(channel >= 200 for channel in corner), f"transparent source must flatten to white: {corner}")
            opposite = _sample(rows, 3, 100, 100)
            self.assertTrue(opposite[0] >= 150, f"opaque artwork must survive flattening: {opposite}")

    def test_invalid_master_fails_closed_and_keeps_prior_output(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            sentinel_windows = root / "prior.ico"
            sentinel_windows.write_bytes(b"prior validated icon\n")
            sentinel_linux = root / "prior.png"
            sentinel_linux.write_bytes(b"prior validated icon\n")
            good = root / "good.png"
            _write_synthetic_master(good, opaque=True)
            result = _run_icon_helper(["--validate-only", "--source", str(good)])
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertFalse((root / "unexpected.ico").exists())

            band = b"".join(b"\x00" + b"\xff\x00\x00\xff" * 512 for _ in range(256))
            non_square = (
                b"\x89PNG\r\n\x1a\n"
                + _png_chunk(b"IHDR", struct.pack(">IIBBBBB", 512, 256, 8, 6, 0, 0, 0))
                + _png_chunk(b"IDAT", zlib.compress(band))
                + _png_chunk(b"IEND", b"")
            )
            small_rows = b"".join(b"\x00" + b"\x00\x00\x00\xff" * 128 for _ in range(128))
            too_small = (
                b"\x89PNG\r\n\x1a\n"
                + _png_chunk(b"IHDR", struct.pack(">IIBBBBB", 128, 128, 8, 6, 0, 0, 0))
                + _png_chunk(b"IDAT", zlib.compress(small_rows))
                + _png_chunk(b"IEND", b"")
            )
            clear_rows = b"".join(b"\x00" + b"\x00\x00\x00\x00" * 512 for _ in range(512))
            all_transparent = (
                b"\x89PNG\r\n\x1a\n"
                + _png_chunk(b"IHDR", struct.pack(">IIBBBBB", 512, 512, 8, 6, 0, 0, 0))
                + _png_chunk(b"IDAT", zlib.compress(clear_rows))
                + _png_chunk(b"IEND", b"")
            )
            animated_rows = b"".join(b"\x00" + b"\x00\x00\x00\xff" * 64 for _ in range(64))
            animated = (
                b"\x89PNG\r\n\x1a\n"
                + _png_chunk(b"IHDR", struct.pack(">IIBBBBB", 64, 64, 8, 6, 0, 0, 0))
                + _png_chunk(b"acTL", struct.pack(">II", 2, 0))
                + _png_chunk(b"IDAT", zlib.compress(animated_rows))
                + _png_chunk(b"IEND", b"")
            )
            cases: dict[str, bytes | None] = {
                "missing": None,
                "corrupt": b"not an image at all\n",
                "non-square": non_square,
                "too-small": too_small,
                "all-transparent": all_transparent,
                "animated": animated,
            }
            for name, payload in cases.items():
                with self.subTest(case=name):
                    candidate = root / f"{name}.png"
                    if payload is None:
                        if candidate.exists():
                            candidate.unlink()
                    else:
                        candidate.write_bytes(payload)
                    result = _run_icon_helper(["--validate-only", "--source", str(candidate)])
                    self.assertNotEqual(result.returncode, 0, f"{name} master must fail validation")
                    result = _run_icon_helper(["--source", str(candidate), "--platform", "windows", "--output", str(root / f"{name}.ico")])
                    self.assertNotEqual(result.returncode, 0, f"{name} master must not generate windows art")
                    result = _run_icon_helper(["--source", str(candidate), "--platform", "linux", "--output", str(root / f"{name}-out.png")])
                    self.assertNotEqual(result.returncode, 0, f"{name} master must not generate desktop art")
            self.assertEqual(sentinel_windows.read_bytes(), b"prior validated icon\n")
            self.assertEqual(sentinel_linux.read_bytes(), b"prior validated icon\n")
            combined = _run_icon_helper(["--validate-only", "--source", str(good), "--platform", "windows"])
            self.assertNotEqual(combined.returncode, 0, "validation mode takes no platform")
            unknown = _run_icon_helper(["--source", str(good), "--platform", "bogus"])
            self.assertNotEqual(unknown.returncode, 0, "unknown platforms must fail")

    def test_apple_catalog_fills_missing_slots_without_leaving_stock_entries(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            master = root / "master.png"
            _write_synthetic_master(master, opaque=True)
            catalog = root / "phone.xcassets" / "PhoneIcon.appiconset"
            _write_apple_catalog(catalog, _phone_fixture_images())
            result = _run_icon_helper(["--source", str(master), "--platform", "ios", "--output", str(catalog)])
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            contents = json.loads((catalog / "Contents.json").read_text(encoding="utf-8"))
            self.assertEqual(contents["info"], {"version": 1, "author": "synthetic packaging fixture"})
            seen: dict[str, tuple[int, int]] = {}
            for entry in contents["images"]:
                filename = entry.get("filename")
                self.assertIsInstance(filename, str)
                assert isinstance(filename, str)
                self.assertTrue(filename and "/" not in filename and chr(92) not in filename, f"unsafe catalog name: {filename!r}")
                candidate = catalog / filename
                self.assertTrue(candidate.is_file(), f"catalog entry has no image: {filename}")
                point = float(str(entry["size"]).split("x")[0])
                scale = int(str(entry["scale"]).rstrip("x"))
                expected = int(round(point * scale))
                if point == 83.5:
                    self.assertEqual(expected, 167)
                width, height, _, _ = _read_png(candidate)
                self.assertEqual((width, height), (expected, expected))
                if filename in seen:
                    self.assertEqual(seen[filename], (expected, expected), "shared filenames must agree on pixels")
                seen[filename] = (expected, expected)
            self.assertTrue(any(name.startswith("icon-20pt") for name in seen), "empty 20pt slots need deterministic names")
            self.assertTrue(any("167" in name or "83" in name for name in seen), "the fractional slot needs a deterministic name")
            marketing = [name for name in seen if "1024" in name]
            self.assertTrue(marketing, "the marketing slot must survive conversion")
            width, height, _, _ = _read_png(catalog / marketing[0])
            self.assertEqual((width, height), (1024, 1024), "a 512 master must upscale to the marketing size")

    def test_shared_payload_ignores_branding_bytes(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            first_source = root / "first"
            second_source = root / "second"
            make_fixture(first_source)
            make_fixture(second_source)
            first_master = first_source / BRANDING_MASTER
            second_master = second_source / BRANDING_MASTER
            _write_rgba_png(first_master, 512, 512, lambda x, y: (10, 20, 30, 255))
            _write_rgba_png(second_master, 512, 512, lambda x, y: (200, 210, 220, 255))
            first_output = root / "first.love"
            second_output = root / "second.love"
            result = run_packer(first_source, first_output, root / "first.txt")
            self.assertEqual(result.returncode, 0, result.stderr)
            result = run_packer(second_source, second_output, root / "second.txt")
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(first_output.read_bytes(), second_output.read_bytes(), "branding bytes must not alter the payload")
            with zipfile.ZipFile(first_output) as archive:
                self.assertFalse(any(name.startswith("assets/branding/") for name in archive.namelist()))


class DesktopBuilderContractTest(unittest.TestCase):
    def test_linux_wrapper_rejects_payload_identity_mismatch_before_dependencies(self) -> None:
        if not sys.platform.startswith("linux") or os.uname().machine != "x86_64":
            self.skipTest("unverified native Linux gate: requires Linux x86_64")
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            payload = make_payload(root)
            output = root / "previous.AppImage"
            output.write_bytes(b"previous validated AppImage\n")
            result = subprocess.run(
                [str(REPO_ROOT / "scripts/build_linux.sh"), "--love", str(payload),
                 "--version", "0.1.0-alpha.2", "--output", str(output)],
                cwd=REPO_ROOT, check=False, capture_output=True, text=True,
            )
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("identity", result.stdout + result.stderr)
            self.assertEqual(output.read_bytes(), b"previous validated AppImage\n")

    def test_nfd_refuses_a_foreign_platform_without_replacing_output(self) -> None:
        target = "windows" if sys.platform.startswith("linux") else "linux"
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "nfd"
            output.mkdir()
            marker = output / "previous.txt"
            marker.write_bytes(b"previous validated output\n")
            result = subprocess.run(
                [sys.executable, str(REPO_ROOT / "scripts/packaging/build_nfd.py"),
                 "--platform", target, "--arch", "x64", "--output", str(output)],
                cwd=REPO_ROOT, check=False, capture_output=True, text=True,
            )
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("require", result.stdout + result.stderr)
            self.assertEqual(marker.read_bytes(), b"previous validated output\n")

    def test_nfd_never_promotes_a_stale_staging_tree(self) -> None:
        sys.path.insert(0, str(NFD_BUILDER.parent))
        import build_nfd

        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            output = root / "nfd"
            stale = output.with_name(output.name + ".staging")
            write_file(stale, "interrupted.txt", b"must never be promoted\n")
            source = root / "cache" / "source" / "nativefiledialog-extended-fixture"
            source.mkdir(parents=True)
            shutil.copyfile(REPO_ROOT / "app" / "native" / "LICENSE", source / "LICENSE")
            library = root / "fixture-libnfd.so"
            library.write_bytes(b"fixture NFDe library\n")
            cmake = subprocess.CompletedProcess(["cmake", "--version"], 0, "cmake version 3.30.0\n", "")
            pins = json.loads((REPO_ROOT / "scripts" / "packaging" / "pins.json").read_text())
            real_sha256 = build_nfd.sha256

            def fixture_sha256(path: Path) -> str:
                if path == source / "LICENSE":
                    return str(pins["nfde"]["license"]["value"])
                return real_sha256(path)

            with (
                mock.patch.dict(os.environ, {"PORTEMON_BUILD_CACHE": str(root / "cache")}),
                mock.patch.object(build_nfd.platform, "system", return_value="Linux"),
                mock.patch.object(build_nfd.platform, "machine", return_value="x86_64"),
                mock.patch.object(build_nfd.shutil, "which", return_value="/fixture/tool"),
                mock.patch.object(build_nfd.subprocess, "run", return_value=cmake),
                mock.patch.object(build_nfd, "sha256", side_effect=fixture_sha256),
                mock.patch.object(build_nfd, "source_tree", return_value=source),
                mock.patch.object(build_nfd, "build_library", return_value=library),
                mock.patch.object(build_nfd, "verify_symbols"),
                mock.patch.object(build_nfd, "verify_architecture"),
            ):
                build_nfd.build(output, "linux")

            self.assertEqual((output / "libnfd.so").read_bytes(), library.read_bytes())
            self.assertEqual((output / "LICENSE").read_bytes(), (REPO_ROOT / "app" / "native" / "LICENSE").read_bytes())
            self.assertEqual({path.name for path in output.iterdir()}, {"libnfd.so", "LICENSE"})
            self.assertTrue((stale / "interrupted.txt").is_file(), "foreign stale staging must not be reused or deleted")




class AndroidReleaseContractTest(unittest.TestCase):
    def test_release_requires_every_signing_input_before_host_tools(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            payload = make_payload(root)
            output = root / "previous.apk"
            output.write_bytes(b"previous validated APK\n")
            keystore = root / "ephemeral.keystore"
            keystore.write_bytes(b"not a real key; negative preflight fixture\n")
            values = {
                "PORTEMON_ANDROID_KEYSTORE": str(keystore),
                "PORTEMON_ANDROID_KEYSTORE_PASSWORD": "password-value-must-not-be-logged",
                "PORTEMON_ANDROID_KEY_ALIAS": "alias-value-must-not-be-logged",
                "PORTEMON_ANDROID_KEY_PASSWORD": "key-password-value-must-not-be-logged",
            }
            for missing in ANDROID_SIGNING_VARIABLES:
                for missing_value in (None, ""):
                    with self.subTest(missing=missing, empty=missing_value == ""):
                        environment = dict(values)
                        if missing_value is None:
                            environment.pop(missing)
                        else:
                            environment[missing] = missing_value
                        result = run_android(payload, output, release=True, environment=environment)
                        diagnostics = result.stdout + result.stderr
                        self.assertNotEqual(result.returncode, 0)
                        self.assertIn(missing, diagnostics)
                        for name in ANDROID_SIGNING_VARIABLES[1:]:
                            self.assertNotIn(values[name], diagnostics)
                        self.assertEqual(output.read_bytes(), b"previous validated APK\n")

    def test_release_rejects_an_unreadable_keystore_without_replacing_output(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            payload = make_payload(root)
            output = root / "previous.apk"
            output.write_bytes(b"previous validated APK\n")
            environment = {
                "PORTEMON_ANDROID_KEYSTORE": str(root / "missing.keystore"),
                "PORTEMON_ANDROID_KEYSTORE_PASSWORD": "password-value-must-not-be-logged",
                "PORTEMON_ANDROID_KEY_ALIAS": "alias-value-must-not-be-logged",
                "PORTEMON_ANDROID_KEY_PASSWORD": "key-password-value-must-not-be-logged",
            }
            result = run_android(payload, output, release=True, environment=environment)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("PORTEMON_ANDROID_KEYSTORE", result.stdout + result.stderr)
            for name in ANDROID_SIGNING_VARIABLES[1:]:
                self.assertNotIn(environment[name], result.stdout + result.stderr)
            self.assertEqual(output.read_bytes(), b"previous validated APK\n")

    def test_debug_build_keeps_its_default_identity_without_signing_credentials(self) -> None:
        blocker = android_build_blocker()
        if blocker is not None:
            self.skipTest(f"unverified native Android gate: {blocker}")
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            payload = make_payload(root)
            output = root / "debug.apk"
            result = run_android(payload, output, version_code="7", timeout=1800)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            with zipfile.ZipFile(output) as archive:
                self.assertEqual(archive.read("assets/game.love"), payload.read_bytes())
            badging = apk_badging(output)
            self.assertIn("package: name='io.github.portemonnitro.portemon.dev'", badging)
            self.assertIn("versionCode='7'", badging)
            self.assertIn(f"versionName='{RELEASE_VERSION}'", badging)


MACOS_JIT_EXERCISE_BODY = """\
  local status = jit.status()
  assert(status == expected, "jit.status mismatch: expected " .. tostring(expected) .. ", saw " .. tostring(status))
  local ffi = require("ffi")
  local buffer = ffi.new("uint8_t[4]")
  buffer[0], buffer[1], buffer[2], buffer[3] = 1, 2, 3, 4
  assert(buffer[0] + buffer[1] + buffer[2] + buffer[3] == 10, "ffi round-trip failed")
  local function hot(limit)
    local total = 0
    for i = 1, limit do total = total + (i % 7) end
    return total
  end
  if expected then
    jit.flush()
    jit.opt.start("hotloop=1")
  end
  local result = 0
  for _ = 1, 200 do result = hot(500) end
  assert(result == 1497, "hot loop result mismatch: " .. tostring(result))
  local util = require("jit.util")
  local traces = 0
  for id = 1, 256 do
    if util.traceinfo(id) ~= nil then traces = traces + 1 end
  end
  if expected then
    assert(traces >= 1, "expected at least one compiled trace on capable silicon")
  else
    assert(traces == 0, "interpreter mode must not compile traces")
  end
  return string.format("result=%d traces=%d", result, traces)
"""

MACOS_JIT_PROBE_MAIN_TEMPLATE = """\
local CHANNEL = "macos_jit_probe_result"
local mode = (os.getenv("PORTEMON_MACOS_JIT") == "0") and "off" or "on"
local expected_on = (mode == "on")

local DEFINITION = [==[
local function exercise(expected)
@BODY@
end
]==]

local exercise = assert(loadstring(DEFINITION .. "\\nreturn exercise"))()

function love.load()
  assert(jit.arch == "arm64", "probe requires Apple Silicon, saw " .. tostring(jit.arch))
  local main_detail = exercise(expected_on)
  local channel = love.thread.getChannel(CHANNEL)
  channel:clear()
  local worker = love.thread.newThread(
    DEFINITION
    .. "\\nlocal channel = love.thread.getChannel('" .. CHANNEL .. "')"
    .. "\\nchannel:push(exercise(" .. tostring(expected_on) .. "))"
  )
  worker:start()
  local deadline = love.timer.getTime() + 60
  while worker:isRunning() and love.timer.getTime() < deadline do
    love.timer.sleep(0.05)
  end
  assert(not worker:isRunning(), "worker thread timed out")
  local failure = worker:getError()
  assert(failure == nil, "worker thread failed: " .. tostring(failure))
  local worker_detail = channel:pop()
  assert(worker_detail ~= nil, "worker thread produced no JIT evidence")
  local main_result = tostring(main_detail):match("^result=(%d+)")
  local worker_result = tostring(worker_detail):match("^result=(%d+)")
  assert(main_result ~= nil and main_result == worker_result, "main and worker states disagreed")
  print("@MARKER@ " .. string.format("mode=%s arch=%s main=%s worker=%s", mode, jit.arch, main_detail, tostring(worker_detail)))
  love.event.quit(0)
end
"""


def macos_jit_probe_main() -> bytes:
    return MACOS_JIT_PROBE_MAIN_TEMPLATE.replace("@BODY@", MACOS_JIT_EXERCISE_BODY).replace(
        "@MARKER@", MACOS_JIT_PROBE_MARKER
    ).encode("utf-8")


def macos_jit_probe_conf(original: bytes) -> bytes:
    return original + b"\n" + textwrap.dedent(
        """\
        local packagedConf = love.conf
        function love.conf(t)
          packagedConf(t)
          t.window = false
          t.modules.audio = false
        end
        """
    ).encode("utf-8")


def run_apple_stage(
    arguments: list[str], *, environment: dict[str, str] | None = None
) -> subprocess.CompletedProcess[str]:
    env = os.environ.copy()
    if environment:
        env.update(environment)
    return subprocess.run(
        ["bash", str(APPLE_STAGE), *arguments],
        cwd=REPO_ROOT,
        check=False,
        capture_output=True,
        text=True,
        timeout=300,
        env=env,
    )


def write_refusing_command(directory: Path, name: str) -> None:
    shim = directory / name
    shim.write_text(
        "#!/bin/sh\n"
        f"echo \"packaging fixture {name}: refusing network access\" >&2\n"
        "exit 1\n",
        encoding="utf-8",
    )
    shim.chmod(0o755)


def write_tampering_curl(directory: Path) -> None:
    shim = directory / "curl"
    shim.write_text(
        textwrap.dedent(
            """\
            #!/bin/sh
            out=""
            want=""
            for arg in "$@"; do
              if [ "$want" = "yes" ]; then out="$arg"; want=""; fi
              case "$arg" in --output|-o) want="yes";; esac
            done
            if [ -z "$out" ]; then
              for arg in "$@"; do
                case "$arg" in -*) ;; *) out="$arg";; esac
              done
            fi
            [ -n "$out" ] || exit 1
            printf 'tampered packaging fixture, not upstream source\\n' > "$out"
            exit 0
            """
        ),
        encoding="utf-8",
    )
    shim.chmod(0o755)


def workflow_job_sections(text: str) -> dict[str, str]:
    _, separator, remainder = text.partition("\njobs:\n")
    assert separator, "release workflow has no jobs table"
    sections: dict[str, str] = {}
    current: str | None = None
    for line in remainder.splitlines():
        if re.match(r"  [A-Za-z0-9_-]+:\s*$", line):
            current = line.strip().rstrip(":")
            sections[current] = ""
        elif current is not None:
            sections[current] += line + "\n"
    return sections


def mac_jit_blocker() -> str | None:
    if sys.platform != "darwin" or os.uname().machine != "arm64":
        return "Mac JIT evidence requires Apple Silicon; this host cannot execute the universal bundle"
    for command in ("xcodebuild", "lipo", "codesign"):
        if shutil.which(command) is None:
            return f"required Mac packaging tool is missing: {command}"
    return None


class AppleSourceContractTest(unittest.TestCase):
    def test_pinned_apple_dependencies_name_an_exact_upstream_commit(self) -> None:
        pins = json.loads((REPO_ROOT / "scripts" / "packaging" / "pins.json").read_text())
        entry = pins.get("love_apple_dependencies")
        self.assertIsNotNone(entry, "Apple source staging needs a pinned upstream dependency entry")
        assert entry is not None
        self.assertEqual(entry.get("url"), "https://github.com/love2d/love-apple-dependencies.git")
        commit = entry.get("commit")
        self.assertIsInstance(commit, str)
        assert isinstance(commit, str)
        self.assertRegex(commit, r"\A[0-9a-f]{40}\Z")

    def test_staging_rejects_an_unknown_platform_without_creating_output(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "apple-stage"
            result = run_apple_stage(["--platform", "tvos", "--output", str(output)])
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("platform", (result.stdout + result.stderr).lower())
            self.assertFalse(output.exists(), "rejected staging must not publish an output directory")

    def test_staging_refuses_a_preexisting_destination_and_keeps_the_sentinel(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            for platform in ("macos", "ios"):
                with self.subTest(platform=platform):
                    output = Path(directory) / f"apple-stage-{platform}"
                    output.mkdir()
                    sentinel = output / "sentinel.txt"
                    sentinel.write_bytes(b"previous validated stage\n")
                    result = run_apple_stage(["--platform", platform, "--output", str(output)])
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIsNone(
                        re.search(r"stage_apple\.sh.*[Nn]o such file", result.stderr),
                        "the Apple staging entry point itself must answer",
                    )
                    self.assertEqual(sentinel.read_bytes(), b"previous validated stage\n")

    def test_staging_requires_explicit_platform_and_output_before_any_host_work(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            cases = (
                [],
                ["--platform", "macos"],
                ["--output", str(root / "apple-stage")],
                ["--platform", "macos", "--output", str(root / "relative-stage")],
            )
            for argv in cases:
                with self.subTest(argv=argv):
                    result = run_apple_stage(argv)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIsNone(
                        re.search(r"stage_apple\.sh.*[Nn]o such file", result.stderr),
                        "the Apple staging entry point itself must answer",
                    )
                    self.assertFalse((root / "apple-stage").exists())
                    self.assertFalse((root / "relative-stage").exists())

    def test_staging_fails_closed_when_upstream_bytes_cannot_be_verified(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            fake_bin = root / "fake-bin"
            fake_bin.mkdir()
            write_tampering_curl(fake_bin)
            write_refusing_command(fake_bin, "git")
            output = root / "apple-stage"
            result = run_apple_stage(
                ["--platform", "macos", "--output", str(output)],
                environment={"PATH": str(fake_bin) + os.pathsep + os.environ.get("PATH", "")},
            )
            self.assertNotEqual(result.returncode, 0)
            self.assertIsNone(
                re.search(r"stage_apple\.sh.*[Nn]o such file", result.stderr),
                "the Apple staging entry point itself must answer",
            )
            self.assertFalse(output.exists(), "unverified upstream bytes must never be published")


class AppleDispatchContractTest(unittest.TestCase):
    def test_apple_only_smoke_dispatch_keeps_the_default_release_route(self) -> None:
        text = RELEASE_WORKFLOW.read_text()
        match = re.search(r"(?m)^\s+apple_only:\s*$", text)
        self.assertIsNotNone(match, "release dispatch needs an Apple-only smoke input")
        assert match is not None
        following = "\n".join(text.splitlines()[text[: match.start()].count("\n") :][:8])
        self.assertIn("boolean", following)
        self.assertIn("default: false", following)
        sections = workflow_job_sections(text)
        for name in ("windows", "linux", "android", "draft"):
            with self.subTest(job=name):
                self.assertIn(name, sections)
                predicate = next(
                    (
                        line
                        for line in sections[name].splitlines()
                        if line.strip().startswith("if:") and "apple_only" in line
                    ),
                    None,
                )
                self.assertIsNotNone(predicate, f"{name} must stay out of the Apple-only smoke dispatch")
        self.assertIn("macos", sections)
        self.assertIn("macos-15", sections["macos"])
        macos_predicates = [
            line for line in sections["macos"].splitlines() if line.strip().startswith("if:")
        ]
        self.assertTrue(
            all("apple_only" not in line for line in macos_predicates),
            "the macOS package must build in both dispatch modes",
        )


class MacShellJitContractTest(unittest.TestCase):
    def build_universal_macos_package(self, root: Path) -> tuple[Path, Path]:
        payload = make_payload(root)
        output = root / f"portemon-nitro-{RELEASE_VERSION}-macos-universal.zip"
        result = subprocess.run(
            [
                "bash",
                str(MACOS_BUILDER),
                "--love",
                str(payload),
                "--version",
                RELEASE_VERSION,
                "--output",
                str(output),
            ],
            cwd=REPO_ROOT,
            check=False,
            capture_output=True,
            text=True,
            timeout=3600,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue(output.is_file())
        return payload, output

    def extract_bundle(self, archive: Path, directory: Path) -> Path:
        with zipfile.ZipFile(archive) as package:
            package.extractall(directory)
        bundles = [path for path in directory.iterdir() if path.suffix == ".app"]
        self.assertEqual(len(bundles), 1, "Mac ZIP must carry exactly one application bundle")
        return bundles[0]

    def bundle_executable(self, bundle: Path) -> Path:
        macos = bundle / "Contents" / "MacOS"
        candidates = [path for path in macos.iterdir() if path.is_file() and os.access(path, os.X_OK)]
        self.assertEqual(len(candidates), 1, "Mac bundle must carry exactly one native executable")
        return candidates[0]

    def run_probe_in_a_copy(self, bundle: Path, root: Path, *, jit_env: str | None) -> subprocess.CompletedProcess[str]:
        probe_root = root / ("probe-on" if jit_env is None else "probe-off")
        home = probe_root / "home"
        cwd = probe_root / "unrelated-cwd"
        home.mkdir(parents=True)
        cwd.mkdir(parents=True)
        candidate = probe_root / bundle.name
        shutil.copytree(bundle, candidate, symlinks=True)
        game = candidate / "Contents" / "Resources" / "game.love"
        self.assertTrue(game.is_file(), "product bundle must carry its payload beside the executable")
        with zipfile.ZipFile(game) as archive:
            original_conf = archive.read("conf.lua")
            members = {
                info.filename: archive.read(info.filename)
                for info in archive.infolist()
                if info.filename not in ("main.lua", "conf.lua")
            }
        with zipfile.ZipFile(game, "w") as archive:
            for name, data in members.items():
                archive.writestr(name, data)
            archive.writestr("main.lua", macos_jit_probe_main())
            archive.writestr("conf.lua", macos_jit_probe_conf(original_conf))
        entitlements = probe_root / "entitlements.plist"
        extracted = subprocess.run(
            ["codesign", "-d", "--entitlements", str(entitlements), str(bundle)],
            check=False,
            capture_output=True,
            text=True,
        )
        sign = ["codesign", "--force", "--sign", "-"]
        if extracted.returncode == 0 and entitlements.is_file() and entitlements.stat().st_size > 0:
            sign += ["--entitlements", str(entitlements)]
        signed = subprocess.run(sign + [str(candidate)], check=False, capture_output=True, text=True)
        self.assertEqual(signed.returncode, 0, signed.stdout + signed.stderr)
        for name, owned_root in SMOKE_ENVIRONMENT_MODULE.environment("macos", home).items():
            if name != "ALSOFT_DRIVERS":
                Path(owned_root).mkdir(parents=True, exist_ok=True)
        environment = os.environ.copy()
        environment.update(SMOKE_ENVIRONMENT_MODULE.environment("macos", home))
        environment.update({"SDL_VIDEODRIVER": "offscreen", "LIBGL_ALWAYS_SOFTWARE": "1"})
        environment.pop("LUA_PATH", None)
        environment.pop("LUA_CPATH", None)
        environment.pop("PORTEMON_MACOS_JIT", None)
        if jit_env is not None:
            environment["PORTEMON_MACOS_JIT"] = jit_env
        return subprocess.run(
            [str(self.bundle_executable(candidate))],
            cwd=cwd,
            env=environment,
            check=False,
            capture_output=True,
            text=True,
            timeout=300,
        )

    def probe_marker(self, result: subprocess.CompletedProcess[str]) -> str:
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        marker = next(
            (line for line in result.stdout.splitlines() if line.startswith(MACOS_JIT_PROBE_MARKER)),
            None,
        )
        self.assertIsNotNone(marker, "probe must report its main/worker JIT evidence\n" + result.stdout + result.stderr)
        assert marker is not None
        self.assertIn("arch=arm64", marker)
        return marker

    def test_application_and_worker_compile_real_traces_on_capable_silicon(self) -> None:
        blocker = mac_jit_blocker()
        if blocker is not None:
            self.skipTest(f"unverified native Mac gate: {blocker}")
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            _, artifact = self.build_universal_macos_package(root)
            bundle = self.extract_bundle(artifact, root / "product")
            result = self.run_probe_in_a_copy(bundle, root, jit_env=None)
            marker = self.probe_marker(result)
            self.assertIn("mode=on", marker)

    def test_explicit_opt_out_restores_interpreter_mode_without_changing_the_product(self) -> None:
        blocker = mac_jit_blocker()
        if blocker is not None:
            self.skipTest(f"unverified native Mac gate: {blocker}")
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            payload, artifact = self.build_universal_macos_package(root)
            bundle = self.extract_bundle(artifact, root / "product")
            result = self.run_probe_in_a_copy(bundle, root, jit_env="0")
            marker = self.probe_marker(result)
            self.assertIn("mode=off", marker)
            with zipfile.ZipFile(artifact) as package:
                names = [name for name in package.namelist() if name.endswith("Contents/Resources/game.love")]
                self.assertEqual(len(names), 1)
                self.assertEqual(package.read(names[0]), payload.read_bytes())
                info = plistlib.loads(package.read(next(
                    name for name in package.namelist() if name.endswith("Contents/Info.plist")
                )))
            self.assertEqual(info["CFBundleIdentifier"], "io.github.portemonnitro.portemon")
            self.assertEqual(info["CFBundleExecutable"], "portemon")
            slices = subprocess.run(
                ["lipo", "-archs", str(self.bundle_executable(bundle))],
                check=False,
                capture_output=True,
                text=True,
            )
            self.assertEqual(slices.returncode, 0, slices.stdout + slices.stderr)
            self.assertIn("arm64", slices.stdout)
            self.assertIn("x86_64", slices.stdout)


def run_ios_builder(
    arguments: list[str], *, environment: dict[str, str] | None = None
) -> subprocess.CompletedProcess[str]:
    env = os.environ.copy()
    if environment:
        env.update(environment)
    return subprocess.run(
        ["bash", str(IOS_BUILDER), *arguments],
        cwd=REPO_ROOT,
        check=False,
        capture_output=True,
        text=True,
        timeout=300,
        env=env,
    )


def ios_device_blocker() -> str | None:
    if sys.platform != "darwin":
        return "iOS device packaging requires macOS with Xcode; this host cannot link or inspect an iPhoneOS binary"
    for command in ("xcodebuild", "lipo"):
        if shutil.which(command) is None:
            return f"required iOS packaging tool is missing: {command}"
    return None


class IosReleaseContractTest(unittest.TestCase):
    def assert_builder_answered(self, result: subprocess.CompletedProcess[str]) -> None:
        self.assertIsNone(
            re.search(r"[Nn]o such file", result.stdout + result.stderr),
            "the iOS builder entry point itself must answer",
        )

    def test_builder_rejects_a_malformed_version_without_touching_existing_output(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            payload = make_payload(root)
            output = root / "previous.ipa"
            output.write_bytes(b"previous validated IPA\n")
            result = run_ios_builder(
                [
                    "--love", str(payload),
                    "--version", "not-a-version",
                    "--version-code", "7",
                    "--output", str(output),
                ]
            )
            self.assertNotEqual(result.returncode, 0)
            self.assert_builder_answered(result)
            self.assertEqual(output.read_bytes(), b"previous validated IPA\n")

    def test_builder_requires_a_positive_integral_build_code(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            payload = make_payload(root)
            for build_code in ("0", "-3", "1.5", "", "seven"):
                with self.subTest(build_code=build_code):
                    output = root / f"previous-{build_code or 'empty'}.ipa"
                    output.write_bytes(b"previous validated IPA\n")
                    result = run_ios_builder(
                        [
                            "--love", str(payload),
                            "--version", RELEASE_VERSION,
                            "--version-code", build_code,
                            "--output", str(output),
                        ]
                    )
                    self.assertNotEqual(result.returncode, 0)
                    self.assert_builder_answered(result)
                    self.assertEqual(output.read_bytes(), b"previous validated IPA\n")

    def test_builder_rejects_a_payload_output_alias_before_any_host_build(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            payload = make_payload(root)
            before = payload.read_bytes()
            result = run_ios_builder(
                [
                    "--love", str(payload),
                    "--version", RELEASE_VERSION,
                    "--version-code", "7",
                    "--output", str(payload),
                ]
            )
            self.assertNotEqual(result.returncode, 0)
            self.assert_builder_answered(result)
            self.assertEqual(payload.read_bytes(), before)

    def test_workflow_builds_the_device_package_on_apple_silicon_without_secrets(self) -> None:
        sections = workflow_job_sections(RELEASE_WORKFLOW.read_text())
        self.assertIn("ios", sections)
        assert "ios" in sections
        self.assertIn("macos-15", sections["ios"])
        self.assertIn("build_ios.sh", sections["ios"])
        self.assertIn("release-ios", sections["ios"])
        self.assertNotIn("secrets", sections["ios"])

    def test_workflow_ships_the_device_package_directly_without_simulator_proof(self) -> None:
        # The experimental device package ships on the builder's own static
        # verification; no simulator shell is built and no candidate staging
        # holds the artifact out of the release glob.
        sections = workflow_job_sections(RELEASE_WORKFLOW.read_text())
        self.assertIn("ios", sections)
        assert "ios" in sections
        self.assertNotIn("ios-candidate", sections["ios"])
        self.assertNotIn("--simulator", sections["ios"])
        self.assertNotIn("ios/smoke.sh", sections["ios"])
        self.assertIn("release-ios", sections["ios"])
        self.assertIn("draft", sections)
        self.assertIn("pattern: release-*", sections["draft"])
        self.assertNotIn("ios-candidate", sections["draft"])

    def test_draft_treats_the_candidate_as_optional_but_keeps_required_platforms_mandatory(self) -> None:
        sections = workflow_job_sections(RELEASE_WORKFLOW.read_text())
        self.assertIn("draft", sections)
        draft = sections["draft"]
        for required in ("payload", "windows", "macos", "linux", "android", "ios"):
            with self.subTest(job=required):
                self.assertIn(required, draft)
        condition = next((line for line in draft.splitlines() if line.strip().startswith("if:")), None)
        self.assertIsNotNone(condition, "the draft gate keeps its explicit dispatch condition")
        assert condition is not None
        self.assertIn("apple_only", condition)
        self.assertNotIn(
            "needs.ios.result == 'success'",
            condition,
            "an unverified candidate must never block the otherwise successful draft",
        )

    def test_device_package_carries_an_iphoneos_arm64_executable(self) -> None:
        blocker = ios_device_blocker()
        if blocker is not None:
            self.skipTest(f"unverified native iOS gate: {blocker}")
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            payload = make_payload(root)
            output = root / f"portemon-nitro-{RELEASE_VERSION}-ios-arm64.ipa"
            result = run_ios_builder(
                [
                    "--love", str(payload),
                    "--version", RELEASE_VERSION,
                    "--version-code", "7",
                    "--output", str(output),
                ]
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertTrue(output.is_file())
            with zipfile.ZipFile(output) as package:
                apps = {
                    name.split("/")[1]
                    for name in package.namelist()
                    if name.startswith("Payload/") and name.count("/") >= 2
                }
                self.assertEqual(len(apps), 1, "device IPA carries exactly one application bundle")
                (bundle,) = apps
                plist_name = next(
                    name for name in package.namelist() if name.endswith(f"{bundle}/Info.plist")
                )
                info = plistlib.loads(package.read(plist_name))
                self.assertEqual(info["CFBundleIdentifier"], "io.github.portemonnitro.portemon")
                love_members = [name for name in package.namelist() if name.endswith(".love")]
                self.assertEqual(len(love_members), 1)
                self.assertTrue(love_members[0].endswith(f"{bundle}/game.love"))
                self.assertEqual(package.read(love_members[0]), payload.read_bytes())

    def test_matching_simulator_shell_boots_through_the_host_smoke_driver(self) -> None:
        blocker = ios_device_blocker()
        if blocker is not None:
            self.skipTest(f"unverified native iOS gate: {blocker}")
        if shutil.which("xcrun") is None:
            self.skipTest("unverified native iOS gate: required simulator tool is missing: xcrun")
        self.assertTrue(IOS_SMOKE_DRIVER.is_file(), "the simulator smoke driver must exist beside the builder")


def workflow_trigger_section(text: str) -> str:
    match = re.search(r"(?ms)^on:\n(.*?)(?=^permissions:|^jobs:)", text)
    assert match is not None, "workflow has no trigger section"
    return match.group(1)


class RuntimeReleaseWorkflowContractTest(unittest.TestCase):
    def test_runtime_workflow_is_manual_only_from_a_fixed_snapshot(self) -> None:
        text = RUNTIME_WORKFLOW.read_text()
        triggers = workflow_trigger_section(text)
        self.assertIn("workflow_dispatch", triggers)
        for forbidden in ("push", "pull_request", "workflow_call", "schedule"):
            with self.subTest(trigger=forbidden):
                self.assertIsNone(
                    re.search(rf"(?m)^\s+{forbidden}:\s*$", triggers),
                    f"the native runtime workflow must never run on {forbidden}",
                )
        self.assertIsNotNone(
            re.search(r"(?m)^\s+version:\s*$", triggers), "manual dispatch needs a version input"
        )
        following = triggers.split("version:", 1)[1]
        self.assertIn("required: true", following[:400])
        self.assertIn("runtime-v", text, "the release tag is the fixed runtime-vN form")
        self.assertIn("cancel-in-progress: false", text)
        sections = workflow_job_sections(text)
        writers = [name for name, body in sections.items() if "contents: write" in body]
        self.assertEqual(len(writers), 1, "only the final draft job may write repository contents")
        for name, body in sections.items():
            if name == writers[0]:
                continue
            with self.subTest(job=name):
                self.assertNotIn("contents: write", body)
        checkout_jobs = [name for name, body in sections.items() if "actions/checkout" in body]
        self.assertGreaterEqual(len(checkout_jobs), 4)
        for name in checkout_jobs:
            with self.subTest(job=name):
                self.assertIsNotNone(
                    re.search(r"ref:\s*\$\{\{\s*github\.sha\s*\}\}", sections[name]),
                    "every job must check out the exact workflow snapshot",
                )

    def test_runtime_workflow_builds_archives_and_drafts_all_nine_targets(self) -> None:
        text = RUNTIME_WORKFLOW.read_text()
        sections = workflow_job_sections(text)
        build_jobs = {
            name
            for name, body in sections.items()
            if re.search(r"runtime\.sh[^\n]*\bbuild\b", body)
        }
        self.assertGreaterEqual(len(build_jobs), 4, "the platform build jobs must be retained")
        for target in RUNTIME_TARGETS:
            with self.subTest(target=target):
                self.assertIsNotNone(
                    re.search(rf"runtime\.sh[^\n]*build[^\n]*--target\s+{re.escape(target)}\b", text),
                    f"{target} must be source-built from the exact snapshot",
                )
                self.assertIsNotNone(
                    re.search(rf"runtime-release\.sh[^\n]*archive[^\n]*--target\s+{re.escape(target)}\b", text),
                    f"{target} must be archived through the release assembler",
                )
        self.assertGreaterEqual(text.count("if-no-files-found: error"), len(RUNTIME_TARGETS))
        self.assertIn("upload-artifact", text)
        linux = next(
            body for body in sections.values() if re.search(r"build[^\n]*--target\s+linux-x86_64\b", body)
        )
        for required in ("runtime.sh check", "runtime.sh test --sanitizers", "scripts/test.sh"):
            with self.subTest(command=required):
                self.assertIn(required, linux)
        final_name, final = next(
            (name, body) for name, body in sections.items() if "gh release create" in body
        )
        self.assertIn("download-artifact", final)
        self.assertLess(final.index("runtime-release.sh"), final.index("gh release create"))
        for name in build_jobs - {final_name}:
            with self.subTest(needed=name):
                self.assertIn(name, final, "the final job needs every successful build job")
        create = final[final.index("gh release create") :]
        for required in ("--draft", "--prerelease", "--latest=false", "runtime-v"):
            with self.subTest(flag=required):
                self.assertIn(required, create)
        self.assertIsNotNone(re.search(r"--target\s+\$\{\{\s*github\.sha\s*\}\}", create))
        self.assertNotIn("--clobber", text)
        self.assertIsNone(re.search(r"(?<![\w-])--latest(?!\s*=\s*false)", create))

    def test_ci_classifies_committed_changes_before_native_setup(self) -> None:
        text = CI_WORKFLOW.read_text()
        triggers = workflow_trigger_section(text)
        for retained in ("push", "pull_request", "workflow_call"):
            with self.subTest(trigger=retained):
                self.assertIsNotNone(re.search(rf"(?m)^\s+{retained}:\s*$", triggers))
        sections = workflow_job_sections(text)
        static = sections["static"]
        self.assertIn("scripts/runtime_test.sh", static)
        self.assertIn("scripts/lint.sh", static)
        test = sections["test"]
        self.assertIn("runtime.sh changes", test)
        self.assertIn("needs-build", test)
        self.assertIn("pull_request.base.sha", test)
        self.assertIn("github.event.before", test)
        self.assertIsNotNone(
            re.search(r"(?m)^\s+if:.*(needs-build|source_required|native_required|changes|steps\.)", test),
            "pinned LLVM and native build setup must be conditional",
        )
        self.assertIn("install-llvm", test)
        for required in ("runtime.sh check", "runtime.sh test --sanitizers", "build --target linux-x86_64"):
            with self.subTest(command=required):
                self.assertIn(required, test)
        self.assertIn("scripts/test.sh", test)
        self.assertIn("--self-test", test)
        timeout = re.search(r"timeout-minutes:\s*(\d+)", test)
        self.assertIsNotNone(timeout, "the combined test job needs an explicit timeout")
        assert timeout is not None
        self.assertLessEqual(int(timeout.group(1)), 90)
        self.assertNotIn("continue-on-error", text)

    def test_product_release_stays_independent_of_runtime_publication(self) -> None:
        text = RELEASE_WORKFLOW.read_text()
        triggers = workflow_trigger_section(text)
        self.assertIn("workflow_dispatch", triggers)
        self.assertIn("apple_only", triggers)
        sections = workflow_job_sections(text)
        for name in ("tests", "payload"):
            with self.subTest(job=name):
                self.assertIn(name, sections)
        self.assertIn("pack_love.py", sections["payload"])
        self.assertIn("needs-build", text, "product jobs install source-build prerequisites conditionally")
        self.assertNotIn("runtime-release.sh", text)
        self.assertNotIn("runtime-v", text)

    def test_product_linux_source_dependencies_are_conditional_on_source_build(self) -> None:
        sections = workflow_job_sections(RELEASE_WORKFLOW.read_text())
        linux = sections["linux"]
        marker = "- name: Install native build dependencies"
        self.assertIn(marker, linux, "the Linux job must install native build dependencies")
        step = linux.split(marker, 1)[1].split("\n      - ", 1)[0]
        self.assertIn(
            "if: ${{ steps.needs-build.outputs.source_required == 'true' }}",
            step,
            "native build dependencies install only when a source build is required",
        )
        for required in (
            "ninja-build",
            "zlib1g-dev",
            "libasound2-dev",
            "libfreetype-dev",
            "libopenal-dev",
            "libpulse-dev",
            "libvorbis-dev",
            "libx11-dev",
        ):
            with self.subTest(package=required):
                self.assertIn(required, step)

    def test_lint_runs_conditional_native_formatting(self) -> None:
        lint = (REPO_ROOT / "scripts" / "lint.sh").read_text()
        self.assertIn("runtime.sh", lint)
        classify = lint.index("changes")
        format_at = lint.index("format-changed")
        self.assertLess(classify, format_at, "classification runs before any native formatting")
        self.assertIn("failures=1", lint[format_at : format_at + 600])

    def test_guidance_and_container_match_the_runtime_workflow(self) -> None:
        guides = (
            REPO_ROOT / "AGENTS.md",
            REPO_ROOT / "runtime" / "AGENTS.md",
            REPO_ROOT / "tests" / "AGENTS.md",
        )
        combined = ""
        for guide in guides:
            with self.subTest(guide=str(guide)):
                text = guide.read_text()
                combined += text
                self.assertNotIn("runtime.py", text, "guidance must not require the Python runtime command")
                self.assertIn("runtime.sh", text)
        self.assertIn("canonical", combined)
        container = (REPO_ROOT / "Containerfile").read_text()
        self.assertNotIn("bartbes", container)
        self.assertIsNone(re.search(r"(?m)^\s+love\s*\\\s*$", container), "stock love must not be installed")
        self.assertIn("SDL_VIDEODRIVER=offscreen", container)


class RuntimeScriptContractTest(unittest.TestCase):
    """The shell runtime command and the Python packager share one receipt."""

    def test_fixture_carries_shared_producer_roots(self) -> None:
        with tempfile.TemporaryDirectory(prefix="portemon-runtime-roots-") as directory:
            root = Path(directory) / "source"
            make_fixture(root)
            roots = root / "scripts/packaging/producer-roots.txt"
            self.assertTrue(roots.is_file(), "the packaging fixture must carry the shared producer roots file")
            self.assertEqual(
                roots.read_text(encoding="utf-8").splitlines(),
                [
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
                ],
            )

    def test_shell_producer_receipt_matches_packaged_capture(self) -> None:
        runtime_command = REPO_ROOT / "scripts/runtime.sh"
        self.assertTrue(runtime_command.is_file(), "scripts/runtime.sh must exist for the producer parity check")
        with tempfile.TemporaryDirectory(prefix="portemon-runtime-parity-") as directory:
            root = Path(directory) / "source"
            make_fixture(root)
            # Give the fixture a complete runtime-command tree so the shell
            # receipt is computed over exactly the captured packager bytes.
            for relative in (
                "scripts/runtime.sh",
                "scripts/lib/runtime-inputs.sh",
                "scripts/lib/runtime-build.sh",
                "scripts/lib/runtime-gates.sh",
                "scripts/lib/producer-inputs.sh",
                "scripts/lib/runtime-pins.cmake",
                "scripts/packaging/pins.json",
                "scripts/packaging/stage_apple.sh",
                "scripts/packaging/runtime.patch",
                "scripts/packaging/macos/jit.patch",
                "scripts/packaging/producer-roots.txt",
                "runtime/CMakeLists.txt",
                "runtime/digest_config.h",
            ):
                source = REPO_ROOT / relative
                self.assertTrue(source.is_file(), f"parity fixture needs {relative}")
                target = root / relative
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(source, target)
            (root / "runtime/src").mkdir(parents=True, exist_ok=True)
            (root / "runtime/src/fixture.cpp").write_bytes(b"int fixture() { return 0; }\n")
            (root / "runtime/canonical.tsv").write_bytes(b"schema\t1\nrelease\tnone\n")

            def shell_receipt() -> str:
                result = subprocess.run(
                    ["bash", str(root / "scripts/runtime.sh"), "producer-key"],
                    cwd=root,
                    check=False,
                    capture_output=True,
                    text=True,
                    timeout=60,
                )
                self.assertEqual(result.returncode, 0, result.stderr)
                return result.stdout.strip()

            def packaged_receipt() -> str:
                return PRODUCER_INPUTS_MODULE.producer_digest_from_captured(
                    PRODUCER_INPUTS_MODULE.capture_sources(root)
                )

            first = shell_receipt()
            self.assertEqual(first, packaged_receipt())
            (root / "data/manifests/producer_stamp.lua").write_bytes(b"return {}\n")
            self.assertEqual(shell_receipt(), first, "the stamp must exclude itself on both sides")
            recipe = root / "romdump/src/source/RomImporter.lua"
            recipe.write_bytes(recipe.read_bytes() + b"\n-- recipe edit\n")
            edited = shell_receipt()
            self.assertNotEqual(edited, first)
            self.assertEqual(edited, packaged_receipt())

    def test_smoke_payload_uses_runtime_ensure_host_without_love_bin(self) -> None:
        with tempfile.TemporaryDirectory(prefix="portemon-runtime-smoke-") as directory:
            root = Path(directory)
            payload = make_payload(root)
            custom_root = root / "runtime-root"
            custom_host = custom_root / "bin/love"
            custom_host.parent.mkdir(parents=True)
            custom_host.write_text("#!/bin/sh\n", encoding="utf-8")
            custom_host.chmod(0o755)
            ensure_commands: list[list[str]] = []
            launch_commands: list[list[str]] = []

            def run(command, **kwargs):
                command = [str(part) for part in command]
                if any("runtime.sh" in part for part in command) and "ensure" in command:
                    ensure_commands.append(command)
                    return subprocess.CompletedProcess(command, 0, f"{custom_root}\n", "")
                launch_commands.append(command)
                environment = kwargs.get("env") or {}
                probe_output = environment.get("PORTEMON_RUNTIME_PROBE_OUTPUT")
                if probe_output:
                    Path(probe_output).write_text(
                        f"protocol\t1\ninputDigest\t{RUNTIME_INPUT_DIGEST}\n"
                        f"assetContractSourceDigest\t{ASSET_CONTRACT_SOURCE_DIGEST}\n"
                        f"loveCommit\t6eb8d546736d5915a8b5af30b2cf33456dfdcb1a\n"
                        "target\tlinux-x86_64\n",
                        encoding="utf-8",
                    )
                    return subprocess.CompletedProcess(command, 0, "", "")
                if "--version" in command:
                    return subprocess.CompletedProcess(command, 0, "LOVE 11.5 (fixture)\n", "")
                return subprocess.CompletedProcess(
                    command, 0, "ARCHIVE_SMOKE_OK version=fixture frames=2\n", ""
                )

            process = mock.Mock()
            process.poll.return_value = None

            def popen(command, **_kwargs):
                launch_commands.append([str(part) for part in command])
                return process

            real_which = shutil.which

            def which(name, *args, **kwargs):
                if name == "love":
                    return "/stock/love"
                return real_which(name, *args, **kwargs)

            with (
                mock.patch.dict(os.environ, {"LOVE_BIN": ""}),
                mock.patch(f"{__name__}.host_smoke_platform", return_value="linux"),
                mock.patch.object(shutil, "which", side_effect=which),
                mock.patch(f"{__name__}.subprocess.run", side_effect=run),
                mock.patch(f"{__name__}.subprocess.Popen", side_effect=popen),
                mock.patch(f"{__name__}.stop_process"),
                mock.patch(f"{__name__}.time.sleep"),
            ):
                smoke_payload(payload)
            self.assertEqual(len(ensure_commands), 1, "smoke must resolve the custom host through the runtime command once")
            self.assertIn("--target", ensure_commands[0])
            self.assertIn("linux-x86_64", ensure_commands[0])
            for command in launch_commands:
                self.assertEqual(command[0], str(custom_host), "smoke launches must use the ensured custom host")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--love", type=Path, help="validate and smoke an existing payload without rebuilding it")
    parser.add_argument("--listing", type=Path, help="optional listing to compare with the existing payload")
    args, remaining = parser.parse_known_args()
    if args.love is not None:
        try:
            smoke_payload(args.love.resolve(), args.listing.resolve() if args.listing else None)
        except (OSError, RuntimeError, subprocess.SubprocessError, zipfile.BadZipFile) as error:
            print(f"archive smoke failed: {error}", file=sys.stderr)
            raise SystemExit(1)
        raise SystemExit(0)
    unittest.main(argv=[sys.argv[0], *remaining])

