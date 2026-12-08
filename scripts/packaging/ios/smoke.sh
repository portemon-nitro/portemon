#!/usr/bin/env bash
# Boot a simulator .app built by scripts/build_ios.sh and prove the real
# packaged launcher, worker, interpreter/FFI, picker and controller evidence.
set -euo pipefail

repo="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$repo"
sim_app=""
love_payload=""
version=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --app|--love|--version)
      [[ $# -ge 2 ]] || { echo "ios smoke: $1 needs a value" >&2; exit 2; }
      case "$1" in
        --app) sim_app="$2" ;;
        --love) love_payload="$2" ;;
        --version) version="$2" ;;
      esac
      shift 2
      ;;
    *) echo "ios smoke: unknown argument $1" >&2; exit 2 ;;
  esac
done
[[ -n "$sim_app" && -n "$love_payload" && -n "$version" ]] || {
  echo "usage: scripts/packaging/ios/smoke.sh --app <simulator.app> --love <payload.love> --version <SemVer>" >&2
  exit 2
}
[[ -d "$sim_app" ]] || { echo "ios smoke: simulator application is missing: $sim_app" >&2; exit 1; }
[[ -f "$love_payload" ]] || { echo "ios smoke: release payload is missing: $love_payload" >&2; exit 1; }
[[ "$(uname -s)" == "Darwin" ]] || { echo "ios smoke: simulator validation requires macOS with Xcode" >&2; exit 1; }
for command in xcrun lipo plutil; do
  command -v "$command" >/dev/null || { echo "ios smoke: required macOS host tool is missing: $command" >&2; exit 1; }
done
xcodebuild -version 2>/dev/null || true

executable_name="$(python3 -c 'import plistlib,sys; print(plistlib.loads(open(sys.argv[1],"rb").read()).get("CFBundleExecutable","love"))' "$sim_app/Info.plist" 2>/dev/null || echo love)"
executable_path="$sim_app/$executable_name"
[[ -f "$executable_path" ]] || { echo "ios smoke: simulator bundle executable is missing" >&2; exit 1; }
slices="$(lipo -archs "$executable_path")"
[[ "$slices" == *arm64* ]] || { echo "ios smoke: simulator executable is not arm64: $slices" >&2; exit 1; }
if command -v vtool >/dev/null; then
  platform_info="$(vtool -show-build "$executable_path" 2>/dev/null || true)"
else
  platform_info="$(otool -l "$executable_path" 2>/dev/null || true)"
fi
echo "$platform_info" | grep -qi "simulator" || { echo "ios smoke: bundle is not an iPhoneSimulator slice" >&2; exit 1; }
echo "$platform_info" | grep -qi "iphoneos" || true
python3 - "$sim_app" "$love_payload" "$version" <<'PY'
import re
import sys
import zipfile
from pathlib import Path
app_dir, payload, wanted = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
loves = sorted(app_dir.rglob("*.love"))
if len(loves) != 1 or loves[0].name != "game.love":
    raise SystemExit(f"ios smoke: simulator bundle must carry exactly one game.love, found {[str(p) for p in loves]}")
with zipfile.ZipFile(payload) as archive:
    identity = archive.read("app/src/BuildInfo.lua").decode("utf-8")
    version = re.search(r'version\s*=\s*"([^"]+)"', identity)
    if version is None or version.group(1) != wanted:
        raise SystemExit("ios smoke: simulator payload identity does not match --version")
if loves[0].read_bytes() != payload.read_bytes():
    raise SystemExit("ios smoke: simulator payload differs from the release archive")
PY

# Prefer the runtime matching the active simulator SDK, or an older supported
# runtime. Device types are scoped to that runtime, not chosen independently.
runtimes_json="$(xcrun simctl list -j runtimes)"
sdk_version="$(xcrun --sdk iphonesimulator --show-sdk-version)"
selection="$(python3 - "$runtimes_json" "$sdk_version" <<'PY'
import json
import sys

def version_tuple(version):
    return tuple(int(part) for part in version.split("."))

sdk = version_tuple(sys.argv[2])
runtimes = json.loads(sys.argv[1]).get("runtimes", [])
usable = [entry for entry in runtimes
          if entry.get("isAvailable", True)
          and entry["identifier"].startswith("com.apple.CoreSimulator.SimRuntime.iOS-")
          and (15, 0) <= version_tuple(entry["version"]) <= sdk
          and "arm64" in entry.get("supportedArchitectures", [])]
for runtime in sorted(usable, key=lambda entry: version_tuple(entry["version"]), reverse=True):
    for phone in runtime.get("supportedDeviceTypes", []):
        if phone.get("productFamily") == "iPhone":
            print(runtime["identifier"], phone["identifier"])
            sys.exit(0)
raise SystemExit(f"ios smoke: no supported arm64 iPhone/runtime pair for simulator SDK {sys.argv[2]}")
PY
)"
read -r selected_runtime selected_device <<< "$selection"
echo "ios smoke: runtime $selected_runtime device $selected_device"

work="$(mktemp -d)"
simulator_id=""
cleanup() {
  if [[ -n "$simulator_id" ]]; then
    xcrun simctl shutdown "$simulator_id" >/dev/null 2>&1 || true
    xcrun simctl delete "$simulator_id" >/dev/null 2>&1 || true
  fi
  rm -rf -- "$work"
}
trap cleanup EXIT
simulator_name="portemon-ios-smoke-$$"
simulator_id="$(xcrun simctl create "$simulator_name" "$selected_device" "$selected_runtime")"
[[ -n "$simulator_id" ]] || { echo "ios smoke: simulator creation failed (blocked capability)" >&2; exit 1; }
echo "ios smoke: simulator $simulator_name $simulator_id"
xcrun simctl boot "$simulator_id"
xcrun simctl bootstatus "$simulator_id" -b

bundle_id="$(python3 -c 'import plistlib,sys; print(plistlib.loads(open(sys.argv[1],"rb").read()).get("CFBundleIdentifier","io.github.portemonnitro.portemon"))' "$sim_app/Info.plist")"
xcrun simctl install "$simulator_id" "$sim_app"
product_log="$work/product.log"
SIMCTL_CHILD_PORTEMON_DISABLE_UPDATE_CHECK=1 xcrun simctl launch --console "$simulator_id" "$bundle_id" >"$product_log" 2>&1 &
launch_pid=$!
# The unmodified product has no launcher-ready console marker. Check that it
# stays alive without a boot error; the composed Lua probe below proves readiness.
sleep 10
if ! kill -0 "$launch_pid" 2>/dev/null; then
  wait "$launch_pid" 2>/dev/null || true
  cat "$product_log" >&2 || true
  echo "ios smoke: packaged simulator application exited during startup" >&2
  exit 1
fi
xcrun simctl terminate "$simulator_id" "$bundle_id" >/dev/null 2>&1 || true
wait "$launch_pid" 2>/dev/null || true
if grep -Ei "Error:|stack traceback|boot\.lua|\.lua:[0-9]+:" "$product_log"; then
  echo "ios smoke: packaged simulator application reported a boot error" >&2
  exit 1
fi
echo "ios smoke: unmodified product remained alive during startup"
xcrun simctl uninstall "$simulator_id" "$bundle_id"

probe_app="$work/Probe.app"
probe_love="$work/probe.love"
cp -R "$sim_app" "$probe_app"
chmod -R u+w "$probe_app"
python3 - "$love_payload" "$probe_love" <<'PY'
import sys
import zipfile
from pathlib import Path
source, probe = Path(sys.argv[1]), Path(sys.argv[2])
wrapper = Path("scripts/packaging/smoke.lua").read_bytes()
with zipfile.ZipFile(source) as origin, zipfile.ZipFile(probe, "w") as archive:
    for info in origin.infolist():
        if info.filename not in ("main.lua", "conf.lua"):
            archive.writestr(info, origin.read(info.filename))
    original_conf = origin.read("conf.lua")
    archive.writestr("main.lua", wrapper)
    archive.writestr("conf.lua", original_conf + b"\n" + b"local packagedConf = love.conf\nfunction love.conf(t)\n  packagedConf(t)\n  t.modules.audio = false\nend\n")
PY
cp "$probe_love" "$probe_app/game.love"
# Replacing the bundled payload invalidates any existing resource signature.
codesign --force --sign - "$probe_app"
xcrun simctl install "$simulator_id" "$probe_app"
probe_log="$work/probe.log"
SIMCTL_CHILD_PORTEMON_SMOKE_VERSION="$version" SIMCTL_CHILD_PORTEMON_DISABLE_UPDATE_CHECK=1 xcrun simctl launch --console "$simulator_id" "$bundle_id" >"$probe_log" 2>&1 &
probe_pid=$!
deadline=$((SECONDS + 180))
marker=""
while ((SECONDS < deadline)); do
  marker="$(grep -F "IOS_SMOKE_OK version=$version " "$probe_log" 2>/dev/null | head -1 || true)"
  if [[ -n "$marker" ]] && grep -Fq "ARCHIVE_SMOKE_OK version=$version " "$probe_log"; then
    break
  fi
  if ! kill -0 "$probe_pid" 2>/dev/null; then
    break
  fi
  sleep 2
done
xcrun simctl terminate "$simulator_id" "$bundle_id" >/dev/null 2>&1 || true
wait "$probe_pid" 2>/dev/null || true
if [[ -z "$marker" ]] || ! grep -Fq "ARCHIVE_SMOKE_OK version=$version " "$probe_log"; then
  cat "$probe_log" >&2 || true
  echo "ios smoke: simulator probe did not complete both success checks" >&2
  exit 1
fi
if grep -Ei "archive smoke:|Error:|stack traceback|boot\.lua|\.lua:[0-9]+:" "$probe_log"; then
  echo "ios smoke: simulator probe reported a boot error" >&2
  exit 1
fi
echo "$marker"
echo "ios smoke: simulator $simulator_id runtime $selected_runtime device $selected_device"
echo "ios smoke: proven packaged boot, worker, interpreter/FFI, picker availability and controller evidence"
echo "ios smoke: deferred device import, gameplay and performance to community hardware"
