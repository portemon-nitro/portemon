#!/usr/bin/env bash
# Resolve, build, and launch the embedded LÖVE runtime.
#
# This file is also sourceable: sourcing it defines the command helpers
# and the internal validators (runtime_validate_pin,
# runtime_validate_layout, runtime_validate_install, runtime_probe)
# plus the target/hex validators release tooling consumes
# (runtime_is_known_target, runtime_validate_tar_members,
# runtime_host_target, runtime_is_runnable_target, runtime_hex_ok)
# without running downloads, builds, or the command, and without
# changing the caller's shell options.

_PORTEMON_RUNTIME_SCRIPT="${BASH_SOURCE[0]:-$0}"
PORTEMON_RUNTIME_REPO_ROOT="$(cd -- "$(dirname -- "$_PORTEMON_RUNTIME_SCRIPT")/.." 2>/dev/null && pwd)"
if [ -z "$PORTEMON_RUNTIME_REPO_ROOT" ]; then
  PORTEMON_RUNTIME_REPO_ROOT="$(dirname -- "$_PORTEMON_RUNTIME_SCRIPT")/.."
fi

for _portemon_helper in runtime-inputs producer-inputs runtime-build runtime-gates runtime-container; do
  _portemon_helper_file="$PORTEMON_RUNTIME_REPO_ROOT/scripts/lib/$_portemon_helper.sh"
  if [ -f "$_portemon_helper_file" ]; then
    # shellcheck disable=SC1090
    . "$_portemon_helper_file"
  fi
done
unset _portemon_helper _portemon_helper_file

_PORTEMON_RUNTIME_TARGETS_SORTED="android-arm64-v8a android-armeabi-v7a android-x86_64 ios-arm64 ios-simulator-arm64 ios-simulator-x86_64 linux-x86_64 macos-universal windows-x86_64"

runtime_is_known_target() {
  case " $_PORTEMON_RUNTIME_TARGETS_SORTED " in
    *" $1 "*) return 0 ;;
  esac
  return 1
}

runtime_is_runnable_target() {
  case "$1" in
    linux-x86_64|windows-x86_64|macos-universal) return 0 ;;
  esac
  return 1
}

runtime_host_target() {
  local os_name arch_name
  os_name="$(uname -s 2>/dev/null)"
  arch_name="$(uname -m 2>/dev/null)"
  case "$os_name" in
    Linux)
      case "$arch_name" in x86_64|amd64) printf '%s\n' "linux-x86_64"; return 0 ;; esac
      ;;
    Darwin)
      printf '%s\n' "macos-universal"; return 0
      ;;
    MSYS*|MINGW*)
      case "$arch_name" in x86_64|amd64) printf '%s\n' "windows-x86_64"; return 0 ;; esac
      ;;
  esac
  return 1
}

_runtime_executable_relpath() {
  case "$1" in
    linux-x86_64) printf '%s\n' "bin/love" ;;
    windows-x86_64) printf '%s\n' "bin/love.exe" ;;
    macos-universal) printf '%s\n' "love.app/Contents/MacOS/love" ;;
    *) return 1 ;;
  esac
}

runtime_hex_ok() {
  local value="$1" length="$2"
  if [ "${#value}" -ne "$length" ]; then
    return 1
  fi
  case "$value" in
    *[!0-9a-f]*) return 1 ;;
  esac
  return 0
}

# Lexically normalize an absolute path (no filesystem access).
_runtime_normalize_abs() {
  local path="$1" rest part out=""
  rest="${path#/}"
  while [ -n "$rest" ]; do
    case "$rest" in
      */*) part="${rest%%/*}"; rest="${rest#*/}" ;;
      *) part="$rest"; rest="" ;;
    esac
    case "$part" in
      ""|.) ;;
      ..)
        case "$out" in
          */*) out="${out%/*}" ;;
          *) out="" ;;
        esac
        ;;
      *) out="$out/$part" ;;
    esac
  done
  if [ -z "$out" ]; then
    printf '%s\n' "/"
  else
    printf '%s\n' "$out"
  fi
}

_runtime_path_within() {
  # ROOT CANDIDATE (both normalized absolute)
  case "$2" in
    "$1"|"$1"/*) return 0 ;;
  esac
  return 1
}

# --- canonical pin -------------------------------------------------------

_PIN_RELEASE=""
_PIN_INPUT=""
_PIN_ASSET=""
_PIN_LOVE=""
_PIN_NONE=""
_PIN_SHA_android_arm64_v8a=""
_PIN_SHA_android_armeabi_v7a=""
_PIN_SHA_android_x86_64=""
_PIN_SHA_ios_arm64=""
_PIN_SHA_ios_simulator_arm64=""
_PIN_SHA_ios_simulator_x86_64=""
_PIN_SHA_linux_x86_64=""
_PIN_SHA_macos_universal=""
_PIN_SHA_windows_x86_64=""

# Records TARGET's pinned archive digest in its named global.
_runtime_pin_sha_set() {
  case "$1" in
    android-arm64-v8a) _PIN_SHA_android_arm64_v8a="$2" ;;
    android-armeabi-v7a) _PIN_SHA_android_armeabi_v7a="$2" ;;
    android-x86_64) _PIN_SHA_android_x86_64="$2" ;;
    ios-arm64) _PIN_SHA_ios_arm64="$2" ;;
    ios-simulator-arm64) _PIN_SHA_ios_simulator_arm64="$2" ;;
    ios-simulator-x86_64) _PIN_SHA_ios_simulator_x86_64="$2" ;;
    linux-x86_64) _PIN_SHA_linux_x86_64="$2" ;;
    macos-universal) _PIN_SHA_macos_universal="$2" ;;
    windows-x86_64) _PIN_SHA_windows_x86_64="$2" ;;
    *) return 1 ;;
  esac
}

runtime_validate_pin() {
  local file="$1"
  _PIN_RELEASE=""; _PIN_INPUT=""; _PIN_ASSET=""; _PIN_LOVE=""; _PIN_NONE=""
  _PIN_SHA_android_arm64_v8a=""; _PIN_SHA_android_armeabi_v7a=""; _PIN_SHA_android_x86_64=""
  _PIN_SHA_ios_arm64=""; _PIN_SHA_ios_simulator_arm64=""; _PIN_SHA_ios_simulator_x86_64=""
  _PIN_SHA_linux_x86_64=""; _PIN_SHA_macos_universal=""; _PIN_SHA_windows_x86_64=""
  if [ -L "$file" ] || [ ! -f "$file" ]; then
    printf 'canonical declaration is missing: %s\n' "$file" >&2
    return 1
  fi
  local cr
  cr="$(printf '\r')"
  if grep -q "$cr" "$file" 2>/dev/null; then
    printf 'canonical declaration contains a carriage return: %s\n' "$file" >&2
    return 1
  fi
  local tab tsplit
  tab="$(printf '\t')"
  local row=0 f1="" f2="" f3="" f4=""
  local expected_target="" targets_left="$_PORTEMON_RUNTIME_TARGETS_SORTED"
  while IFS="$tab" read -r f1 f2 f3 f4 || [ -n "$f1" ] || [ -n "$f2" ] || [ -n "$f3" ] || [ -n "$f4" ]; do
    row=$((row + 1))
    if [ -z "$f1" ]; then
      printf 'canonical declaration contains a blank line\n' >&2
      return 1
    fi
    case "$row" in
      1)
        if [ "$f1" != "schema" ] || [ "$f2" != "1" ] || [ -n "$f3" ] || [ -n "$f4" ]; then
          printf 'canonical declaration schema row is malformed\n' >&2; return 1
        fi
        ;;
      2)
        if [ "$f1" != "release" ] || [ -n "$f3" ] || [ -n "$f4" ]; then
          printf 'canonical declaration release row is malformed\n' >&2; return 1
        fi
        case "$f2" in
          none)
            _PIN_NONE="1"; _PIN_RELEASE="none"
            ;;
          runtime-v*)
            local num="${f2#runtime-v}"
            case "$num" in
              ""|*[!0-9]*|0*|0)
                printf 'canonical declaration release is malformed: %s\n' "$f2" >&2; return 1 ;;
            esac
            _PIN_RELEASE="$f2"
            ;;
          *)
            printf 'canonical declaration release is malformed: %s\n' "$f2" >&2; return 1 ;;
        esac
        ;;
      3|4|5)
        if [ -n "$_PIN_NONE" ]; then
          printf 'canonical declaration has rows after the empty release\n' >&2; return 1
        fi
        if [ -n "$f3" ] || [ -n "$f4" ]; then
          printf 'canonical declaration identity row is malformed\n' >&2; return 1
        fi
        if [ "$row" -eq 3 ]; then
          if [ "$f1" != "input" ] || ! runtime_hex_ok "$f2" 64; then
            printf 'canonical declaration input row is malformed\n' >&2; return 1
          fi
          _PIN_INPUT="$f2"
        elif [ "$row" -eq 4 ]; then
          if [ "$f1" != "asset" ] || ! runtime_hex_ok "$f2" 64; then
            printf 'canonical declaration asset row is malformed\n' >&2; return 1
          fi
          _PIN_ASSET="$f2"
        else
          if [ "$f1" != "love" ] || ! runtime_hex_ok "$f2" 40; then
            printf 'canonical declaration love row is malformed\n' >&2; return 1
          fi
          _PIN_LOVE="$f2"
        fi
        ;;
      *)
        if [ -n "$_PIN_NONE" ]; then
          printf 'canonical declaration has rows after the empty release\n' >&2; return 1
        fi
        if [ "$row" -lt 6 ] || [ "$row" -gt 14 ]; then
          printf 'canonical declaration has an extra row\n' >&2; return 1
        fi
        if [ "$f1" != "target" ] || [ -n "$f4" ] || ! runtime_hex_ok "$f3" 64; then
          printf 'canonical declaration target row is malformed\n' >&2; return 1
        fi
        expected_target="${targets_left%% *}"
        targets_left="${targets_left#* }"
        if [ "$targets_left" = "$expected_target" ]; then
          targets_left=""
        fi
        if [ "$f2" != "$expected_target" ]; then
          printf 'canonical declaration target rows are missing, duplicated, or out of order\n' >&2; return 1
        fi
        _runtime_pin_sha_set "$f2" "$f3"
        ;;
    esac
  done < "$file"
  if [ "$row" -lt 2 ]; then
    printf 'canonical declaration is incomplete\n' >&2; return 1
  fi
  if [ -n "$_PIN_NONE" ]; then
    if [ "$row" -ne 2 ]; then
      printf 'canonical declaration has rows after the empty release\n' >&2; return 1
    fi
    return 0
  fi
  if [ "$row" -ne 14 ] || [ -n "$targets_left" ]; then
    printf 'canonical declaration is missing target rows\n' >&2; return 1
  fi
  if [ -z "$_PIN_INPUT" ] || [ -z "$_PIN_ASSET" ] || [ -z "$_PIN_LOVE" ]; then
    printf 'canonical declaration is missing identity rows\n' >&2; return 1
  fi
  return 0
}

_runtime_pin_archive_sha() {
  case "$1" in
    android-arm64-v8a) printf '%s\n' "$_PIN_SHA_android_arm64_v8a" ;;
    android-armeabi-v7a) printf '%s\n' "$_PIN_SHA_android_armeabi_v7a" ;;
    android-x86_64) printf '%s\n' "$_PIN_SHA_android_x86_64" ;;
    ios-arm64) printf '%s\n' "$_PIN_SHA_ios_arm64" ;;
    ios-simulator-arm64) printf '%s\n' "$_PIN_SHA_ios_simulator_arm64" ;;
    ios-simulator-x86_64) printf '%s\n' "$_PIN_SHA_ios_simulator_x86_64" ;;
    linux-x86_64) printf '%s\n' "$_PIN_SHA_linux_x86_64" ;;
    macos-universal) printf '%s\n' "$_PIN_SHA_macos_universal" ;;
    windows-x86_64) printf '%s\n' "$_PIN_SHA_windows_x86_64" ;;
    *) printf 'unknown runtime target: %s\n' "$1" >&2; return 1 ;;
  esac
}

# --- layout and receipt validation --------------------------------------

_runtime_layout_require() {
  local root="$1" rel="$2" executable="$3"
  local path="$root/$rel"
  if [ -L "$path" ] || [ ! -f "$path" ] || [ ! -s "$path" ]; then
    printf 'runtime layout is missing required file: %s\n' "$rel" >&2
    return 1
  fi
  if [ "$executable" = "exec" ] && [ ! -x "$path" ]; then
    printf 'runtime layout file is not executable: %s\n' "$rel" >&2
    return 1
  fi
  return 0
}

_runtime_framework_root_of() {
  # Prints the .framework directory containing $1 (absolute), or empty.
  local path="$1" rest part out="" comp
  rest="${path#/}"
  while [ -n "$rest" ]; do
    case "$rest" in
      */*) part="${rest%%/*}"; rest="${rest#*/}" ;;
      *) part="$rest"; rest="" ;;
    esac
    out="$out/$part"
    case "$part" in
      *.framework) printf '%s\n' "$out"; return 0 ;;
    esac
  done
  return 1
}

runtime_validate_layout() {
  local root="$1" target="$2"
  if ! runtime_is_known_target "$target"; then
    printf 'unknown runtime target: %s\n' "$target" >&2; return 1
  fi
  if [ -L "$root" ] || [ ! -d "$root" ]; then
    printf 'runtime installation root is missing: %s\n' "$root" >&2; return 1
  fi
  local scan path rel link_target resolved dir_abs framework_root
  scan="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-layout.XXXXXX")" || return 1
  if ! find "$root" -mindepth 1 -print0 > "$scan" 2>/dev/null; then
    printf 'cannot enumerate runtime installation: %s\n' "$root" >&2
    rm -f -- "$scan"; return 1
  fi
  local root_abs
  root_abs="$(_runtime_normalize_abs "$root")"
  while IFS= read -r -d '' path; do
    rel="${path#"$root_abs"/}"
    case "$path" in
      "$root_abs"/*) ;;
      *) rel="${path#"$root"/}" ;;
    esac
    if [ -L "$path" ]; then
      if [ "$target" != "macos-universal" ]; then
        printf 'runtime layout contains a symbolic link: %s\n' "$rel" >&2
        rm -f -- "$scan"; return 1
      fi
      link_target="$(readlink "$path")"
      case "$link_target" in
        /*)
          printf 'runtime layout link is absolute: %s\n' "$rel" >&2
          rm -f -- "$scan"; return 1 ;;
      esac
      dir_abs="$(dirname -- "$path")"
      resolved="$(_runtime_normalize_abs "$dir_abs/$link_target")"
      if ! _runtime_path_within "$root_abs" "$resolved"; then
        printf 'runtime layout link escapes the installation: %s\n' "$rel" >&2
        rm -f -- "$scan"; return 1
      fi
      framework_root="$(_runtime_framework_root_of "$path")"
      if [ -n "$framework_root" ]; then
        framework_root="$(_runtime_normalize_abs "$framework_root")"
        if ! _runtime_path_within "$framework_root" "$resolved"; then
          printf 'runtime layout framework link escapes its framework: %s\n' "$rel" >&2
          rm -f -- "$scan"; return 1
        fi
      fi
      if [ ! -e "$resolved" ]; then
        printf 'runtime layout link target is missing: %s\n' "$rel" >&2
        rm -f -- "$scan"; return 1
      fi
    elif [ -d "$path" ]; then
      continue
    elif [ -f "$path" ]; then
      continue
    else
      printf 'runtime layout contains a non-regular entry: %s\n' "$rel" >&2
      rm -f -- "$scan"; return 1
    fi
  done < "$scan"
  rm -f -- "$scan"
  case "$target" in
    linux-x86_64)
      _runtime_layout_require "$root" "bin/love" "exec" || return 1
      _runtime_layout_require "$root" "libexec/love" "exec" || return 1
      _runtime_layout_require "$root" "lib/liblove.so" "file" || return 1
      ;;
    windows-x86_64)
      _runtime_layout_require "$root" "bin/love.exe" "exec" || return 1
      local dll_found="" txt_found="" entry
      local dll_scan
      dll_scan="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-layout-dll.XXXXXX")" || return 1
      find "$root/bin" -maxdepth 1 -type f -name '*.dll' > "$dll_scan" 2>/dev/null
      if [ -s "$dll_scan" ]; then dll_found="1"; fi
      : > "$dll_scan"
      find "$root/bin" -maxdepth 1 -type f -name '*.txt' > "$dll_scan" 2>/dev/null
      if [ -s "$dll_scan" ]; then txt_found="1"; fi
      rm -f -- "$dll_scan"
      if [ -z "$dll_found" ]; then
        printf 'runtime layout is missing sibling DLLs in bin/\n' >&2; return 1
      fi
      if [ -z "$txt_found" ]; then
        printf 'runtime layout is missing upstream notices in bin/\n' >&2; return 1
      fi
      ;;
    macos-universal)
      _runtime_layout_require "$root" "love.app/Contents/MacOS/love" "exec" || return 1
      _runtime_layout_require "$root" "love.app/Contents/Info.plist" "file" || return 1
      _runtime_layout_require "$root" "lib/libportemon_runtime.a" "file" || return 1
      if [ ! -d "$root/love.app/Contents/Frameworks" ]; then
        printf 'runtime layout is missing the application frameworks directory\n' >&2; return 1
      fi
      ;;
    ios-arm64|ios-simulator-arm64|ios-simulator-x86_64)
      _runtime_layout_require "$root" "lib/libportemon_runtime.a" "file" || return 1
      ;;
    android-armeabi-v7a)
      _runtime_layout_require "$root" "lib/armeabi-v7a/libportemon_runtime.a" "file" || return 1
      ;;
    android-arm64-v8a)
      _runtime_layout_require "$root" "lib/arm64-v8a/libportemon_runtime.a" "file" || return 1
      ;;
    android-x86_64)
      _runtime_layout_require "$root" "lib/x86_64/libportemon_runtime.a" "file" || return 1
      ;;
  esac
  return 0
}

runtime_validate_install() {
  local root="$1" target="$2" key="$3" asset="$4" origin="$5"
  local archive_sha=""
  if [ $# -ge 6 ]; then
    archive_sha="$6"
  fi
  if [ "$origin" = "local" ]; then
    if [ $# -ne 5 ]; then
      printf 'a local installation receipt must not carry an archive hash\n' >&2; return 1
    fi
  elif [ "$origin" = "canonical" ]; then
    if [ $# -ne 6 ] || ! runtime_hex_ok "$archive_sha" 64; then
      printf 'a canonical installation receipt requires an archive hash\n' >&2; return 1
    fi
  else
    printf 'unknown installation origin: %s\n' "$origin" >&2; return 1
  fi
  if ! runtime_validate_layout "$root" "$target"; then
    return 1
  fi
  local receipt="$root/.portemon-runtime"
  if [ -L "$receipt" ] || [ ! -f "$receipt" ]; then
    printf 'runtime installation receipt is missing: %s\n' "$receipt" >&2; return 1
  fi
  local expected_rows=6
  if [ "$origin" = "canonical" ]; then
    expected_rows=7
  fi
  local tab
  tab="$(printf '\t')"
  local row=0 f1="" f2="" f3=""
  local love=""
  while IFS="$tab" read -r f1 f2 f3 || [ -n "$f1" ] || [ -n "$f2" ] || [ -n "$f3" ]; do
    row=$((row + 1))
    if [ -n "$f3" ]; then
      printf 'runtime installation receipt row is malformed\n' >&2; return 1
    fi
    case "$row" in
      1)
        if [ "$f1" != "schema" ] || [ "$f2" != "1" ]; then
          printf 'runtime installation receipt schema is invalid\n' >&2; return 1
        fi ;;
      2)
        if [ "$f1" != "input" ] || [ "$f2" != "$key" ]; then
          printf 'runtime installation receipt input digest does not match\n' >&2; return 1
        fi ;;
      3)
        if [ "$f1" != "asset" ] || [ "$f2" != "$asset" ]; then
          printf 'runtime installation receipt asset digest does not match\n' >&2; return 1
        fi ;;
      4)
        if [ "$f1" != "love" ] || ! runtime_hex_ok "$f2" 40; then
          printf 'runtime installation receipt love commit is invalid\n' >&2; return 1
        fi
        love="$f2" ;;
      5)
        if [ "$f1" != "target" ] || [ "$f2" != "$target" ]; then
          printf 'runtime installation receipt target does not match\n' >&2; return 1
        fi ;;
      6)
        if [ "$f1" != "origin" ] || [ "$f2" != "$origin" ]; then
          printf 'runtime installation receipt origin does not match\n' >&2; return 1
        fi ;;
      7)
        if [ "$f1" != "archive" ] || [ "$f2" != "$archive_sha" ]; then
          printf 'runtime installation receipt archive hash does not match\n' >&2; return 1
        fi ;;
      *)
        printf 'runtime installation receipt has extra rows\n' >&2; return 1 ;;
    esac
  done < "$receipt"
  if [ "$row" -ne "$expected_rows" ]; then
    printf 'runtime installation receipt is incomplete\n' >&2; return 1
  fi
  printf '%s\n' "$love"
  return 0
}

_runtime_write_receipt() {
  local root="$1" key="$2" asset="$3" love="$4" target="$5" origin="$6" archive_sha="${7:-}"
  {
    printf 'schema\t1\n'
    printf 'input\t%s\n' "$key"
    printf 'asset\t%s\n' "$asset"
    printf 'love\t%s\n' "$love"
    printf 'target\t%s\n' "$target"
    printf 'origin\t%s\n' "$origin"
    if [ -n "$archive_sha" ]; then
      printf 'archive\t%s\n' "$archive_sha"
    fi
  } > "$root/.portemon-runtime"
}

# --- probe ----------------------------------------------------------------

runtime_probe() {
  local root="$1" target="$2" key="$3" asset="$4" love="$5"
  local relpath
  if ! relpath="$(_runtime_executable_relpath "$target")"; then
    printf 'runtime target %s has no runnable host to probe\n' "$target" >&2; return 1
  fi
  local exe="$root/$relpath"
  if [ -L "$exe" ] || [ ! -f "$exe" ] || [ ! -x "$exe" ]; then
    printf 'runtime host is missing or not executable: %s\n' "$relpath" >&2; return 1
  fi
  local fixture_dir="$PORTEMON_RUNTIME_REPO_ROOT/scripts/packaging/runtime-probe"
  if [ ! -f "$fixture_dir/conf.lua" ] || [ ! -f "$fixture_dir/main.lua" ]; then
    printf 'runtime probe fixture is missing: scripts/packaging/runtime-probe\n' >&2; return 1
  fi
  local tmp project out
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/portemon-runtime-probe.XXXXXX")" || return 1
  project="$tmp/project"
  out="$tmp/probe-output.tsv"
  mkdir -p -- "$project" "$tmp/data" "$tmp/home"
  cp -- "$fixture_dir/conf.lua" "$project/conf.lua"
  cp -- "$fixture_dir/main.lua" "$project/main.lua"
  local probe_code=0 waited=0 pid
  (
    cd "$project" || exit 99
    PORTEMON_RUNTIME_PROBE_OUTPUT="$out" XDG_DATA_HOME="$tmp/data" HOME="$tmp/home" exec "$exe" "$project" >"$tmp/stdout.log" 2>"$tmp/stderr.log"
  ) &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    sleep 1
    waited=$((waited + 1))
    if [ "$waited" -ge 60 ]; then
      kill "$pid" 2>/dev/null
      sleep 1
      kill -9 "$pid" 2>/dev/null
      printf 'runtime identity probe timed out\n' >&2
      wait "$pid" 2>/dev/null
      rm -rf -- "$tmp"
      return 1
    fi
  done
  wait "$pid" || probe_code=$?
  if [ "$probe_code" -ne 0 ]; then
    printf 'runtime identity probe host exited with status %s\n' "$probe_code" >&2
    cat "$tmp/stderr.log" >&2 2>/dev/null
    rm -rf -- "$tmp"
    return 1
  fi
  if [ ! -f "$out" ]; then
    printf 'runtime identity probe produced no output\n' >&2
    rm -rf -- "$tmp"
    return 1
  fi
  local tab f1="" f2="" f3=""
  tab="$(printf '\t')"
  local seen_protocol="" seen_input="" seen_asset="" seen_love="" seen_target="" row=0
  while IFS="$tab" read -r f1 f2 f3 || [ -n "$f1" ] || [ -n "$f2" ] || [ -n "$f3" ]; do
    row=$((row + 1))
    if [ -n "$f3" ]; then
      printf 'runtime identity probe output is malformed\n' >&2
      rm -rf -- "$tmp"; return 1
    fi
    case "$f1" in
      protocol) [ -z "$seen_protocol" ] || { printf 'runtime identity probe output is malformed\n' >&2; rm -rf -- "$tmp"; return 1; }; seen_protocol="$f2" ;;
      inputDigest) [ -z "$seen_input" ] || { printf 'runtime identity probe output is malformed\n' >&2; rm -rf -- "$tmp"; return 1; }; seen_input="$f2" ;;
      assetContractSourceDigest) [ -z "$seen_asset" ] || { printf 'runtime identity probe output is malformed\n' >&2; rm -rf -- "$tmp"; return 1; }; seen_asset="$f2" ;;
      loveCommit) [ -z "$seen_love" ] || { printf 'runtime identity probe output is malformed\n' >&2; rm -rf -- "$tmp"; return 1; }; seen_love="$f2" ;;
      target) [ -z "$seen_target" ] || { printf 'runtime identity probe output is malformed\n' >&2; rm -rf -- "$tmp"; return 1; }; seen_target="$f2" ;;
      *) printf 'runtime identity probe output has an unknown field: %s\n' "$f1" >&2; rm -rf -- "$tmp"; return 1 ;;
    esac
  done < "$out"
  rm -rf -- "$tmp"
  if [ "$row" -ne 5 ] || [ "$seen_protocol" != "1" ] || [ "$seen_input" != "$key" ] || \
     [ "$seen_asset" != "$asset" ] || [ "$seen_love" != "$love" ] || [ "$seen_target" != "$target" ]; then
    printf 'runtime identity probe does not match the expected identity\n' >&2
    return 1
  fi
  return 0
}

# --- locks ----------------------------------------------------------------

_LOCK_HELD_LIST=""

_runtime_lock_owned_here() {
  local lockdir="$1" owner_pid=""
  if [ ! -f "$lockdir/owner" ]; then
    return 0
  fi
  owner_pid="$(awk -F '\t' '$1 == "pid" { print $2; exit }' "$lockdir/owner" 2>/dev/null)"
  case "$owner_pid" in
    ""|*[!0-9]*) return 0 ;;
  esac
  [ "$owner_pid" = "${BASHPID:-$$}" ]
}

_runtime_lock_acquire() {
  local lockdir="$1" timeout="$2"
  local waited=0
  while ! mkdir -- "$lockdir" 2>/dev/null; do
    local owner_pid=""
    if [ -f "$lockdir/owner" ]; then
      owner_pid="$(awk -F '\t' '$1 == "pid" { print $2; exit }' "$lockdir/owner" 2>/dev/null)"
    fi
    case "$owner_pid" in
      ""|*[!0-9]*) ;;
      *)
        if ! kill -0 "$owner_pid" 2>/dev/null; then
          rm -rf -- "$lockdir"
          continue
        fi
        ;;
    esac
    if [ "$waited" -ge "$timeout" ]; then
      printf 'timed out waiting for runtime lock %s; if no runtime command is running, remove that lock directory and retry\n' "$lockdir" >&2
      return 1
    fi
    sleep 1
    waited=$((waited + 1))
  done
  printf 'pid\t%s\n' "${BASHPID:-$$}" > "$lockdir/owner" 2>/dev/null
  _LOCK_HELD_LIST="$_LOCK_HELD_LIST|$lockdir|"
  return 0
}

_runtime_lock_release() {
  local lockdir="$1"
  if ! _runtime_lock_owned_here "$lockdir"; then
    return 0
  fi
  case "$_LOCK_HELD_LIST" in
    *"|$lockdir|"*)
      rm -rf -- "$lockdir"
      local _remaining="$_LOCK_HELD_LIST" _one _kept=""
      while [ -n "$_remaining" ]; do
        _remaining="${_remaining#|}"
        [ -n "$_remaining" ] || break
        _one="${_remaining%%|*}"
        _remaining="${_remaining#*|}"
        if [ "$_one" != "$lockdir" ]; then
          _kept="$_kept|$_one|"
        fi
      done
      _LOCK_HELD_LIST="$_kept"
      ;;
  esac
  return 0
}

_runtime_release_all_locks() {
  local remaining="$_LOCK_HELD_LIST"
  while [ -n "$remaining" ]; do
    remaining="${remaining#|}"
    [ -n "$remaining" ] || break
    local one="${remaining%%|*}"
    remaining="${remaining#*|}"
    # A command-substitution subshell inherits this list but not
    # ownership: its BASHPID differs from the owner's, so inherited
    # locks survive its exit trap.
    if _runtime_lock_owned_here "$one"; then
      rm -rf -- "$one"
    fi
  done
  _LOCK_HELD_LIST=""
}

# --- resolution -----------------------------------------------------------

_RESOLVED_ROOT=""
_RESOLVED_KEY=""
_RESOLVED_ASSET=""

_runtime_local_root() {
  printf '%s/tmp/runtime/install/%s/%s\n' "$PORTEMON_RUNTIME_REPO_ROOT" "$1" "$2"
}

_runtime_canonical_root() {
  local cache
  cache="$(runtime_cache_root)" || return 1
  printf '%s/canonical/%s/%s/%s\n' "$cache" "$1" "$2" "$3"
}

# Returns 0 valid, 1 absent, 2 present but invalid.
_runtime_local_status() {
  local target="$1" key="$2" asset="$3"
  local root
  root="$(_runtime_local_root "$target" "$key")"
  if [ ! -e "$root" ] && [ ! -L "$root" ]; then
    return 1
  fi
  if ! runtime_validate_install "$root" "$target" "$key" "$asset" "local" >/dev/null 2>/dev/null; then
    return 2
  fi
  _RESOLVED_ROOT="$root"
  return 0
}

_runtime_load_pin() {
  runtime_validate_pin "$PORTEMON_RUNTIME_REPO_ROOT/runtime/canonical.tsv"
}

_runtime_remove_staged() {
  local staged="$1"
  case "$staged" in
    ""|"/"|".") return 0 ;;
  esac
  if [ -d "$staged" ] && [ ! -L "$staged" ]; then
    rm -rf -- "$staged"
  fi
}

# Source-builds TARGET/KEY/ASSET and publishes the local installation.
# Caller holds no lock; this acquires the per-checkout build lock.
_runtime_source_build() {
  local target="$1" key="$2" asset="$3"
  local status=0
  local local_root
  local_root="$(_runtime_local_root "$target" "$key")"
  _runtime_local_status "$target" "$key" "$asset"
  status=$?
  if [ "$status" -eq 0 ]; then
    return 0
  fi
  if [ "$status" -eq 2 ]; then
    printf 'local runtime installation at %s is invalid; remove that directory and retry (no valid installation was replaced)\n' "$local_root" >&2
    return 1
  fi
  local lockdir="$PORTEMON_RUNTIME_REPO_ROOT/tmp/runtime/.build.lock"
  mkdir -p -- "$(dirname -- "$lockdir")" || return 1
  if ! _runtime_lock_acquire "$lockdir" 3600; then
    return 1
  fi
  status=0
  _runtime_local_status "$target" "$key" "$asset"
  status=$?
  if [ "$status" -eq 2 ]; then
    printf 'local runtime installation at %s is invalid; remove that directory and retry\n' "$local_root" >&2
    _runtime_lock_release "$lockdir"
    return 1
  fi
  if [ "$status" -eq 0 ]; then
    _runtime_lock_release "$lockdir"
    return 0
  fi
  if _runtime_container_applies "$target"; then
    _runtime_lock_release "$lockdir"
    local container_out="" container_code=0
    container_out="$(_runtime_container_run build --target "$target")" || container_code=$?
    if [ "$container_code" -ne 0 ]; then
      printf 'containerized source build failed for target %s\n' "$target" >&2
      return 1
    fi
    if ! _runtime_lock_acquire "$lockdir" 3600; then
      return 1
    fi
    _runtime_local_status "$target" "$key" "$asset"
    status=$?
    if [ "$status" -eq 0 ]; then
      _RESOLVED_ROOT="$local_root"
      _runtime_lock_release "$lockdir"
      return 0
    fi
    printf 'containerized source build did not publish a valid installation for target %s\n' "$target" >&2
    _runtime_lock_release "$lockdir"
    return 1
  fi
  if ! command -v runtime_build >/dev/null 2>&1; then
    printf 'runtime source build helper is unavailable: scripts/lib/runtime-build.sh\n' >&2
    _runtime_lock_release "$lockdir"
    return 1
  fi
  local staged_output="" staged=""
  staged_output="$(_LOCK_HELD_LIST=""; _BUILDER_LOCK_LIST=""; runtime_build "$target" "release" "$key" "$asset")"
  status=$?
  if [ "$status" -ne 0 ]; then
    printf 'runtime source build failed for target %s\n' "$target" >&2
    _runtime_lock_release "$lockdir"
    return 1
  fi
  staged="$(printf '%s\n' "$staged_output" | tail -n 1)"
  local love_expected=""
  if ! love_expected="$(runtime_pinned_love_commit "$PORTEMON_RUNTIME_REPO_ROOT")"; then
    _runtime_remove_staged "$staged"
    _runtime_lock_release "$lockdir"
    return 1
  fi
  if [ -L "$staged" ] || [ ! -d "$staged" ]; then
    printf 'runtime source build did not stage an installation directory\n' >&2
    _runtime_lock_release "$lockdir"
    return 1
  fi
  if ! runtime_validate_layout "$staged" "$target"; then
    _runtime_remove_staged "$staged"
    _runtime_lock_release "$lockdir"
    return 1
  fi
  local host_target=""
  host_target="$(runtime_host_target 2>/dev/null)"
  if [ "$target" = "$host_target" ] && runtime_is_runnable_target "$target"; then
    if ! runtime_probe "$staged" "$target" "$key" "$asset" "$love_expected"; then
      printf 'runtime source build probe failed for target %s\n' "$target" >&2
      _runtime_remove_staged "$staged"
      _runtime_lock_release "$lockdir"
      return 1
    fi
  fi
  local key_now="" asset_now=""
  if ! key_now="$(native_key "$PORTEMON_RUNTIME_REPO_ROOT")" || ! asset_now="$(asset_key "$PORTEMON_RUNTIME_REPO_ROOT")"; then
    _runtime_remove_staged "$staged"
    _runtime_lock_release "$lockdir"
    return 1
  fi
  if [ "$key_now" != "$key" ] || [ "$asset_now" != "$asset" ]; then
    printf 'runtime inputs changed during the source build; refusing to publish target %s\n' "$target" >&2
    _runtime_remove_staged "$staged"
    _runtime_lock_release "$lockdir"
    return 1
  fi
  _runtime_write_receipt "$staged" "$key" "$asset" "$love_expected" "$target" "local" ""
  local validated_love=""
  if ! validated_love="$(runtime_validate_install "$staged" "$target" "$key" "$asset" "local")"; then
    _runtime_remove_staged "$staged"
    _runtime_lock_release "$lockdir"
    return 1
  fi
  if [ "$validated_love" != "$love_expected" ]; then
    _runtime_remove_staged "$staged"
    _runtime_lock_release "$lockdir"
    return 1
  fi
  mkdir -p -- "$(dirname -- "$local_root")" || { _runtime_remove_staged "$staged"; _runtime_lock_release "$lockdir"; return 1; }
  if [ -e "$local_root" ] || [ -L "$local_root" ]; then
    printf 'local runtime installation already exists: %s\n' "$local_root" >&2
    _runtime_remove_staged "$staged"
    _runtime_lock_release "$lockdir"
    return 1
  fi
  if ! mv -- "$staged" "$local_root"; then
    printf 'cannot publish runtime installation to %s\n' "$local_root" >&2
    _runtime_remove_staged "$staged"
    _runtime_lock_release "$lockdir"
    return 1
  fi
  _RESOLVED_ROOT="$local_root"
  _runtime_lock_release "$lockdir"
  return 0
}

_runtime_canonical_failure() {
  local target="$1" detail="$2"
  if [ "${PORTEMON_RUNTIME_CANONICAL_ONLY:-}" = "1" ]; then
    printf '%s; a matching canonical pre-built artifact is required (PORTEMON_RUNTIME_CANONICAL_ONLY=1)\n' "$detail" >&2
  else
    printf '%s; recover with an explicit source build: scripts/runtime.sh build --target %s\n' "$detail" "$target" >&2
  fi
  return 1
}

# Validates tar member names in LIST_FILE (one per line) for a staged
# extraction under STAGE_ROOT; link targets come from TV_LIST_FILE.
runtime_validate_tar_members() {
  local list_file="$1" tv_file="$2" stage_root="$3"
  local stage_root_abs=""
  stage_root_abs="$(_runtime_normalize_abs "$stage_root")"
  local entry stripped
  while IFS= read -r entry || [ -n "$entry" ]; do
    stripped="$entry"
    while case "$stripped" in ./*) true ;; *) false ;; esac; do
      stripped="${stripped#./}"
    done
    if [ -z "$stripped" ] || [ "$stripped" = "." ]; then
      continue
    fi
    case "$stripped" in
      /*|../*|*/../*|*/..|*\\*)
        printf 'runtime archive member escapes the installation: %s\n' "$entry" >&2
        return 1 ;;
    esac
  done < "$list_file"
  local line kind rest link_name link_target resolved
  while IFS= read -r line || [ -n "$line" ]; do
    kind="${line%% *}"
    case "$kind" in
      l*|h*)
        # Link lines vary by tar implementation in the columns before
        # the member name, so parse from the arrow instead: the target
        # is the text after the last " -> " and the member name is the
        # last whitespace token before it.
        case "$line" in
          *" -> "*)
            link_target="${line##* -> }"
            rest="${line% -> *}"
            link_name="${rest##* }"
            ;;
          *)
            printf 'runtime archive link entry is malformed\n' >&2
            return 1 ;;
        esac
        case "$link_target" in
          /*)
            printf 'runtime archive link is absolute: %s\n' "$link_name" >&2
            return 1 ;;
        esac
        if [ "${kind%% *}" != "" ] && [ "${line%"${line#?}"}" = "h" ]; then
          case "$link_target" in
            ../*|*/../*|*/..|/*)
              printf 'runtime archive hard link escapes the installation: %s\n' "$link_name" >&2
              return 1 ;;
          esac
        else
          resolved="$(_runtime_normalize_abs "$stage_root/$(dirname -- "$link_name")/$link_target")"
          if ! _runtime_path_within "$stage_root_abs" "$resolved"; then
            printf 'runtime archive link escapes the installation: %s\n' "$link_name" >&2
            return 1
          fi
        fi
        ;;
      -*) ;;
      d*) ;;
      *)
        printf 'runtime archive contains an unsupported entry type\n' >&2
        return 1 ;;
    esac
  done < "$tv_file"
  return 0
}

# Downloads and installs the matching canonical artifact for TARGET.
# _PIN_* globals must already be loaded and matching.
_runtime_canonical_install() {
  local target="$1" key="$2" asset="$3"
  local archive_sha final_root
  archive_sha="$(_runtime_pin_archive_sha "$target")"
  final_root="$(_runtime_canonical_root "$_PIN_RELEASE" "$target" "$archive_sha")" || return 1
  local parent lockdir
  parent="$(dirname -- "$final_root")"
  mkdir -p -- "$parent" || return 1
  lockdir="$parent/.install-$archive_sha.lock"
  if ! _runtime_lock_acquire "$lockdir" 600; then
    return 1
  fi
  local status=0 validated_love=""
  if [ -e "$final_root" ] || [ -L "$final_root" ]; then
    if validated_love="$(runtime_validate_install "$final_root" "$target" "$key" "$asset" "canonical" "$archive_sha" 2>/dev/null)" && [ "$validated_love" = "$_PIN_LOVE" ]; then
      _RESOLVED_ROOT="$final_root"
      _runtime_lock_release "$lockdir"
      return 0
    fi
    _runtime_lock_release "$lockdir"
    _runtime_canonical_failure "$target" "cached canonical runtime installation is invalid: $final_root"
    return 1
  fi
  local tmpdir stage_root archive_file url
  tmpdir="$(mktemp -d "$parent/.stage.XXXXXX")"
  if [ -z "$tmpdir" ] || [ ! -d "$tmpdir" ]; then
    _runtime_lock_release "$lockdir"
    _runtime_canonical_failure "$target" "cannot create a canonical download staging directory"
    return 1
  fi
  stage_root="$tmpdir/root"
  archive_file="$tmpdir/runtime-$target.tar.gz"
  url="https://github.com/portemon-nitro/portemon/releases/download/$_PIN_RELEASE/runtime-$target.tar.gz"
  if ! command -v curl >/dev/null 2>&1; then
    rm -rf -- "$tmpdir"
    _runtime_lock_release "$lockdir"
    _runtime_canonical_failure "$target" "curl is required to download the canonical runtime"
    return 1
  fi
  local curl_archive_file="$archive_file"
  if command -v cygpath >/dev/null 2>&1; then
    curl_archive_file="$(cygpath -m -- "$archive_file")"
  fi
  if ! curl -fsSL -o "$curl_archive_file" "$url"; then
    rm -rf -- "$tmpdir"
    _runtime_lock_release "$lockdir"
    _runtime_canonical_failure "$target" "canonical runtime download failed for target $target"
    return 1
  fi
  local actual_sha=""
  actual_sha="$(sha256_file "$archive_file")" || actual_sha=""
  if [ "$actual_sha" != "$archive_sha" ]; then
    rm -rf -- "$tmpdir"
    _runtime_lock_release "$lockdir"
    _runtime_canonical_failure "$target" "canonical runtime archive checksum does not match the pinned digest for target $target"
    return 1
  fi
  mkdir -p -- "$stage_root"
  local list_file tv_file
  list_file="$tmpdir/members.txt"
  tv_file="$tmpdir/members-tv.txt"
  if ! tar -tzf "$archive_file" > "$list_file" 2>/dev/null || ! tar -tvzf "$archive_file" > "$tv_file" 2>/dev/null; then
    rm -rf -- "$tmpdir"
    _runtime_lock_release "$lockdir"
    _runtime_canonical_failure "$target" "canonical runtime archive cannot be listed for target $target"
    return 1
  fi
  if ! runtime_validate_tar_members "$list_file" "$tv_file" "$stage_root"; then
    rm -rf -- "$tmpdir"
    _runtime_lock_release "$lockdir"
    _runtime_canonical_failure "$target" "canonical runtime archive is unsafe for target $target"
    return 1
  fi
  if ! tar -xzf "$archive_file" -C "$stage_root" 2>/dev/null; then
    rm -rf -- "$tmpdir"
    _runtime_lock_release "$lockdir"
    _runtime_canonical_failure "$target" "canonical runtime archive cannot be extracted for target $target"
    return 1
  fi
  if ! runtime_validate_layout "$stage_root" "$target"; then
    rm -rf -- "$tmpdir"
    _runtime_lock_release "$lockdir"
    _runtime_canonical_failure "$target" "canonical runtime layout is incomplete for target $target"
    return 1
  fi
  local host_target=""
  host_target="$(runtime_host_target 2>/dev/null)"
  if [ "$target" = "$host_target" ] && runtime_is_runnable_target "$target"; then
    if ! runtime_probe "$stage_root" "$target" "$key" "$asset" "$_PIN_LOVE"; then
      rm -rf -- "$tmpdir"
      _runtime_lock_release "$lockdir"
      _runtime_canonical_failure "$target" "canonical runtime probe failed for target $target"
      return 1
    fi
  fi
  _runtime_write_receipt "$stage_root" "$key" "$asset" "$_PIN_LOVE" "$target" "canonical" "$archive_sha"
  if ! validated_love="$(runtime_validate_install "$stage_root" "$target" "$key" "$asset" "canonical" "$archive_sha" 2>/dev/null)"; then
    rm -rf -- "$tmpdir"
    _runtime_lock_release "$lockdir"
    _runtime_canonical_failure "$target" "canonical runtime receipt validation failed for target $target"
    return 1
  fi
  if [ -e "$final_root" ] || [ -L "$final_root" ]; then
    rm -rf -- "$tmpdir"
    _runtime_lock_release "$lockdir"
    _runtime_canonical_failure "$target" "canonical runtime installation already exists: $final_root"
    return 1
  fi
  if ! mv -- "$stage_root" "$final_root"; then
    rm -rf -- "$tmpdir"
    _runtime_lock_release "$lockdir"
    _runtime_canonical_failure "$target" "cannot publish canonical runtime installation for target $target"
    return 1
  fi
  rm -rf -- "$tmpdir"
  _RESOLVED_ROOT="$final_root"
  _runtime_lock_release "$lockdir"
  return 0
}

# Resolves TARGET into _RESOLVED_ROOT. Returns 0, 2 for invalid
# input/configuration, or 1 for an operation failure.
_runtime_resolve() {
  local target="$1"
  _RESOLVED_ROOT=""
  local key="" asset=""
  if ! key="$(native_key "$PORTEMON_RUNTIME_REPO_ROOT" 2>/dev/null)"; then
    printf 'cannot fingerprint the native runtime inputs\n' >&2
    return 2
  fi
  if ! asset="$(asset_key "$PORTEMON_RUNTIME_REPO_ROOT" 2>/dev/null)"; then
    printf 'cannot fingerprint the asset contract source\n' >&2
    return 2
  fi
  _RESOLVED_KEY="$key"
  _RESOLVED_ASSET="$asset"
  if ! _runtime_load_pin; then
    printf 'canonical declaration is invalid; fix runtime/canonical.tsv before launching\n' >&2
    return 2
  fi
  local local_status=0
  _runtime_local_status "$target" "$key" "$asset"
  local_status=$?
  if [ "$local_status" -eq 0 ]; then
    return 0
  fi
  if [ "$local_status" -eq 2 ]; then
    printf 'local runtime installation for target %s is invalid; remove %s and retry\n' "$target" "$(_runtime_local_root "$target" "$key")" >&2
    return 2
  fi
  if [ -z "$_PIN_NONE" ] && [ "$_PIN_INPUT" = "$key" ]; then
    if [ "$_PIN_ASSET" != "$asset" ]; then
      printf 'canonical declaration asset digest does not match the current contract source; recover with an explicit source build: scripts/runtime.sh build --target %s\n' "$target" >&2
      return 2
    fi
    _runtime_canonical_install "$target" "$key" "$asset"
    return $?
  fi
  if [ "${PORTEMON_RUNTIME_CANONICAL_ONLY:-}" = "1" ]; then
    printf 'canonical pre-built runtime required for target %s but the pin does not match the current native inputs; publish a canonical runtime release and commit its pin\n' "$target" >&2
    return 2
  fi
  _runtime_source_build "$target" "$key" "$asset"
  return $?
}

_runtime_usage_error() {
  printf 'runtime: %s\n' "$1" >&2
  return 2
}

# Parses "[--target ID]" from "$@"; sets _PARSE_TARGET/_PARSE_HAS_TARGET.
_runtime_parse_optional_target() {
  _PARSE_TARGET=""
  _PARSE_HAS_TARGET=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --target)
        if [ -n "$_PARSE_HAS_TARGET" ] || [ $# -lt 2 ]; then
          return 1
        fi
        _PARSE_TARGET="$2"
        _PARSE_HAS_TARGET="1"
        shift 2
        ;;
      *)
        return 1
        ;;
    esac
  done
  return 0
}

_runtime_target_or_default() {
  if [ -n "$_PARSE_HAS_TARGET" ]; then
    printf '%s\n' "$_PARSE_TARGET"
    return 0
  fi
  runtime_host_target
}

_runtime_main() {
  local command="${1:-}"
  if [ $# -gt 0 ]; then
    shift
  fi
  local -a _runtime_orig_argv=("$command" "$@")
  trap '_runtime_release_all_locks' EXIT
  case "$command" in
    key)
      if [ $# -ne 0 ]; then _runtime_usage_error "key takes no arguments"; return 2; fi
      local value=""
      if ! value="$(native_key "$PORTEMON_RUNTIME_REPO_ROOT")"; then return 2; fi
      printf '%s\n' "$value"
      ;;
    asset-key)
      if [ $# -ne 0 ]; then _runtime_usage_error "asset-key takes no arguments"; return 2; fi
      local value=""
      if ! value="$(asset_key "$PORTEMON_RUNTIME_REPO_ROOT")"; then return 2; fi
      printf '%s\n' "$value"
      ;;
    producer-key)
      if [ $# -ne 0 ]; then _runtime_usage_error "producer-key takes no arguments"; return 2; fi
      local value=""
      if ! value="$(producer_key "$PORTEMON_RUNTIME_REPO_ROOT")"; then return 2; fi
      printf '%s\n' "$value"
      ;;
    ensure)
      if ! _runtime_parse_optional_target "$@"; then _runtime_usage_error "usage: ensure [--target ID]"; return 2; fi
      local target=""
      if ! target="$(_runtime_target_or_default)"; then _runtime_usage_error "unsupported host for the runtime command"; return 2; fi
      if ! runtime_is_known_target "$target"; then _runtime_usage_error "unknown runtime target: $target"; return 2; fi
      _runtime_resolve "$target"
      local code=$?
      if [ "$code" -ne 0 ]; then return "$code"; fi
      printf '%s\n' "$_RESOLVED_ROOT"
      ;;
    build)
      if ! _runtime_parse_optional_target "$@"; then _runtime_usage_error "usage: build --target ID"; return 2; fi
      if [ -z "$_PARSE_HAS_TARGET" ]; then _runtime_usage_error "build requires --target ID"; return 2; fi
      local target="$_PARSE_TARGET"
      if ! runtime_is_known_target "$target"; then _runtime_usage_error "unknown runtime target: $target"; return 2; fi
      local key="" asset=""
      if ! key="$(native_key "$PORTEMON_RUNTIME_REPO_ROOT" 2>/dev/null)"; then printf 'cannot fingerprint the native runtime inputs\n' >&2; return 2; fi
      if ! asset="$(asset_key "$PORTEMON_RUNTIME_REPO_ROOT" 2>/dev/null)"; then printf 'cannot fingerprint the asset contract source\n' >&2; return 2; fi
      _runtime_source_build "$target" "$key" "$asset"
      local code=$?
      if [ "$code" -ne 0 ]; then return "$code"; fi
      printf '%s\n' "$_RESOLVED_ROOT"
      ;;
    needs-build)
      if ! _runtime_parse_optional_target "$@"; then _runtime_usage_error "usage: needs-build [--target ID]"; return 2; fi
      local target=""
      if ! target="$(_runtime_target_or_default)"; then _runtime_usage_error "unsupported host for the runtime command"; return 2; fi
      if ! runtime_is_known_target "$target"; then _runtime_usage_error "unknown runtime target: $target"; return 2; fi
      local key="" asset=""
      if ! key="$(native_key "$PORTEMON_RUNTIME_REPO_ROOT" 2>/dev/null)"; then printf 'cannot fingerprint the native runtime inputs\n' >&2; return 2; fi
      if ! asset="$(asset_key "$PORTEMON_RUNTIME_REPO_ROOT" 2>/dev/null)"; then printf 'cannot fingerprint the asset contract source\n' >&2; return 2; fi
      if ! _runtime_load_pin; then printf 'canonical declaration is invalid\n' >&2; return 2; fi
      _runtime_local_status "$target" "$key" "$asset"
      local status=$?
      if [ "$status" -eq 0 ]; then return 1; fi
      if [ "$status" -eq 2 ]; then printf 'local runtime installation is invalid\n' >&2; return 2; fi
      if [ -z "$_PIN_NONE" ] && [ "$_PIN_INPUT" = "$key" ]; then
        if [ "$_PIN_ASSET" != "$asset" ]; then printf 'canonical declaration asset digest does not match\n' >&2; return 2; fi
        return 1
      fi
      return 0
      ;;
    exec)
      local target="" rest_args=""
      _PARSE_TARGET=""; _PARSE_HAS_TARGET=""
      while [ $# -gt 0 ]; do
        case "$1" in
          --target)
            if [ -n "$_PARSE_HAS_TARGET" ] || [ $# -lt 2 ]; then _runtime_usage_error "usage: exec [--target ID] -- ARGS..."; return 2; fi
            _PARSE_TARGET="$2"; _PARSE_HAS_TARGET="1"; shift 2 ;;
          --)
            shift
            break
            ;;
          *)
            _runtime_usage_error "usage: exec [--target ID] -- ARGS..."
            return 2
            ;;
        esac
      done
      # The loop breaks at "--" (after shifting past it) or exhausts
      # "$@"; either way "$@" now holds what followed the separator,
      # and it is empty when no child argument was given, which the
      # check below rejects.
      if [ $# -eq 0 ]; then
        _runtime_usage_error "exec requires -- followed by a command argument"
        return 2
      fi
      if [ -n "$_PARSE_HAS_TARGET" ]; then
        target="$_PARSE_TARGET"
      else
        if ! target="$(runtime_host_target)"; then _runtime_usage_error "unsupported host for the runtime command"; return 2; fi
      fi
      if ! runtime_is_known_target "$target"; then _runtime_usage_error "unknown runtime target: $target"; return 2; fi
      if ! runtime_is_runnable_target "$target"; then _runtime_usage_error "runtime target $target is not a runnable desktop host"; return 2; fi
      local host_target=""
      host_target="$(runtime_host_target 2>/dev/null)"
      if [ "$target" != "$host_target" ]; then _runtime_usage_error "runtime target $target does not match this host"; return 2; fi
      _runtime_resolve "$target"
      local code=$?
      if [ "$code" -ne 0 ]; then return "$code"; fi
      local producer=""
      if ! producer="$(producer_key "$PORTEMON_RUNTIME_REPO_ROOT" 2>/dev/null)"; then printf 'cannot fingerprint the producer sources\n' >&2; return 2; fi
      PORTEMON_RUNTIME_INPUT_DIGEST="$_RESOLVED_KEY"
      PORTEMON_PRODUCER_DIGEST="$producer"
      PORTEMON_ASSET_CONTRACT_DIGEST="$_RESOLVED_ASSET"
      export PORTEMON_RUNTIME_INPUT_DIGEST PORTEMON_PRODUCER_DIGEST PORTEMON_ASSET_CONTRACT_DIGEST
      local relpath=""
      relpath="$(_runtime_executable_relpath "$target")"
      local exe="$_RESOLVED_ROOT/$relpath"
      if [ ! -x "$exe" ]; then
        printf 'runtime host is not executable: %s\n' "$exe" >&2
        return 1
      fi
      _runtime_release_all_locks
      trap - EXIT
      if [ "$(uname -s)" = "Darwin" ] && [ -n "${XDG_DATA_HOME:-}" ]; then
        case "$XDG_DATA_HOME" in
          /*) ;;
          *) printf 'runtime: XDG_DATA_HOME must be an absolute path\n' >&2; return 2 ;;
        esac
        mkdir -p -- "$XDG_DATA_HOME"
        exec env HOME="$XDG_DATA_HOME" "$exe" "$@"
      fi
      exec "$exe" "$@"
      ;;
    changes)
      if ! command -v runtime_changes >/dev/null 2>&1; then printf 'native gate helper is unavailable: scripts/lib/runtime-gates.sh\n' >&2; return 2; fi
      runtime_changes "$@"
      return $?
      ;;
    format-changed)
      if ! command -v runtime_format_changed >/dev/null 2>&1; then printf 'native gate helper is unavailable: scripts/lib/runtime-gates.sh\n' >&2; return 2; fi
      if [ $# -eq 0 ]; then
        runtime_format_changed
        return $?
      elif [ $# -eq 1 ] && [ "$1" = "--check" ]; then
        runtime_format_changed --check
        return $?
      else
        _runtime_usage_error "usage: format-changed [--check]"
        return 2
      fi
      ;;
    format-all)
      if _runtime_container_applies ""; then _runtime_container_run "${_runtime_orig_argv[@]}"; return $?; fi
      if ! command -v runtime_format_all >/dev/null 2>&1; then printf 'native gate helper is unavailable: scripts/lib/runtime-gates.sh\n' >&2; return 2; fi
      if [ $# -eq 1 ] && [ "$1" = "--check" ]; then
        runtime_format_all --check
        return $?
      else
        _runtime_usage_error "usage: format-all --check"
        return 2
      fi
      ;;
    check)
      if _runtime_container_applies ""; then _runtime_container_run "${_runtime_orig_argv[@]}"; return $?; fi
      if [ $# -ne 0 ]; then _runtime_usage_error "check takes no arguments"; return 2; fi
      if ! command -v runtime_check >/dev/null 2>&1; then printf 'native check helper is unavailable: scripts/lib/runtime-gates.sh\n' >&2; return 2; fi
      runtime_check
      return $?
      ;;
    test)
      if _runtime_container_applies ""; then _runtime_container_run "${_runtime_orig_argv[@]}"; return $?; fi
      local sanitizers="" thread_sanitizers=""
      while [ $# -gt 0 ]; do
        case "$1" in
          --sanitizers)
            if [ -n "$sanitizers" ] || [ -n "$thread_sanitizers" ]; then _runtime_usage_error "usage: test [--sanitizers|--thread-sanitizers]"; return 2; fi
            sanitizers="1"; shift ;;
          --thread-sanitizers)
            if [ -n "$sanitizers" ] || [ -n "$thread_sanitizers" ]; then _runtime_usage_error "usage: test [--sanitizers|--thread-sanitizers]"; return 2; fi
            thread_sanitizers="1"; shift ;;
          *)
            _runtime_usage_error "usage: test [--sanitizers|--thread-sanitizers]"
            return 2 ;;
        esac
      done
      if ! command -v runtime_test >/dev/null 2>&1; then printf 'native test helper is unavailable: scripts/lib/runtime-gates.sh\n' >&2; return 2; fi
      if [ -n "$thread_sanitizers" ]; then
        runtime_test --thread-sanitizers
      elif [ -n "$sanitizers" ]; then
        runtime_test --sanitizers
      else
        runtime_test
      fi
      return $?
      ;;
    fuzz)
      if _runtime_container_applies ""; then _runtime_container_run "${_runtime_orig_argv[@]}"; return $?; fi
      if ! command -v runtime_fuzz >/dev/null 2>&1; then printf 'native fuzz helper is unavailable: scripts/lib/runtime-gates.sh\n' >&2; return 2; fi
      if [ $# -gt 1 ]; then _runtime_usage_error "usage: fuzz [SECONDS]"; return 2; fi
      runtime_fuzz "$@"
      return $?
      ;;
    *)
      _runtime_usage_error "unknown runtime command: ${command:-<none>}"
      return 2
      ;;
  esac
  return 0
}

if [ "${BASH_SOURCE[0]:-}" = "${0:-}" ]; then
  _runtime_main "$@"
  exit $?
fi
