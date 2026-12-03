#!/usr/bin/env bash
# Build a universal, ad-hoc-signed macOS app around one immutable payload.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo"
love_payload=""
version=""
output=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --love|--version|--output)
      [[ $# -ge 2 ]] || { echo "build_macos: $1 needs a value" >&2; exit 2; }
      case "$1" in
        --love) love_payload="$2" ;;
        --version) version="$2" ;;
        --output) output="$2" ;;
      esac
      shift 2
      ;;
    *) echo "build_macos: unknown argument $1" >&2; exit 2 ;;
  esac
done
[[ -n "$love_payload" && -n "$version" && -n "$output" ]] || {
  echo "usage: scripts/build_macos.sh --love <payload.love> --version <SemVer> --output <macos.zip>" >&2
  exit 2
}
[[ "$(uname -s)" == "Darwin" ]] || { echo "build_macos: this builder requires macOS" >&2; exit 1; }
[[ -f "$love_payload" ]] || { echo "build_macos: payload does not exist" >&2; exit 1; }
love_payload="$(python3 -c 'from pathlib import Path; import sys; print(Path(sys.argv[1]).resolve())' "$love_payload")"
mkdir -p "$(dirname "$output")"
output="$(python3 -c 'from pathlib import Path; import sys; print(Path(sys.argv[1]).absolute())' "$output")"
[[ "$love_payload" != "$output" ]] || { echo "build_macos: output must differ from payload" >&2; exit 2; }

payload_info="$(python3 - "$love_payload" "$version" <<'PY'
from pathlib import Path
import hashlib
import re
import sys
import zipfile
sys.path.insert(0, str(Path("scripts").resolve()))
from pack_love import validate_identity
payload, wanted = Path(sys.argv[1]), sys.argv[2]
if wanted == "dev":
    raise SystemExit("build_macos: release version must be a complete semantic version")
with zipfile.ZipFile(payload) as archive:
    identity = archive.read("app/src/BuildInfo.lua").decode("utf-8")
    version = re.search(r'version\s*=\s*"([^"]+)"', identity)
    if version is None or version.group(1) != wanted:
        raise SystemExit("build_macos: payload identity does not match --version")
    validate_identity(version.group(1))
    if archive.testzip() is not None:
        raise SystemExit("build_macos: payload CRC verification failed")
print(hashlib.sha256(payload.read_bytes()).hexdigest())
PY
)"
payload_fields=()
while IFS= read -r line; do
  [[ -n "$line" ]] && payload_fields+=("$line")
done <<< "$payload_info"
[[ ${#payload_fields[@]} -eq 1 ]] || { echo "build_macos: invalid payload metadata" >&2; exit 1; }
payload_sha="${payload_fields[0]}"

icon_source="$repo/assets/branding/icon.png"
python3 "$repo/scripts/packaging/app_icon.py" --validate-only --source "$icon_source" || {
  echo "build_macos: application icon source validation failed" >&2
  exit 1
}

for command in xcodebuild xcrun lipo codesign ditto patch iconutil; do
  command -v "$command" >/dev/null || { echo "build_macos: required macOS host tool is missing: $command" >&2; exit 1; }
done
pin_info="$(python3 - <<'PY'
import json
pins = json.load(open("scripts/packaging/pins.json"))
print(pins["love"]["commit"])
print(pins["love_apple_dependencies"]["commit"])
PY
)"
pin_fields=()
while IFS= read -r line; do
  [[ -n "$line" ]] && pin_fields+=("$line")
done <<< "$pin_info"
[[ ${#pin_fields[@]} -eq 2 ]] || { echo "build_macos: invalid Apple source pins" >&2; exit 1; }
love_commit="${pin_fields[0]}"
apple_commit="${pin_fields[1]}"
echo "build_macos: love source $love_commit with Apple dependencies $apple_commit"
xcodebuild -version
xcrun --sdk macosx --show-sdk-version
echo "build_macos: host arch $(uname -m)"

stage="$(mktemp -d "$(dirname "$output")/.portemon-macos.XXXXXX")"
temporary_output="$stage/release.zip"
backup="$output.previous"
promoted=false
cleanup() {
  rm -rf -- "$stage"
  if ! $promoted; then rm -f -- "$temporary_output"; fi
}
trap cleanup EXIT
apple_source="$stage/apple-source"
bash "$repo/scripts/packaging/stage_apple.sh" --platform macos --output "$apple_source"
jit_patch="$repo/scripts/packaging/macos/jit.patch"
[[ -f "$jit_patch" ]] || { echo "build_macos: Mac JIT policy patch is missing" >&2; exit 1; }
[[ "$(grep -c 'jit.off()' "$apple_source/src/modules/love/jitsetup.lua")" == "1" ]] || {
  echo "build_macos: staged JIT setup does not match the expected upstream policy" >&2
  exit 1
}
patch -p1 -F0 -s -d "$apple_source" -i "$jit_patch" < /dev/null
grep -q 'if os.getenv("PORTEMON_MACOS_JIT") == "0" then' "$apple_source/src/modules/love/jitsetup.lua" || {
  echo "build_macos: JIT policy patch did not take effect" >&2
  exit 1
}
[[ "$(grep -c 'jit.off()' "$apple_source/src/modules/love/jitsetup.lua")" == "1" ]] || {
  echo "build_macos: JIT policy patch left an unexpected interpreter fallback" >&2
  exit 1
}
appiconset="$apple_source/platform/xcode/Images.xcassets/OS X AppIcon.appiconset"
[[ -d "$appiconset" && -f "$appiconset/Contents.json" ]] || {
  echo "build_macos: staged source is missing its upstream app icon set" >&2
  exit 1
}
stock_catalog="$stage/stock-appiconset"
rm -rf -- "$stock_catalog"
cp -R "$appiconset" "$stock_catalog"
python3 "$repo/scripts/packaging/app_icon.py" --source "$icon_source" --platform macos --output "$appiconset" || {
  echo "build_macos: application icon catalog population failed" >&2
  exit 1
}
python3 - "$appiconset" <<'PY'
import json
import sys
from pathlib import Path
from PIL import Image
catalog = Path(sys.argv[1])
contents = json.loads((catalog / "Contents.json").read_text())
for entry in contents["images"]:
    filename = entry.get("filename")
    if not filename or "/" in filename or "\\" in filename:
        raise SystemExit(f"build_macos: catalog entry has no resolvable file: {entry!r}")
    candidate = catalog / filename
    with Image.open(candidate) as image:
        pixels = image.size
    size = int(str(entry["size"]).split("x")[0])
    scale = int(str(entry["scale"]).rstrip("x"))
    if pixels != (size * scale, size * scale):
        raise SystemExit(f"build_macos: catalog image {filename} has wrong dimensions {pixels}")
PY
products="$stage/xcode-products"
objects="$stage/xcode-objects"
xcodebuild -project "$apple_source/platform/xcode/love.xcodeproj" \
  -target love-macosx -configuration Release -sdk macosx \
  ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO MACOSX_DEPLOYMENT_TARGET=12.0 \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY='' \
  SYMROOT="$products" OBJROOT="$objects" build
build_settings="$(xcodebuild -project "$apple_source/platform/xcode/love.xcodeproj" \
  -target love-macosx -configuration Release -sdk macosx \
  ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO MACOSX_DEPLOYMENT_TARGET=12.0 \
  SYMROOT="$products" OBJROOT="$objects" -showBuildSettings)"
target_dir="$(printf '%s\n' "$build_settings" | sed -n 's/^ *TARGET_BUILD_DIR = //p' | head -1)"
product_name="$(printf '%s\n' "$build_settings" | sed -n 's/^ *FULL_PRODUCT_NAME = //p' | head -1)"
[[ -n "$target_dir" && "$product_name" == "love.app" && -d "$target_dir/$product_name" ]] || {
  echo "build_macos: Xcode build did not produce the expected love.app" >&2
  exit 1
}
built_app="$target_dir/$product_name"
[[ -x "$built_app/Contents/MacOS/love" ]] || {
  echo "build_macos: built shell is missing its native executable" >&2
  exit 1
}
[[ -d "$built_app/Contents/Frameworks" && -d "$built_app/Contents/Frameworks/Lua.framework" && -d "$built_app/Contents/Frameworks/SDL2.framework" ]] || {
  echo "build_macos: built shell is missing its required frameworks" >&2
  exit 1
}
slices="$(lipo -archs "$built_app/Contents/MacOS/love")"
echo "build_macos: built shell slices: $slices"
[[ "$slices" == *arm64* && "$slices" == *x86_64* ]] || {
  echo "build_macos: built shell is not a universal arm64/x86_64 binary" >&2
  exit 1
}
echo "build_macos: Intel slice is present structurally; execution stays untested on this runner"
file "$built_app/Contents/MacOS/love"
bundle="$stage/Portemon Nitro.app"
cp -R "$built_app" "$bundle"
chmod -R u+w "$bundle"
resources="$bundle/Contents/Resources"
executable="$bundle/Contents/MacOS/love"
entitlements="$apple_source/platform/xcode/love.entitlements"
[[ -s "$entitlements" ]] || { echo "build_macos: staged source is missing its upstream entitlements" >&2; exit 1; }
mv "$executable" "$bundle/Contents/MacOS/portemon"
find "$resources" -maxdepth 1 -name '*.love' -delete
portemon_icon="$stage/portemon.icns"
iconset_work="$stage/appicon.iconset"
stock_work="$stage/stock-appicon.iconset"
stock_icon="$stage/stock-portemon.icns"
rm -rf -- "$iconset_work" "$stock_work"
python3 - "$appiconset" "$iconset_work" "$stock_catalog" "$stock_work" <<'PY'
import json
import shutil
import sys
from pathlib import Path

for src_arg, dst_arg in ((sys.argv[1], sys.argv[2]), (sys.argv[3], sys.argv[4])):
    src, dst = Path(src_arg), Path(dst_arg)
    dst.mkdir(parents=True, exist_ok=True)
    contents = json.loads((src / "Contents.json").read_text())
    for entry in contents["images"]:
        size = int(str(entry["size"]).split("x")[0])
        scale = int(str(entry["scale"]).rstrip("x"))
        name = f"icon_{size}x{size}.png" if scale == 1 else f"icon_{size}x{size}@{scale}x.png"
        shutil.copyfile(src / str(entry["filename"]), dst / name)
PY
iconutil -c icns "$iconset_work" -o "$portemon_icon"
rm -rf -- "$iconset_work"
[[ -s "$portemon_icon" ]] || { echo "build_macos: custom icon conversion produced no artwork" >&2; exit 1; }
iconutil -c icns "$stock_work" -o "$stock_icon"
rm -rf -- "$stock_work"
if cmp -s "$stock_icon" "$portemon_icon"; then
  echo "build_macos: generated icon still matches upstream stock artwork" >&2
  exit 1
fi
exported_iconset="$stage/exported.iconset"
rm -rf -- "$exported_iconset"
iconutil -c iconset "$portemon_icon" -o "$exported_iconset"
python3 - "$exported_iconset" "$appiconset" <<'PY'
import json
import sys
from pathlib import Path
from PIL import Image

exported, catalog = Path(sys.argv[1]), Path(sys.argv[2])
contents = json.loads((catalog / "Contents.json").read_text())
checked = 0
for entry in contents["images"]:
    size = int(str(entry["size"]).split("x")[0])
    scale = int(str(entry["scale"]).rstrip("x"))
    pixels = size * scale
    if scale == 1:
        name = f"icon_{pixels}x{pixels}.png"
    else:
        name = f"icon_{size}x{size}@2x.png"
    candidate = exported / name
    if not candidate.is_file():
        raise SystemExit(f"build_macos: compiled icon is missing {name}")
    with Image.open(candidate) as actual:
        actual_rgba = actual.convert("RGBA")
        actual_size = actual_rgba.size
        actual_pixels = actual_rgba.tobytes()
        actual_alpha = actual_rgba.getchannel("A").tobytes()
    with Image.open(catalog / str(entry["filename"])) as wanted:
        wanted_rgba = wanted.convert("RGBA")
        wanted_pixels = wanted_rgba.tobytes()
        wanted_alpha = wanted_rgba.getchannel("A").tobytes()
    if actual_size != (pixels, pixels):
        raise SystemExit(f"build_macos: compiled icon {name} has wrong size {actual_size}")
    if scale > 1 or size >= 128:
        if actual_pixels != wanted_pixels:
            raise SystemExit(f"build_macos: compiled icon {name} differs from the generated artwork")
    elif actual_alpha != wanted_alpha:
        raise SystemExit(f"build_macos: compiled icon {name} alpha differs from the generated artwork")
    checked += 1
if checked == 0:
    raise SystemExit("build_macos: compiled icon check compared no artwork")
PY
rm -rf -- "$exported_iconset"
rm -f "$resources/love.icns"
cp "$portemon_icon" "$resources/portemon.icns"
cp "$love_payload" "$resources/game.love"

core="${version%%-*}"
core="${core%%+*}"
plist="$bundle/Contents/Info.plist"
python3 scripts/packaging/macos_metadata.py --plist "$plist" --version "$core"

nfd="$stage/nfd"
python3 scripts/packaging/build_nfd.py --platform macos --arch universal --output "$nfd"
for arch in x64 arm64; do
  destination="$resources/app/native/macos/$arch"
  mkdir -p "$destination"
  cp "$nfd/macos/$arch/libnfd.dylib" "$destination/libnfd.dylib"
  [[ "$(lipo -archs "$destination/libnfd.dylib")" == *"$([[ "$arch" == x64 ]] && echo x86_64 || echo arm64)"* ]] || {
    echo "build_macos: NFDe $arch slice is missing" >&2
    exit 1
  }
done
cp "$nfd/LICENSE" "$resources/app/native/macos/LICENSE"
cp LICENSE "$resources/LICENSE"

for arch in x64 arm64; do
  codesign --force --sign - "$resources/app/native/macos/$arch/libnfd.dylib"
done
while IFS= read -r framework; do
  codesign --force --sign - "$framework"
done < <(find "$bundle/Contents/Frameworks" -maxdepth 1 -name '*.framework' -print)
codesign --force --sign - --entitlements "$entitlements" "$bundle/Contents/MacOS/portemon"
codesign --force --sign - --entitlements "$entitlements" "$bundle"
codesign --verify --deep --strict "$bundle"
codesign -d --entitlements "$stage/final-entitlements.plist" "$bundle" 2>/dev/null || {
  echo "build_macos: cannot inspect the final bundle signature" >&2
  exit 1
}
for key in com.apple.security.cs.allow-jit com.apple.security.cs.allow-unsigned-executable-memory com.apple.security.cs.disable-library-validation; do
  grep -q "$key" "$stage/final-entitlements.plist" || {
    echo "build_macos: final signature is missing upstream entitlement $key" >&2
    exit 1
  }
done
python3 - "$resources/game.love" "$love_payload" "$payload_sha" <<'PY'
from pathlib import Path
import hashlib
import sys
packaged, source = map(Path, sys.argv[1:3])
wanted = sys.argv[3]
if packaged.read_bytes() != source.read_bytes() or hashlib.sha256(packaged.read_bytes()).hexdigest() != wanted:
    raise SystemExit("build_macos: packaged payload differs")
PY
python3 scripts/packaging/macos_metadata.py --plist "$plist" --version "$core" --verify
test ! -e "$resources/love.icns"
cmp "$portemon_icon" "$resources/portemon.icns"

smoke_root="$stage/smoke"
smoke_cwd="$smoke_root/unrelated-cwd"
mkdir -p "$smoke_cwd" "$smoke_root/home" "$smoke_root/data" "$smoke_root/cache"
smoke_out="$smoke_root/stdout.log"
smoke_err="$smoke_root/stderr.log"
(
  cd "$smoke_cwd"
  bash "$repo/scripts/packaging/smoke.sh" macos "$smoke_root" \
    "$bundle/Contents/MacOS/portemon" >"$smoke_out" 2>"$smoke_err" &
  smoke_pid=$!
  sleep 5
  if ! kill -0 "$smoke_pid" 2>/dev/null; then
    wait "$smoke_pid" || true
    cat "$smoke_out" "$smoke_err" >&2
    echo "build_macos: packaged application exited during startup" >&2
    exit 1
  fi
  if grep -E -i 'Error:|stack traceback|boot\.lua|\.lua:[0-9]+:' "$smoke_out" "$smoke_err"; then
    kill -TERM "$smoke_pid" 2>/dev/null || true
    wait "$smoke_pid" || true
    echo "build_macos: packaged application reported a boot error" >&2
    exit 1
  fi
  kill -TERM "$smoke_pid" 2>/dev/null || true
  for _ in $(seq 1 15); do
    kill -0 "$smoke_pid" 2>/dev/null || break
    sleep 1
  done
  if kill -0 "$smoke_pid" 2>/dev/null; then
    kill -KILL "$smoke_pid" 2>/dev/null || true
    wait "$smoke_pid" || true
    echo "build_macos: packaged application did not terminate" >&2
    exit 1
  fi
  wait "$smoke_pid" || true
)

for probe_mode in default opt-out; do
  (
    if [[ "$probe_mode" == "opt-out" ]]; then
      export PORTEMON_MACOS_JIT=0
      wanted_mode="off"
    else
      unset PORTEMON_MACOS_JIT
      wanted_mode="on"
    fi
    probe_root="$stage/probe-$probe_mode"
    mkdir -p "$probe_root/home" "$probe_root/data" "$probe_root/cache" "$probe_root/unrelated-cwd"
    probe_bundle="$probe_root/Portemon Nitro.app"
    cp -R "$bundle" "$probe_bundle"
    chmod -R u+w "$probe_bundle"
    python3 - "$repo/scripts/packaging/macos/jit_probe.lua" "$probe_root/probe.love" <<'PY'
import sys
import zipfile
from pathlib import Path
probe_main, probe_archive = Path(sys.argv[1]), Path(sys.argv[2])
with zipfile.ZipFile(probe_archive, "w") as archive:
    archive.writestr("main.lua", probe_main.read_bytes())
    archive.writestr("conf.lua", b'function love.conf(t)\n  t.identity = "portemon-macos-jit-probe"\n  t.window = false\n  t.modules.audio = false\nend\n')
PY
    cp "$probe_root/probe.love" "$probe_bundle/Contents/Resources/game.love"
    codesign --force --sign - --entitlements "$entitlements" "$probe_bundle/Contents/MacOS/portemon"
    codesign --force --sign - --entitlements "$entitlements" "$probe_bundle"
    probe_out="$probe_root/stdout.log"
    probe_err="$probe_root/stderr.log"
    cd "$probe_root/unrelated-cwd"
    bash "$repo/scripts/packaging/smoke.sh" macos "$probe_root" \
      "$probe_bundle/Contents/MacOS/portemon" >"$probe_out" 2>"$probe_err" &
    probe_pid=$!
    deadline=$((SECONDS + 180))
    while kill -0 "$probe_pid" 2>/dev/null && (( SECONDS < deadline )); do
      sleep 2
    done
    if kill -0 "$probe_pid" 2>/dev/null; then
      kill -KILL "$probe_pid" 2>/dev/null || true
      wait "$probe_pid" || true
      echo "build_macos: JIT probe ($probe_mode) timed out" >&2
      exit 1
    fi
    probe_status=0
    wait "$probe_pid" || probe_status=$?
    if grep -E -i 'Error:|stack traceback|boot\.lua|\.lua:[0-9]+:' "$probe_out" "$probe_err"; then
      echo "build_macos: JIT probe ($probe_mode) reported a Lua error" >&2
      exit 1
    fi
    [[ $probe_status -eq 0 ]] || {
      echo "build_macos: JIT probe ($probe_mode) exited with status $probe_status" >&2
      exit 1
    }
    grep "MACOS_JIT_SMOKE_OK .*mode=$wanted_mode " "$probe_out" || {
      echo "build_macos: JIT probe ($probe_mode) reported no $wanted_mode-mode trace evidence" >&2
      exit 1
    }
  )
done

ditto -c -k --sequesterRsrc --keepParent "$bundle" "$temporary_output"

archived_icon="$stage/archived-portemon.icns"
unzip -p "$temporary_output" "Portemon Nitro.app/Contents/Resources/portemon.icns" > "$archived_icon"
[[ -s "$archived_icon" ]] || { echo "build_macos: archived bundle is missing its icon" >&2; exit 1; }
cmp "$portemon_icon" "$archived_icon"

if [[ -e "$output" ]]; then mv "$output" "$backup"; fi
if ! mv "$temporary_output" "$output"; then
  if [[ -e "$backup" && ! -e "$output" ]]; then mv "$backup" "$output"; fi
  exit 1
fi
promoted=true
rm -rf -- "$backup"
echo "build_macos: wrote $output (payload $payload_sha)"
