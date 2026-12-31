#!/usr/bin/env bash
# Black-box contract tests for the native runtime command.
#
# The suite builds disposable fixture repositories from the checked-in
# runtime command and exercises it through its public commands and its
# sourceable validators. Tool stubs record every prohibited invocation,
# a curl stub serves fixture archives, and a stubbed build helper stages
# fake target layouts, so no network, compiler, Python, or stock host is
# needed. The stubbed builder is the controllable boundary for source
# builds: runtime_build TARGET PROFILE KEY ASSET prints the staged root.
#
# Optional positional arguments filter test names by substring.
set -u

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)"
ORIG_PATH="$PATH"
OS_NAME="$(uname -s)"
ARCH_NAME="$(uname -m)"

ALL_TARGETS_SORTED="android-arm64-v8a
android-armeabi-v7a
android-x86_64
ios-arm64
ios-simulator-arm64
ios-simulator-x86_64
linux-x86_64
macos-universal
windows-x86_64"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/portemon-runtime-test.XXXXXX")" || exit 1
cleanup_work() {
  if [ -n "${WORK:-}" ] && [ -d "$WORK" ]; then
    rm -rf -- "$WORK"
  fi
}
trap cleanup_work EXIT INT TERM

LOVE_COMMIT_VALUE="$(awk '/^  "love": \{/{found=1} found && /"commit"/ {value=$2; gsub(/[^0-9a-f]/, "", value); print value; exit}' "$REPO_ROOT/scripts/packaging/pins.json")"
if [ -z "$LOVE_COMMIT_VALUE" ]; then
  LOVE_COMMIT_VALUE="6eb8d546736d5915a8b5af30b2cf33456dfdcb1a"
fi

host_target() {
  case "$OS_NAME" in
    Linux)
      case "$ARCH_NAME" in x86_64|amd64) printf '%s\n' "linux-x86_64" ;; *) printf '%s\n' "" ;; esac
      ;;
    Darwin) printf '%s\n' "macos-universal" ;;
    MSYS*|MINGW*)
      case "$ARCH_NAME" in x86_64|amd64) printf '%s\n' "windows-x86_64" ;; *) printf '%s\n' "" ;; esac
      ;;
    *) printf '%s\n' "" ;;
  esac
}
HOST_TARGET="$(host_target)"

sha256_of_file() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum -- "$1" | awk '{print $1}'
  else
    shasum -a 256 -- "$1" | awk '{print $1}'
  fi
}

fail() {
  printf '  assertion failed: %s\n' "$*" >&2
  exit 1
}

skip_test() {
  printf '  skipped: %s\n' "$*" >&2
  exit 77
}

assert_eq() {
  if [ "$1" != "$2" ]; then
    fail "expected [$1] but got [$2]${3:+ -- $3}"
  fi
}

assert_ne() {
  if [ "$1" = "$2" ]; then
    fail "expected a value different from [$1]${3:+ -- $2: $3}"
  fi
}

assert_contains() {
  case "$1" in
    *"$2"*) ;;
    *) fail "expected [$2] inside [$1]${3:+ -- $3}" ;;
  esac
}

assert_not_contains() {
  case "$1" in
    *"$2"*) fail "expected no [$2] inside [$1]${3:+ -- $3}" ;;
    *) ;;
  esac
}

assert_file() {
  if [ ! -f "$1" ]; then fail "expected regular file: $1"; fi
}

assert_no_file() {
  if [ -e "$1" ] || [ -L "$1" ]; then fail "expected no path: $1"; fi
}

assert_hex64() {
  if [ "${#1}" -ne 64 ]; then fail "expected 64-char digest, got [${1}] (${#1})"; fi
  case "$1" in
    *[!0-9a-f]*) fail "expected lowercase hex digest, got [$1]" ;;
  esac
}

assert_runtime_present() {
  if [ ! -f "$REPO_ROOT/scripts/runtime.sh" ]; then
    fail "scripts/runtime.sh is missing: the runtime command has not been implemented"
  fi
}

assert_log_empty() {
  if [ -s "$LOG" ]; then
    printf '  unexpected tool invocations:\n' >&2
    cat "$LOG" >&2
    fail "expected no recorded tool invocations${1:+ -- $1}"
  fi
}

log_count() {
  local prefix="$1" count=0
  if [ -f "$LOG" ]; then
    count="$(grep -c "^$prefix" "$LOG" || true)"
  fi
  printf '%s\n' "$count"
}

# ---------------------------------------------------------------------------
# Fixture helpers
# ---------------------------------------------------------------------------

write_layout_helper() {
  local helper="$1"
  mkdir -p -- "$(dirname -- "$helper")"
  cat > "$helper" <<'LAYOUT_HELPER_EOF'
#!/bin/sh
# write-layout.sh ROOT TARGET KEY ASSET LOVE_COMMIT
set -u
root=$1
target=$2
key=$3
asset=$4
love=$5

write_fake_host() {
  hp=$1
  mkdir -p -- "$(dirname -- "$hp")"
  {
    printf '%s\n' '#!/bin/sh'
    printf '%s\n' 'if [ -n "${PORTEMON_TEST_TOOL_LOG:-}" ]; then printf "host\t%s\t%s\n" "$0" "$*" >> "$PORTEMON_TEST_TOOL_LOG"; fi'
    printf '%s\n' 'probe_out=${PORTEMON_RUNTIME_PROBE_OUTPUT:-${PORTEMON_PROBE_OUTPUT:-}}'
    printf '%s\n' 'if [ -n "$probe_out" ]; then'
    printf '%s\n' '  if [ "${FAKE_PROBE_NO_OUTPUT:-}" = "1" ]; then exit 0; fi'
    printf '  printf "protocol\\t%%s\\ninputDigest\\t%%s\\nassetContractSourceDigest\\t%%s\\nloveCommit\\t%%s\\ntarget\\t%%s\\n" "${FAKE_PROBE_PROTOCOL:-1}" "${FAKE_PROBE_INPUT:-%s}" "${FAKE_PROBE_ASSET:-%s}" "${FAKE_PROBE_LOVE:-%s}" "${FAKE_PROBE_TARGET:-%s}" > "$probe_out"\n' "$key" "$asset" "$love" "$target"
    printf '%s\n' '  exit "${FAKE_PROBE_EXIT:-0}"'
    printf '%s\n' 'fi'
    printf '%s\n' 'if [ -n "${PORTEMON_TEST_EXEC_RECORD:-}" ]; then'
    printf '%s\n' '  {'
    printf '%s\n' '    printf "cwd\t%s\n" "$(pwd)"'
    printf '%s\n' '    printf "runtime\t%s\n" "${PORTEMON_RUNTIME_INPUT_DIGEST:-}"'
    printf '%s\n' '    printf "producer\t%s\n" "${PORTEMON_PRODUCER_DIGEST:-}"'
    printf '%s\n' '    printf "asset\t%s\n" "${PORTEMON_ASSET_CONTRACT_DIGEST:-}"'
    printf '%s\n' '    for a in "$@"; do printf "arg\t%s\n" "$a"; done'
    printf '%s\n' '  } > "$PORTEMON_TEST_EXEC_RECORD"'
    printf '%s\n' 'fi'
    printf '%s\n' 'exit "${PORTEMON_TEST_EXIT:-0}"'
  } > "$hp"
  chmod 755 "$hp"
}

write_dummy() {
  mkdir -p -- "$(dirname -- "$1")"
  printf '%s fixture\n' "$2" > "$1"
}

case "$target" in
  linux-x86_64)
    write_fake_host "$root/libexec/love"
    write_dummy "$root/lib/liblove.so" "linux library"
    mkdir -p -- "$root/bin"
    {
      printf '%s\n' '#!/bin/sh'
      printf '%s\n' 'root="$(dirname "$0")/.."'
      printf '%s\n' 'LD_LIBRARY_PATH="$root/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"'
      printf '%s\n' 'export LD_LIBRARY_PATH'
      printf '%s\n' 'exec "$root/libexec/love" "$@"'
    } > "$root/bin/love"
    chmod 755 "$root/bin/love"
    ;;
  windows-x86_64)
    write_fake_host "$root/bin/love.exe"
    write_dummy "$root/bin/love.dll" "windows library"
    write_dummy "$root/bin/NOTICE.txt" "windows notice"
    ;;
  macos-universal)
    write_fake_host "$root/love.app/Contents/MacOS/love"
    write_dummy "$root/love.app/Contents/Info.plist" "macos plist"
    write_dummy "$root/lib/libportemon_runtime.a" "macos static archive"
    write_dummy "$root/love.app/Contents/Frameworks/Test.framework/Versions/A/Test" "framework binary"
    ln -s A "$root/love.app/Contents/Frameworks/Test.framework/Versions/Current"
    ln -s Versions/Current/Test "$root/love.app/Contents/Frameworks/Test.framework/Test"
    ;;
  ios-arm64|ios-simulator-arm64|ios-simulator-x86_64)
    write_dummy "$root/lib/libportemon_runtime.a" "ios static archive"
    ;;
  android-armeabi-v7a)
    write_dummy "$root/lib/armeabi-v7a/libportemon_runtime.a" "android static archive"
    ;;
  android-arm64-v8a)
    write_dummy "$root/lib/arm64-v8a/libportemon_runtime.a" "android static archive"
    ;;
  android-x86_64)
    write_dummy "$root/lib/x86_64/libportemon_runtime.a" "android static archive"
    ;;
  *)
    echo "unknown fixture target: $target" >&2
    exit 1
    ;;
esac
LAYOUT_HELPER_EOF
  chmod 755 "$helper"
}

write_curl_stub() {
  local stub="$1"
  mkdir -p -- "$(dirname -- "$stub")"
  cat > "$stub" <<'CURL_STUB_EOF'
#!/bin/sh
url=""
out=""
prev=""
for arg in "$@"; do
  if [ "$prev" = "-o" ] || [ "$prev" = "--output" ]; then
    out=$arg
  fi
  case "$arg" in
    --output=*) out=${arg#--output=} ;;
    -o*) if [ "${#arg}" -gt 2 ]; then out=${arg#-o}; fi ;;
    http://*|https://*) url=$arg ;;
  esac
  prev=$arg
done
if [ -n "${PORTEMON_TEST_TOOL_LOG:-}" ]; then
  printf 'curl\t%s\n' "$url" >> "$PORTEMON_TEST_TOOL_LOG"
fi
if [ "${FAKE_CURL_MODE:-serve}" = "fail" ]; then
  echo "fixture curl failure" >&2
  exit 97
fi
if [ -n "${PORTEMON_TEST_CURL_SLEEP:-}" ]; then
  sleep "$PORTEMON_TEST_CURL_SLEEP"
fi
archive_dir=${PORTEMON_TEST_ARCHIVE_DIR:?curl stub needs an archive directory}
base=$(basename -- "$url")
archive="$archive_dir/$base"
if [ ! -f "$archive" ]; then
  echo "fixture curl: no archive for $url" >&2
  exit 98
fi
if [ -n "$out" ]; then
  cp -- "$archive" "$out"
else
  cat -- "$archive"
fi
CURL_STUB_EOF
  chmod 755 "$stub"
}

make_prohibited_stub() {
  local stub="$1" name="$2"
  mkdir -p -- "$(dirname -- "$stub")"
  {
    printf '%s\n' '#!/bin/sh'
    printf 'printf "%%s\\t%%s\\n" "%s" "$*" >> "${PORTEMON_TEST_TOOL_LOG:-/dev/null}"\n' "$name"
    printf 'echo "prohibited fixture tool invoked: %s" >&2\n' "$name"
    printf '%s\n' 'exit 99'
  } > "$stub"
  chmod 755 "$stub"
}

# Fake CMake pins responder for stubbed source builds: the real path
# requires CMake and reads MODE=love through the pins helper, so a stubbed
# build answers that one mode from the fixture love commit. Every other
# CMake invocation stays prohibited (exit 98) and is still logged.
write_fake_pins_cmake_stub() {
  local stub="$1"
  mkdir -p -- "$(dirname -- "$stub")"
  cat > "$stub" <<'CMAKE_STUB_EOF'
#!/bin/sh
printf 'cmake\t%s\n' "$*" >> "${PORTEMON_TEST_TOOL_LOG:-/dev/null}"
mode=""
output=""
for arg in "$@"; do
  case "$arg" in
    -DMODE=*) mode="${arg#-DMODE=}" ;;
    -DOUTPUT_FILE=*) output="${arg#-DOUTPUT_FILE=}" ;;
  esac
done
if [ "$mode" = "love" ] && [ -n "$output" ]; then
  printf 'love\t%s\thttps://example.invalid/love.tar.gz\t%s\n' "${PORTEMON_TEST_LOVE_COMMIT:?fixture cmake stub needs a love commit}" "0000000000000000000000000000000000000000000000000000000000000000" > "$output"
  exit 0
fi
echo "fixture cmake: unsupported invocation: $*" >&2
exit 98
CMAKE_STUB_EOF
  chmod 755 "$stub"
}

setup_test_env() {
  local name="$1"
  TDIR="$WORK/$name"
  REPO="$TDIR/repo"
  CACHE="$TDIR/cache"
  LOG="$TDIR/tools.log"
  STUBBIN="$TDIR/stubbin"
  ARCHIVE_DIR="$TDIR/archives"
  HOME_DIR="$TDIR/home"
  mkdir -p -- "$REPO" "$CACHE" "$STUBBIN" "$ARCHIVE_DIR" "$HOME_DIR" "$TDIR/helpers" || fail "cannot create fixture directories"
  : > "$LOG"
  write_layout_helper "$TDIR/helpers/write-layout.sh"
  write_curl_stub "$STUBBIN/curl"
  local tool
  for tool in python3 python cmake clang clang++ gcc g++ cc ninja love git; do
    make_prohibited_stub "$STUBBIN/$tool" "$tool"
  done
  export PORTEMON_TEST_TOOL_LOG="$LOG"
  export PORTEMON_TEST_ARCHIVE_DIR="$ARCHIVE_DIR"
  export PORTEMON_TEST_LOVE_COMMIT="$LOVE_COMMIT_VALUE"
  unset FAKE_BUILD_MODE FAKE_CURL_MODE FAKE_PROBE_EXIT FAKE_PROBE_NO_OUTPUT PORTEMON_TEST_CURL_SLEEP PORTEMON_TEST_EXEC_RECORD PORTEMON_TEST_EXIT
}

copy_required() {
  local src="$REPO_ROOT/$1" dst="$REPO/$1"
  if [ ! -f "$src" ]; then
    fail "required runtime command file is missing: $1"
  fi
  mkdir -p -- "$(dirname -- "$dst")"
  cp -- "$src" "$dst" || fail "cannot copy $1 into fixture"
}

make_fixture_repo() {
  local stub_build="${1:-no}"
  assert_runtime_present
  mkdir -p -- "$REPO/runtime/src/nested" "$REPO/runtime/tests" \
    "$REPO/scripts/lib" "$REPO/scripts/packaging/macos" \
    "$REPO/libs/assets/src" "$REPO/libs/codec/src" "$REPO/libs/errors/src" \
    "$REPO/libs/math/src" "$REPO/libs/nds/src" "$REPO/libs/script/src" \
    "$REPO/libs/storage/src" "$REPO/romdump/src" "$REPO/gen4" \
    "$REPO/data/manifests" "$REPO/app/src" \
    "$REPO/tmp/runtime" || fail "cannot create fixture repository"

  copy_required "scripts/runtime.sh"
  copy_required "scripts/lib/runtime-inputs.sh"
  copy_required "scripts/lib/love.sh"
  copy_required "scripts/packaging/pins.json"
  copy_required "Containerfile.runtime"
  copy_required "scripts/packaging/stage_apple.sh"
  copy_required "runtime/CMakeLists.txt"
  copy_required "runtime/digest_config.h"

  # Private helpers the command may source. Copy any that are present;
  # the pins helper is data for CMake script mode on real builds.
  local helper
  for helper in scripts/lib/runtime-build.sh scripts/lib/runtime-gates.sh \
    scripts/lib/runtime-container.sh scripts/lib/runtime-release.sh \
    scripts/lib/producer-inputs.sh scripts/lib/runtime-pins.cmake; do
    if [ -f "$REPO_ROOT/$helper" ]; then
      copy_required "$helper"
    fi
  done
  if [ -f "$REPO_ROOT/scripts/packaging/runtime.patch" ]; then
    copy_required "scripts/packaging/runtime.patch"
  fi
  if [ -f "$REPO_ROOT/scripts/packaging/macos/jit.patch" ]; then
    copy_required "scripts/packaging/macos/jit.patch"
  fi
  if [ -f "$REPO_ROOT/scripts/packaging/producer-roots.txt" ]; then
    copy_required "scripts/packaging/producer-roots.txt"
  else
    printf '%s\n' "romdump/src" "libs/assets/src" "libs/codec/src" "libs/errors/src" \
      "libs/math/src" "libs/nds/src" "libs/script/src" "libs/storage/src" \
      "gen4" "data/manifests" > "$REPO/scripts/packaging/producer-roots.txt" \
      || fail "cannot write fixture producer roots"
  fi
  if [ -d "$REPO_ROOT/scripts/packaging/runtime-probe" ]; then
    mkdir -p -- "$REPO/scripts/packaging/runtime-probe"
    cp -- "$REPO_ROOT"/scripts/packaging/runtime-probe/* "$REPO/scripts/packaging/runtime-probe/" 2>/dev/null || true
  fi
  if [ -d "$REPO_ROOT/scripts/packaging/runtime-host-test" ]; then
    mkdir -p -- "$REPO/scripts/packaging/runtime-host-test"
    cp -- "$REPO_ROOT"/scripts/packaging/runtime-host-test/* "$REPO/scripts/packaging/runtime-host-test/" 2>/dev/null || true
  fi

  cp -- "$REPO_ROOT/libs/assets/src/NativeAssetContract.lua" "$REPO/libs/assets/src/NativeAssetContract.lua" \
    || fail "cannot copy the asset contract into the fixture"

  printf 'int decoder_fixture() { return 1; }\n' > "$REPO/runtime/src/decoder.cpp"
  printf '#pragma once\ninline int decoder_header_fixture() { return 2; }\n' > "$REPO/runtime/src/decoder.hpp"
  printf 'int nested_fixture() { return 3; }\n' > "$REPO/runtime/src/nested/inner.cpp"
  printf '// native test fixture\n' > "$REPO/runtime/tests/case.cpp"
  printf 'BasedOnStyle: LLVM\n' > "$REPO/runtime/.clang-format"
  printf 'return {}\n' > "$REPO/app/src/example.lua"

  local root
  for root in romdump/src libs/codec/src libs/errors/src libs/math/src \
    libs/nds/src libs/script/src libs/storage/src gen4 data/manifests; do
    printf 'producer fixture for %s\n' "$root" > "$REPO/$root/fixture.lua"
  done
  printf 'producer fixture for libs/assets/src\n' > "$REPO/libs/assets/src/fixture.lua"
  printf 'return { stale = true }\n' > "$REPO/data/manifests/producer_stamp.lua"

  printf 'schema\t1\nrelease\tnone\n' > "$REPO/runtime/canonical.tsv"
  cp -- "$TDIR/helpers/write-layout.sh" "$REPO/.fixture-write-layout.sh" || fail "cannot install fixture layout writer"

  if [ "$stub_build" = "yes" ]; then
    cat > "$REPO/scripts/lib/runtime-build.sh" <<'BUILD_STUB_EOF'
runtime_build() {
  printf 'runtime_build\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >> "${PORTEMON_TEST_TOOL_LOG:-/dev/null}"
  if [ "${FAKE_BUILD_MODE:-ok}" = "fail" ]; then
    echo "fixture builder failure" >&2
    return 77
  fi
  if [ "${FAKE_BUILD_MODE:-ok}" = "mutate" ]; then
    printf '\n// fixture mutation during build\n' >> "${PORTEMON_TEST_REPO:?}/runtime/src/decoder.cpp"
  fi
  stage="$(mktemp -d "${PORTEMON_TEST_REPO:?}/tmp-fixture-build.XXXXXX")"
  sh "${PORTEMON_TEST_REPO:?}/.fixture-write-layout.sh" "$stage" "$1" "$3" "$4" "${PORTEMON_TEST_LOVE_COMMIT:?}"
  printf '%s\n' "$stage"
}
BUILD_STUB_EOF
    write_fake_pins_cmake_stub "$STUBBIN/cmake"
  fi
  chmod 755 "$REPO/scripts/runtime.sh" || fail "cannot mark fixture runtime command executable"
}

RR_OUT=""
RR_ERR=""
RR_CODE=0
RR_CWD=""

run_runtime() {
  local errfile="$TDIR/stderr.txt"
  local cwd="${RR_CWD:-$REPO}"
  RR_OUT="$(cd "$cwd" && env PATH="$STUBBIN:$ORIG_PATH" HOME="$HOME_DIR" \
    PORTEMON_RUNTIME_CACHE="$CACHE" PORTEMON_TEST_REPO="$REPO" \
    PORTEMON_RUNTIME_CONTAINER="${PORTEMON_RUNTIME_CONTAINER:-off}" \
    bash "$REPO/scripts/runtime.sh" "$@" 2>"$errfile")"
  RR_CODE=$?
  RR_ERR="$(cat "$errfile" 2>/dev/null)"
}

run_runtime_in() {
  local repo="$1"
  shift
  local errfile="$TDIR/stderr.txt"
  RR_OUT="$(cd "$repo" && env PATH="$STUBBIN:$ORIG_PATH" HOME="$HOME_DIR" \
    PORTEMON_RUNTIME_CACHE="$CACHE" PORTEMON_TEST_REPO="$repo" \
    PORTEMON_RUNTIME_CONTAINER="${PORTEMON_RUNTIME_CONTAINER:-off}" \
    bash "$repo/scripts/runtime.sh" "$@" 2>"$errfile")"
  RR_CODE=$?
  RR_ERR="$(cat "$errfile" 2>/dev/null)"
}

reset_log() {
  : > "$LOG"
}

build_key() {
  run_runtime key
  assert_eq 0 "$RR_CODE" "key command failed: $RR_ERR"
  printf '%s\n' "$RR_OUT"
}
build_asset_key() {
  run_runtime asset-key
  assert_eq 0 "$RR_CODE" "asset-key command failed: $RR_ERR"
  printf '%s\n' "$RR_OUT"
}
build_producer_key() {
  run_runtime producer-key
  assert_eq 0 "$RR_CODE" "producer-key command failed: $RR_ERR"
  printf '%s\n' "$RR_OUT"
}

compute_expected_producer_digest() {
  local repo="$1"
  local records="$TDIR/producer-records.txt"
  local paths="$TDIR/producer-paths.txt"
  local rootfile="$repo/scripts/packaging/producer-roots.txt"
  local root path rel
  : > "$records"
  : > "$paths"
  while IFS= read -r root; do
    [ -n "$root" ] || continue
    find "$repo/$root" -type f | while IFS= read -r path; do
      rel="${path#"$repo"/}"
      if [ "$rel" = "data/manifests/producer_stamp.lua" ]; then
        continue
      fi
      printf '%s\0' "$path" >> "$paths"
    done
  done < "$rootfile"
  local sorted_paths="$TDIR/producer-paths-sorted.txt"
  LC_ALL=C sort -z -- "$paths" > "$sorted_paths"
  while IFS= read -r -d '' path; do
    rel="${path#"$repo"/}"
    printf '%s\t%s\n' "$rel" "$(sha256_of_file "$path")" >> "$records"
  done < "$sorted_paths"
  printf 'd%s\n' "$(sha256_of_file "$records")"
}

write_layout() {
  sh "$TDIR/helpers/write-layout.sh" "$1" "$2" "$3" "$4" "$5" || fail "cannot write fixture layout for $2"
}

write_receipt() {
  local root="$1" key="$2" asset="$3" love="$4" target="$5" origin="$6" archive="$7"
  {
    printf 'schema\t1\n'
    printf 'input\t%s\n' "$key"
    printf 'asset\t%s\n' "$asset"
    printf 'love\t%s\n' "$love"
    printf 'target\t%s\n' "$target"
    printf 'origin\t%s\n' "$origin"
    if [ -n "$archive" ]; then
      printf 'archive\t%s\n' "$archive"
    fi
  } > "$root/.portemon-runtime"
}

make_local_install() {
  local repo="$1" target="$2" key="$3" asset="$4"
  local root="$repo/tmp/runtime/install/$target/$key"
  mkdir -p -- "$(dirname -- "$root")" || fail "cannot create local install parent"
  write_layout "$root" "$target" "$key" "$asset" "$LOVE_COMMIT_VALUE"
  write_receipt "$root" "$key" "$asset" "$LOVE_COMMIT_VALUE" "$target" "local" ""
  printf '%s\n' "$root"
}

make_archive_for_target() {
  local target="$1" key="$2" asset="$3"
  local stage="$TDIR/stage-$target"
  rm -rf -- "$stage"
  mkdir -p -- "$stage" || fail "cannot create archive stage"
  write_layout "$stage" "$target" "$key" "$asset" "$LOVE_COMMIT_VALUE"
  tar -czf "$ARCHIVE_DIR/runtime-$target.tar.gz" -C "$stage" . || fail "cannot create fixture archive for $target"
}

make_all_archives() {
  local key="$1" asset="$2" target
  while IFS= read -r target; do
    make_archive_for_target "$target" "$key" "$asset"
  done <<EOF
$ALL_TARGETS_SORTED
EOF
}

write_full_pin() {
  local repo="$1" key="$2" asset="$3" release="$4"
  local target sha
  {
    printf 'schema\t1\n'
    printf 'release\t%s\n' "$release"
    printf 'input\t%s\n' "$key"
    printf 'asset\t%s\n' "$asset"
    printf 'love\t%s\n' "$LOVE_COMMIT_VALUE"
  } > "$repo/runtime/canonical.tsv"
  while IFS= read -r target; do
    sha="$(sha256_of_file "$ARCHIVE_DIR/runtime-$target.tar.gz")"
    printf 'target\t%s\t%s\n' "$target" "$sha" >> "$repo/runtime/canonical.tsv"
  done <<EOF
$ALL_TARGETS_SORTED
EOF
}

archive_sha_for() {
  sha256_of_file "$ARCHIVE_DIR/runtime-$1.tar.gz"
}

source_validator() {
  local name="$1"
  shift
  (export PATH="$STUBBIN:$ORIG_PATH" HOME="$HOME_DIR" PORTEMON_RUNTIME_CACHE="$CACHE" PORTEMON_TEST_REPO="$REPO"
   source "$REPO/scripts/runtime.sh"
   "$name" "$@") > "$TDIR/validator-out.txt" 2> "$TDIR/validator-err.txt"
  VAL_CODE=$?
  VAL_OUT="$(cat "$TDIR/validator-out.txt" 2>/dev/null)"
  VAL_ERR="$(cat "$TDIR/validator-err.txt" 2>/dev/null)"
}

expect_key_unchanged() {
  local label="$1" expected="$2"
  local now
  now="$(build_key)"
  assert_eq "$expected" "$now" "native key must not change: $label"
}
expect_key_changed() {
  local label="$1" previous="$2"
  local now
  now="$(build_key)"
  assert_ne "$previous" "$now" "native key must change: $label"
  printf '%s\n' "$now"
}

# ---------------------------------------------------------------------------
# Gate and release-assembler fixture helpers
# ---------------------------------------------------------------------------

REAL_GIT="$(PATH="$ORIG_PATH" command -v git 2>/dev/null)"

# Git operations on a fixture repository use the real git, never the
# prohibited-tool stub that run_runtime puts first on PATH.
git_fixture() {
  env PATH="$ORIG_PATH" HOME="$HOME_DIR" "$REAL_GIT" -C "$REPO" "$@"
}

init_fixture_git() {
  if [ -z "$REAL_GIT" ]; then fail "a real git is required for the gate fixtures"; fi
  rm -f -- "$STUBBIN/git"
  git_fixture init -q . || fail "cannot initialize the fixture repository"
  git_fixture config user.email "fixture@example.invalid"
  git_fixture config user.name "Runtime Fixture"
  git_fixture config commit.gpgsign false
  git_fixture add -A || fail "cannot stage the fixture repository"
  git_fixture commit -qm base || fail "cannot commit the fixture repository"
}

reset_fixture_git() {
  git_fixture reset --hard -q HEAD || fail "cannot reset the fixture repository"
  git_fixture clean -fdq || fail "cannot clean the fixture repository"
}

assert_log_contains() {
  if ! grep -qF -- "$1" "$LOG" 2>/dev/null; then
    printf '  expected tool log to contain: %s
' "$1" >&2
    printf '  tool log:
' >&2
    cat "$LOG" >&2
    fail "missing expected tool invocation"
  fi
}

assert_log_not_contains() {
  if grep -qF -- "$1" "$LOG" 2>/dev/null; then
    printf '  unexpected tool log entry: %s
' "$1" >&2
    cat "$LOG" >&2
    fail "unexpected tool invocation"
  fi
}

# A recording clang-format stub: version 20.1.8 unless
# FAKE_CLANG_FORMAT_VERSION overrides it, BAD_FORMAT content fails a
# --dry-run, and a formatting run rewrites BAD_FORMAT to GOOD_FORMAT in
# place (or to stdout for stdin input). Every invocation is logged as one
# `clang-format` line; per-input details go to `clang-format-detail`
# lines carrying the resolved style content, assumed filename, input
# path, and the exact bytes examined, single-line encoded.
write_clang_format_stub() {
  local stub="$STUBBIN/clang-format"
  mkdir -p -- "$STUBBIN"
  cat > "$stub" <<'CLANG_FORMAT_STUB_EOF'
#!/bin/sh
log=${PORTEMON_TEST_TOOL_LOG:-/dev/null}
printf 'clang-format\t%s\n' "$*" >> "$log"
for arg in "$@"; do
  if [ "$arg" = "--version" ] || [ "$arg" = "-version" ]; then
    printf 'clang-format version %s (fixture)\n' "${FAKE_CLANG_FORMAT_VERSION:-20.1.8}"
    exit 0
  fi
done
dry=0
style=""
assume=""
files=""
arg_files=""
prev=""
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry=1 ;;
    --style=file:*) style=${arg#--style=file:} ;;
    -style=file:*) style=${arg#-style=file:} ;;
    --style) [ "$prev" = "--style" ] && style="" ;;
    --assume-filename=*) assume=${arg#--assume-filename=} ;;
    --assume-filename) prev="--assume-filename"; continue ;;
    --) ;;
    -*) ;;
    *)
      if [ "$prev" = "--assume-filename" ]; then
        assume=$arg
      elif [ "$prev" = "--style" ]; then
        case "$arg" in file:*) style=${arg#file:} ;; esac
      else
        arg_files="$arg_files $arg"
      fi
      ;;
  esac
  if [ "$prev" != "--assume-filename" ] && [ "$prev" != "--style" ]; then
    prev=$arg
  else
    prev=""
  fi
done
one_line() {
  printf '%s' "$1" | tr '\n\t\r' '   '
}
resolve_style() {
  # $1 is a file path whose directory chain is searched for .clang-format.
  if [ -n "$style" ]; then
    if [ -f "$style" ]; then cat "$style"; fi
    return 0
  fi
  dir=$(dirname -- "$1")
  while [ "$dir" != "." ] && [ "$dir" != "/" ] && [ -n "$dir" ]; do
    if [ -f "$dir/.clang-format" ]; then
      cat "$dir/.clang-format"
      return 0
    fi
    dir=$(dirname -- "$dir")
  done
  if [ -f "$dir/.clang-format" ]; then cat "$dir/.clang-format"; fi
}
transform() {
  printf '%s' "$1" | sed 's/BAD_FORMAT/GOOD_FORMAT/g'
}
status=0
if [ -z "$arg_files" ] || [ "$arg_files" = " -" ]; then
  content=$(cat)
  style_content=$(resolve_style "${assume:-stdin.cpp}")
  printf 'clang-format-detail\tstyle=%s\tassume=%s\tinput=stdin\tbytes=%s\n' "$(one_line "$style_content")" "$(one_line "$assume")" "$(one_line "$content")" >> "$log"
  case "$content" in *BAD_FORMAT*) [ "$dry" -eq 1 ] && status=1 ;; esac
  if [ "$dry" -eq 0 ]; then transform "$content"; fi
else
  for file in $arg_files; do
    if [ "$file" = "-" ]; then
      content=$(cat)
      label="stdin"
    else
      content=$(cat -- "$file" 2>/dev/null)
      label=$file
    fi
    style_content=$(resolve_style "$file")
    printf 'clang-format-detail\tstyle=%s\tassume=%s\tinput=%s\tbytes=%s\n' "$(one_line "$style_content")" "$(one_line "$assume")" "$(one_line "$label")" "$(one_line "$content")" >> "$log"
    case "$content" in *BAD_FORMAT*) [ "$dry" -eq 1 ] && status=1 ;; esac
    if [ "$dry" -eq 0 ] && [ "$file" != "-" ]; then
      tmp="$file.portemon-fmt-tmp"
      transform "$content" > "$tmp" && cat "$tmp" > "$file" && rm -f -- "$tmp"
    fi
  done
fi
exit "$status"
CLANG_FORMAT_STUB_EOF
  chmod 755 "$stub" || fail "cannot install the clang-format stub"
}

# Runs the fixture runtime command with an explicit PATH (used to prove
# formatter absence); results land in RR_OUT/RR_ERR/RR_CODE like
# run_runtime.
run_runtime_with_path() {
  local path_value="$1"
  shift
  local errfile="$TDIR/stderr.txt"
  RR_OUT="$(cd "$REPO" && env PATH="$path_value" HOME="$HOME_DIR" \
    PORTEMON_RUNTIME_CACHE="$CACHE" PORTEMON_TEST_REPO="$REPO" \
    bash "$REPO/scripts/runtime.sh" "$@" 2>"$errfile")"
  RR_CODE=$?
  RR_ERR="$(cat "$errfile" 2>/dev/null)"
}

run_release() {
  local errfile="$TDIR/release-stderr.txt"
  RR_OUT="$(cd "$REPO" && env PATH="$STUBBIN:$ORIG_PATH" HOME="$HOME_DIR" \
    PORTEMON_RUNTIME_CACHE="$CACHE" PORTEMON_TEST_REPO="$REPO" \
    bash "$REPO/scripts/lib/runtime-release.sh" "$@" 2>"$errfile")"
  RR_CODE=$?
  RR_ERR="$(cat "$errfile" 2>/dev/null)"
}

assert_release_script_present() {
  if [ ! -f "$REPO_ROOT/scripts/lib/runtime-release.sh" ]; then
    fail "scripts/lib/runtime-release.sh is missing: the release assembler has not been implemented"
  fi
  assert_file "$REPO/scripts/lib/runtime-release.sh"
}

# Builds a completed source-built install root for TARGET under
# $TDIR/release-roots and prints its path.
make_release_root() {
  local target="$1" key="$2" asset="$3"
  local root="$TDIR/release-roots/$target"
  mkdir -p -- "$root" || fail "cannot create release root for $target"
  write_layout "$root" "$target" "$key" "$asset" "$LOVE_COMMIT_VALUE"
  write_receipt "$root" "$key" "$asset" "$LOVE_COMMIT_VALUE" "$target" "local" ""
  printf '%s\n' "$root"
}

# A recording podman stub: info/version probes succeed (unless
# FAKE_PODMAN_PROBE_EXIT overrides), image inspect succeeds unless
# FAKE_PODMAN_IMAGE_MISSING=1, build is a logged no-op, and run strips
# the delegation flags and execs the container command in place with
# PORTEMON_RUNTIME_IN_CONTAINER=1, simulating the container runtime.
write_podman_stub() {
  local stub="$STUBBIN/podman"
  mkdir -p -- "$STUBBIN"
  cat > "$stub" <<'PODMAN_STUB_EOF'
#!/bin/sh
log=${PORTEMON_TEST_TOOL_LOG:-/dev/null}
printf 'podman\t%s\n' "$*" >> "$log"
case "$1" in
  info|version)
    exit "${FAKE_PODMAN_PROBE_EXIT:-0}"
    ;;
  image)
    if [ "${FAKE_PODMAN_IMAGE_MISSING:-}" = "1" ]; then exit 1; fi
    exit 0
    ;;
  build)
    exit 0
    ;;
  run)
    shift
    while [ $# -gt 0 ]; do
      case "$1" in
        --rm) shift ;;
        -v|-e|-w|--user|--security-opt) shift 2 ;;
        --user=*) shift ;;
        portemon-runtime-builder:*) shift; break ;;
        *) break ;;
      esac
    done
    PORTEMON_RUNTIME_IN_CONTAINER=1 exec "$@"
    ;;
esac
exit 0
PODMAN_STUB_EOF
  chmod +x "$stub"
}

# ---------------------------------------------------------------------------
# Tests
# ---------------------------------------------------------------------------

test_key_commands_format_and_independence() {
  setup_test_env "keys"
  REPO="$TDIR/repo with spaces"
  mkdir -p -- "$REPO"
  make_fixture_repo no
  reset_log

  local key asset producer expected_producer contract_sha
  key="$(build_key)"
  assert_hex64 "$key"
  asset="$(build_asset_key)"
  assert_hex64 "$asset"
  contract_sha="$(sha256_of_file "$REPO/libs/assets/src/NativeAssetContract.lua")"
  assert_eq "$contract_sha" "$asset" "asset-key must hash the exact contract bytes"
  producer="$(build_producer_key)"
  case "$producer" in
    d*) ;;
    *) fail "producer-key must be d-prefixed, got [$producer]" ;;
  esac
  assert_hex64 "${producer#d}"
  expected_producer="$(compute_expected_producer_digest "$REPO")"
  assert_eq "$expected_producer" "$producer" "producer-key must match the sorted path/hash records, stamp excluded"

  mkdir -p -- "$TDIR/other-cwd"
  RR_CWD="$TDIR/other-cwd"
  local key2
  key2="$(build_key)"
  assert_eq "$key" "$key2" "key must resolve the repository from the script path, not the cwd"
  RR_CWD=""

  run_runtime key unexpected
  assert_eq 2 "$RR_CODE" "key with an extra argument must be invalid input"
  assert_eq "" "$RR_OUT" "failed key command must not print a digest"

  assert_log_empty "key commands must not invoke Python, CMake, a compiler, Git, or a host"
}

test_native_key_census_changes() {
  setup_test_env "census"
  make_fixture_repo no

  local key producer asset
  key="$(build_key)"; producer="$(build_producer_key)"; asset="$(build_asset_key)"
  cp -- "$REPO/libs/assets/src/NativeAssetContract.lua" "$TDIR/contract.bak"
  cp -- "$REPO/runtime/src/decoder.cpp" "$TDIR/decoder.bak"
  cp -- "$REPO/scripts/packaging/producer-roots.txt" "$TDIR/roots.bak"
  cp -- "$REPO/scripts/lib/runtime-inputs.sh" "$TDIR/runtime-inputs.bak" 2>/dev/null || true
  cp -- "$REPO/scripts/lib/runtime-build.sh" "$TDIR/runtime-build.bak" 2>/dev/null || true
  cp -- "$REPO/scripts/lib/runtime-pins.cmake" "$TDIR/runtime-pins.bak" 2>/dev/null || true
  cp -- "$REPO/runtime/canonical.tsv" "$TDIR/canonical.bak"

  printf '\n// recipe edit\n' >> "$REPO/romdump/src/fixture.lua"
  expect_key_unchanged "ordinary producer recipe edit" "$key"
  local producer2
  producer2="$(build_producer_key)"
  assert_ne "$producer" "$producer2" "recipe edit must change the producer receipt"
  producer="$producer2"

  printf '\n-- game edit\n' >> "$REPO/app/src/example.lua"
  expect_key_unchanged "ordinary game Lua edit" "$key"
  assert_eq "$producer" "$(build_producer_key)" "game Lua outside producer roots must not change the producer receipt"

  printf '\n// native test edit\n' >> "$REPO/runtime/tests/case.cpp"
  expect_key_unchanged "native test edit" "$key"

  printf '# fixture formatting\n' >> "$REPO/runtime/.clang-format"
  expect_key_unchanged "formatting policy edit" "$key"

  printf 'schema\t1\nrelease\truntime-v9\n' > "$REPO/runtime/canonical.tsv"
  expect_key_unchanged "canonical declaration edit" "$key"
  cp -- "$TDIR/canonical.bak" "$REPO/runtime/canonical.tsv"

  if [ -f "$REPO/scripts/packaging/producer-roots.txt" ]; then
    LC_ALL=C sort -r "$TDIR/roots.bak" > "$REPO/scripts/packaging/producer-roots.txt"
    expect_key_unchanged "producer root list reorder" "$key"
    assert_eq "$producer" "$(build_producer_key)" "producer root order must not change the producer receipt"
    cp -- "$TDIR/roots.bak" "$REPO/scripts/packaging/producer-roots.txt"
  fi

  printf '\n// changed stamp bytes\n' >> "$REPO/data/manifests/producer_stamp.lua"
  assert_eq "$producer" "$(build_producer_key)" "the packaged stamp must exclude itself from the producer receipt"

  printf '\n' >> "$REPO/scripts/packaging/pins.json"
  key="$(expect_key_changed "dependency pin edit" "$key")"

  printf '\n// production source edit\n' >> "$REPO/runtime/src/decoder.cpp"
  key="$(expect_key_changed "production cpp edit" "$key")"
  assert_eq "$producer" "$(build_producer_key)" "native source edits must not change the producer receipt"

  printf '\n// header edit\n' >> "$REPO/runtime/src/decoder.hpp"
  key="$(expect_key_changed "production header edit" "$key")"

  printf 'int added_fixture() { return 4; }\n' > "$REPO/runtime/src/added.cpp"
  key="$(expect_key_changed "added native source" "$key")"
  mv -- "$REPO/runtime/src/added.cpp" "$REPO/runtime/src/renamed.cpp"
  key="$(expect_key_changed "renamed native source" "$key")"
  rm -- "$REPO/runtime/src/renamed.cpp"
  key="$(expect_key_changed "deleted native source" "$key")"

  printf '\n-- contract edit\n' >> "$REPO/libs/assets/src/NativeAssetContract.lua"
  key="$(expect_key_changed "asset contract edit" "$key")"
  local asset2
  asset2="$(build_asset_key)"
  assert_ne "$asset" "$asset2" "contract edit must change the asset digest"
  asset="$asset2"
  assert_ne "$producer" "$(build_producer_key)" "contract edit is also a producer input"

  cp -- "$TDIR/contract.bak" "$REPO/libs/assets/src/NativeAssetContract.lua"
  cp -- "$TDIR/decoder.bak" "$REPO/runtime/src/decoder.cpp"

  if [ -f "$TDIR/runtime-inputs.bak" ]; then
    printf '\n# fixture comment\n' >> "$REPO/scripts/lib/runtime-inputs.sh"
    key="$(expect_key_changed "native input helper edit" "$key")"
  fi
  if [ -f "$TDIR/runtime-build.bak" ]; then
    printf '\n# fixture comment\n' >> "$REPO/scripts/lib/runtime-build.sh"
    key="$(expect_key_changed "native build helper edit" "$key")"
  fi
  if [ -f "$TDIR/runtime-pins.bak" ]; then
    printf '\n# fixture comment\n' >> "$REPO/scripts/lib/runtime-pins.cmake"
    key="$(expect_key_changed "dependency pin helper edit" "$key")"
  fi
}

test_native_key_rejects_invalid_inputs() {
  setup_test_env "invalid-inputs"
  make_fixture_repo no
  local key
  key="$(build_key)"

  ln -s decoder.cpp "$REPO/runtime/src/linked.cpp"
  run_runtime key
  if [ "$RR_CODE" -eq 0 ]; then fail "a symlinked native source must be rejected"; fi
  assert_eq "" "$RR_OUT" "rejected key computation must not print a digest"
  rm -- "$REPO/runtime/src/linked.cpp"

  mkfifo "$REPO/runtime/src/fixture-pipe"
  run_runtime key
  if [ "$RR_CODE" -eq 0 ]; then fail "a non-regular native source must be rejected"; fi
  rm -- "$REPO/runtime/src/fixture-pipe"

  printf 'int bad_name() { return 0; }\n' > "$REPO/runtime/src/bad
name.cpp"
  run_runtime key
  if [ "$RR_CODE" -eq 0 ]; then fail "a newline in a native source path must be rejected"; fi
  rm -- "$REPO/runtime/src/bad
name.cpp"

  mv -- "$REPO/runtime/CMakeLists.txt" "$TDIR/CMakeLists.bak"
  run_runtime key
  if [ "$RR_CODE" -eq 0 ]; then fail "a missing required native file must be rejected"; fi
  mv -- "$TDIR/CMakeLists.bak" "$REPO/runtime/CMakeLists.txt"

  ln -s fixture.lua "$REPO/libs/storage/src/linked.lua"
  run_runtime producer-key
  if [ "$RR_CODE" -eq 0 ]; then fail "a symlinked producer source must be rejected"; fi
  rm -- "$REPO/libs/storage/src/linked.lua"

  printf 'tab name\n' > "$(printf '%s/libs/storage/src/bad\tname.lua' "$REPO")"
  run_runtime producer-key
  if [ "$RR_CODE" -eq 0 ]; then fail "a tab in a producer path must be rejected"; fi
  rm -- "$(printf '%s/libs/storage/src/bad\tname.lua' "$REPO")"

  rm -rf -- "$REPO/libs/math/src"
  run_runtime producer-key
  if [ "$RR_CODE" -eq 0 ]; then fail "a missing producer root must be rejected"; fi
  run_runtime key
  assert_eq 0 "$RR_CODE" "a missing producer root must not affect the native key: $RR_ERR"
  assert_eq "$key" "$RR_OUT"
}

test_canonical_install_then_warm_offline_and_exec() {
  setup_test_env "canonical"
  if [ -z "$HOST_TARGET" ]; then skip_test "no runnable desktop host target on this platform"; fi
  make_fixture_repo yes
  local key asset producer archive_sha expected_root
  key="$(build_key)"; asset="$(build_asset_key)"; producer="$(build_producer_key)"
  make_all_archives "$key" "$asset"
  write_full_pin "$REPO" "$key" "$asset" "runtime-v1"
  archive_sha="$(archive_sha_for "$HOST_TARGET")"
  expected_root="$CACHE/canonical/runtime-v1/$HOST_TARGET/$archive_sha"

  export FAKE_PROBE_INPUT="$key" FAKE_PROBE_ASSET="$asset" FAKE_PROBE_LOVE="$LOVE_COMMIT_VALUE" FAKE_PROBE_TARGET="$HOST_TARGET"
  reset_log
  run_runtime ensure --target "$HOST_TARGET"
  assert_eq 0 "$RR_CODE" "first matching canonical ensure must succeed: $RR_ERR"
  assert_eq "$expected_root" "$RR_OUT" "ensure must print the canonical installation root"
  assert_file "$expected_root/.portemon-runtime"
  local expected_receipt="$TDIR/expected-receipt.txt"
  {
    printf 'schema\t1\n'; printf 'input\t%s\n' "$key"; printf 'asset\t%s\n' "$asset"
    printf 'love\t%s\n' "$LOVE_COMMIT_VALUE"; printf 'target\t%s\n' "$HOST_TARGET"
    printf 'origin\tcanonical\n'; printf 'archive\t%s\n' "$archive_sha"
  } > "$expected_receipt"
  if ! diff -u "$expected_receipt" "$expected_root/.portemon-runtime" >/dev/null; then
    fail "canonical receipt rows must be exact and ordered"
  fi
  assert_eq 1 "$(log_count 'curl')" "matching canonical ensure must fetch exactly one archive"
  assert_contains "$(cat "$LOG")" "https://github.com/portemon-nitro/portemon/releases/download/runtime-v1/runtime-$HOST_TARGET.tar.gz" "the download must use the fixed release URL derived from the pin"
  assert_eq 1 "$(log_count 'host')" "a newly installed runnable host must be probed exactly once"
  assert_eq 0 "$(log_count 'runtime_build')" "a matching canonical install must not build from source"

  # Warm hit: downloads fail, a probe would fail, prohibited tools are stubs.
  export FAKE_CURL_MODE="fail" FAKE_PROBE_EXIT="99"
  reset_log
  run_runtime ensure --target "$HOST_TARGET"
  assert_eq 0 "$RR_CODE" "warm canonical ensure must succeed offline: $RR_ERR"
  assert_eq "$expected_root" "$RR_OUT"
  assert_log_empty "warm ensure must not download, probe, or invoke Python/CMake/compilers"
  unset FAKE_CURL_MODE FAKE_PROBE_EXIT

  run_runtime needs-build --target "$HOST_TARGET"
  assert_eq 1 "$RR_CODE" "needs-build must report a usable matching canonical installation"

  # Exec preserves arguments, cwd, exit status, and independent receipts.
  mkdir -p -- "$TDIR/exec-cwd"
  local record="$TDIR/exec-record.txt"
  export PORTEMON_TEST_EXEC_RECORD="$record" PORTEMON_TEST_EXIT="37"
  export PORTEMON_RUNTIME_INPUT_DIGEST="0000000000000000000000000000000000000000000000000000000000000000"
  export PORTEMON_PRODUCER_DIGEST="d0000000000000000000000000000000000000000000000000000000000000000"
  export PORTEMON_ASSET_CONTRACT_DIGEST="0000000000000000000000000000000000000000000000000000000000000000"
  reset_log
  RR_CWD="$TDIR/exec-cwd"
  run_runtime exec --target "$HOST_TARGET" -- "argument with spaces" "--flag"
  assert_eq 37 "$RR_CODE" "exec must propagate the child exit status"
  assert_eq "" "$RR_OUT" "exec must not print a success path"
  assert_file "$record"
  assert_contains "$(cat "$record")" "$(printf 'arg\targument with spaces')" "exec must preserve arguments containing spaces"
  assert_contains "$(cat "$record")" "$(printf 'arg\t--flag')" "exec must preserve flag arguments"
  assert_contains "$(cat "$record")" "$(printf 'runtime\t%s' "$key")" "exec must export the independently computed native key, not an inherited value"
  assert_contains "$(cat "$record")" "$(printf 'producer\t%s' "$producer")" "exec must export the producer receipt"
  assert_contains "$(cat "$record")" "$(printf 'asset\t%s' "$asset")" "exec must export the contract digest"
  assert_contains "$(cat "$record")" "$(printf 'cwd\t%s' "$(cd "$TDIR/exec-cwd" && pwd)")" "exec must preserve the working directory"
  assert_eq 0 "$(log_count 'love')" "the stock host from PATH must never be attempted"
  unset PORTEMON_TEST_EXEC_RECORD PORTEMON_TEST_EXIT PORTEMON_RUNTIME_INPUT_DIGEST PORTEMON_PRODUCER_DIGEST PORTEMON_ASSET_CONTRACT_DIGEST
  RR_CWD=""
}

test_local_install_supersedes_canonical() {
  setup_test_env "local-wins"
  if [ -z "$HOST_TARGET" ]; then skip_test "no runnable desktop host target on this platform"; fi
  make_fixture_repo yes
  local key asset local_root
  key="$(build_key)"; asset="$(build_asset_key)"
  local_root="$(make_local_install "$REPO" "$HOST_TARGET" "$key" "$asset")"
  make_all_archives "$key" "$asset"
  write_full_pin "$REPO" "$key" "$asset" "runtime-v1"
  export FAKE_CURL_MODE="fail"
  reset_log
  run_runtime ensure --target "$HOST_TARGET"
  assert_eq 0 "$RR_CODE" "a valid local installation must be usable without the canonical archive: $RR_ERR"
  assert_eq "$local_root" "$RR_OUT" "a verified local installation must supersede the canonical pin"
  assert_log_empty "local-hit ensure must not download or build"
  run_runtime needs-build --target "$HOST_TARGET"
  assert_eq 1 "$RR_CODE" "needs-build must report a valid local installation"
}

test_empty_and_mismatched_pin_build_from_source() {
  setup_test_env "source-build"
  if [ -z "$HOST_TARGET" ]; then skip_test "no runnable desktop host target on this platform"; fi
  make_fixture_repo yes
  local key asset local_root
  key="$(build_key)"; asset="$(build_asset_key)"
  export FAKE_PROBE_INPUT="$key" FAKE_PROBE_ASSET="$asset" FAKE_PROBE_LOVE="$LOVE_COMMIT_VALUE" FAKE_PROBE_TARGET="$HOST_TARGET"

  run_runtime needs-build --target "$HOST_TARGET"
  assert_eq 0 "$RR_CODE" "needs-build must report a source build for the empty pin"
  assert_eq "" "$RR_OUT"

  reset_log
  run_runtime ensure --target "$HOST_TARGET"
  local_root="$REPO/tmp/runtime/install/$HOST_TARGET/$key"
  assert_eq 0 "$RR_CODE" "a cold mismatch must build from source automatically: $RR_ERR"
  assert_eq "$local_root" "$RR_OUT" "a source build must publish the unpacked local installation"
  assert_file "$local_root/.portemon-runtime"
  assert_contains "$(cat "$local_root/.portemon-runtime")" "$(printf 'origin\tlocal')" "source-built receipt must record local origin"
  assert_not_contains "$(cat "$local_root/.portemon-runtime")" "archive" "local receipt must not carry an archive row"
  assert_eq 1 "$(log_count 'runtime_build')" "cold ensure must build exactly once"
  assert_contains "$(cat "$LOG")" "$HOST_TARGET" "the builder must be asked for the requested target"
  assert_contains "$(cat "$LOG")" "$key" "the builder must be asked for the current native key"
  assert_eq 0 "$(log_count 'curl')" "a pinless source build must not fetch a keyed release archive"
  local archives_found
  archives_found="$(find "$REPO/tmp/runtime/install" -name '*.tar.gz' -o -name '*.zip' 2>/dev/null)"
  assert_eq "" "$archives_found" "local builds must never create distribution archives"

  reset_log
  run_runtime ensure --target "$HOST_TARGET"
  assert_eq 0 "$RR_CODE" "warm local ensure must succeed: $RR_ERR"
  assert_eq "$local_root" "$RR_OUT"
  assert_eq 0 "$(log_count 'runtime_build')" "warm local ensure must not rebuild"
  run_runtime needs-build --target "$HOST_TARGET"
  assert_eq 1 "$RR_CODE"

  # A mismatched (but valid) pin is an ordinary source build, not a download.
  rm -rf -- "$REPO/tmp/runtime/install"
  make_all_archives "$key" "$asset"
  write_full_pin "$REPO" "$key" "$asset" "runtime-v1"
  awk -F '\t' 'BEGIN { OFS = "\t" } $1 == "input" { $2 = "0000000000000000000000000000000000000000000000000000000000000000" } { print }' "$REPO/runtime/canonical.tsv" > "$TDIR/pin.tmp" && mv -- "$TDIR/pin.tmp" "$REPO/runtime/canonical.tsv"
  run_runtime needs-build --target "$HOST_TARGET"
  assert_eq 0 "$RR_CODE" "needs-build must report a source build for a mismatched pin"
  reset_log
  run_runtime ensure --target "$HOST_TARGET"
  assert_eq 0 "$RR_CODE" "a mismatched pin must fall back to one source build: $RR_ERR"
  assert_eq "$local_root" "$RR_OUT"
  assert_eq 1 "$(log_count 'runtime_build')"
  assert_eq 0 "$(log_count 'curl')" "a mismatched pin must not trigger a release download"

  # Canonical-only resolution refuses the mismatched pin instead of building.
  rm -rf -- "$REPO/tmp/runtime/install"
  reset_log
  export PORTEMON_RUNTIME_CANONICAL_ONLY=1
  run_runtime ensure --target "$HOST_TARGET"
  unset PORTEMON_RUNTIME_CANONICAL_ONLY
  assert_eq 2 "$RR_CODE" "canonical-only ensure must fail on a mismatched pin: $RR_ERR"
  assert_contains "$RR_ERR" "canonical pre-built runtime required" "canonical-only failure must name the requirement"
  assert_eq 0 "$(log_count 'runtime_build')" "canonical-only ensure must not source-build"
  assert_eq 0 "$(log_count 'curl')" "canonical-only ensure must not download for a mismatched pin"

  # Explicit build bypasses a matching canonical pin entirely.
  rm -rf -- "$REPO/tmp/runtime/install"
  awk -F '\t' -v want="$key" 'BEGIN { OFS = "\t" } $1 == "input" { $2 = want } { print }' "$REPO/runtime/canonical.tsv" > "$TDIR/pin.tmp" && mv -- "$TDIR/pin.tmp" "$REPO/runtime/canonical.tsv"
  export FAKE_CURL_MODE="fail"
  reset_log
  run_runtime build --target "$HOST_TARGET"
  assert_eq 0 "$RR_CODE" "explicit build must succeed from source: $RR_ERR"
  assert_eq "$local_root" "$RR_OUT"
  assert_eq 1 "$(log_count 'runtime_build')"
  assert_eq 0 "$(log_count 'curl')" "explicit build must not consult the canonical archive"
  unset FAKE_CURL_MODE
}

test_failed_build_never_publishes_and_preserves_previous() {
  setup_test_env "build-failure"
  if [ -z "$HOST_TARGET" ]; then skip_test "no runnable desktop host target on this platform"; fi
  make_fixture_repo yes
  local key asset good_root
  key="$(build_key)"; asset="$(build_asset_key)"
  good_root="$(make_local_install "$REPO" "$HOST_TARGET" "$key" "$asset")"
  cp -- "$good_root/.portemon-runtime" "$TDIR/good-receipt.bak"

  printf '\n// new native bytes\n' >> "$REPO/runtime/src/decoder.cpp"
  local key2
  key2="$(build_key)"
  export FAKE_PROBE_INPUT="$key2" FAKE_PROBE_ASSET="$asset" FAKE_PROBE_LOVE="$LOVE_COMMIT_VALUE" FAKE_PROBE_TARGET="$HOST_TARGET"

  export FAKE_BUILD_MODE="fail"
  run_runtime ensure --target "$HOST_TARGET"
  if [ "$RR_CODE" -eq 0 ]; then fail "a failed build must make ensure fail"; fi
  assert_eq "" "$RR_OUT" "a failed build must not print a success path"
  assert_no_file "$REPO/tmp/runtime/install/$HOST_TARGET/$key2/.portemon-runtime"
  assert_file "$good_root/.portemon-runtime"
  if ! diff -q "$TDIR/good-receipt.bak" "$good_root/.portemon-runtime" >/dev/null; then
    fail "a failed build must preserve the previous valid installation byte for byte"
  fi

  export FAKE_BUILD_MODE="mutate"
  run_runtime ensure --target "$HOST_TARGET"
  if [ "$RR_CODE" -eq 0 ]; then fail "inputs changed during a build must reject publication"; fi
  assert_eq "" "$RR_OUT"
  local key3
  key3="$(build_key)"
  assert_no_file "$REPO/tmp/runtime/install/$HOST_TARGET/$key2/.portemon-runtime"
  assert_no_file "$REPO/tmp/runtime/install/$HOST_TARGET/$key3/.portemon-runtime"

  export FAKE_BUILD_MODE="ok" FAKE_PROBE_INPUT="$key3"
  run_runtime ensure --target "$HOST_TARGET"
  assert_eq 0 "$RR_CODE" "ensure must recover with a clean build after a rejected one: $RR_ERR"
  assert_eq "$REPO/tmp/runtime/install/$HOST_TARGET/$key3" "$RR_OUT"
  unset FAKE_BUILD_MODE
}

test_builder_lock_released_when_holding_shell_exits() {
  setup_test_env "builder-lock-exit"
  make_fixture_repo no
  local driver="$TDIR/builder-lock-driver.sh"
  cat > "$driver" <<'DRIVER_EOF'
#!/usr/bin/env bash
# $1 is the fixture repository, $2 the builder lock directory to hold.
source "$1/scripts/runtime.sh"
out="$(_builder_lock_acquire "$2" 0 && [ -d "$2" ] && printf 'held\n' && exit 3)"
code=$?
printf 'code=%s out=%s\n' "$code" "$out"
if [ -d "$2" ]; then
  printf 'present\n'
else
  printf 'absent\n'
fi
DRIVER_EOF
  chmod 755 "$driver" || fail "cannot mark the builder lock driver executable"
  local lockdir="$REPO/tmp/runtime/builder-lock-fixture.lock"
  local out=""
  out="$(env PATH="$STUBBIN:$ORIG_PATH" HOME="$HOME_DIR" PORTEMON_RUNTIME_CACHE="$CACHE" PORTEMON_TEST_REPO="$REPO" bash "$driver" "$REPO" "$lockdir" 2>"$TDIR/builder-lock.err")" || true
  assert_contains "$out" "code=3"
  assert_contains "$out" "held"
  assert_contains "$out" "absent"
  assert_no_file "$lockdir"
}

test_canonical_corrupt_archive_rejected_then_build_recovers() {
  setup_test_env "canonical-corrupt"
  if [ -z "$HOST_TARGET" ]; then skip_test "no runnable desktop host target on this platform"; fi
  make_fixture_repo yes
  local key asset archive_sha canonical_root
  key="$(build_key)"; asset="$(build_asset_key)"
  make_all_archives "$key" "$asset"
  write_full_pin "$REPO" "$key" "$asset" "runtime-v1"
  archive_sha="$(archive_sha_for "$HOST_TARGET")"
  canonical_root="$CACHE/canonical/runtime-v1/$HOST_TARGET/$archive_sha"
  export FAKE_PROBE_INPUT="$key" FAKE_PROBE_ASSET="$asset" FAKE_PROBE_LOVE="$LOVE_COMMIT_VALUE" FAKE_PROBE_TARGET="$HOST_TARGET"

  printf 'corrupt bytes' >> "$ARCHIVE_DIR/runtime-$HOST_TARGET.tar.gz"
  reset_log
  run_runtime ensure --target "$HOST_TARGET"
  if [ "$RR_CODE" -eq 0 ]; then fail "a checksum-mismatching canonical archive must be rejected"; fi
  assert_eq "" "$RR_OUT" "a rejected canonical archive must not print an installation path"
  assert_contains "$RR_ERR" "build --target" "a matching canonical failure must name the explicit source-build recovery"
  assert_no_file "$canonical_root/.portemon-runtime"
  assert_eq 0 "$(log_count 'runtime_build')" "a canonical integrity failure must not silently fall through to an expensive source build"

  # needs-build still classifies a matching pin as usable declaration-wise;
  # the failure above is an operation failure, not a mismatch.
  run_runtime needs-build --target "$HOST_TARGET"
  assert_eq 1 "$RR_CODE" "needs-build must not treat a matching pin as a mismatch after a corrupt download"

  export FAKE_BUILD_MODE="ok"
  run_runtime build --target "$HOST_TARGET"
  assert_eq 0 "$RR_CODE" "the explicit recovery build must succeed: $RR_ERR"
  assert_eq "$REPO/tmp/runtime/install/$HOST_TARGET/$key" "$RR_OUT"
  reset_log
  export FAKE_CURL_MODE="fail"
  run_runtime ensure --target "$HOST_TARGET"
  assert_eq 0 "$RR_CODE" "ensure must reuse the recovered local installation offline: $RR_ERR"
  assert_eq "$REPO/tmp/runtime/install/$HOST_TARGET/$key" "$RR_OUT"
  assert_log_empty "recovered local ensure must not download or rebuild"
  unset FAKE_CURL_MODE FAKE_BUILD_MODE
}

test_canonical_pin_validation() {
  setup_test_env "pin-validation"
  make_fixture_repo yes
  local key asset
  key="$(build_key)"; asset="$(build_asset_key)"
  make_all_archives "$key" "$asset"

  local pin="$TDIR/pin.tsv"
  printf 'schema\t1\nrelease\tnone\n' > "$pin"
  source_validator runtime_validate_pin "$pin"
  assert_eq 0 "$VAL_CODE" "the empty bootstrap pin must validate"
  assert_eq "" "$VAL_OUT" "pin validation must not print output"
  assert_eq "" "$VAL_ERR" "pin validation success must not write to stderr"

  write_full_pin "$REPO" "$key" "$asset" "runtime-v1"
  cp -- "$REPO/runtime/canonical.tsv" "$pin"
  source_validator runtime_validate_pin "$pin"
  assert_eq 0 "$VAL_CODE" "a complete nine-target pin must validate"
  assert_eq "" "$VAL_ERR" "a valid full pin must validate without stderr noise"

  local variant="$TDIR/pin-variant.tsv"
  pin_variant_must_fail() {
    source_validator runtime_validate_pin "$variant"
    if [ "$VAL_CODE" -eq 0 ]; then fail "malformed pin must be rejected: $1"; fi
    assert_eq "" "$VAL_OUT" "rejected pin validation must not print output: $1"
  }

  awk -F '\t' '$2 != "android-x86_64"' "$pin" > "$variant"; pin_variant_must_fail "missing target row"
  { cat "$pin"; printf 'target\tlinux-x86_64\t%s\n' "$asset"; } > "$variant"; pin_variant_must_fail "duplicate target row"
  { cat "$pin"; printf 'extra\trow\n'; } > "$variant"; pin_variant_must_fail "extra row"
  { cat "$pin"; printf '\n'; } > "$variant"; pin_variant_must_fail "blank line"
  { printf '# comment\n'; cat "$pin"; } > "$variant"; pin_variant_must_fail "comment line"
  awk -F '\t' 'BEGIN { OFS = "\t" } $1 == "schema" { $2 = "2" } { print }' "$pin" > "$variant"; pin_variant_must_fail "wrong schema"
  awk -F '\t' 'BEGIN { OFS = "\t" } $1 == "release" { $2 = "runtime-v01" } { print }' "$pin" > "$variant"; pin_variant_must_fail "leading-zero release number"
  awk -F '\t' 'BEGIN { OFS = "\t" } $1 == "release" { $2 = "runtime-v0" } { print }' "$pin" > "$variant"; pin_variant_must_fail "zero release number"
  awk -F '\t' 'BEGIN { OFS = "\t" } $1 == "release" { $2 = "latest" } { print }' "$pin" > "$variant"; pin_variant_must_fail "non-versioned release"
  awk -F '\t' 'BEGIN { OFS = "\t" } $1 == "input" { $2 = "ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789" } { print }' "$pin" > "$variant"; pin_variant_must_fail "uppercase input digest"
  awk -F '\t' 'BEGIN { OFS = "\t" } $1 == "input" { $2 = "abcd" } { print }' "$pin" > "$variant"; pin_variant_must_fail "short input digest"
  awk -F '\t' '$1 != "asset"' "$pin" > "$variant"; pin_variant_must_fail "missing asset row"
  awk -F '\t' 'BEGIN { OFS = "\t" } $1 == "target" && $2 == "linux-x86_64" { $4 = "extra" } { print }' "$pin" > "$variant"; pin_variant_must_fail "extra target field"
  awk -F '\t' 'BEGIN { OFS = "\t" } $1 == "target" && $2 == "linux-x86_64" { $2 = "plan9-x86_64" } { print }' "$pin" > "$variant"; pin_variant_must_fail "unknown target"
  awk -F '\t' 'BEGIN { OFS = "\t" } $1 == "love" { $2 = ".." } { print }' "$pin" > "$variant"; pin_variant_must_fail "malformed love row"
  awk '{ printf "%s\r\n", $0 }' "$pin" > "$variant"; pin_variant_must_fail "CRLF line endings"
  tr '\t' ' ' < "$pin" > "$variant"; pin_variant_must_fail "spaces instead of tabs"

  # A malformed pin fails closed even with a valid local installation.
  local host_t="${HOST_TARGET:-linux-x86_64}"
  make_local_install "$REPO" "$host_t" "$key" "$asset" >/dev/null
  awk -F '\t' 'BEGIN { OFS = "\t" } $1 == "schema" { $2 = "2" } { print }' "$pin" > "$REPO/runtime/canonical.tsv"
  run_runtime ensure --target "$host_t"
  if [ "$RR_CODE" -eq 0 ]; then fail "ensure must reject a malformed pin even when a local installation looks valid"; fi
  assert_eq "" "$RR_OUT"
  run_runtime needs-build --target "$host_t"
  assert_eq 2 "$RR_CODE" "needs-build must report a malformed pin as invalid usage/configuration"

  # Editing only the pin declaration never changes the native key.
  printf 'schema\t1\nrelease\tnone\n' > "$REPO/runtime/canonical.tsv"
  assert_eq "$key" "$(build_key)" "a pin-only edit must leave the native key unchanged"
}

test_layout_and_install_validation() {
  setup_test_env "layout-validation"
  make_fixture_repo yes
  local key asset
  key="$(build_key)"; asset="$(build_asset_key)"
  local root="$TDIR/layout-root"

  local target
  while IFS= read -r target; do
    rm -rf -- "$root"; mkdir -p -- "$root"
    write_layout "$root" "$target" "$key" "$asset" "$LOVE_COMMIT_VALUE"
    source_validator runtime_validate_layout "$root" "$target"
    assert_eq 0 "$VAL_CODE" "a complete $target layout must validate: $VAL_ERR"
  done <<EOF
$ALL_TARGETS_SORTED
EOF

  rm -rf -- "$root"; mkdir -p -- "$root"
  write_layout "$root" "linux-x86_64" "$key" "$asset" "$LOVE_COMMIT_VALUE"
  rm -- "$root/lib/liblove.so"
  source_validator runtime_validate_layout "$root" "linux-x86_64"
  if [ "$VAL_CODE" -eq 0 ]; then fail "a layout missing lib/liblove.so must be rejected"; fi

  rm -rf -- "$root"; mkdir -p -- "$root"
  write_layout "$root" "linux-x86_64" "$key" "$asset" "$LOVE_COMMIT_VALUE"
  rm -- "$root/bin/love"; ln -s /etc/hosts "$root/bin/love"
  source_validator runtime_validate_layout "$root" "linux-x86_64"
  if [ "$VAL_CODE" -eq 0 ]; then fail "a symlinked linux host entry must be rejected"; fi

  rm -rf -- "$root"; mkdir -p -- "$root"
  write_layout "$root" "macos-universal" "$key" "$asset" "$LOVE_COMMIT_VALUE"
  rm -- "$root/love.app/Contents/Frameworks/Test.framework/Versions/Current"
  ln -s ../../../../outside "$root/love.app/Contents/Frameworks/Test.framework/Versions/Current"
  source_validator runtime_validate_layout "$root" "macos-universal"
  if [ "$VAL_CODE" -eq 0 ]; then fail "a framework symlink escaping the bundle must be rejected"; fi

  rm -rf -- "$root"; mkdir -p -- "$root"
  write_layout "$root" "android-arm64-v8a" "$key" "$asset" "$LOVE_COMMIT_VALUE"
  rm -- "$root/lib/arm64-v8a/libportemon_runtime.a"
  source_validator runtime_validate_layout "$root" "android-arm64-v8a"
  if [ "$VAL_CODE" -eq 0 ]; then fail "a layout missing the ABI archive must be rejected"; fi

  # Receipt validation: valid local and canonical installs print only the
  # engine commit; every identity mismatch is rejected silently.
  rm -rf -- "$root"; mkdir -p -- "$root"
  write_layout "$root" "linux-x86_64" "$key" "$asset" "$LOVE_COMMIT_VALUE"
  local archive_sha
  archive_sha="$(awk 'BEGIN { for (i = 0; i < 64; i++) printf "a" }')"
  write_receipt "$root" "$key" "$asset" "$LOVE_COMMIT_VALUE" "linux-x86_64" "local" ""
  source_validator runtime_validate_install "$root" "linux-x86_64" "$key" "$asset" "local"
  assert_eq 0 "$VAL_CODE" "a valid local receipt must validate: $VAL_ERR"
  assert_eq "$LOVE_COMMIT_VALUE" "$VAL_OUT" "install validation must print only the engine commit"

  source_validator runtime_validate_install "$root" "linux-x86_64" "$key" "$asset" "local" "$archive_sha"
  if [ "$VAL_CODE" -eq 0 ]; then fail "a local receipt must forbid an archive row"; fi
  source_validator runtime_validate_install "$root" "linux-x86_64" "0000000000000000000000000000000000000000000000000000000000000000" "$asset" "local"
  if [ "$VAL_CODE" -eq 0 ]; then fail "a receipt with the wrong native key must be rejected"; fi
  source_validator runtime_validate_install "$root" "windows-x86_64" "$key" "$asset" "local"
  if [ "$VAL_CODE" -eq 0 ]; then fail "a receipt for another target must be rejected"; fi
  source_validator runtime_validate_install "$root" "linux-x86_64" "$key" "$asset" "canonical"
  if [ "$VAL_CODE" -eq 0 ]; then fail "a canonical receipt without an archive hash must be rejected"; fi

  write_receipt "$root" "$key" "$asset" "$LOVE_COMMIT_VALUE" "linux-x86_64" "canonical" "$archive_sha"
  source_validator runtime_validate_install "$root" "linux-x86_64" "$key" "$asset" "canonical" "$archive_sha"
  assert_eq 0 "$VAL_CODE" "a valid canonical receipt must validate: $VAL_ERR"
  assert_eq "$LOVE_COMMIT_VALUE" "$VAL_OUT"
  source_validator runtime_validate_install "$root" "linux-x86_64" "$key" "$asset" "canonical" "0000000000000000000000000000000000000000000000000000000000000000"
  if [ "$VAL_CODE" -eq 0 ]; then fail "a canonical receipt with the wrong archive hash must be rejected"; fi

  printf 'extra\trow\n' >> "$root/.portemon-runtime"
  source_validator runtime_validate_install "$root" "linux-x86_64" "$key" "$asset" "canonical" "$archive_sha"
  if [ "$VAL_CODE" -eq 0 ]; then fail "a receipt with an extra row must be rejected"; fi

  if [ -z "$HOST_TARGET" ]; then skip_test "probe validation needs a runnable host on this platform"; fi
  rm -rf -- "$root"; mkdir -p -- "$root"
  if [ "$HOST_TARGET" = "linux-x86_64" ]; then
    write_layout "$root" "linux-x86_64" "$key" "$asset" "$LOVE_COMMIT_VALUE"
    export FAKE_PROBE_INPUT="$key" FAKE_PROBE_ASSET="$asset" FAKE_PROBE_LOVE="$LOVE_COMMIT_VALUE" FAKE_PROBE_TARGET="linux-x86_64"
    source_validator runtime_probe "$root" "linux-x86_64" "$key" "$asset" "$LOVE_COMMIT_VALUE"
    assert_eq 0 "$VAL_CODE" "a host reporting the exact identity must pass the probe: $VAL_ERR"
    source_validator runtime_probe "$root" "linux-x86_64" "0000000000000000000000000000000000000000000000000000000000000000" "$asset" "$LOVE_COMMIT_VALUE"
    if [ "$VAL_CODE" -eq 0 ]; then fail "a probe with the wrong input digest must be rejected"; fi
    export FAKE_PROBE_EXIT="5"
    source_validator runtime_probe "$root" "linux-x86_64" "$key" "$asset" "$LOVE_COMMIT_VALUE"
    if [ "$VAL_CODE" -eq 0 ]; then fail "a probe whose host fails must be rejected"; fi
    unset FAKE_PROBE_EXIT
    export FAKE_PROBE_NO_OUTPUT="1"
    source_validator runtime_probe "$root" "linux-x86_64" "$key" "$asset" "$LOVE_COMMIT_VALUE"
    if [ "$VAL_CODE" -eq 0 ]; then fail "a probe with no output must be rejected"; fi
    unset FAKE_PROBE_NO_OUTPUT
  fi
}

test_canonical_unsafe_and_incomplete_archives() {
  setup_test_env "unsafe-archives"
  if [ -z "$HOST_TARGET" ]; then skip_test "no runnable desktop host target on this platform"; fi
  make_fixture_repo yes
  local key asset
  key="$(build_key)"; asset="$(build_asset_key)"
  export FAKE_PROBE_INPUT="$key" FAKE_PROBE_ASSET="$asset" FAKE_PROBE_LOVE="$LOVE_COMMIT_VALUE" FAKE_PROBE_TARGET="$HOST_TARGET"

  # Incomplete linux layout (only meaningful where the host tar is linux;
  # on other hosts use the host target archive generically).
  make_all_archives "$key" "$asset"
  local stage="$TDIR/stage-incomplete"
  mkdir -p -- "$stage"
  if [ "$HOST_TARGET" = "linux-x86_64" ]; then
    write_layout "$stage" "linux-x86_64" "$key" "$asset" "$LOVE_COMMIT_VALUE"
    rm -- "$stage/lib/liblove.so"
  else
    write_layout "$stage" "$HOST_TARGET" "$key" "$asset" "$LOVE_COMMIT_VALUE"
    rm -rf -- "$stage/lib"
  fi
  tar -czf "$ARCHIVE_DIR/runtime-$HOST_TARGET.tar.gz" -C "$stage" . || fail "cannot create incomplete archive"
  write_full_pin "$REPO" "$key" "$asset" "runtime-v1"
  local sha
  sha="$(archive_sha_for "$HOST_TARGET")"
  run_runtime ensure --target "$HOST_TARGET"
  if [ "$RR_CODE" -eq 0 ]; then fail "an incomplete layout archive must be rejected"; fi
  assert_eq "" "$RR_OUT"
  assert_no_file "$CACHE/canonical/runtime-v1/$HOST_TARGET/$sha/.portemon-runtime"

  # Escaping symlink inside the archive.
  make_all_archives "$key" "$asset"
  stage="$TDIR/stage-escaping"
  mkdir -p -- "$stage"
  write_layout "$stage" "$HOST_TARGET" "$key" "$asset" "$LOVE_COMMIT_VALUE"
  mkdir -p -- "$stage/evil-lib"
  ln -s ../../outside-target "$stage/evil-lib/link"
  tar -czf "$ARCHIVE_DIR/runtime-$HOST_TARGET.tar.gz" -C "$stage" . || fail "cannot create escaping archive"
  write_full_pin "$REPO" "$key" "$asset" "runtime-v1"
  sha="$(archive_sha_for "$HOST_TARGET")"
  run_runtime ensure --target "$HOST_TARGET"
  if [ "$RR_CODE" -eq 0 ]; then fail "an archive with an escaping symlink must be rejected"; fi
  assert_no_file "$CACHE/canonical/runtime-v1/$HOST_TARGET/$sha/.portemon-runtime"
  assert_no_file "$CACHE/canonical/runtime-v1/$HOST_TARGET/$sha/evil-lib/link"

  # Parent-escaping member name, where the local tar supports transforms.
  stage="$TDIR/stage-traversal"
  mkdir -p -- "$stage"
  write_layout "$stage" "$HOST_TARGET" "$key" "$asset" "$LOVE_COMMIT_VALUE"
  if tar -czf "$ARCHIVE_DIR/runtime-$HOST_TARGET.tar.gz" --transform 's|^\./|../|' -C "$stage" . 2>/dev/null; then
    write_full_pin "$REPO" "$key" "$asset" "runtime-v1"
    sha="$(archive_sha_for "$HOST_TARGET")"
    run_runtime ensure --target "$HOST_TARGET"
    if [ "$RR_CODE" -eq 0 ]; then fail "an archive with parent-escaping members must be rejected"; fi
    assert_no_file "$CACHE/canonical/runtime-v1/$HOST_TARGET/$sha/.portemon-runtime"
    assert_no_file "$TDIR/escape"
  fi
}

test_tar_member_validation_parses_any_column_layout() {
  setup_test_env "tar-formats"
  make_fixture_repo no
  local stage="$TDIR/tar-stage" list_file="$TDIR/tar-members.txt" tv_file="$TDIR/tar-tv.txt"
  mkdir -p -- "$stage/sub" || fail "cannot create the tar validation stage"
  tar_must_pass() {
    printf '%s\n' "$1" > "$list_file"
    printf '%s\n' "$2" > "$tv_file"
    source_validator runtime_validate_tar_members "$list_file" "$tv_file" "$stage"
    assert_eq 0 "$VAL_CODE" "contained archive entry must pass: $3 ($VAL_ERR)"
  }
  tar_must_fail() {
    printf '%s\n' "$1" > "$list_file"
    printf '%s\n' "$2" > "$tv_file"
    source_validator runtime_validate_tar_members "$list_file" "$tv_file" "$stage"
    if [ "$VAL_CODE" -eq 0 ]; then fail "unsafe archive entry must be rejected: $3"; fi
  }
  # GNU layout: owner/group share one column.
  tar_must_pass "./sub/link" 'lrwxrwxrwx gabriel/gabriel 0 2026-12-23 23:48 ./sub/link -> file.txt' "contained GNU symlink"
  tar_must_pass "./sub/hard" 'hrw-r--r-- gabriel/gabriel 0 2026-12-23 23:48 ./sub/hard -> ./sub/file.txt' "contained GNU hard link"
  tar_must_pass "./sub/file.txt" '-rw-r--r-- gabriel/gabriel 1 2026-12-23 23:48 ./sub/file.txt' "GNU regular file"
  # BSD layout: link count and owner/group are separate columns.
  tar_must_pass "./sub/link" 'lrwxrwxrwx  1 gabriel  staff  0 Jan  1 00:00 ./sub/link -> file.txt' "contained BSD symlink"
  tar_must_pass "./sub/hard" 'hrw-r--r--  1 gabriel  staff  0 Jan  1 00:00 ./sub/hard -> ./sub/file.txt' "contained BSD hard link"
  tar_must_pass "./sub/file.txt" '-rw-r--r--  1 gabriel  staff  1 Jan  1 00:00 ./sub/file.txt' "BSD regular file"
  tar_must_fail "./sub/link" 'lrwxrwxrwx gabriel/gabriel 0 2026-12-23 23:48 ./sub/link -> ../../outside' "escaping GNU symlink"
  tar_must_fail "./sub/link" 'lrwxrwxrwx  1 gabriel  staff  0 Jan  1 00:00 ./sub/link -> ../../outside' "escaping BSD symlink"
  tar_must_fail "./sub/link" 'lrwxrwxrwx  1 gabriel  staff  0 Jan  1 00:00 ./sub/link -> /etc/passwd' "absolute BSD symlink"
  tar_must_fail "./sub/hard" 'hrw-r--r--  1 gabriel  staff  0 Jan  1 00:00 ./sub/hard -> ../outside' "escaping BSD hard link"
  tar_must_fail "./sub/fifo" 'prw-r--r--  1 gabriel  staff  0 Jan  1 00:00 ./sub/fifo' "BSD special file"
}

test_canonical_concurrent_install_one_download() {
  setup_test_env "canonical-race"
  if [ -z "$HOST_TARGET" ]; then skip_test "no runnable desktop host target on this platform"; fi
  make_fixture_repo yes
  local key asset expected_root
  key="$(build_key)"; asset="$(build_asset_key)"
  make_all_archives "$key" "$asset"
  write_full_pin "$REPO" "$key" "$asset" "runtime-v1"
  expected_root="$CACHE/canonical/runtime-v1/$HOST_TARGET/$(archive_sha_for "$HOST_TARGET")"
  export FAKE_PROBE_INPUT="$key" FAKE_PROBE_ASSET="$asset" FAKE_PROBE_LOVE="$LOVE_COMMIT_VALUE" FAKE_PROBE_TARGET="$HOST_TARGET"
  export PORTEMON_TEST_CURL_SLEEP="1"
  reset_log
  (
    cd "$REPO" && env PATH="$STUBBIN:$ORIG_PATH" HOME="$HOME_DIR" PORTEMON_RUNTIME_CACHE="$CACHE" \
      PORTEMON_TEST_REPO="$REPO" bash "$REPO/scripts/runtime.sh" ensure --target "$HOST_TARGET" \
      > "$TDIR/race-1.out" 2> "$TDIR/race-1.err"
  ) &
  local pid1=$!
  (
    cd "$REPO" && env PATH="$STUBBIN:$ORIG_PATH" HOME="$HOME_DIR" PORTEMON_RUNTIME_CACHE="$CACHE" \
      PORTEMON_TEST_REPO="$REPO" bash "$REPO/scripts/runtime.sh" ensure --target "$HOST_TARGET" \
      > "$TDIR/race-2.out" 2> "$TDIR/race-2.err"
  ) &
  local pid2=$!
  local code1=0 code2=0
  wait "$pid1" || code1=$?
  wait "$pid2" || code2=$?
  unset PORTEMON_TEST_CURL_SLEEP
  assert_eq 0 "$code1" "the first racing ensure must succeed: $(cat "$TDIR/race-1.err")"
  assert_eq 0 "$code2" "the second racing ensure must succeed: $(cat "$TDIR/race-2.err")"
  assert_eq "$expected_root" "$(cat "$TDIR/race-1.out")" "both racers must receive the same installation root"
  assert_eq "$expected_root" "$(cat "$TDIR/race-2.out")" "both racers must receive the same installation root"
  assert_eq 1 "$(log_count 'curl')" "racing installers must download exactly once"
  assert_eq 1 "$(log_count 'host')" "racing installers must probe exactly once"
}

test_mobile_and_macos_canonical_without_execution() {
  setup_test_env "foreign-targets"
  make_fixture_repo yes
  local key asset
  key="$(build_key)"; asset="$(build_asset_key)"
  make_all_archives "$key" "$asset"
  write_full_pin "$REPO" "$key" "$asset" "runtime-v1"
  export FAKE_PROBE_INPUT="$key" FAKE_PROBE_ASSET="$asset" FAKE_PROBE_LOVE="$LOVE_COMMIT_VALUE"

  reset_log
  run_runtime ensure --target "android-arm64-v8a"
  assert_eq 0 "$RR_CODE" "a canonical mobile layout must install on a foreign host: $RR_ERR"
  assert_eq "$CACHE/canonical/runtime-v1/android-arm64-v8a/$(archive_sha_for android-arm64-v8a)" "$RR_OUT"
  assert_file "$RR_OUT/lib/arm64-v8a/libportemon_runtime.a"
  assert_eq 0 "$(log_count 'host')" "a foreign static target must not be executed"

  export FAKE_CURL_MODE="fail"
  reset_log
  run_runtime ensure --target "android-arm64-v8a"
  assert_eq 0 "$RR_CODE" "warm mobile ensure must succeed offline: $RR_ERR"
  assert_log_empty "warm mobile ensure must not download again"
  unset FAKE_CURL_MODE

  run_runtime needs-build --target "android-arm64-v8a"
  assert_eq 1 "$RR_CODE" "a matching mobile pin must be reported usable without downloading"

  # The macOS bundle installs by layout validation on a non-macOS host and
  # keeps its contained framework links; on macOS it is runnable and probed.
  reset_log
  export FAKE_PROBE_TARGET="macos-universal"
  run_runtime ensure --target "macos-universal"
  assert_eq 0 "$RR_CODE" "a canonical macOS layout must install: $RR_ERR"
  assert_file "$RR_OUT/love.app/Contents/MacOS/love"
  assert_file "$RR_OUT/lib/libportemon_runtime.a"
  if [ "$HOST_TARGET" = "macos-universal" ]; then
    assert_eq 1 "$(log_count 'host')" "a native macOS host must be probed once"
  else
    assert_eq 0 "$(log_count 'host')" "a foreign macOS bundle must not be executed"
    if [ ! -L "$RR_OUT/love.app/Contents/Frameworks/Test.framework/Versions/Current" ]; then
      fail "contained framework symlinks must be preserved, not flattened"
    fi
    assert_eq "A" "$(readlink "$RR_OUT/love.app/Contents/Frameworks/Test.framework/Versions/Current")" "framework symlink targets must be preserved"
  fi

  run_runtime exec --target "android-arm64-v8a" -- app/
  assert_eq 2 "$RR_CODE" "a static mobile target must never be launched"
  assert_eq "" "$RR_OUT"
  run_runtime exec --target "ios-arm64" -- app/
  assert_eq 2 "$RR_CODE" "a static iOS target must never be launched"
}

test_cli_invalid_inputs() {
  setup_test_env "cli"
  make_fixture_repo yes
  local host_t="${HOST_TARGET:-linux-x86_64}"

  run_runtime frobnicate
  assert_eq 2 "$RR_CODE" "an unknown command must be invalid input"; assert_eq "" "$RR_OUT"
  run_runtime ensure --target bogus-target
  assert_eq 2 "$RR_CODE" "an unknown ensure target must be invalid input"; assert_eq "" "$RR_OUT"
  run_runtime ensure --bogus
  assert_eq 2 "$RR_CODE" "an unknown ensure option must be invalid input"; assert_eq "" "$RR_OUT"
  run_runtime ensure --target "$host_t" extra
  assert_eq 2 "$RR_CODE" "a positional ensure argument must be invalid input"; assert_eq "" "$RR_OUT"
  run_runtime build
  assert_eq 2 "$RR_CODE" "build without a target must be invalid input"; assert_eq "" "$RR_OUT"
  run_runtime build --target bogus-target
  assert_eq 2 "$RR_CODE" "an unknown build target must be invalid input"; assert_eq "" "$RR_OUT"
  run_runtime needs-build --target bogus-target
  assert_eq 2 "$RR_CODE" "an unknown needs-build target must be invalid input"; assert_eq "" "$RR_OUT"
  run_runtime exec --target "$host_t" "app/"
  assert_eq 2 "$RR_CODE" "exec without the -- separator must be invalid input"; assert_eq "" "$RR_OUT"
  run_runtime exec
  assert_eq 2 "$RR_CODE" "exec without arguments must be invalid input"; assert_eq "" "$RR_OUT"
  run_runtime exec --target bogus-target -- "app/"
  assert_eq 2 "$RR_CODE" "exec with an unknown target must be invalid input"; assert_eq "" "$RR_OUT"
  run_runtime test --bogus
  assert_eq 2 "$RR_CODE" "an unknown test option must be invalid input"; assert_eq "" "$RR_OUT"
  run_runtime check unexpected-positional
  assert_eq 2 "$RR_CODE" "check with a positional argument must be invalid input"; assert_eq "" "$RR_OUT"
}

test_launcher_entrypoints() {
  setup_test_env "launcher"
  if [ -z "$HOST_TARGET" ]; then skip_test "no runnable desktop host target on this platform"; fi
  make_fixture_repo yes
  local key asset
  key="$(build_key)"; asset="$(build_asset_key)"
  make_local_install "$REPO" "$HOST_TARGET" "$key" "$asset" >/dev/null
  export FAKE_PROBE_INPUT="$key" FAKE_PROBE_ASSET="$asset" FAKE_PROBE_LOVE="$LOVE_COMMIT_VALUE" FAKE_PROBE_TARGET="$HOST_TARGET"

  # The POSIX launcher reaches the runtime command without Python.
  local record="$TDIR/launcher-record.txt"
  export PORTEMON_TEST_EXEC_RECORD="$record" PORTEMON_TEST_EXIT="23"
  reset_log
  local out code=0
  out="$(env PATH="$STUBBIN:$ORIG_PATH" HOME="$HOME_DIR" PORTEMON_RUNTIME_CACHE="$CACHE" PORTEMON_TEST_REPO="$REPO" bash "$REPO/scripts/lib/love.sh" "app/" "--dev" "argument with spaces" 2>"$TDIR/launcher.err")" || code=$?
  assert_eq 23 "$code" "the launcher must propagate the host exit status: $(cat "$TDIR/launcher.err")"
  assert_file "$record"
  assert_contains "$(cat "$record")" "$(printf 'arg\targument with spaces')" "the launcher must preserve argument boundaries"
  assert_eq 0 "$(log_count 'python3')" "the launcher path must not require Python"
  assert_eq 0 "$(log_count 'love')" "the stock host must not be attempted through the launcher"
  unset PORTEMON_TEST_EXEC_RECORD PORTEMON_TEST_EXIT

  # The fake-host seam still bypasses resolution entirely.
  local fake="$TDIR/fake-love.sh" fake_record="$TDIR/fake-record.txt"
  cat > "$fake" <<'FAKE_EOF'
#!/bin/sh
printf 'fake\t%s\n' "$*" >> "${PORTEMON_TEST_FAKE_RECORD:?}"
exit 7
FAKE_EOF
  chmod 755 "$fake"
  export PORTEMON_FAKE_LOVE="$fake" PORTEMON_TEST_FAKE_RECORD="$fake_record"
  reset_log
  code=0
  env PATH="$STUBBIN:$ORIG_PATH" HOME="$HOME_DIR" PORTEMON_RUNTIME_CACHE="$CACHE" bash "$REPO/scripts/lib/love.sh" "app/" "second arg" || code=$?
  assert_eq 7 "$code" "the fake seam must propagate its exit status"
  assert_contains "$(cat "$fake_record")" "app/ second arg" "the fake seam must receive unchanged arguments"
  assert_log_empty "the fake seam must not resolve a runtime"
  unset PORTEMON_FAKE_LOVE PORTEMON_TEST_FAKE_RECORD

  # run.sh reaches the same wrapper with the development flag.
  copy_required "scripts/run.sh"
  copy_required "scripts/lib/dev.sh"
  mkdir -p -- "$REPO/scripts/lib" "$REPO/app"
  printf 'return {}\n' > "$REPO/app/main.lua"
  record="$TDIR/run-record.txt"
  export PORTEMON_TEST_EXEC_RECORD="$record" PORTEMON_TEST_EXIT="0"
  code=0
  out="$(cd "$REPO" && env PATH="$STUBBIN:$ORIG_PATH" HOME="$HOME_DIR" PORTEMON_RUNTIME_CACHE="$CACHE" PORTEMON_TEST_REPO="$REPO" bash "$REPO/scripts/run.sh" 2>"$TDIR/run.err")" || code=$?
  assert_eq 0 "$code" "run.sh must launch through the verified runtime: $(cat "$TDIR/run.err")"
  assert_file "$record"
  assert_contains "$(cat "$record")" "$(printf 'arg\tapp/')" "run.sh must launch the app through the wrapper"
  assert_contains "$(cat "$record")" "$(printf 'arg\t--dev')" "run.sh must keep the development flag"
  unset PORTEMON_TEST_EXEC_RECORD PORTEMON_TEST_EXIT
}

test_source_archive_without_git_and_timestamps() {
  setup_test_env "source-archive"
  make_fixture_repo no
  local key producer
  key="$(build_key)"; producer="$(build_producer_key)"

  local archive="$TDIR/source.tar.gz" extracted="$TDIR/extracted with spaces/repo"
  mkdir -p -- "$(dirname -- "$extracted")"
  tar -czf "$archive" -C "$TDIR" "repo" || fail "cannot archive the fixture source"
  tar -xzf "$archive" -C "$TDIR" || fail "cannot extract the fixture source"
  mv -- "$TDIR/repo" "$extracted"
  REPO="$extracted"
  find "$REPO" -exec touch {} + 2>/dev/null || true
  reset_log
  assert_eq "$key" "$(build_key)" "a source archive without Git must produce the same native key"
  assert_eq "$producer" "$(build_producer_key)" "a source archive without Git must produce the same producer receipt"
  assert_log_empty "source-archive key computation must not invoke Git or other prohibited tools"
}

test_changes_classifies_local_and_committed_gates() {
  setup_test_env "gate-changes"
  make_fixture_repo no
  init_fixture_git
  local key
  key="$(build_key)"
  # No SHA digest, Python, CMake, compiler, or host may run to classify.
  make_prohibited_stub "$STUBBIN/sha256sum" sha256sum
  make_prohibited_stub "$STUBBIN/shasum" shasum

  expect_changes() {
    local expected="$1" label="$2"
    shift 2
    reset_log
    run_runtime changes "$@"
    assert_eq "$expected" "$RR_CODE" "changes classification: $label ($RR_ERR)"
    assert_eq "" "$RR_OUT" "changes must not print to stdout: $label"
    assert_log_empty "changes must not invoke native tooling or hash inputs: $label"
  }

  expect_changes 1 "clean tree with no diff"

  printf '\n-- lua edit\n' >> "$REPO/app/src/example.lua"
  expect_changes 1 "unstaged Lua-only edit"
  git_fixture add app/src/example.lua
  expect_changes 1 "staged Lua-only edit"
  reset_fixture_git

  printf '\n// native edit\n' >> "$REPO/runtime/src/decoder.cpp"
  expect_changes 0 "unstaged native source edit"
  git_fixture add runtime/src/decoder.cpp
  expect_changes 0 "staged native source edit"
  reset_fixture_git

  printf 'int untracked_fixture() { return 5; }\n' > "$REPO/runtime/src/untracked.cpp"
  expect_changes 0 "untracked native source"
  git_fixture clean -fdq -- runtime/src/untracked.cpp

  printf 'return {}\n' > "$REPO/app/src/untracked.lua"
  expect_changes 1 "untracked Lua file"
  git_fixture clean -fdq -- app/src/untracked.lua

  printf '// native test\n' >> "$REPO/runtime/tests/case.cpp"
  expect_changes 0 "native test edit selects the gate"
  reset_fixture_git

  printf '# fixture\n' > "$REPO/scripts/lint.sh"
  expect_changes 0 "gate tooling file selects the gate"
  git_fixture clean -fdq -- scripts/lint.sh

  printf 'schema\t1\nrelease\truntime-v1\n' > "$REPO/runtime/canonical.tsv"
  expect_changes 1 "canonical declaration alone is a promotion, not a native change"
  reset_fixture_git

  printf '\n-- recipe edit\n' >> "$REPO/romdump/src/fixture.lua"
  expect_changes 1 "ordinary producer recipe edit"
  reset_fixture_git

  git_fixture rm -q runtime/src/decoder.hpp
  expect_changes 0 "staged native deletion"
  reset_fixture_git

  git_fixture mv runtime/src/decoder.hpp runtime/src/renamed.hpp
  expect_changes 0 "staged native rename"
  reset_fixture_git

  expect_changes 2 "unknown changes option" --bogus
  expect_changes 2 "unknown base revision" --base does-not-exist-ref

  # A repository error is status 2, never a silent "no changes".
  mv -- "$REPO/.git" "$TDIR/git-dir.bak"
  reset_log
  run_runtime changes
  assert_eq 2 "$RR_CODE" "changes outside a Git repository must be an error: $RR_ERR"
  assert_eq "" "$RR_OUT"
  mv -- "$TDIR/git-dir.bak" "$REPO/.git"

  # Committed diffs are visible on a clean tree through --base.
  printf '\n// committed native edit\n' >> "$REPO/runtime/src/decoder.cpp"
  git_fixture add runtime/src/decoder.cpp
  git_fixture commit -qm native-edit
  expect_changes 0 "committed native diff on a clean tree" --base HEAD~1
  expect_changes 1 "empty committed diff" --base HEAD
  expect_changes 1 "clean tree without --base after a commit"

  printf '\n-- committed lua edit\n' >> "$REPO/app/src/example.lua"
  git_fixture add app/src/example.lua
  git_fixture commit -qm lua-edit
  expect_changes 1 "committed Lua-only diff" --base HEAD~1
  expect_changes 0 "range reaching the native commit" --base HEAD~2

  printf '\n// committed native test edit\n' >> "$REPO/runtime/tests/case.cpp"
  git_fixture add runtime/tests/case.cpp
  git_fixture commit -qm native-test-edit
  expect_changes 0 "committed native test diff" --base HEAD~1

  local key_before_pin=""
  key_before_pin="$(PATH="$ORIG_PATH" bash "$REPO/scripts/runtime.sh" key 2>/dev/null)"
  printf 'schema\t1\nrelease\truntime-v1\n' > "$REPO/runtime/canonical.tsv"
  git_fixture add runtime/canonical.tsv
  git_fixture commit -qm pin-only-edit
  expect_changes 1 "committed pin-only diff" --base HEAD~1
  assert_eq "$key_before_pin" "$(PATH="$ORIG_PATH" bash "$REPO/scripts/runtime.sh" key 2>/dev/null)" "a pin-only commit must not change the native key"
}

test_format_changed_staged_and_worktree_views() {
  setup_test_env "gate-format"
  make_fixture_repo no
  init_fixture_git
  write_clang_format_stub

  # Staged bad bytes cannot hide behind a repaired worktree file: check
  # mode still fails, the index is untouched, and the checked bytes are
  # the staged ones.
  printf 'BAD_FORMAT staged bytes\n' > "$REPO/runtime/src/decoder.cpp"
  git_fixture add runtime/src/decoder.cpp
  printf 'GOOD_FORMAT worktree repair\n' > "$REPO/runtime/src/decoder.cpp"
  reset_log
  run_runtime format-changed --check
  if [ "$RR_CODE" -eq 0 ]; then fail "format-changed --check must fail on staged bad formatting behind a repaired worktree"; fi
  assert_log_contains "BAD_FORMAT staged bytes"
  assert_eq "BAD_FORMAT staged bytes" "$(git_fixture show :runtime/src/decoder.cpp)"
  assert_eq "GOOD_FORMAT worktree repair" "$(cat "$REPO/runtime/src/decoder.cpp")"
  assert_eq 0 "$(log_count 'cmake')" "format-changed must not configure CMake"
  assert_eq 0 "$(log_count 'clang-tidy')" "format-changed must not run clang-tidy"
  assert_eq 0 "$(log_count 'python3')" "format-changed must not invoke Python"

  git_fixture add runtime/src/decoder.cpp
  reset_log
  run_runtime format-changed --check
  assert_eq 0 "$RR_CODE" "format-changed --check must pass once the repair is staged: $RR_ERR"
  assert_log_contains "GOOD_FORMAT worktree repair"
  reset_fixture_git

  # Ordinary formatting repairs the worktree in place but still checks
  # the index and never stages the repair.
  printf 'BAD_FORMAT same bytes\n' > "$REPO/runtime/src/decoder.cpp"
  git_fixture add runtime/src/decoder.cpp
  reset_log
  run_runtime format-changed
  if [ "$RR_CODE" -eq 0 ]; then fail "plain format-changed must still fail when the staged bytes are badly formatted"; fi
  assert_eq "GOOD_FORMAT same bytes" "$(cat "$REPO/runtime/src/decoder.cpp")"
  assert_eq "BAD_FORMAT same bytes" "$(git_fixture show :runtime/src/decoder.cpp)"
  reset_fixture_git

  # The staged view is checked with the staged .clang-format and the
  # worktree view with the worktree .clang-format.
  printf 'STAGED_STYLE\n' > "$REPO/runtime/.clang-format"
  printf 'STAGED_A bytes\n' > "$REPO/runtime/src/decoder.cpp"
  git_fixture add runtime/.clang-format runtime/src/decoder.cpp
  printf 'WORKTREE_STYLE\n' > "$REPO/runtime/.clang-format"
  printf 'WORKTREE_B bytes\n' > "$REPO/runtime/src/nested/inner.cpp"
  reset_log
  run_runtime format-changed --check
  assert_eq 0 "$RR_CODE" "format-changed --check must pass with well-formed bytes in both views: $RR_ERR"
  if ! grep -F "STAGED_STYLE" "$LOG" | grep -qF "STAGED_A bytes"; then
    fail "the staged bytes must be checked with the staged style"
  fi
  if ! grep -F "WORKTREE_STYLE" "$LOG" | grep -qF "WORKTREE_B bytes"; then
    fail "the worktree bytes must be checked with the worktree style"
  fi
  reset_fixture_git

  # A .clang-format change in a view checks every owned file in that view.
  printf 'NEW_POLICY\n' > "$REPO/runtime/.clang-format"
  reset_log
  run_runtime format-changed --check
  assert_eq 0 "$RR_CODE" "a style-only change must check cleanly: $RR_ERR"
  assert_log_contains "runtime/src/decoder.cpp"
  assert_log_contains "runtime/src/decoder.hpp"
  assert_log_contains "runtime/src/nested/inner.cpp"
  assert_log_contains "runtime/tests/case.cpp"
  assert_log_contains "runtime/digest_config.h"
  reset_fixture_git

  # A renamed destination is checked; a deletion alone is classified
  # relevant but is never a formatting candidate.
  git_fixture mv runtime/src/decoder.hpp runtime/src/renamed.hpp
  printf 'BAD_FORMAT renamed bytes\n' > "$REPO/runtime/src/renamed.hpp"
  reset_log
  run_runtime format-changed --check
  if [ "$RR_CODE" -eq 0 ]; then fail "a renamed badly formatted destination must fail the check"; fi
  assert_log_contains "renamed.hpp"
  assert_log_contains "BAD_FORMAT renamed bytes"
  reset_fixture_git

  rm -- "$REPO/runtime/src/decoder.hpp"
  printf '\n-- lua edit\n' >> "$REPO/app/src/example.lua"
  reset_log
  run_runtime format-changed --check
  assert_eq 0 "$RR_CODE" "a deletion-only native change needs no formatter: $RR_ERR"
  reset_fixture_git

  # Untracked sources are candidates in both modes.
  printf 'BAD_FORMAT untracked bytes\n' > "$REPO/runtime/tests/new-case.cpp"
  reset_log
  run_runtime format-changed --check
  if [ "$RR_CODE" -eq 0 ]; then fail "an untracked badly formatted source must fail the check"; fi
  assert_log_contains "BAD_FORMAT untracked bytes"
  reset_log
  run_runtime format-changed
  assert_eq 0 "$RR_CODE" "plain format-changed must repair an untracked source: $RR_ERR"
  assert_eq "GOOD_FORMAT untracked bytes" "$(cat "$REPO/runtime/tests/new-case.cpp")"
  reset_fixture_git

  # No candidates need no formatter, however wrong the installed one is.
  printf '\n-- lua edit\n' >> "$REPO/app/src/example.lua"
  export FAKE_CLANG_FORMAT_VERSION="18.0.0"
  reset_log
  run_runtime format-changed --check
  assert_eq 0 "$RR_CODE" "no formatting candidates must not require the formatter: $RR_ERR"
  unset FAKE_CLANG_FORMAT_VERSION
  reset_fixture_git

  # A wrong formatter version fails when candidates exist.
  printf 'BAD_FORMAT candidate bytes\n' > "$REPO/runtime/src/decoder.cpp"
  export FAKE_CLANG_FORMAT_VERSION="18.0.0"
  reset_log
  run_runtime format-changed --check
  if [ "$RR_CODE" -eq 0 ]; then fail "a wrong clang-format version must fail when candidates require checks"; fi
  unset FAKE_CLANG_FORMAT_VERSION
  reset_fixture_git

  # A missing formatter fails only with candidates, under a PATH with no
  # clang-format at all.
  local minbin="$TDIR/minbin" candidate_dir current_path_item
  mkdir -p -- "$minbin"
  local IFS_old="$IFS"
  IFS=:
  for current_path_item in /usr/bin /bin; do
    local entry
    for entry in "$current_path_item"/*; do
      case "$(basename -- "$entry")" in
        clang-format*|clang-tidy*) ;;
        *) ln -s -- "$entry" "$minbin/" 2>/dev/null || true ;;
      esac
    done
  done
  IFS="$IFS_old"
  if [ -e "$minbin/clang-format" ]; then fail "the minimal PATH must not contain clang-format"; fi
  printf 'BAD_FORMAT candidate bytes\n' > "$REPO/runtime/src/decoder.cpp"
  run_runtime_with_path "$minbin" format-changed --check
  if [ "$RR_CODE" -eq 0 ]; then fail "a missing clang-format must fail when candidates require checks"; fi
  reset_fixture_git
  run_runtime_with_path "$minbin" format-changed --check
  assert_eq 0 "$RR_CODE" "a missing clang-format must not fail with no candidates: $RR_ERR"

  run_runtime format-changed --bogus
  assert_eq 2 "$RR_CODE" "an unknown format-changed option must be invalid input"
}

test_format_all_checks_every_owned_file() {
  setup_test_env "gate-format-all"
  make_fixture_repo no
  init_fixture_git
  write_clang_format_stub

  reset_log
  run_runtime format-all --check
  assert_eq 0 "$RR_CODE" "format-all --check must pass on a clean formatted tree: $RR_ERR"
  assert_log_contains "runtime/src/decoder.cpp"
  assert_log_contains "runtime/src/decoder.hpp"
  assert_log_contains "runtime/src/nested/inner.cpp"
  assert_log_contains "runtime/tests/case.cpp"
  assert_log_contains "runtime/digest_config.h"
  assert_eq 0 "$(log_count 'cmake')" "format-all must not configure CMake"
  assert_eq 0 "$(log_count 'clang-tidy')" "format-all must not run clang-tidy"

  # Committed bad bytes are found even with a completely clean tree, so
  # format-all cannot be a changed-files-only scan.
  printf 'BAD_FORMAT committed bytes\n' > "$REPO/runtime/src/nested/inner.cpp"
  git_fixture add runtime/src/nested/inner.cpp
  git_fixture commit -qm bad-bytes
  reset_log
  run_runtime format-all --check
  if [ "$RR_CODE" -eq 0 ]; then fail "format-all --check must fail on committed badly formatted bytes"; fi
  assert_log_contains "BAD_FORMAT committed bytes"
  assert_log_contains "runtime/src/nested/inner.cpp"
  run_runtime format-changed --check
  assert_eq 0 "$RR_CODE" "format-changed on a clean tree has no candidates: $RR_ERR"

  run_runtime format-all
  assert_eq 2 "$RR_CODE" "format-all without --check must be invalid input"
  run_runtime format-all --bogus
  assert_eq 2 "$RR_CODE" "an unknown format-all option must be invalid input"
}

test_lint_wiring_skips_native_tools_for_lua_only_changes() {
  setup_test_env "lint-wiring"
  make_fixture_repo no
  copy_required "scripts/lint.sh"
  copy_required "scripts/lib/dev.sh"
  copy_required "scripts/lib/scope.sh"
  copy_required "scripts/lib/check-repository.sh"
  copy_required "scripts/lib/check-invariants.sh"
  local native_log="$TDIR/native-spies.log" lint_log="$TDIR/lint-tools.log"
  : > "$native_log"; : > "$lint_log"
  cat > "$REPO/scripts/lib/repo-setup.sh" <<'REPO_SETUP_STUB_EOF'
#!/usr/bin/env bash
printf 'repo-setup\t%s\n' "$*" >> "${PORTEMON_TEST_LINT_LOG:-/dev/null}"
REPO_SETUP_STUB_EOF
  cat > "$REPO/scripts/lib/scope.sh" <<'SCOPE_STUB_EOF'
#!/usr/bin/env bash
printf 'scope\t%s\n' "$*" >> "${PORTEMON_TEST_LINT_LOG:-/dev/null}"
printf '%s\n' "app/src/example.lua"
SCOPE_STUB_EOF
  cat > "$REPO/scripts/lib/check-repository.sh" <<'CHECK_STUB_EOF'
#!/usr/bin/env bash
printf 'check-repository\t%s\n' "$*" >> "${PORTEMON_TEST_LINT_LOG:-/dev/null}"
CHECK_STUB_EOF
  cat > "$REPO/scripts/lib/check-invariants.sh" <<'CHECK_STUB_EOF'
#!/usr/bin/env bash
printf 'check-invariants\t%s\n' "$*" >> "${PORTEMON_TEST_LINT_LOG:-/dev/null}"
CHECK_STUB_EOF
  cat > "$REPO/scripts/lib/check-contract-versions.sh" <<'CHECK_STUB_EOF'
#!/usr/bin/env bash
printf 'check-contract-versions\t%s\n' "$*" >> "${PORTEMON_TEST_LINT_LOG:-/dev/null}"
CHECK_STUB_EOF
  chmod 755 "$REPO/scripts/lib/repo-setup.sh" "$REPO/scripts/lib/scope.sh" \
    "$REPO/scripts/lib/check-repository.sh" "$REPO/scripts/lib/check-invariants.sh" \
    "$REPO/scripts/lib/check-contract-versions.sh" \
    || fail "cannot mark the lint seam stubs executable"
  local tool
  for tool in stylua lua-language-server; do
    cat > "$STUBBIN/$tool" <<TOOL_STUB_EOF
#!/bin/sh
printf '$tool\\t%s\\n' "\$*" >> "\${PORTEMON_TEST_LINT_LOG:-/dev/null}"
exit 0
TOOL_STUB_EOF
    chmod 755 "$STUBBIN/$tool" || fail "cannot mark the $tool stub executable"
  done
  write_clang_format_stub
  init_fixture_git
  LL_OUT=""; LL_ERR=""; LL_CODE=0
  run_lint_check() {
    local errfile="$TDIR/lint-stderr.txt"
    LL_OUT="$(cd "$REPO" && env PATH="$STUBBIN:$ORIG_PATH" HOME="$HOME_DIR" \
      PORTEMON_RUNTIME_CACHE="$CACHE" PORTEMON_TEST_REPO="$REPO" \
      PORTEMON_RUNTIME_CONTAINER=off \
      PORTEMON_TEST_TOOL_LOG="$native_log" PORTEMON_TEST_LINT_LOG="$lint_log" \
      bash "$REPO/scripts/lint.sh" --check 2>"$errfile")"
    LL_CODE=$?
    LL_ERR="$(cat "$errfile" 2>/dev/null)"
  }
  printf '\n-- lua edit\n' >> "$REPO/app/src/example.lua"
  : > "$native_log"; : > "$lint_log"
  run_lint_check
  assert_eq 0 "$LL_CODE" "lint must pass for a Lua-only change: $LL_ERR"
  assert_contains "$(cat "$lint_log")" "stylua"
  assert_contains "$(cat "$lint_log")" "lua-language-server"
  assert_contains "$(cat "$lint_log")" "scope"
  assert_eq "" "$(cat "$native_log")" "lint must not invoke native tools for a Lua-only change"
  reset_fixture_git
  printf '\n// native edit\n' >> "$REPO/runtime/src/decoder.cpp"
  : > "$native_log"; : > "$lint_log"
  run_lint_check
  assert_eq 0 "$LL_CODE" "lint must pass with a formatted native change: $LL_ERR"
  assert_contains "$(cat "$lint_log")" "stylua"
  assert_contains "$(cat "$native_log")" "clang-format"
  reset_fixture_git
}

test_release_archive_and_pin_round_trip() {
  setup_test_env "release-round-trip"
  make_fixture_repo yes
  assert_release_script_present
  local key asset
  key="$(build_key)"; asset="$(build_asset_key)"
  local flat="$TDIR/release-pairs"
  mkdir -p -- "$flat"

  local target root outdir
  while IFS= read -r target; do
    root="$(make_release_root "$target" "$key" "$asset")"
    outdir="$TDIR/release-out/$target"
    reset_log
    run_release archive --target "$target" --root "$root" --output "$outdir"
    assert_eq 0 "$RR_CODE" "release archive for $target must succeed: $RR_ERR"
    assert_file "$outdir/runtime-$target.tar.gz"
    assert_file "$outdir/runtime-$target.tsv"
    local expected_meta="$TDIR/expected-$target.tsv"
    {
      printf 'schema\t1\n'
      printf 'input\t%s\n' "$key"
      printf 'asset\t%s\n' "$asset"
      printf 'love\t%s\n' "$LOVE_COMMIT_VALUE"
      printf 'target\t%s\t%s\n' "$target" "$(sha256_of_file "$outdir/runtime-$target.tar.gz")"
    } > "$expected_meta"
    if ! diff -u "$expected_meta" "$outdir/runtime-$target.tsv" >/dev/null; then
      fail "release metadata for $target must be the exact schema/input/asset/love/target rows"
    fi
    cp -- "$outdir/runtime-$target.tar.gz" "$outdir/runtime-$target.tsv" "$flat/"
  done <<EOF
$ALL_TARGETS_SORTED
EOF

  # The archive payload carries no install receipt and no test, source,
  # ROM, or game bytes; executable bits survive extraction.
  local members
  members="$(tar -tzf "$flat/runtime-$HOST_TARGET.tar.gz" 2>/dev/null)"
  if [ -z "$HOST_TARGET" ]; then members="$(tar -tzf "$flat/runtime-linux-x86_64.tar.gz")"; fi
  case "$members" in
    *".portemon-runtime"*) fail "a release archive must not contain the install receipt" ;;
  esac
  case "$members" in
    *"new-case"*|*"case.cpp"*|*".nds"*|*"game.love"*) fail "a release archive must not contain test, ROM, or game payload" ;;
  esac
  local extract_dir="$TDIR/extract-linux"
  mkdir -p -- "$extract_dir"
  tar -xzf "$flat/runtime-linux-x86_64.tar.gz" -C "$extract_dir" || fail "the linux release archive must extract"
  if [ ! -x "$extract_dir/bin/love" ]; then fail "the linux release archive must preserve the host executable bit"; fi
  local mac_extract="$TDIR/extract-macos"
  mkdir -p -- "$mac_extract"
  tar -xzf "$flat/runtime-macos-universal.tar.gz" -C "$mac_extract" || fail "the macos release archive must extract"
  if [ ! -L "$mac_extract/love.app/Contents/Frameworks/Test.framework/Versions/Current" ]; then
    fail "the macos release archive must preserve contained framework symlinks"
  fi

  local pin_file="$TDIR/canonical.tsv"
  run_release pin --version 1 --input "$flat" --output "$pin_file"
  assert_eq 0 "$RR_CODE" "release pin assembly must succeed for a complete set: $RR_ERR"
  assert_file "$pin_file"
  source_validator runtime_validate_pin "$pin_file"
  assert_eq 0 "$VAL_CODE" "the assembled pin must validate through the runtime parser: $VAL_ERR"
  local expected_pin="$TDIR/expected-pin.tsv"
  {
    printf 'schema\t1\n'
    printf 'release\truntime-v1\n'
    printf 'input\t%s\n' "$key"
    printf 'asset\t%s\n' "$asset"
    printf 'love\t%s\n' "$LOVE_COMMIT_VALUE"
  } > "$expected_pin"
  local pin_target
  while IFS= read -r pin_target; do
    printf 'target\t%s\t%s\n' "$pin_target" "$(sha256_of_file "$flat/runtime-$pin_target.tar.gz")" >> "$expected_pin"
  done <<EOF
$ALL_TARGETS_SORTED
EOF
  if ! diff -u "$expected_pin" "$pin_file" >/dev/null; then
    fail "the assembled pin must be the exact canonical declaration with sorted targets"
  fi

  # The assembled pin and archives install through the ordinary resolver,
  # and proposing the pin never changes the native key.
  cp -- "$flat"/runtime-*.tar.gz "$ARCHIVE_DIR/"
  cp -- "$pin_file" "$REPO/runtime/canonical.tsv"
  assert_eq "$key" "$(build_key)" "a pin-only promotion must leave the native key unchanged"
  if [ -n "$HOST_TARGET" ]; then
    export FAKE_PROBE_INPUT="$key" FAKE_PROBE_ASSET="$asset" FAKE_PROBE_LOVE="$LOVE_COMMIT_VALUE" FAKE_PROBE_TARGET="$HOST_TARGET"
    reset_log
    run_runtime ensure --target "$HOST_TARGET"
    assert_eq 0 "$RR_CODE" "the assembled canonical set must install through ensure: $RR_ERR"
    assert_eq 0 "$(log_count 'runtime_build')" "the assembled canonical set must not trigger a source build"
    unset FAKE_PROBE_INPUT FAKE_PROBE_ASSET FAKE_PROBE_LOVE FAKE_PROBE_TARGET
  fi
}

test_release_archive_and_pin_fail_closed() {
  setup_test_env "release-fail-closed"
  make_fixture_repo yes
  assert_release_script_present
  local key asset
  key="$(build_key)"; asset="$(build_asset_key)"
  local flat="$TDIR/release-pairs"
  mkdir -p -- "$flat"
  local target root outdir
  while IFS= read -r target; do
    root="$(make_release_root "$target" "$key" "$asset")"
    outdir="$TDIR/release-out/$target"
    run_release archive --target "$target" --root "$root" --output "$outdir"
    assert_eq 0 "$RR_CODE" "release archive for $target must succeed: $RR_ERR"
    cp -- "$outdir/runtime-$target.tar.gz" "$outdir/runtime-$target.tsv" "$flat/"
  done <<EOF
$ALL_TARGETS_SORTED
EOF

  pin_must_fail() {
    local label="$1"
    local pin_out="$TDIR/rejected-pin.tsv"
    rm -f -- "$pin_out"
    run_release pin --version 1 --input "$flat" --output "$pin_out"
    if [ "$RR_CODE" -eq 0 ]; then fail "pin assembly must reject: $label"; fi
    assert_no_file "$pin_out"
  }

  archive_must_fail() {
    local label="$1" bad_root="$2" bad_target="$3"
    local bad_out="$TDIR/release-bad-out"
    rm -rf -- "$bad_out"
    mkdir -p -- "$bad_out"
    run_release archive --target "$bad_target" --root "$bad_root" --output "$bad_out"
    if [ "$RR_CODE" -eq 0 ]; then fail "release archive must reject: $label"; fi
    assert_no_file "$bad_out/runtime-$bad_target.tar.gz"
    assert_no_file "$bad_out/runtime-$bad_target.tsv"
  }

  # Archive-side rejections.
  local wrong_key_root="$TDIR/release-roots/wrong-key"
  mkdir -p -- "$wrong_key_root"
  write_layout "$wrong_key_root" "linux-x86_64" "0000000000000000000000000000000000000000000000000000000000000000" "$asset" "$LOVE_COMMIT_VALUE"
  write_receipt "$wrong_key_root" "0000000000000000000000000000000000000000000000000000000000000000" "$asset" "$LOVE_COMMIT_VALUE" "linux-x86_64" "local" ""
  archive_must_fail "a receipt for another native key" "$wrong_key_root" "linux-x86_64"

  local incomplete_root="$TDIR/release-roots/incomplete"
  mkdir -p -- "$incomplete_root"
  write_layout "$incomplete_root" "linux-x86_64" "$key" "$asset" "$LOVE_COMMIT_VALUE"
  rm -- "$incomplete_root/lib/liblove.so"
  write_receipt "$incomplete_root" "$key" "$asset" "$LOVE_COMMIT_VALUE" "linux-x86_64" "local" ""
  archive_must_fail "an incomplete layout" "$incomplete_root" "linux-x86_64"

  local escaping_root="$TDIR/release-roots/escaping"
  mkdir -p -- "$escaping_root"
  write_layout "$escaping_root" "linux-x86_64" "$key" "$asset" "$LOVE_COMMIT_VALUE"
  ln -s ../../outside "$escaping_root/escape-link"
  write_receipt "$escaping_root" "$key" "$asset" "$LOVE_COMMIT_VALUE" "linux-x86_64" "local" ""
  archive_must_fail "an escaping symlink" "$escaping_root" "linux-x86_64"

  # Archive output is fresh-only: a second run into the same directory
  # must fail without replacing the first archive bytes.
  local first_sha
  first_sha="$(sha256_of_file "$flat/runtime-linux-x86_64.tar.gz")"
  run_release archive --target linux-x86_64 --root "$(make_release_root linux-x86_64 "$key" "$asset")" --output "$flat"
  if [ "$RR_CODE" -eq 0 ]; then fail "release archive must refuse a non-fresh output directory"; fi
  assert_eq "$first_sha" "$(sha256_of_file "$flat/runtime-linux-x86_64.tar.gz")"

  # Pin-side rejections on mutated copies of the valid flat set.
  local saved="$TDIR/release-pairs-valid"
  cp -R -- "$flat" "$saved"

  rm -- "$flat/runtime-android-x86_64.tar.gz" "$flat/runtime-android-x86_64.tsv"
  pin_must_fail "a missing target pair"
  rm -rf -- "$flat"; cp -R -- "$saved" "$flat"

  printf 'extra\n' > "$flat/unexpected.txt"
  pin_must_fail "an extra file in the flat set"
  rm -- "$flat/unexpected.txt"

  cp -- "$flat/runtime-linux-x86_64.tar.gz" "$flat/runtime-linux-x86_64-copy.tar.gz"
  cp -- "$flat/runtime-linux-x86_64.tsv" "$flat/runtime-linux-x86_64-copy.tsv"
  pin_must_fail "a duplicate target pair"
  rm -f -- "$flat/runtime-linux-x86_64-copy.tar.gz" "$flat/runtime-linux-x86_64-copy.tsv"

  printf 'corrupt' >> "$flat/runtime-linux-x86_64.tar.gz"
  pin_must_fail "an archive whose bytes do not match its metadata hash"
  rm -rf -- "$flat"; cp -R -- "$saved" "$flat"

  awk -F '\t' 'BEGIN { OFS = "\t" } $1 == "input" { $2 = "0000000000000000000000000000000000000000000000000000000000000000" } { print }' "$saved/runtime-windows-x86_64.tsv" > "$flat/runtime-windows-x86_64.tsv"
  pin_must_fail "a mixed source identity across targets"
  rm -rf -- "$flat"; cp -R -- "$saved" "$flat"

  awk -F '\t' '$1 != "love"' "$saved/runtime-ios-arm64.tsv" > "$flat/runtime-ios-arm64.tsv"
  pin_must_fail "a metadata file missing its love row"
  rm -rf -- "$flat"; cp -R -- "$saved" "$flat"

  awk -F '\t' 'BEGIN { OFS = "\t" } $1 == "asset" { $2 = "1111111111111111111111111111111111111111111111111111111111111111" } { print }' "$saved/runtime-macos-universal.tsv" > "$flat/runtime-macos-universal.tsv"
  pin_must_fail "a mixed asset-contract identity across targets"
  rm -rf -- "$flat"; cp -R -- "$saved" "$flat"

  local bad_pin_out="$TDIR/rejected-pin.tsv"
  local bad_version
  for bad_version in 0 01 abc ""; do
    rm -f -- "$bad_pin_out"
    if [ -n "$bad_version" ]; then
      run_release pin --version "$bad_version" --input "$flat" --output "$bad_pin_out"
    else
      run_release pin --input "$flat" --output "$bad_pin_out"
    fi
    if [ "$RR_CODE" -eq 0 ]; then fail "pin assembly must reject version [$bad_version]"; fi
    assert_no_file "$bad_pin_out"
  done

  run_release archive --target bogus-target --root "$saved" --output "$TDIR/release-bad-out"
  assert_eq 2 "$RR_CODE" "an unknown archive target must be invalid input"
  run_release frobnicate
  assert_eq 2 "$RR_CODE" "an unknown release command must be invalid input"

  # No rejected assembly may have touched the checked-in declaration.
  assert_eq "$(printf 'schema\t1\nrelease\tnone\n')" "$(cat "$REPO/runtime/canonical.tsv")"
}

test_container_delegation() {
  setup_test_env "container-delegation"
  make_fixture_repo no
  write_clang_format_stub
  write_podman_stub
  init_fixture_git
  printf 'BAD_FORMAT container bytes\n' > "$REPO/runtime/src/decoder.cpp"

  # Forced on: format-changed delegates through the engine; the inner
  # run formats via the clang-format stub and fails the bad candidate.
  export PORTEMON_RUNTIME_CONTAINER=on
  reset_log
  run_runtime format-changed --check
  if [ "$RR_CODE" -eq 0 ]; then fail "a badly formatted candidate must fail through the container delegate"; fi
  assert_log_contains "podman"
  assert_log_contains "format-changed"
  assert_log_contains "BAD_FORMAT container bytes"
  unset PORTEMON_RUNTIME_CONTAINER

  # A missing image is built before the delegated run.
  export FAKE_PODMAN_IMAGE_MISSING=1
  export PORTEMON_RUNTIME_CONTAINER=on
  reset_log
  run_runtime format-changed --check
  if [ "$RR_CODE" -eq 0 ]; then fail "a badly formatted candidate must fail after building the image"; fi
  assert_log_contains "build"
  assert_log_contains "run"
  unset FAKE_PODMAN_IMAGE_MISSING PORTEMON_RUNTIME_CONTAINER

  # Forced on with an unusable explicit engine refuses before delegating.
  export PORTEMON_RUNTIME_CONTAINER=on
  export PORTEMON_RUNTIME_CONTAINER_ENGINE=/nonexistent/podman
  reset_log
  run_runtime format-changed --check
  if [ "$RR_CODE" -eq 0 ]; then fail "a missing explicit engine must fail the container-required command"; fi
  case "$RR_ERR" in
    *"no usable container engine"*) ;;
    *) fail "missing-engine failure must name the container requirement: $RR_ERR" ;;
  esac
  unset PORTEMON_RUNTIME_CONTAINER PORTEMON_RUNTIME_CONTAINER_ENGINE

  # Forced off uses the host path: no engine invocation at all.
  export PORTEMON_RUNTIME_CONTAINER=off
  reset_log
  run_runtime format-changed --check
  if [ "$RR_CODE" -eq 0 ]; then fail "a badly formatted candidate must fail on the host path"; fi
  assert_log_contains "BAD_FORMAT container bytes"
  if grep -q "podman" "$LOG"; then fail "host mode must not invoke the container engine"; fi
  unset PORTEMON_RUNTIME_CONTAINER

  # Already-in-container uses the host path regardless of mode.
  export PORTEMON_RUNTIME_CONTAINER=on
  export PORTEMON_RUNTIME_IN_CONTAINER=1
  reset_log
  run_runtime format-changed --check
  if [ "$RR_CODE" -eq 0 ]; then fail "a badly formatted candidate must fail inside the container"; fi
  if grep -q "podman" "$LOG"; then fail "in-container runs must not delegate again"; fi
  unset PORTEMON_RUNTIME_CONTAINER PORTEMON_RUNTIME_IN_CONTAINER

  # A source build delegates through the container and publishes once,
  # printing exactly the installation root.
  setup_test_env "container-build"
  if [ -z "$HOST_TARGET" ]; then skip_test "no runnable desktop host target on this platform"; fi
  make_fixture_repo yes
  write_podman_stub
  local key asset local_root
  key="$(build_key)"; asset="$(build_asset_key)"
  export FAKE_PROBE_INPUT="$key" FAKE_PROBE_ASSET="$asset" FAKE_PROBE_LOVE="$LOVE_COMMIT_VALUE" FAKE_PROBE_TARGET="$HOST_TARGET"
  export PORTEMON_RUNTIME_CONTAINER=on
  reset_log
  run_runtime build --target "$HOST_TARGET"
  local_root="$REPO/tmp/runtime/install/$HOST_TARGET/$key"
  assert_eq 0 "$RR_CODE" "a delegated source build must publish the installation: $RR_ERR"
  assert_eq "$local_root" "$RR_OUT" "a delegated build prints exactly the installation root"
  assert_file "$local_root/.portemon-runtime"
  assert_log_contains "podman"
  assert_log_contains "build --target"
  assert_eq 1 "$(log_count 'runtime_build')" "the inner builder must run exactly once"
  unset PORTEMON_RUNTIME_CONTAINER
}

# ---------------------------------------------------------------------------
# Runner
# ---------------------------------------------------------------------------

ALL_TESTS="test_key_commands_format_and_independence
test_native_key_census_changes
test_native_key_rejects_invalid_inputs
test_canonical_install_then_warm_offline_and_exec
test_local_install_supersedes_canonical
test_empty_and_mismatched_pin_build_from_source
test_failed_build_never_publishes_and_preserves_previous
test_builder_lock_released_when_holding_shell_exits
test_canonical_corrupt_archive_rejected_then_build_recovers
test_canonical_pin_validation
test_layout_and_install_validation
test_canonical_unsafe_and_incomplete_archives
test_tar_member_validation_parses_any_column_layout
test_canonical_concurrent_install_one_download
test_mobile_and_macos_canonical_without_execution
test_cli_invalid_inputs
test_launcher_entrypoints
test_source_archive_without_git_and_timestamps
test_changes_classifies_local_and_committed_gates
test_format_changed_staged_and_worktree_views
test_format_all_checks_every_owned_file
test_lint_wiring_skips_native_tools_for_lua_only_changes
test_release_archive_and_pin_round_trip
test_release_archive_and_pin_fail_closed
test_container_delegation"

main() {
  local pass=0 fail_count=0 skip_count=0
  local test_name code
  while IFS= read -r test_name; do
    [ -n "$test_name" ] || continue
    if [ "$#" -gt 0 ]; then
      local wanted matched=0
      for wanted in "$@"; do
        case "$test_name" in *"$wanted"*) matched=1 ;; esac
      done
      [ "$matched" -eq 1 ] || continue
    fi
    printf 'RUN  %s\n' "$test_name"
    code=0
    ( "$test_name" ) || code=$?
    case "$code" in
      0) printf 'PASS %s\n' "$test_name"; pass=$((pass + 1)) ;;
      77) printf 'SKIP %s\n' "$test_name"; skip_count=$((skip_count + 1)) ;;
      *) printf 'FAIL %s (exit %s)\n' "$test_name" "$code"; fail_count=$((fail_count + 1)) ;;
    esac
  done <<EOF
$ALL_TESTS
EOF
  printf 'runtime command tests: %s passed, %s failed, %s skipped\n' "$pass" "$fail_count" "$skip_count"
  if [ "$fail_count" -ne 0 ]; then
    return 1
  fi
  return 0
}

main "$@"
