#!/usr/bin/env bash
# Build the pinned Android debug or signed release shell around one immutable payload.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo"

love_payload=""
version=""
version_code=""
output=""
release=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    --release) release=true; shift ;;
    --love|--version|--version-code|--output)
      [[ $# -ge 2 ]] || { echo "build_android: $1 needs a value" >&2; exit 2; }
      case "$1" in
        --love) love_payload="$2" ;;
        --version) version="$2" ;;
        --version-code) version_code="$2" ;;
        --output) output="$2" ;;
      esac
      shift 2
      ;;
    *) echo "build_android: unknown argument $1" >&2; exit 2 ;;
  esac
done
[[ -n "$love_payload" && -n "$version" && -n "$version_code" && -n "$output" ]] || {
  echo "usage: scripts/build_android.sh [--release] --love <payload.love> --version <version> --version-code <positive-int> --output <apk>" >&2
  exit 2
}
[[ "$version_code" =~ ^[1-9][0-9]*$ ]] || { echo "build_android: version code must be a positive integer" >&2; exit 2; }
[[ -f "$love_payload" ]] || { echo "build_android: payload does not exist: $love_payload" >&2; exit 1; }
love_payload="$(realpath "$love_payload")"
mkdir -p "$(dirname "$output")"
output="$(realpath -m "$output")"
[[ "$love_payload" != "$output" ]] || { echo "build_android: output must differ from payload" >&2; exit 2; }

expected_runtime_key="$(bash "$repo/scripts/runtime.sh" key)" || { echo "build_android: cannot resolve the current runtime identity" >&2; exit 1; }
expected_asset_key="$(bash "$repo/scripts/runtime.sh" asset-key)" || { echo "build_android: cannot resolve the current asset contract identity" >&2; exit 1; }
payload_info="$(python3 - "$love_payload" "$version" "$expected_runtime_key" "$expected_asset_key" <<'PY'
from pathlib import Path
import hashlib
import re
import sys
import zipfile
sys.path.insert(0, str(Path("scripts").resolve()))
from pack_love import validate_identity
payload, wanted = Path(sys.argv[1]), sys.argv[2]
with zipfile.ZipFile(payload) as archive:
    identity = archive.read("app/src/BuildInfo.lua").decode("utf-8")
    version = re.search(r'version\s*=\s*"([^"]+)"', identity)
    if version is None or version.group(1) != wanted:
        raise SystemExit("build_android: payload identity does not match --version")
    validate_identity(version.group(1))
    if 'runtimeProtocol = 1' not in identity or f'runtimeInputDigest = "{sys.argv[3]}"' not in identity or f'assetContractSourceDigest = "{sys.argv[4]}"' not in identity:
        raise SystemExit("build_android: payload runtime identity does not match the verified runtime")
    if archive.testzip() is not None:
        raise SystemExit("build_android: payload CRC verification failed")
    print(version.group(1))
    print(hashlib.sha256(payload.read_bytes()).hexdigest())
PY
)"
mapfile -t payload_fields <<< "$payload_info"
[[ ${#payload_fields[@]} -eq 2 ]] || { echo "build_android: invalid payload metadata" >&2; exit 1; }
payload_sha="${payload_fields[1]}"

if $release; then
  [[ "$version" != "dev" ]] || { echo "build_android: release version must be a complete semantic version" >&2; exit 2; }
  for name in PORTEMON_ANDROID_KEYSTORE PORTEMON_ANDROID_KEYSTORE_PASSWORD PORTEMON_ANDROID_KEY_ALIAS PORTEMON_ANDROID_KEY_PASSWORD; do
    [[ -n "${!name:-}" ]] || { echo "build_android: release requires $name" >&2; exit 2; }
  done
  [[ -r "$PORTEMON_ANDROID_KEYSTORE" ]] || {
    echo "build_android: PORTEMON_ANDROID_KEYSTORE is not a readable file" >&2
    exit 2
  }
fi

[[ "$(uname -s)" == "Linux" && "$(uname -m)" == "x86_64" ]] || {
  echo "build_android: this pinned builder requires a Linux x86_64 host" >&2
  exit 1
}
for command in python3 curl tar patch make gcc luajit; do
  command -v "$command" >/dev/null || { echo "build_android: required host tool is missing: $command" >&2; exit 1; }
done
java_bin="${JAVA_HOME:+$JAVA_HOME/bin/java}"
[[ -x "$java_bin" ]] || java_bin="$(command -v java || true)"
[[ -n "$java_bin" && -x "$java_bin" ]] || { echo "build_android: JDK 17 is required" >&2; exit 1; }
java_major="$($java_bin -version 2>&1 | sed -n 's/.*version "\([0-9][0-9]*\).*/\1/p' | head -1)"
[[ "$java_major" == "17" ]] || { echo "build_android: JDK 17 is required, found major ${java_major:-unknown}" >&2; exit 1; }

sdk_root="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
[[ -n "$sdk_root" ]] || { echo "build_android: ANDROID_SDK_ROOT is required" >&2; exit 1; }
ndk_root="${ANDROID_NDK_ROOT:-$sdk_root/ndk/28.2.13676358}"
build_tools="$sdk_root/build-tools/36.0.0"
platform="$sdk_root/platforms/android-36"
for path in "$ndk_root/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android21-clang" \
  "$ndk_root/toolchains/llvm/prebuilt/linux-x86_64/bin/armv7a-linux-androideabi21-clang" \
  "$ndk_root/toolchains/llvm/prebuilt/linux-x86_64/bin/x86_64-linux-android21-clang" \
  "$build_tools/zipalign" "$platform/android.jar"; do
  [[ -e "$path" ]] || { echo "build_android: locked Android tool is missing: $path" >&2; exit 1; }
done
if $release; then
  for path in "$build_tools/aapt2" "$build_tools/apksigner"; do
    [[ -e "$path" ]] || { echo "build_android: locked Android tool is missing: $path" >&2; exit 1; }
  done
fi

icon_source="$repo/assets/branding/icon.png"
python3 "$repo/scripts/packaging/app_icon.py" --validate-only --source "$icon_source" || {
  echo "build_android: application icon source validation failed" >&2
  exit 1
}
# Match the exact pinned revision, not incidental properties-file whitespace.
grep -Eq '^[[:space:]]*Pkg\.Revision[[:space:]]*=[[:space:]]*28\.2\.13676358[[:space:]]*$' "$ndk_root/source.properties" || {
  echo "build_android: ANDROID_NDK_ROOT is not locked NDK r28c: $ndk_root" >&2
  grep -E '^[[:space:]]*Pkg\.Revision' "$ndk_root/source.properties" >&2 || true
  exit 1
}
grep -Eq '^[[:space:]]*Pkg\.Revision[[:space:]]*=[[:space:]]*36\.0\.0[[:space:]]*$' "$build_tools/source.properties" || {
  echo "build_android: locked Build Tools 36.0.0 are required: $build_tools" >&2
  grep -E '^[[:space:]]*Pkg\.Revision' "$build_tools/source.properties" >&2 || true
  exit 1
}

mkdir -p "$repo/.agents/tmp/portemon-android"
stage="$(mktemp -d "$repo/.agents/tmp/portemon-android/build.XXXXXX")"
temporary_output=""
cleanup() {
  rm -rf -- "$stage"
  if [[ -n "$temporary_output" ]]; then
    rm -f -- "$temporary_output"
  fi
}
trap cleanup EXIT

# ARMv7 LuaJIT builds its host tools as 32-bit executables.
printf 'int main(void) { return 0; }\n' > "$stage/multilib.c"
if ! gcc -m32 "$stage/multilib.c" -o "$stage/multilib" >/dev/null 2>&1; then
  echo "build_android: working 32-bit GCC development files are required for armeabi-v7a LuaJIT" >&2
  exit 1
fi

fetch() {
  local url="$1" digest="$2" target="$3"
  curl --fail --location --retry 2 "$url" --output "$target"
  local actual
  actual="$(sha256sum "$target" | cut -d' ' -f1)"
  [[ "$actual" == "$digest" ]] || { echo "build_android: download checksum mismatch for $url" >&2; exit 1; }
}
love_android_commit="$(python3 -c 'import json; print(json.load(open("scripts/packaging/pins.json"))["love_android"]["commit"])')"
love_commit="$(python3 -c 'import json; print(json.load(open("scripts/packaging/pins.json"))["love"]["commit"])')"
love_android_sha="$(python3 -c 'import json; print(json.load(open("scripts/packaging/pins.json"))["love_android"]["archive"]["value"])')"
love_sha="$(python3 -c 'import json; print(json.load(open("scripts/packaging/pins.json"))["love"]["archive"]["value"])')"
love_android_url="$(python3 -c 'import json; print(json.load(open("scripts/packaging/pins.json"))["love_android"]["url"])')"
love_url="$(python3 -c 'import json; print(json.load(open("scripts/packaging/pins.json"))["love"]["url"])')"
fetch "$love_android_url" "$love_android_sha" "$stage/love-android.tar.gz"
fetch "$love_url" "$love_sha" "$stage/love.tar.gz"
tar -xzf "$stage/love-android.tar.gz" -C "$stage"
tar -xzf "$stage/love.tar.gz" -C "$stage"
shell="$stage/love-android-$love_android_commit"
[[ -d "$shell" ]] || { echo "build_android: unexpected love-android archive layout" >&2; exit 1; }
wrapper_sha="$(python3 -c 'import json; print(json.load(open("scripts/packaging/pins.json"))["gradle"]["wrapper_jar"]["value"])')"
actual_wrapper_sha="$(sha256sum "$shell/gradle/wrapper/gradle-wrapper.jar" | cut -d' ' -f1)"
[[ "$actual_wrapper_sha" == "$wrapper_sha" ]] || { echo "build_android: pinned Gradle wrapper checksum mismatch" >&2; exit 1; }
rm -rf "$shell/love/src/jni/love"
mv "$stage/love-$love_commit" "$shell/love/src/jni/love"
git -C "$shell/love/src/jni/love" apply --check --ignore-space-change \
  "$repo/scripts/packaging/runtime.patch" < /dev/null
git -C "$shell/love/src/jni/love" apply --ignore-space-change \
  "$repo/scripts/packaging/runtime.patch" < /dev/null
patch --batch --forward -p1 -d "$shell" < scripts/packaging/android/toolchain-and-branding.patch
patch --batch --forward -p1 -d "$shell" < scripts/packaging/android/rom-picker.patch
patch --batch --forward -p1 -d "$shell" < scripts/packaging/android/update-download.patch
patch --batch --forward -p1 -d "$shell" < scripts/packaging/android/update-install.patch
patch --batch --forward -p1 -d "$shell" < scripts/packaging/android/pokewalker.patch
cp scripts/packaging/android/RomPicker.java "$shell/love/src/main/java/org/love2d/android/RomPicker.java"
cp scripts/packaging/android/UpdateDownload.java "$shell/love/src/main/java/org/love2d/android/UpdateDownload.java"
cp scripts/packaging/android/UpdateInstaller.java "$shell/love/src/main/java/org/love2d/android/UpdateInstaller.java"
cp scripts/packaging/android/UpdateInstallReceiver.java "$shell/love/src/main/java/org/love2d/android/UpdateInstallReceiver.java"
cp scripts/packaging/android/PokewalkerBridge.java "$shell/love/src/main/java/org/love2d/android/PokewalkerBridge.java"
# The bridge source compiles in the love library module, so the fitness
# dependency belongs to that module's Gradle file; the app module only
# links the library at runtime.
python3 - "$shell/love/build.gradle" <<'PY'
import sys
from pathlib import Path

gradle = Path(sys.argv[1])
text = gradle.read_text(encoding="utf-8")
dependency = "com.google.android.gms:play-services-fitness:21.2.0"
if dependency not in text:
    marker = "dependencies {"
    if marker not in text:
        raise SystemExit("build_android: love module has no dependencies block for the fitness dependency")
    text = text.replace(marker, marker + f"\n    implementation '{dependency}'", 1)
    gradle.write_text(text, encoding="utf-8")
PY
python3 "$repo/scripts/packaging/app_icon.py" --source "$icon_source" --platform android --output "$shell" || {
  echo "build_android: application icon generation failed" >&2
  exit 1
}

# Build the LuaJIT archives required by the selected APK variant.
abis=(arm64-v8a armeabi-v7a)
if ! $release; then abis+=(x86_64); fi
toolchain="$ndk_root/toolchains/llvm/prebuilt/linux-x86_64/bin"
export LLVM_READELF="$toolchain/llvm-readelf"
for abi in "${abis[@]}"; do
  case "$abi" in
    arm64-v8a) driver="aarch64-linux-android21-clang"; host_cc="gcc" ;;
    armeabi-v7a) driver="armv7a-linux-androideabi21-clang"; host_cc="gcc -m32" ;;
    x86_64) driver="x86_64-linux-android21-clang"; host_cc="gcc" ;;
  esac
  source="$stage/LuaJIT-$abi"
  cp -R "$shell/love/src/jni/LuaJIT-2.1" "$source"
  (
    cd "$source/src"
    make clean >/dev/null
    make -j"$(nproc)" \
      HOST_LUA=luajit HOST_CC="$host_cc" CC=clang CROSS= \
      STATIC_CC="$toolchain/$driver -fPIC" \
      DYNAMIC_CC="$toolchain/$driver -fPIC" \
      TARGET_SYS=Linux TARGET_LD="$toolchain/$driver" TARGET_LDFLAGS=-fuse-ld=lld \
      TARGET_AR="$toolchain/llvm-ar rcus" TARGET_STRIP="$toolchain/llvm-strip" \
      TARGET_SONAME=libluajit.so CCDEBUG=-g \
      GIT_RELVER='cp ../.relver luajit_relver.txt' amalg
  )
  [[ -s "$source/src/libluajit.a" && -s "$source/src/luajit.h" ]] || {
    echo "build_android: LuaJIT rebuild omitted outputs for $abi" >&2
    exit 1
  }
done
for abi in "${abis[@]}"; do
  mkdir -p "$shell/love/src/jni/LuaJIT-2.1/android/$abi"
  cp "$stage/LuaJIT-$abi/src/libluajit.a" "$shell/love/src/jni/LuaJIT-2.1/android/$abi/libluajit.a"
  cp "$stage/LuaJIT-$abi/src/luajit.h" "$shell/love/src/jni/LuaJIT-2.1/android/$abi/luajit.h"
done

export ANDROID_NDK_HOME="$ndk_root"
export PORTEMON_RUNTIME_SOURCE_ROOT="$repo"
export PORTEMON_RUNTIME_ARCHIVE="portemon-runtime"
for abi in armeabi-v7a arm64-v8a x86_64; do
  runtime_target="android-$abi"
  runtime_root="$(bash "$repo/scripts/runtime.sh" ensure --target "$runtime_target")"
  runtime_destination="$shell/love/src/jni/love/portemon-runtime/$abi"
  mkdir -p "$runtime_destination"
  cp "$runtime_root/lib/$abi/libportemon_runtime.a" \
    "$runtime_destination/libportemon_runtime.a"
done

mkdir -p "$shell/app/src/embed/assets"
cp "$love_payload" "$shell/app/src/embed/assets/game.love"
export GRADLE_USER_HOME="$stage/gradle-home"
export ANDROID_USER_HOME="$stage/android-user"
export HOME="$stage/home"
mkdir -p "$HOME" "$ANDROID_USER_HOME"
gradle_properties=(
  -Papp.version_name="$version"
  -Papp.version_code="$version_code"
)
if $release; then
  gradle_properties+=(
    -Papp.application_id=io.github.portemonnitro.portemon
    -Papp.name="Portémon Nitro"
    -Pportemon.android.release=true
    -Pportemon.android.keystore="$PORTEMON_ANDROID_KEYSTORE"
  )
fi
(
  cd "$shell"
  ./gradlew --no-daemon "assembleEmbedNoRecord$($release && echo Release || echo Debug)" \
    "${gradle_properties[@]}"
)

# Gradle builds one variant in a fresh staging tree. Flavor dimensions can
# introduce nested output directories, so do not assume the variant name is
# also the directory name.
apk_root="$shell/app/build/outputs/apk"
shopt -s nullglob globstar
apks=("$apk_root"/**/*.apk)
if [[ ${#apks[@]} -ne 1 || ! -f "${apks[0]:-}" ]]; then
  echo "build_android: expected exactly one $($release && echo release || echo debug) APK under $apk_root; found ${#apks[@]}" >&2
  if ((${#apks[@]})); then printf '  %s\n' "${apks[@]}" >&2; fi
  exit 1
fi
apk="${apks[0]}"
echo "build_android: verifying APK $apk"
if $release; then export PORTEMON_BUILD_RELEASE=1; fi
python3 - "$apk" "$love_payload" "$payload_sha" <<'PY'
from pathlib import Path, PurePosixPath
import hashlib
import os
import re
import subprocess
import sys
import tempfile
import zipfile
apk, payload, wanted = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
with zipfile.ZipFile(apk) as archive:
    names = archive.namelist()
    embedded = archive.read("assets/game.love")
    if hashlib.sha256(embedded).hexdigest() != wanted:
        raise SystemExit("build_android: embedded payload differs from input")
    expected_abis = {"arm64-v8a", "armeabi-v7a"} if os.environ.get("PORTEMON_BUILD_RELEASE") == "1" else {"arm64-v8a", "armeabi-v7a", "x86_64"}
    actual_abis = {PurePosixPath(name).parts[1] for name in names if name.startswith("lib/") and name.endswith(".so")}
    if actual_abis != expected_abis:
        raise SystemExit("build_android: APK ABI set does not match the selected build")
    for abi in expected_abis:
        for library in ("libc++_shared.so", "liblove.so"):
            if f"lib/{abi}/{library}" not in names:
                raise SystemExit(f"build_android: APK omitted {abi}/{library}")
    forbidden = ("assets/roms/", "assets/saves/", "assets/cache/", "assets/references/", "assets/.agents/")
    if any(name.startswith(forbidden) for name in names) or any(name.endswith((".nds", ".sav")) for name in names):
        raise SystemExit("build_android: APK contains user or reference data")
    native = [name for name in names if name.startswith("lib/") and name.endswith(".so")]
    if any(archive.getinfo(name).compress_type != zipfile.ZIP_STORED for name in native):
        raise SystemExit("build_android: native libraries must be stored uncompressed for alignment")
    with tempfile.TemporaryDirectory(dir=apk.parent) as directory:
        for name in native:
            # Android's 16 KiB page-size requirement applies to 64-bit ABIs.
            abi = PurePosixPath(name).parts[1]
            minimum_alignment = 0x4000 if abi in {"arm64-v8a", "x86_64"} else 0x1000
            target = Path(directory) / Path(name).name
            target.write_bytes(archive.read(name))
            listing = subprocess.check_output([
                os.environ.get("LLVM_READELF", "llvm-readelf"), "-lW", str(target)
            ], text=True)
            for line in listing.splitlines():
                if line.lstrip().startswith("LOAD "):
                    match = re.search(r"0x[0-9a-fA-F]+$", line)
                    if match is None or int(match.group(0), 16) < minimum_alignment:
                        raise SystemExit(f"build_android: {name} has a LOAD segment below {minimum_alignment // 1024}KB alignment")
PY
if $release; then
  "$build_tools/apksigner" verify --verbose --print-certs "$apk"
  badging="$("$build_tools/aapt2" dump badging "$apk")"
  grep -q "package: name='io.github.portemonnitro.portemon'" <<< "$badging"
  grep -q "versionCode='$version_code'" <<< "$badging"
  grep -q "versionName='$version'" <<< "$badging"
  if grep -q 'io.github.portemonnitro.portemon.dev' <<< "$badging"; then
    echo "build_android: release APK contains the debug application ID" >&2
    exit 1
  fi
fi
"$build_tools/zipalign" -c -P 16 -v 4 "$apk" >/dev/null

temporary_output="$output.tmp.$$"
cp "$apk" "$temporary_output"
chmod 0644 "$temporary_output"
mv -f "$temporary_output" "$output"
echo "build_android: wrote $output (payload $payload_sha)"
