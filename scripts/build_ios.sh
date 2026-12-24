#!/usr/bin/env bash
# Build a resignable iOS device IPA or a matching simulator .app around one immutable payload.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo"
love_payload=""
version=""
version_code=""
output=""
simulator=false
seen_love=0
seen_version=0
seen_code=0
seen_output=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --love|--version|--version-code|--output)
      [[ $# -ge 2 ]] || { echo "build_ios: $1 needs a value" >&2; exit 2; }
      case "$1" in
        --love)
          [[ $seen_love -eq 0 ]] || { echo "build_ios: duplicate --love" >&2; exit 2; }
          seen_love=1
          love_payload="$2"
          ;;
        --version)
          [[ $seen_version -eq 0 ]] || { echo "build_ios: duplicate --version" >&2; exit 2; }
          seen_version=1
          version="$2"
          ;;
        --version-code)
          [[ $seen_code -eq 0 ]] || { echo "build_ios: duplicate --version-code" >&2; exit 2; }
          seen_code=1
          version_code="$2"
          ;;
        --output)
          [[ $seen_output -eq 0 ]] || { echo "build_ios: duplicate --output" >&2; exit 2; }
          seen_output=1
          output="$2"
          ;;
      esac
      shift 2
      ;;
    --simulator)
      $simulator && { echo "build_ios: duplicate --simulator" >&2; exit 2; }
      simulator=true
      shift
      ;;
    *) echo "build_ios: unknown argument $1" >&2; exit 2 ;;
  esac
done
[[ -n "$love_payload" && -n "$version" && -n "$version_code" && -n "$output" ]] || {
  echo "usage: scripts/build_ios.sh --love <payload.love> --version <SemVer> --version-code <positive-int> --output <package.ipa> [--simulator --output <app.app>]" >&2
  exit 2
}
[[ "$version_code" =~ ^[1-9][0-9]*$ ]] || { echo "build_ios: version code must be a positive integer" >&2; exit 2; }
if $simulator; then
  case "$output" in
    *.app) ;;
    *) echo "build_ios: simulator output must be a .app directory" >&2; exit 2 ;;
  esac
else
  case "$output" in
    *.ipa) ;;
    *) echo "build_ios: device output must be a .ipa archive" >&2; exit 2 ;;
  esac
fi
[[ -f "$love_payload" ]] || { echo "build_ios: payload does not exist: $love_payload" >&2; exit 2; }
[[ -s "$love_payload" ]] || { echo "build_ios: payload is empty: $love_payload" >&2; exit 2; }
love_payload="$(python3 -c 'from pathlib import Path; import sys; print(Path(sys.argv[1]).resolve())' "$love_payload")"
if $simulator; then
  output="$(python3 -c 'from pathlib import Path; import sys; print(Path(sys.argv[1]).absolute())' "$output")"
else
  mkdir -p "$(dirname "$output")"
  output="$(python3 -c 'from pathlib import Path; import sys; print(Path(sys.argv[1]).absolute())' "$output")"
fi
[[ "$love_payload" != "$output" ]] || { echo "build_ios: output must differ from payload" >&2; exit 2; }
if $simulator; then
  [[ ! -e "$output" ]] || { echo "build_ios: simulator output already exists, refusing to replace it: $output" >&2; exit 2; }
fi

expected_runtime_key="$(bash "$repo/scripts/runtime.sh" key)" || { echo "build_ios: cannot resolve the current runtime identity" >&2; exit 1; }
expected_asset_key="$(bash "$repo/scripts/runtime.sh" asset-key)" || { echo "build_ios: cannot resolve the current asset contract identity" >&2; exit 1; }
payload_info="$(python3 - "$love_payload" "$version" "$expected_runtime_key" "$expected_asset_key" <<'PY'
from pathlib import Path
import hashlib
import re
import sys
import zipfile
sys.path.insert(0, str(Path("scripts").resolve()))
from pack_love import validate_identity
payload, wanted = Path(sys.argv[1]), sys.argv[2]
if wanted == "dev":
    raise SystemExit("build_ios: release version must be a complete semantic version")
with zipfile.ZipFile(payload) as archive:
    try:
        identity = archive.read("app/src/BuildInfo.lua").decode("utf-8")
    except KeyError:
        raise SystemExit("build_ios: payload is missing its version identity")
    version = re.search(r'version\s*=\s*"([^"]+)"', identity)
    if version is None or version.group(1) != wanted:
        raise SystemExit("build_ios: payload identity does not match --version")
    validate_identity(version.group(1))
    if 'runtimeProtocol = 1' not in identity or f'runtimeInputDigest = "{sys.argv[3]}"' not in identity or f'assetContractSourceDigest = "{sys.argv[4]}"' not in identity:
        raise SystemExit("build_ios: payload runtime identity does not match the verified runtime")
    if archive.testzip() is not None:
        raise SystemExit("build_ios: payload CRC verification failed")
    if not archive.namelist():
        raise SystemExit("build_ios: payload archive is empty")
    print(version.group(1))
    print(hashlib.sha256(payload.read_bytes()).hexdigest())
PY
)"
payload_fields=()
while IFS= read -r line; do
  [[ -n "$line" ]] && payload_fields+=("$line")
done <<< "$payload_info"
[[ ${#payload_fields[@]} -eq 2 ]] || { echo "build_ios: invalid payload metadata" >&2; exit 1; }
payload_version="${payload_fields[0]}"
payload_sha="${payload_fields[1]}"

icon_source="$repo/assets/branding/icon.png"
python3 "$repo/scripts/packaging/app_icon.py" --validate-only --source "$icon_source" || {
  echo "build_ios: application icon source validation failed" >&2
  exit 1
}

[[ "$(uname -s)" == "Darwin" ]] || { echo "build_ios: this builder requires macOS with Xcode" >&2; exit 1; }
for command in xcodebuild xcrun lipo plutil ditto patch; do
  command -v "$command" >/dev/null || { echo "build_ios: required macOS host tool is missing: $command" >&2; exit 1; }
done
if ! command -v vtool >/dev/null && ! command -v otool >/dev/null; then
  echo "build_ios: required Mach-O inspection tool is missing (vtool or otool)" >&2
  exit 1
fi
echo "build_ios: love payload $payload_sha version $payload_version build $version_code"
xcodebuild -version
if $simulator; then
  xcrun --sdk iphonesimulator --show-sdk-version
else
  xcrun --sdk iphoneos --show-sdk-version
fi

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
[[ ${#pin_fields[@]} -eq 2 ]] || { echo "build_ios: invalid Apple source pins" >&2; exit 1; }
love_commit="${pin_fields[0]}"
apple_commit="${pin_fields[1]}"
echo "build_ios: love source $love_commit with Apple dependencies $apple_commit"

stage="$(mktemp -d "$(dirname "$output")/.portemon-ios.XXXXXX")"
temporary_ipa="$stage/package.ipa"
staged_app="$stage/staged.app"
trap 'rm -rf -- "$stage"' EXIT
apple_source="$stage/apple-source"
bash "$repo/scripts/packaging/stage_apple.sh" --platform ios --output "$apple_source"
git -C "$apple_source" apply --check --ignore-space-change \
  "$repo/scripts/packaging/runtime.patch" < /dev/null
git -C "$apple_source" apply --ignore-space-change \
  "$repo/scripts/packaging/runtime.patch" < /dev/null
ios_patch="$repo/scripts/packaging/ios/rom-picker.patch"
patch -p1 -F0 -s -d "$apple_source" -i "$ios_patch" < /dev/null
ios_update_patch="$repo/scripts/packaging/ios/update-download.patch"
patch -p1 -F0 -s -d "$apple_source" -i "$ios_update_patch" < /dev/null
patch -p1 -F0 -s -d "$apple_source" -i "$repo/scripts/packaging/ios/pokewalker.patch" < /dev/null

ios_iconset="$apple_source/platform/xcode/Images.xcassets/iOS AppIcon.appiconset"
python3 "$repo/scripts/packaging/app_icon.py" --source "$icon_source" --platform ios --output "$ios_iconset" || {
  echo "build_ios: application icon catalog population failed" >&2
  exit 1
}

if $simulator; then
  sdk="iphonesimulator"
  archs="arm64 x86_64"
  runtime_targets=(ios-simulator-arm64 ios-simulator-x86_64)
else
  sdk="iphoneos"
  archs="arm64"
  runtime_targets=(ios-arm64)
fi
runtime_libraries=()
for runtime_target in "${runtime_targets[@]}"; do
  runtime_root="$(bash "$repo/scripts/runtime.sh" ensure --target "$runtime_target")"
  runtime_library="$runtime_root/lib/libportemon_runtime.a"
  [[ -s "$runtime_library" ]] || {
    echo "build_ios: verified native runtime archive is missing for $runtime_target" >&2
    exit 1
  }
  runtime_libraries+=("$runtime_library")
done
if $simulator; then
  runtime_library="$stage/libportemon_runtime-simulator.a"
  xcrun lipo -create "${runtime_libraries[@]}" -output "$runtime_library"
else
  runtime_library="${runtime_libraries[0]}"
fi
products="$stage/xcode-products"
objects="$stage/xcode-objects"
xcodebuild -project "$apple_source/platform/xcode/love.xcodeproj" \
  -target love-ios -configuration Release -sdk "$sdk" \
  ARCHS="$archs" ONLY_ACTIVE_ARCH=$(if $simulator; then echo NO; else echo YES; fi) IPHONEOS_DEPLOYMENT_TARGET=15.0 \
  OTHER_CPLUSPLUSFLAGS="\$(inherited) -I$repo" \
  OTHER_LDFLAGS="\$(inherited) -Wl,-force_load,$runtime_library" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY='' \
  SYMROOT="$products" OBJROOT="$objects" build
build_settings="$(xcodebuild -project "$apple_source/platform/xcode/love.xcodeproj" \
  -target love-ios -configuration Release -sdk "$sdk" \
  ARCHS="$archs" ONLY_ACTIVE_ARCH=$(if $simulator; then echo NO; else echo YES; fi) \
  SYMROOT="$products" OBJROOT="$objects" -showBuildSettings)"
target_dir="$(printf '%s\n' "$build_settings" | sed -n 's/^ *TARGET_BUILD_DIR = //p' | head -1)"
product_name="$(printf '%s\n' "$build_settings" | sed -n 's/^ *FULL_PRODUCT_NAME = //p' | head -1)"
[[ -n "$target_dir" && -n "$product_name" && -d "$target_dir/$product_name" ]] || {
  echo "build_ios: Xcode build did not produce the expected iOS application" >&2
  exit 1
}
built_app="$target_dir/$product_name"
[[ "${product_name%.app}" != "$product_name" ]] || {
  echo "build_ios: Xcode build did not produce an application bundle: $product_name" >&2
  exit 1
}

core="${version%%-*}"
core="${core%%+*}"
python3 - "$built_app/Info.plist" "$built_app" "$version" "$core" "$version_code" "$love_payload" <<'PY'
import hashlib
import plistlib
import sys
from pathlib import Path
plist_path, app_dir, full_version, numeric_core, build_code, payload = (
    Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3], sys.argv[4], sys.argv[5], Path(sys.argv[6]),
)
info = plistlib.loads(plist_path.read_bytes())
if not isinstance(info, dict):
    raise SystemExit("build_ios: Info.plist root must be a dictionary")
info["CFBundleIdentifier"] = "io.github.portemonnitro.portemon"
info["CFBundleDisplayName"] = "Portemon Nitro"
info["CFBundleName"] = "Portemon Nitro"
info["CFBundleShortVersionString"] = numeric_core
info["CFBundleVersion"] = build_code
info["MinimumOSVersion"] = "15.0"
info["LSMinimumSystemVersion"] = "15.0"
info["NSMotionUsageDescription"] = "Portemon counts your steps so your walking companion can travel with you."
url_types = info.get("CFBundleURLTypes")
if not isinstance(url_types, list):
    url_types = []
url_types = [entry for entry in url_types if isinstance(entry, dict)]
if not any("portemon" in (entry.get("CFBundleURLSchemes") or []) for entry in url_types):
    url_types.append({"CFBundleURLName": "io.github.portemonnitro.portemon", "CFBundleURLSchemes": ["portemon"]})
info["CFBundleURLTypes"] = url_types
shortcut_items = info.get("UIApplicationShortcutItems")
if not isinstance(shortcut_items, list):
    shortcut_items = []
shortcut_items = [
    entry for entry in shortcut_items
    if not (isinstance(entry, dict) and entry.get("UIApplicationShortcutItemType") == "pokewalker")
]
shortcut_items.append({
    "UIApplicationShortcutItemType": "pokewalker",
    "UIApplicationShortcutItemTitle": "Pokéwalker",
    "UIApplicationShortcutItemSubtitle": "Walk with your companion",
})
info["UIApplicationShortcutItems"] = shortcut_items
info["UIDeviceFamily"] = [1, 2]
info["CFBundlePackageType"] = "APPL"
info["UIApplicationSceneManifest"] = {
    "UIApplicationSupportsMultipleScenes": False,
    "UISceneConfigurations": {
        "UIWindowSceneSessionRoleApplication": [
            {
                "UISceneConfigurationName": "Default Configuration",
                "UISceneDelegateClassName": "PortemonSceneDelegate",
            }
        ]
    },
}
documents = info.get("CFBundleDocumentTypes")
if isinstance(documents, list):
    kept = []
    for entry in documents:
        if not isinstance(entry, dict):
            continue
        extensions = (((entry.get("LSItemContentTypes") or []) + (entry.get("CFBundleTypeExtensions") or [])))
        text = " ".join(str(value) for value in [entry, extensions]).lower()
        if "love" in text and "nds" not in text:
            continue
        kept.append(entry)
    if kept:
        info["CFBundleDocumentTypes"] = kept
    else:
        info.pop("CFBundleDocumentTypes", None)
plist_path.write_bytes(plistlib.dumps(info, sort_keys=False))
PY

game_target="$built_app/game.love"
cp "$love_payload" "$game_target.tmp"
mv "$game_target.tmp" "$game_target"
python3 - "$built_app" "$love_payload" "$payload_sha" "$version" "$core" "$version_code" <<'PY'
import hashlib
import plistlib
import sys
from pathlib import Path
app_dir, payload, wanted_sha, full_version, core, build_code = (
    Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3], sys.argv[4], sys.argv[5], sys.argv[6],
)
loves = sorted(app_dir.rglob("*.love"))
if len(loves) != 1 or loves[0].name != "game.love" or loves[0].parent != app_dir:
    raise SystemExit(f"build_ios: bundle must carry exactly one root game.love, found {[str(p) for p in loves]}")
if loves[0].read_bytes() != payload.read_bytes():
    raise SystemExit("build_ios: packaged payload differs")
if hashlib.sha256(loves[0].read_bytes()).hexdigest() != wanted_sha:
    raise SystemExit("build_ios: packaged payload checksum mismatch")
info = plistlib.loads((app_dir / "Info.plist").read_bytes())
for key, wanted in {
    "CFBundleIdentifier": "io.github.portemonnitro.portemon",
    "CFBundleDisplayName": "Portemon Nitro",
    "CFBundleShortVersionString": core,
    "CFBundleVersion": build_code,
    "CFBundlePackageType": "APPL",
}.items():
    if info.get(key) != wanted:
        raise SystemExit(f"build_ios: invalid {key}: {info.get(key)!r}")
if info.get("MinimumOSVersion") not in ("15.0",) and info.get("LSMinimumSystemVersion") not in ("15.0",):
    raise SystemExit("build_ios: iOS minimum version must be 15.0")
family = info.get("UIDeviceFamily")
if sorted(family or []) != [1, 2]:
    raise SystemExit(f"build_ios: bundle must support iPhone and iPad, found {family!r}")
executable = app_dir / str(info.get("CFBundleExecutable", "love"))
if not executable.is_file():
    raise SystemExit("build_ios: bundle executable is missing")
import os, stat
mode = executable.stat().st_mode
if not (mode & stat.S_IXUSR):
    raise SystemExit("build_ios: application executable is not runnable")
if (app_dir / "embedded.mobileprovision").exists():
    raise SystemExit("build_ios: device bundle must not embed a provisioning profile")
PY
executable_name="$(python3 -c 'import plistlib,sys; print(plistlib.loads(open(sys.argv[1],"rb").read())["CFBundleExecutable"])' "$built_app/Info.plist")"
executable_path="$built_app/$executable_name"
[[ -f "$executable_path" ]] || { echo "build_ios: bundle executable is missing" >&2; exit 1; }
slices="$(lipo -archs "$executable_path")"
[[ "$slices" == *arm64* ]] || { echo "build_ios: iOS executable is not arm64: $slices" >&2; exit 1; }
if command -v vtool >/dev/null; then
  platform_info="$(vtool -show-build "$executable_path" 2>/dev/null || true)"
else
  platform_info="$(otool -l "$executable_path" 2>/dev/null || true)"
fi
if $simulator; then
  echo "$platform_info" | grep -qi "simulator" || {
    echo "build_ios: simulator executable is not an iPhoneSimulator slice" >&2
    exit 1
  }
else
  echo "$platform_info" | grep -qi "simulator" && {
    echo "build_ios: device executable must be iPhoneOS, not simulator" >&2
    exit 1
  } || true
  echo "$platform_info" | grep -qi "iphoneos" || {
    echo "build_ios: device executable platform is not iPhoneOS" >&2
    exit 1
  }
fi

if $simulator; then
  cp -R "$built_app" "$staged_app"
  codesign --force --sign - "$staged_app"
  codesign --verify --strict "$staged_app"
  python3 -c 'import os, sys; os.replace(sys.argv[1], sys.argv[2])' "$staged_app" "$output"
  echo "build_ios: wrote simulator $output (payload $payload_sha)"
else
  payload_stage="$stage/payload"
  mkdir -p "$payload_stage/Payload"
  cp -R "$built_app" "$payload_stage/Payload/Portemon Nitro.app"
  chmod -R u+w "$payload_stage/Payload/Portemon Nitro.app"
  (cd "$payload_stage" && ditto -c -k --norsrc --keepParent "Payload" "$temporary_ipa")
  python3 - "$temporary_ipa" "$love_payload" "$payload_sha" <<'PY'
import hashlib
import sys
import zipfile
from pathlib import Path
package, payload, wanted = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
with zipfile.ZipFile(package) as archive:
    if archive.testzip() is not None:
        raise SystemExit("build_ios: IPA archive integrity check failed")
    apps = {name.split("/")[1] for name in archive.namelist() if name.startswith("Payload/") and name.count("/") >= 2}
    if len(apps) != 1:
        raise SystemExit(f"build_ios: IPA must carry exactly one application bundle, found {sorted(apps)}")
    bundle = next(iter(apps))
    if bundle != "Portemon Nitro.app":
        raise SystemExit(f"build_ios: unexpected bundle name {bundle!r}")
    loves = [name for name in archive.namelist() if name.endswith(".love")]
    if len(loves) != 1 or loves[0] != f"Payload/{bundle}/game.love":
        raise SystemExit(f"build_ios: IPA must carry exactly one root game.love, found {loves}")
    if archive.read(loves[0]) != payload.read_bytes():
        raise SystemExit("build_ios: IPA payload differs")
    if hashlib.sha256(archive.read(loves[0])).hexdigest() != wanted:
        raise SystemExit("build_ios: IPA payload checksum mismatch")
PY
  python3 -c 'import os, sys; os.replace(sys.argv[1], sys.argv[2])' "$temporary_ipa" "$output"
  echo "build_ios: wrote $output (payload $payload_sha version $version build $version_code)"
fi
