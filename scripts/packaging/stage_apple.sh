#!/usr/bin/env bash
# Stage a verified, unmodified LOVE 11.5 source tree plus its exact Apple
# dependencies for one Apple target (macOS or iOS).
#
# Usage: scripts/packaging/stage_apple.sh --platform <macos|ios> --output <dir>
#
# The output directory must be absolute and must not exist. On success the
# script publishes a complete private source tree rooted at the output and
# prints the pinned identities it used. Anything else fails without
# creating the output directory. This command never patches, configures,
# or builds anything; macOS-only policy changes happen later in the
# private Mac stage owned by scripts/build_macos.sh.
set -euo pipefail

repo="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$repo"

platform=""
output=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --platform|--output)
      [[ $# -ge 2 ]] || { echo "stage_apple: $1 needs a value" >&2; exit 2; }
      case "$1" in
        --platform) platform="$2" ;;
        --output) output="$2" ;;
      esac
      shift 2
      ;;
    *) echo "stage_apple: unknown argument $1" >&2; exit 2 ;;
  esac
done
[[ -n "$platform" && -n "$output" ]] || {
  echo "usage: scripts/packaging/stage_apple.sh --platform <macos|ios> --output <absolute directory>" >&2
  exit 2
}
[[ "$platform" == "macos" || "$platform" == "ios" ]] || {
  echo "stage_apple: unknown platform '$platform' (expected 'macos' or 'ios')" >&2
  exit 2
}
case "$output" in
  /*) ;;
  *) echo "stage_apple: --output must be an absolute path: $output" >&2; exit 2 ;;
esac
[[ ! -e "$output" ]] || {
  echo "stage_apple: output already exists, refusing to replace it: $output" >&2
  exit 2
}

pin_info="$(python3 - <<'PY'
import json
import re
import sys
pins = json.load(open("scripts/packaging/pins.json"))
love = pins.get("love") or {}
apple = pins.get("love_apple_dependencies") or {}
love_url = love.get("url", "")
love_sha = ((love.get("archive") or {}).get("value", ""))
apple_url = apple.get("url", "")
apple_commit = apple.get("commit", "")
if not love_url or not re.fullmatch(r"[0-9a-f]{64}", love_sha or ""):
    raise SystemExit("stage_apple: love source pin is missing its archive identity")
if apple_url != "https://github.com/love2d/love-apple-dependencies.git":
    raise SystemExit("stage_apple: Apple dependency pin has an unexpected source URL")
if not re.fullmatch(r"[0-9a-f]{40}", apple_commit or ""):
    raise SystemExit("stage_apple: Apple dependency pin is missing its exact commit")
print(love_url)
print(love_sha)
print(apple_url)
print(apple_commit)
PY
)"
pin_fields=()
while IFS= read -r line; do
  [[ -n "$line" ]] && pin_fields+=("$line")
done <<< "$pin_info"
[[ ${#pin_fields[@]} -eq 4 ]] || { echo "stage_apple: invalid dependency pins" >&2; exit 1; }
love_url="${pin_fields[0]}"
love_sha="${pin_fields[1]}"
apple_url="${pin_fields[2]}"
apple_commit="${pin_fields[3]}"

[[ "$(uname -s)" == "Darwin" ]] || {
  echo "stage_apple: Apple source staging requires macOS (this host is $(uname -s))" >&2
  exit 1
}

mkdir -p "$(dirname "$output")"
work="$(mktemp -d "$(dirname "$output")/.apple-stage.XXXXXX")"
cleanup() {
  rm -rf -- "$work"
}
trap cleanup EXIT

archive="$work/love-source.tar.gz"
curl --fail --location --retry 2 "$love_url" --output "$archive"
[[ "$(shasum -a 256 "$archive" | cut -d' ' -f1)" == "$love_sha" ]] || {
  echo "stage_apple: upstream source checksum mismatch" >&2
  exit 1
}
extract="$work/source-extract"
mkdir -p "$extract"
tar -xzf "$archive" -C "$extract"
set -- "$extract"/*
[[ $# -eq 1 && -d "$1" ]] || {
  echo "stage_apple: upstream source archive must hold exactly one top-level directory" >&2
  exit 1
}
tree="$work/tree"
mv "$1" "$tree"

deps="$work/deps-checkout"
git -c init.defaultBranch=main init -q "$deps"
git -C "$deps" fetch --depth=1 "$apple_url" "$apple_commit"
git -C "$deps" checkout -q --detach "$apple_commit"
[[ "$(git -C "$deps" rev-parse HEAD)" == "$apple_commit" ]] || {
  echo "stage_apple: dependency checkout is not the pinned commit" >&2
  exit 1
}
[[ ! -e "$deps/shared" ]] || {
  echo "stage_apple: unexpected shared directory in the pinned 11.5 dependencies" >&2
  exit 1
}

for project in love.xcodeproj liblove.xcodeproj; do
  [[ -d "$tree/platform/xcode/$project" ]] || {
    echo "stage_apple: upstream source is missing $project" >&2
    exit 1
  }
done
[[ -f "$tree/src/modules/love/jitsetup.lua" ]] || {
  echo "stage_apple: upstream source is missing its native JIT setup" >&2
  exit 1
}

is_lfs_pointer() {
  head -c 64 "$1" 2>/dev/null | grep -q "version https://git-lfs"
}
check_native_binary() {
  [[ -f "$1" && -s "$1" ]] || {
    echo "stage_apple: expected native binary is missing or empty: $1" >&2
    exit 1
  }
  if is_lfs_pointer "$1"; then
    echo "stage_apple: native binary is an unresolved download pointer: $1" >&2
    exit 1
  fi
}

if [[ "$platform" == "macos" ]]; then
  frameworks="$deps/macOS/Frameworks"
  [[ -d "$frameworks" ]] || {
    echo "stage_apple: pinned dependencies hold no macOS frameworks" >&2
    exit 1
  }
  for framework in Lua SDL2 freetype libmodplug mpg123 ogg theora vorbis OpenAL-Soft; do
    [[ -d "$frameworks/$framework.framework" ]] || {
      echo "stage_apple: pinned dependencies are missing $framework.framework" >&2
      exit 1
    }
  done
  lua_binary="$(find "$frameworks/Lua.framework" -type f -name Lua -size +0c -print | head -1)"
  [[ -n "$lua_binary" ]] || {
    echo "stage_apple: pinned dependencies hold no Lua framework binary" >&2
    exit 1
  }
  check_native_binary "$lua_binary"
  destination="$tree/platform/xcode/macosx/Frameworks"
  mkdir -p "$destination"
  cp -R "$frameworks/." "$destination/"
  while IFS= read -r link; do
    relative="${link#$frameworks/}"
    [[ -L "$destination/$relative" ]] || {
      echo "stage_apple: dependency link was not preserved: $relative" >&2
      exit 1
    }
  done < <(find "$frameworks" -type l -print)
else
  libraries="$deps/iOS/libraries"
  [[ -d "$libraries" ]] || {
    echo "stage_apple: pinned dependencies hold no iOS libraries" >&2
    exit 1
  }
  for library in Lua SDL2 freetype modplug ogg theora vorbis; do
    [[ -d "$libraries/$library.xcframework" ]] || {
      echo "stage_apple: pinned dependencies are missing $library.xcframework" >&2
      exit 1
    }
  done
  check_native_binary "$libraries/Lua.xcframework/ios-arm64/libluajit_device.a"
  check_native_binary "$libraries/Lua.xcframework/ios-arm64_x86_64-simulator/libluajit_sim.a"
  destination="$tree/platform/xcode/ios/libraries"
  mkdir -p "$destination"
  cp -R "$libraries/." "$destination/"
  while IFS= read -r link; do
    relative="${link#$libraries/}"
    [[ -L "$destination/$relative" ]] || {
      echo "stage_apple: dependency link was not preserved: $relative" >&2
      exit 1
    }
  done < <(find "$libraries" -type l -print)
fi

[[ ! -e "$output" ]] || {
  echo "stage_apple: output appeared during staging, refusing to replace it: $output" >&2
  exit 1
}
mv "$tree" "$output"
trap - EXIT
rm -rf -- "$work"
echo "stage_apple: staged $platform from love $love_sha with Apple dependencies $apple_commit"
