# Pinned native source construction and per-target CMake builds.
# Sourcing this file only defines helpers. runtime_build TARGET PROFILE
# KEY ASSET builds (or reuses) the persistent workspace for the target,
# prints the staged production root (release profile) or the test
# workspace (host-test profiles) on stdout, and logs everything else to
# stderr. It never creates distribution archives and never selects or
# publishes an installation; the caller validates and publishes.

_BUILDER_LOCK_LIST=""

_builder_repo_root() {
  if [ -n "${PORTEMON_RUNTIME_REPO_ROOT:-}" ] && [ -d "$PORTEMON_RUNTIME_REPO_ROOT" ]; then
    printf '%s\n' "$PORTEMON_RUNTIME_REPO_ROOT"
    return 0
  fi
  local here
  here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]:-$0}")/../.." 2>/dev/null && pwd)"
  printf '%s\n' "$here"
}

_builder_log() {
  printf 'runtime-build: %s\n' "$*" >&2
}

_builder_run() {
  printf '+ %s\n' "$*" >&2
  "$@" 1>&2
}

_builder_lock_owned_here() {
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

_builder_lock_acquire() {
  local lockdir="$1" timeout="$2" waited=0
  mkdir -p -- "$(dirname -- "$lockdir")" || return 1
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
      printf 'timed out waiting for build lock %s; if no runtime build is running, remove that lock directory and retry\n' "$lockdir" >&2
      return 1
    fi
    sleep 1
    waited=$((waited + 1))
  done
  printf 'pid\t%s\n' "${BASHPID:-$$}" > "$lockdir/owner" 2>/dev/null
  _BUILDER_LOCK_LIST="$_BUILDER_LOCK_LIST|$lockdir|"
  # Register with the command owner's lock list too, when that owner
  # sourced this file, so its EXIT cleanup covers builder locks held
  # in the main shell.
  _LOCK_HELD_LIST="${_LOCK_HELD_LIST:-}|$lockdir|"
  _builder_install_lock_traps
  return 0
}

_builder_lock_release() {
  local lockdir="$1"
  case "$_BUILDER_LOCK_LIST" in
    *"|$lockdir|"*)
      rm -rf -- "$lockdir"
      local remaining="$_BUILDER_LOCK_LIST" one kept=""
      while [ -n "$remaining" ]; do
        remaining="${remaining#|}"
        [ -n "$remaining" ] || break
        one="${remaining%%|*}"
        remaining="${remaining#*|}"
        if [ "$one" != "$lockdir" ]; then
          kept="$kept|$one|"
        fi
      done
      _BUILDER_LOCK_LIST="$kept"
      ;;
  esac
  if declare -F _runtime_lock_release >/dev/null 2>&1; then
    _runtime_lock_release "$lockdir"
  fi
  return 0
}

_builder_release_all_locks() {
  local remaining="$_BUILDER_LOCK_LIST" one=""
  while [ -n "$remaining" ]; do
    remaining="${remaining#|}"
    [ -n "$remaining" ] || break
    one="${remaining%%|*}"
    remaining="${remaining#*|}"
    if _builder_lock_owned_here "$one"; then
      rm -rf -- "$one"
    fi
  done
  _BUILDER_LOCK_LIST=""
  if declare -F _runtime_release_all_locks >/dev/null 2>&1; then
    _runtime_release_all_locks
  fi
}

# Builder locks are often acquired inside a command-substitution
# subshell (runtime_build prints the staged root), where the main
# shell's EXIT trap cannot reach them. Installing the cleanup here
# makes the acquiring shell release its builder locks on exit or
# interruption however it was entered.
_builder_install_lock_traps() {
  trap '_builder_release_all_locks' EXIT
  trap '_builder_release_all_locks; exit 130' INT
  trap '_builder_release_all_locks; exit 143' TERM
}

_builder_jobs() {
  if [ -n "${CMAKE_BUILD_PARALLEL_LEVEL:-}" ]; then
    case "$CMAKE_BUILD_PARALLEL_LEVEL" in
      *[!0-9]*|"")
        printf 'CMAKE_BUILD_PARALLEL_LEVEL must be a positive integer\n' >&2
        return 1 ;;
    esac
    printf '%s\n' "$CMAKE_BUILD_PARALLEL_LEVEL"
    return 0
  fi
  local cpus="" mem_kb="" jobs_mem=0 jobs=4
  if command -v nproc >/dev/null 2>&1; then
    cpus="$(nproc 2>/dev/null)"
  elif command -v getconf >/dev/null 2>&1; then
    cpus="$(getconf _NPROCESSORS_ONLN 2>/dev/null)"
  elif command -v sysctl >/dev/null 2>&1; then
    cpus="$(sysctl -n hw.ncpu 2>/dev/null)"
  fi
  if [ -r /proc/meminfo ]; then
    mem_kb="$(awk '/^MemAvailable:/ {print $2; exit}' /proc/meminfo 2>/dev/null)"
  fi
  case "$cpus" in *[!0-9]*|"") cpus="" ;; esac
  case "$mem_kb" in *[!0-9]*|"") mem_kb="" ;; esac
  if [ -n "$mem_kb" ]; then
    # About 1.5 GiB of headroom per parallel compile job.
    jobs_mem=$((mem_kb / 1572864))
    if [ "$jobs_mem" -lt 1 ]; then
      jobs_mem=1
    fi
  fi
  if [ -n "$cpus" ] && [ -n "$mem_kb" ]; then
    if [ "$jobs_mem" -lt "$cpus" ]; then jobs="$jobs_mem"; else jobs="$cpus"; fi
  elif [ -n "$mem_kb" ]; then
    jobs="$jobs_mem"
  elif [ -n "$cpus" ]; then
    if [ "$cpus" -lt 4 ]; then jobs="$cpus"; else jobs=4; fi
  fi
  if [ "$jobs" -lt 1 ]; then
    jobs=1
  fi
  printf '%s\n' "$jobs"
}

_builder_require_cmake() {
  if ! command -v cmake >/dev/null 2>&1; then
    printf 'native build requires CMake 3.20 or newer; install CMake and put it on PATH\n' >&2
    return 1
  fi
  local version major minor
  version="$(cmake --version 2>/dev/null | head -n 1 | awk '{print $3}')"
  major="${version%%.*}"
  minor="${version#*.}"
  minor="${minor%%.*}"
  case "$major" in *[!0-9]*|"") printf 'cannot determine the CMake version\n' >&2; return 1 ;; esac
  case "$minor" in *[!0-9]*|"") minor=0 ;; esac
  if [ "$major" -lt 3 ] || { [ "$major" -eq 3 ] && [ "$minor" -lt 20 ]; }; then
    printf 'native build requires CMake 3.20 or newer (found %s)\n' "$version" >&2
    return 1
  fi
  return 0
}

_builder_require_exact_llvm() {
  local tool="$1"
  if ! command -v "$tool" >/dev/null 2>&1; then
    printf 'native build requires pinned LLVM 20.1.8 %s; install LLVM 20.1.8 and put it on PATH\n' "$tool" >&2
    return 1
  fi
  local out
  out="$("$tool" --version 2>/dev/null)"
  case "$out" in
    *"20.1.8"*) return 0 ;;
  esac
  printf 'native build requires pinned LLVM 20.1.8 %s; install LLVM 20.1.8 and put it on PATH\n' "$tool" >&2
  return 1
}

_builder_require_tool() {
  local tool="$1" hint="$2"
  if ! command -v "$tool" >/dev/null 2>&1; then
    printf 'native build requires %s: %s\n' "$tool" "$hint" >&2
    return 1
  fi
  return 0
}

_builder_signature() {
  local target="$1" text="" tmp=""
  case "$target" in
    linux-x86_64)
      text="linux|$(command -v clang 2>/dev/null)|$(clang --version 2>/dev/null | head -n 1)|$(command -v clang++ 2>/dev/null)|$(clang++ --version 2>/dev/null | head -n 1)|$(command -v cmake 2>/dev/null)|$(cmake --version 2>/dev/null | head -n 1)|Ninja"
      ;;
    windows-x86_64)
      text="windows|$(command -v cl 2>/dev/null)|$(command -v cmake 2>/dev/null)|$(cmake --version 2>/dev/null | head -n 1)|Visual Studio 17 2022|x64|${WindowsSDKVersion:-}"
      ;;
    macos-universal|ios-arm64|ios-simulator-arm64|ios-simulator-x86_64)
      text="apple-$target|$(xcrun --sdk "$(case "$target" in macos-universal) printf macosx;; ios-arm64) printf iphoneos;; *) printf iphonesimulator;; esac)" --show-sdk-path 2>/dev/null)|$(xcrun --sdk "$(case "$target" in macos-universal) printf macosx;; ios-arm64) printf iphoneos;; *) printf iphonesimulator;; esac)" --show-sdk-version 2>/dev/null)|$(command -v cmake 2>/dev/null)|$(cmake --version 2>/dev/null | head -n 1)|Xcode"
      ;;
    android-*)
      local ndk_root="${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-}}"
      text="android|${ndk_root}|$(awk '/^Pkg.Revision/ {print; exit}' "$ndk_root/source.properties" 2>/dev/null)|$(command -v cmake 2>/dev/null)|$(cmake --version 2>/dev/null | head -n 1)"
      ;;
    *)
      return 1
      ;;
  esac
  tmp="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-signature.XXXXXX")" || return 1
  printf '%s\n' "$text" > "$tmp"
  local digest
  digest="$(sha256_file "$tmp")" || { rm -f -- "$tmp"; return 1; }
  rm -f -- "$tmp"
  printf '%s\n' "${digest:0:16}"
}

_builder_workspace() {
  local repo target profile
  repo="$(_builder_repo_root)"
  target="$1"; profile="$2"
  local signature
  signature="$(_builder_signature "$target")" || return 1
  printf '%s/tmp/runtime/build/%s/%s/%s\n' "$repo" "$target" "$profile" "$signature"
}

# --- pins -----------------------------------------------------------------

_PIN_ROW_FILE=""
_pins_query() {
  local mode="$1" pin_target="${2:-}"
  _PIN_ROW_FILE="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-pins.XXXXXX")" || return 1
  local repo script
  repo="$(_builder_repo_root)"
  script="$repo/scripts/lib/runtime-pins.cmake"
  if [ ! -f "$script" ]; then
    printf 'dependency pin helper is missing: scripts/lib/runtime-pins.cmake\n' >&2
    rm -f -- "$_PIN_ROW_FILE"
    return 1
  fi
  if [ -n "$pin_target" ]; then
    cmake -DMODE="$mode" -DPIN_TARGET="$pin_target" -DOUTPUT_FILE="$_PIN_ROW_FILE" -P "$script" 1>&2 || { rm -f -- "$_PIN_ROW_FILE"; return 1; }
  else
    cmake -DMODE="$mode" -DOUTPUT_FILE="$_PIN_ROW_FILE" -P "$script" 1>&2 || { rm -f -- "$_PIN_ROW_FILE"; return 1; }
  fi
  return 0
}

_pins_read_rows() {
  # Sets globals for the row whose first field matches $1.
  local wanted="$1" f1="" f2="" f3="" f4="" f5="" f6=""
  local tab cr
  tab="$(printf '\t')"
  cr="$(printf '\r')"
  _PIN_F2=""; _PIN_F3=""; _PIN_F4=""; _PIN_F5=""
  while IFS="$tab" read -r f1 f2 f3 f4 f5 f6 || [ -n "$f1" ]; do
    # The pins helper runs under CMake, which writes CRLF row endings on
    # Windows; bash read keeps the carriage return on the last field.
    f1="${f1%$cr}"; f2="${f2%$cr}"; f3="${f3%$cr}"
    f4="${f4%$cr}"; f5="${f5%$cr}"; f6="${f6%$cr}"
    if [ "$f1" = "$wanted" ] && [ -z "$f6" ]; then
      _PIN_F2="$f2"; _PIN_F3="$f3"; _PIN_F4="$f4"; _PIN_F5="$f5"
      return 0
    fi
  done < "$_PIN_ROW_FILE"
  return 1
}

# --- verified source staging ----------------------------------------------

_builder_tree_digest() {
  local dir="$1"
  local scan records sorted
  scan="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-tree-scan.XXXXXX")" || return 1
  records="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-tree-records.XXXXXX")" || { rm -f -- "$scan"; return 1; }
  sorted="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-tree-sorted.XXXXXX")" || { rm -f -- "$scan" "$records"; return 1; }
  if ! find "$dir" -mindepth 1 -print0 > "$scan" 2>/dev/null; then
    rm -f -- "$scan" "$records" "$sorted"
    return 1
  fi
  local path rel
  while IFS= read -r -d '' path; do
    rel="${path#"$dir"/}"
    case "$rel" in
      .portemon-source-pin|.portemon-source-pin.json|.portemon-runtime-source.json|.portemon-pin.json)
        continue ;;
    esac
    if [ -L "$path" ]; then
      printf 'staged source contains a symbolic link: %s\n' "$rel" >&2
      rm -f -- "$scan" "$records" "$sorted"
      return 1
    fi
    if [ -d "$path" ]; then
      continue
    fi
    if [ ! -f "$path" ]; then
      printf 'staged source contains a non-regular entry: %s\n' "$rel" >&2
      rm -f -- "$scan" "$records" "$sorted"
      return 1
    fi
    printf '%s\0' "$rel" >> "$sorted"
  done < "$scan"
  rm -f -- "$scan"
  local sorted_records
  sorted_records="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-tree-sorted-records.XXXXXX")" || { rm -f -- "$records" "$sorted"; return 1; }
  LC_ALL=C sort -z -- "$sorted" > "$sorted_records" 2>/dev/null || { rm -f -- "$records" "$sorted" "$sorted_records"; return 1; }
  rm -f -- "$sorted"
  while IFS= read -r -d '' rel; do
    local digest=""
    digest="$(sha256_file "$dir/$rel")" || { rm -f -- "$records" "$sorted_records"; return 1; }
    printf '%s\t%s\n' "$rel" "$digest" >> "$records"
  done < "$sorted_records"
  rm -f -- "$sorted_records"
  sha256_file "$records"
  local code=$?
  rm -f -- "$records"
  return $code
}

_builder_marker_get() {
  # MARKER KEY -> second field of "key<TAB>value" row, or empty.
  local marker="$1" wanted="$2" f1="" f2=""
  local tab
  tab="$(printf '\t')"
  while IFS="$tab" read -r f1 f2 || [ -n "$f1" ]; do
    if [ "$f1" = "$wanted" ]; then
      printf '%s\n' "$f2"
      return 0
    fi
  done < "$marker"
  return 1
}

_ensure_archive_file() {
  # NAME URL SHA BYTES -> _ARCHIVE_PATH
  local name="$1" url="$2" sha="$3" bytes="$4"
  local cache archives suffix
  cache="$(runtime_cache_root)" || return 1
  archives="$cache/sources/archives"
  mkdir -p -- "$archives" || return 1
  case "$url" in
    *.tar.gz) suffix=".tar.gz" ;;
    *.tar.bz2) suffix=".tar.bz2" ;;
    *.tgz) suffix=".tgz" ;;
    *.hpp) suffix=".hpp" ;;
    *) suffix=".bin" ;;
  esac
  _ARCHIVE_PATH="$archives/$sha$suffix"
  if [ -f "$_ARCHIVE_PATH" ] && [ ! -L "$_ARCHIVE_PATH" ]; then
    local actual=""
    actual="$(sha256_file "$_ARCHIVE_PATH")" || actual=""
    if [ "$actual" = "$sha" ]; then
      if [ -z "$bytes" ] || [ "$(stat -c %s "$_ARCHIVE_PATH" 2>/dev/null || stat -f %z "$_ARCHIVE_PATH" 2>/dev/null)" = "$bytes" ]; then
        return 0
      fi
    fi
    rm -f -- "$_ARCHIVE_PATH"
  fi
  if ! command -v curl >/dev/null 2>&1; then
    printf 'native build requires curl to fetch pinned source %s: install curl\n' "$name" >&2
    return 1
  fi
  local tmp=""
  tmp="$(mktemp "$archives/.download-$name.XXXXXX")" || return 1
  local curl_tmp=""
  curl_tmp="$(_native_path "$tmp")"
  if ! curl -fsSL --retry 2 -o "$curl_tmp" "$url"; then
    printf 'download failed for pinned source %s: %s\n' "$name" "$url" >&2
    rm -f -- "$tmp"
    return 1
  fi
  local actual=""
  actual="$(sha256_file "$tmp")" || actual=""
  if [ "$actual" != "$sha" ]; then
    local downloaded_size=""
    downloaded_size="$(stat -c %s "$tmp" 2>/dev/null || stat -f %z "$tmp" 2>/dev/null || printf '?')"
    printf 'pinned source %s does not match its SHA-256 pin (expected %s, got %s, %s bytes from %s)\n' "$name" "$sha" "$actual" "$downloaded_size" "$url" >&2
    rm -f -- "$tmp"
    return 1
  fi
  if [ -n "$bytes" ]; then
    local size=""
    size="$(stat -c %s "$tmp" 2>/dev/null || stat -f %z "$tmp" 2>/dev/null)"
    if [ "$size" != "$bytes" ]; then
      printf 'pinned source %s does not match its pinned size\n' "$name" >&2
      rm -f -- "$tmp"
      return 1
    fi
  fi
  mv -- "$tmp" "$_ARCHIVE_PATH" || { rm -f -- "$tmp"; return 1; }
  return 0
}

# _stage_verified_source NAME IDENTITY URL SHA BYTES EXPECTED_FILE TOP|-
# Sets _STAGED_SOURCE. Ordinary archives must contain only regular
# files and directories below one top-level directory (or at the root
# when TOP is "-").
_stage_verified_source() {
  local name="$1" identity="$2" url="$3" sha="$4" bytes="$5" expected="$6" top="$7"
  local cache sources dest
  cache="$(runtime_cache_root)" || return 1
  sources="$cache/sources"
  dest="$sources/$name-$identity"
  mkdir -p -- "$sources" || return 1
  local lockdir="$sources/.stage-$name-$identity.lock"
  if ! _builder_lock_acquire "$lockdir" 3600; then
    return 1
  fi
  local status=0
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    if [ -L "$dest" ] || [ ! -d "$dest" ] || [ ! -f "$dest/.portemon-source-pin" ] || [ ! -f "$dest/$expected" ]; then
      status=1
    else
      local marker_sha="" marker_tree="" actual_tree=""
      marker_sha="$(_builder_marker_get "$dest/.portemon-source-pin" archive)"
      marker_tree="$(_builder_marker_get "$dest/.portemon-source-pin" tree)"
      if [ "$marker_sha" != "$sha" ]; then
        status=1
      else
        actual_tree="$(_builder_tree_digest "$dest")" || status=1
        if [ "$actual_tree" != "$marker_tree" ]; then
          status=1
        fi
      fi
    fi
    if [ "$status" -eq 0 ]; then
      _STAGED_SOURCE="$dest"
      _builder_lock_release "$lockdir"
      return 0
    fi
    _builder_log "recreating staged source $name-$identity from its pin"
  fi
  _ensure_archive_file "$name" "$url" "$sha" "$bytes" || { _builder_lock_release "$lockdir"; return 1; }
  local stage_tmp extract_root
  stage_tmp="$(mktemp -d "$sources/.stage-$name.XXXXXX")" || { _builder_lock_release "$lockdir"; return 1; }
  extract_root="$stage_tmp/extract"
  mkdir -p -- "$extract_root" || { rm -rf -- "$stage_tmp"; _builder_lock_release "$lockdir"; return 1; }
  local listing=""
  listing="$stage_tmp/members.txt"
  if ! tar -tf "$_ARCHIVE_PATH" > "$listing" 2>/dev/null; then
    printf 'pinned source %s is not a readable archive\n' "$name" >&2
    rm -rf -- "$stage_tmp"; _builder_lock_release "$lockdir"; return 1
  fi
  local entry
  while IFS= read -r entry || [ -n "$entry" ]; do
    case "$entry" in
      /*|../*|*/../*|*/..|*\\*)
        printf 'pinned source %s contains an unsafe member: %s\n' "$name" "$entry" >&2
        rm -rf -- "$stage_tmp"; _builder_lock_release "$lockdir"; return 1 ;;
    esac
  done < "$listing"
  if ! tar -xf "$_ARCHIVE_PATH" -C "$extract_root" 2>/dev/null; then
    printf 'pinned source %s cannot be extracted\n' "$name" >&2
    rm -rf -- "$stage_tmp"; _builder_lock_release "$lockdir"; return 1
  fi
  local tree=""
  if [ "$top" != "-" ]; then
    if [ ! -d "$extract_root/$top" ]; then
      printf 'pinned source %s has an unexpected archive layout\n' "$name" >&2
      rm -rf -- "$stage_tmp"; _builder_lock_release "$lockdir"; return 1
    fi
    tree="$extract_root/$top"
  else
    # Archives rooted at a single top-level directory are unwrapped.
    local top_count=0 top_name=""
    local top_scan=""
    top_scan="$stage_tmp/top-scan.txt"
    if find "$extract_root" -mindepth 1 -maxdepth 1 > "$top_scan" 2>/dev/null; then
      top_count="$(wc -l < "$top_scan" | tr -d ' ')"
      top_name="$(head -n 1 "$top_scan")"
    fi
    rm -f -- "$top_scan"
    if [ "$top_count" = "1" ] && [ -d "$top_name" ] && [ ! -L "$top_name" ]; then
      tree="$top_name"
    else
      tree="$extract_root"
    fi
  fi
  if [ -L "$tree/$expected" ] || [ ! -f "$tree/$expected" ]; then
    printf 'pinned source %s omitted expected file %s\n' "$name" "$expected" >&2
    rm -rf -- "$stage_tmp"; _builder_lock_release "$lockdir"; return 1
  fi
  local scan_rc=0 scan_file="" scan_path="" scan_rel=""
  scan_file="$stage_tmp/scan.txt"
  find "$tree" -mindepth 1 -print0 > "$scan_file" 2>/dev/null || scan_rc=1
  if [ "$scan_rc" -ne 0 ]; then
    rm -rf -- "$stage_tmp"; _builder_lock_release "$lockdir"; return 1
  fi
  while IFS= read -r -d '' scan_path; do
    scan_rel="${scan_path#"$tree"/}"
    if [ -L "$scan_path" ]; then
      # Archives may carry symlinks that stay inside the tree (for
      # example libtool pages in vendored dependencies); materialize
      # those as copies of their regular-file targets so nothing
      # downstream ever follows a link. Anything escaping the tree,
      # dangling, or pointing at a non-regular entry still fails.
      local link_target="" resolved_target=""
      link_target="$(readlink "$scan_path" 2>/dev/null)" || link_target=""
      case "$link_target" in
        ""|/*)
          printf 'pinned source %s contains an absolute or unresolvable symbolic link: %s\n' "$name" "$scan_rel" >&2
          rm -rf -- "$stage_tmp"; _builder_lock_release "$lockdir"; return 1 ;;
      esac
      resolved_target="$(realpath -m -- "$(dirname -- "$scan_path")/$link_target" 2>/dev/null)" || resolved_target=""
      case "$resolved_target" in
        "$tree"/*) ;;
        *)
          printf 'pinned source %s contains a symbolic link escaping its tree: %s\n' "$name" "$scan_rel" >&2
          rm -rf -- "$stage_tmp"; _builder_lock_release "$lockdir"; return 1 ;;
      esac
      if [ ! -f "$resolved_target" ] || [ -L "$resolved_target" ]; then
        printf 'pinned source %s contains a symbolic link to a non-regular entry: %s\n' "$name" "$scan_rel" >&2
        rm -rf -- "$stage_tmp"; _builder_lock_release "$lockdir"; return 1
      fi
      rm -f -- "$scan_path" || { rm -rf -- "$stage_tmp"; _builder_lock_release "$lockdir"; return 1; }
      cp -p -- "$resolved_target" "$scan_path" || { rm -rf -- "$stage_tmp"; _builder_lock_release "$lockdir"; return 1; }
    fi
    if [ ! -d "$scan_path" ] && [ ! -f "$scan_path" ]; then
      printf 'pinned source %s contains a non-regular entry: %s\n' "$name" "$scan_rel" >&2
      rm -rf -- "$stage_tmp"; _builder_lock_release "$lockdir"; return 1
    fi
  done < "$scan_file"
  local final_tree="$stage_tmp/tree"
  mv -- "$tree" "$final_tree" || { rm -rf -- "$stage_tmp"; _builder_lock_release "$lockdir"; return 1; }
  local tree_digest=""
  tree_digest="$(_builder_tree_digest "$final_tree")" || { rm -rf -- "$stage_tmp"; _builder_lock_release "$lockdir"; return 1; }
  {
    printf 'archive\t%s\n' "$sha"
    printf 'tree\t%s\n' "$tree_digest"
  } > "$final_tree/.portemon-source-pin"
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    local trash=""
    trash="$(mktemp -d "$sources/.trash-$name.XXXXXX")" || { rm -rf -- "$stage_tmp"; _builder_lock_release "$lockdir"; return 1; }
    rmdir -- "$trash" 2>/dev/null
    mv -- "$dest" "$trash" || { rm -rf -- "$stage_tmp"; _builder_lock_release "$lockdir"; return 1; }
    if mv -- "$final_tree" "$dest"; then
      rm -rf -- "$trash"
    else
      mv -- "$trash" "$dest" 2>/dev/null
      rm -rf -- "$stage_tmp"; _builder_lock_release "$lockdir"; return 1
    fi
  else
    mv -- "$final_tree" "$dest" || { rm -rf -- "$stage_tmp"; _builder_lock_release "$lockdir"; return 1; }
  fi
  rm -rf -- "$stage_tmp"
  _STAGED_SOURCE="$dest"
  _builder_lock_release "$lockdir"
  return 0
}

_stage_json_header() {
  _pins_query "dependencies" "$1" || return 1
  if ! _pins_read_rows "nlohmann_json"; then
    rm -f -- "$_PIN_ROW_FILE"; return 1
  fi
  local url="$_PIN_F2" sha="$_PIN_F3" bytes="$_PIN_F4" version="$_PIN_F5"
  rm -f -- "$_PIN_ROW_FILE"
  local cache dest
  cache="$(runtime_cache_root)" || return 1
  dest="$cache/sources/nlohmann_json-$version"
  mkdir -p -- "$cache/sources" || return 1
  local lockdir="$cache/sources/.stage-nlohmann_json-$version.lock"
  _builder_lock_acquire "$lockdir" 3600 || return 1
  _ensure_archive_file "nlohmann_json" "$url" "$sha" "$bytes" || { _builder_lock_release "$lockdir"; return 1; }
  if [ -f "$dest/json.hpp" ] && [ ! -L "$dest/json.hpp" ]; then
    local actual=""
    actual="$(sha256_file "$dest/json.hpp")" || actual=""
    if [ "$actual" = "$sha" ]; then
      _JSON_INCLUDE_DIR="$dest"
      _builder_lock_release "$lockdir"
      return 0
    fi
  fi
  mkdir -p -- "$dest" || { _builder_lock_release "$lockdir"; return 1; }
  local tmp=""
  tmp="$(mktemp "$dest/.json.XXXXXX")" || { _builder_lock_release "$lockdir"; return 1; }
  cp -- "$_ARCHIVE_PATH" "$tmp" || { rm -f -- "$tmp"; _builder_lock_release "$lockdir"; return 1; }
  chmod 644 "$tmp" 2>/dev/null
  mv -- "$tmp" "$dest/json.hpp" || { rm -f -- "$tmp"; _builder_lock_release "$lockdir"; return 1; }
  _JSON_INCLUDE_DIR="$dest"
  _builder_lock_release "$lockdir"
  return 0
}

_stage_common_deps() {
  # TARGET -> _JSON_INCLUDE_DIR, _MBEDTLS_DIR
  local target="$1"
  _stage_json_header "$target" || return 1
  _pins_query "dependencies" "$target" || return 1
  if ! _pins_read_rows "mbedtls_digest"; then
    rm -f -- "$_PIN_ROW_FILE"; return 1
  fi
  local url="$_PIN_F2" sha="$_PIN_F3" bytes="$_PIN_F4" version="$_PIN_F5"
  rm -f -- "$_PIN_ROW_FILE"
  _stage_verified_source "mbedtls_digest" "$version" "$url" "$sha" "$bytes" "library/sha1.c" "mbedtls-$version" || return 1
  _MBEDTLS_DIR="$_STAGED_SOURCE"
  return 0
}

_stage_love() {
  _pins_query "love" || return 1
  if ! _pins_read_rows "love"; then
    rm -f -- "$_PIN_ROW_FILE"; return 1
  fi
  local commit="$_PIN_F2" url="$_PIN_F3" sha="$_PIN_F4"
  rm -f -- "$_PIN_ROW_FILE"
  _LOVE_COMMIT_PIN="$commit"
  _stage_verified_source "love" "$commit" "$url" "$sha" "" "CMakeLists.txt" "-" || return 1
  _LOVE_SOURCE_DIR="$_STAGED_SOURCE"
  return 0
}

_apply_patch_checked() {
  local dir="$1" patch_file="$2" action="$3"
  ( cd "$dir" && patch --dry-run --batch --"$action" --fuzz=0 -p1 -i "$patch_file" ) 1>&2 2>&1 || return 1
  return 0
}

_prepare_patched_love() {
  # VERIFIED_DIR PATCH_FILE DEST_DIR
  local verified="$1" patch_file="$2" dest="$3"
  if ! command -v patch >/dev/null 2>&1; then
    printf 'native build requires patch to apply the pinned runtime patch; install patch\n' >&2
    return 1
  fi
  local patch_sha="" source_tree=""
  patch_sha="$(sha256_file "$patch_file")" || return 1
  source_tree="$(_builder_marker_get "$verified/.portemon-source-pin" tree)"
  if [ -z "$source_tree" ]; then
    source_tree="$(_builder_tree_digest "$verified")" || return 1
  fi
  local marker="$dest/.portemon-runtime-source.json"
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    if [ -L "$dest" ] || [ ! -d "$dest" ] || [ ! -f "$marker" ]; then
      printf 'patched LÖVE source at %s is invalid; remove it and retry\n' "$dest" >&2
      return 1
    fi
    local m_source="" m_patch="" m_tree="" actual_tree=""
    m_source="$(_builder_marker_get "$marker" sourceTree)"
    m_patch="$(_builder_marker_get "$marker" patchSha)"
    m_tree="$(_builder_marker_get "$marker" tree)"
    actual_tree="$(_builder_tree_digest "$dest")" || return 1
    if [ "$m_source" = "$source_tree" ] && [ "$m_patch" = "$patch_sha" ] && [ "$m_tree" = "$actual_tree" ]; then
      if _apply_patch_checked "$dest" "$patch_file" "reverse"; then
        return 0
      fi
    fi
    _builder_log "recreating patched LÖVE source at $dest"
  fi
  mkdir -p -- "$(dirname -- "$dest")" || return 1
  local stage_tmp=""
  stage_tmp="$(mktemp -d "$(dirname -- "$dest")/.patched-love.XXXXXX")" || return 1
  if ! cp -R "$verified/." "$stage_tmp/" 1>&2; then
    rm -rf -- "$stage_tmp"; return 1
  fi
  rm -f -- "$stage_tmp/.portemon-source-pin"
  if ! _apply_patch_checked "$stage_tmp" "$patch_file" "forward"; then
    rm -rf -- "$stage_tmp"; return 1
  fi
  if ! ( cd "$stage_tmp" && patch --batch --forward --fuzz=0 -p1 -i "$patch_file" ) 1>&2; then
    rm -rf -- "$stage_tmp"; return 1
  fi
  if ! _apply_patch_checked "$stage_tmp" "$patch_file" "reverse"; then
    rm -rf -- "$stage_tmp"; return 1
  fi
  local tree_digest=""
  tree_digest="$(_builder_tree_digest "$stage_tmp")" || { rm -rf -- "$stage_tmp"; return 1; }
  {
    printf 'sourceTree\t%s\n' "$source_tree"
    printf 'patchSha\t%s\n' "$patch_sha"
    printf 'tree\t%s\n' "$tree_digest"
  } > "$stage_tmp/.portemon-runtime-source.json"
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    local trash=""
    trash="$(mktemp -d "$(dirname -- "$dest")/.trash-love.XXXXXX")" || { rm -rf -- "$stage_tmp"; return 1; }
    rmdir -- "$trash" 2>/dev/null
    mv -- "$dest" "$trash" || { rm -rf -- "$stage_tmp"; return 1; }
    if mv -- "$stage_tmp" "$dest"; then
      rm -rf -- "$trash"
      return 0
    fi
    mv -- "$trash" "$dest" 2>/dev/null
    rm -rf -- "$stage_tmp"
    return 1
  fi
  mv -- "$stage_tmp" "$dest"
}

_run_host_fixture() {
  local exe="$1" sanitizers="$2"
  local repo fixture_dir tmp project
  repo="$(_builder_repo_root)"
  fixture_dir="$repo/scripts/packaging/runtime-host-test"
  if [ ! -f "$fixture_dir/conf.lua" ] || [ ! -f "$fixture_dir/main.lua" ]; then
    printf 'runtime host-test fixture is missing: scripts/packaging/runtime-host-test\n' >&2
    return 1
  fi
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/portemon-runtime-host-test.XXXXXX")" || return 1
  project="$tmp/project"
  mkdir -p -- "$project" "$tmp/data"
  cp -- "$fixture_dir/conf.lua" "$project/conf.lua"
  cp -- "$fixture_dir/main.lua" "$project/main.lua"
  local waited=0 pid code=0
  (
    cd "$project" || exit 99
    if [ "$sanitizers" = "1" ]; then
      ASAN_OPTIONS="detect_leaks=1:halt_on_error=1" UBSAN_OPTIONS="halt_on_error=1" PORTEMON_RUNTIME_RUN_HOST_TESTS=1 XDG_DATA_HOME="$tmp/data" exec "$exe" "$project" >"$tmp/stdout.log" 2>"$tmp/stderr.log"
    else
      PORTEMON_RUNTIME_RUN_HOST_TESTS=1 XDG_DATA_HOME="$tmp/data" exec "$exe" "$project" >"$tmp/stdout.log" 2>"$tmp/stderr.log"
    fi
  ) &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    sleep 1
    waited=$((waited + 1))
    if [ "$waited" -ge 60 ]; then
      kill "$pid" 2>/dev/null
      sleep 1
      kill -9 "$pid" 2>/dev/null
      wait "$pid" 2>/dev/null
      printf 'runtime host fixture timed out\n' >&2
      rm -rf -- "$tmp"
      return 1
    fi
  done
  wait "$pid" || code=$?
  # Exit 0 alone is not proof the host tests ran (the fixture's
  # love.load also exits 0): require the hook's own summary line.
  if [ "$code" -eq 0 ] && ! grep -q "host tests: 0 failed check(s)" "$tmp/stderr.log"; then
    printf 'runtime host fixture did not report a passing host-tests summary\n' >&2
    cat "$tmp/stderr.log" >&2 2>/dev/null
    rm -rf -- "$tmp"
    return 1
  fi
  if [ "$code" -ne 0 ]; then
    printf 'runtime host fixture exited with status %s\n' "$code" >&2
    cat "$tmp/stderr.log" >&2 2>/dev/null
    rm -rf -- "$tmp"
    return 1
  fi
  rm -rf -- "$tmp"
  return 0
}

_native_path() {
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -m -- "$1"
  else
    printf '%s\n' "$1"
  fi
}

# --- target builds --------------------------------------------------------

_build_linux() {
  local target="$1" profile="$2" key="$3" asset="$4"
  if [ "$(uname -s)" != "Linux" ]; then
    printf 'the linux-x86_64 source build requires a Linux x86_64 host\n' >&2
    return 1
  fi
  case "$(uname -m)" in
    x86_64|amd64) ;;
    *) printf 'the linux-x86_64 source build requires a Linux x86_64 host\n' >&2; return 1 ;;
  esac
  _builder_require_cmake || return 1
  _builder_require_exact_llvm clang || return 1
  _builder_require_exact_llvm clang++ || return 1
  _builder_require_tool ninja "install Ninja for the Linux native build" || return 1
  _builder_require_tool patch "install patch to apply the pinned runtime patch" || return 1
  _stage_love || return 1
  _stage_common_deps "$target" || return 1
  local repo patched patch_file patch_short
  repo="$(_builder_repo_root)"
  patch_file="$repo/scripts/packaging/runtime.patch"
  patch_short="$(sha256_file "$patch_file")" || return 1
  patched="$repo/tmp/runtime/build/linux-x86_64/source/love-$_LOVE_COMMIT_PIN-${patch_short:0:16}"
  _prepare_patched_love "$_LOVE_SOURCE_DIR" "$patch_file" "$patched" || return 1
  local workspace=""
  workspace="$(_builder_workspace "$target" "$profile")" || return 1
  mkdir -p -- "$workspace" || return 1
  local jobs=""
  jobs="$(_builder_jobs)" || return 1
  local build_type="Release" sanitizers="OFF" test_host="OFF" thread_sanitizers="OFF"
  case "$profile" in
    release) ;;
    host-tests-debug) build_type="Debug"; test_host="ON" ;;
    host-tests-release) test_host="ON" ;;
    host-tests-sanitized) test_host="ON"; sanitizers="ON" ;;
    host-tests-tsan) test_host="ON"; thread_sanitizers="ON" ;;
    *) printf 'unsupported Linux build profile: %s\n' "$profile" >&2; return 1 ;;
  esac
  local clang_c="" clang_cxx=""
  clang_c="$(command -v clang)"
  clang_cxx="$(command -v clang++)"
  _builder_run cmake -S "$patched" -B "$workspace" -G Ninja \
    "-DCMAKE_C_COMPILER=$clang_c" \
    "-DCMAKE_CXX_COMPILER=$clang_cxx" \
    "-DPORTEMON_RUNTIME_SOURCE_DIR=$repo/runtime" \
    "-DPORTEMON_RUNTIME_INPUT_DIGEST=$key" \
    "-DPORTEMON_ASSET_CONTRACT_SOURCE_DIGEST=$asset" \
    "-DPORTEMON_RUNTIME_TARGET=$target" \
    "-DPORTEMON_LOVE_COMMIT=$_LOVE_COMMIT_PIN" \
    "-DPORTEMON_LOVE_SOURCE_DIR=$patched" \
    "-DPORTEMON_MBEDTLS_SOURCE_DIR=$_MBEDTLS_DIR" \
    "-DPORTEMON_JSON_INCLUDE_DIR=$_JSON_INCLUDE_DIR" \
    "-DPORTEMON_RUNTIME_BUILD_TEST_HOST=$test_host" \
    "-DPORTEMON_RUNTIME_SANITIZERS=$sanitizers" \
    "-DPORTEMON_RUNTIME_THREAD_SANITIZERS=$thread_sanitizers" \
    "-DPORTEMON_RUNTIME_FUZZ=${PORTEMON_RUNTIME_FUZZ:-OFF}" \
    "-DBUILD_TESTING=$test_host" \
    "-DCMAKE_BUILD_TYPE=$build_type" \
    "-DCMAKE_POSITION_INDEPENDENT_CODE=ON" \
    "-DCMAKE_EXPORT_COMPILE_COMMANDS=ON" \
    "-DCMAKE_POLICY_VERSION_MINIMUM=3.5" || return 1
  if [ "$test_host" = "ON" ]; then
    local test_targets=(love portemon_runtime_tests)
    if [ "${PORTEMON_RUNTIME_FUZZ:-OFF}" = "ON" ]; then
      test_targets+=(portemon_runtime_fuzz_lz portemon_runtime_fuzz_nitro portemon_runtime_fuzz_snapshot)
    fi
    _builder_run cmake --build "$workspace" --target "${test_targets[@]}" --parallel "$jobs" || return 1
    if [ "$thread_sanitizers" = "ON" ]; then
      TSAN_OPTIONS="halt_on_error=1" _builder_run ctest --test-dir "$workspace/portemon-runtime" --output-on-failure || return 1
    elif [ "$sanitizers" = "ON" ]; then
      ASAN_OPTIONS="detect_leaks=1:halt_on_error=1" UBSAN_OPTIONS="halt_on_error=1" _builder_run ctest --test-dir "$workspace/portemon-runtime" --output-on-failure || return 1
    else
      _builder_run ctest --test-dir "$workspace/portemon-runtime" --output-on-failure || return 1
    fi
    if [ "$profile" != "host-tests-debug" ]; then
      local sans="0"
      if [ "$sanitizers" = "ON" ]; then sans="1"; fi
      _run_host_fixture "$workspace/love" "$sans" || return 1
    fi
    printf '%s\n' "$workspace"
    return 0
  fi
  _builder_run cmake --build "$workspace" --target love --parallel "$jobs" || return 1
  if [ ! -f "$workspace/love" ] || [ ! -f "$workspace/liblove.so" ]; then
    printf 'Linux runtime build omitted its executable or shared engine\n' >&2
    return 1
  fi
  local stage=""
  mkdir -p -- "$repo/tmp/runtime" || return 1
  stage="$(mktemp -d "$repo/tmp/runtime/.stage-linux.XXXXXX")" || return 1
  mkdir -p -- "$stage/bin" "$stage/libexec" "$stage/lib" || { rm -rf -- "$stage"; return 1; }
  cp -- "$workspace/love" "$stage/libexec/love" || { rm -rf -- "$stage"; return 1; }
  cp -- "$workspace/liblove.so" "$stage/lib/liblove.so" || { rm -rf -- "$stage"; return 1; }
  chmod 755 "$stage/libexec/love" || { rm -rf -- "$stage"; return 1; }
  {
    printf '%s\n' '#!/bin/sh'
    printf '%s\n' 'root="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"'
    printf '%s\n' 'LD_LIBRARY_PATH="$root/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" exec "$root/libexec/love" "$@"'
  } > "$stage/bin/love" || { rm -rf -- "$stage"; return 1; }
  chmod 755 "$stage/bin/love" || { rm -rf -- "$stage"; return 1; }
  printf '%s\n' "$stage"
  return 0
}

_build_windows() {
  local target="$1" profile="$2" key="$3" asset="$4"
  local os_name=""
  os_name="$(uname -s)"
  case "$os_name" in
    MSYS*|MINGW*) ;;
    *) printf 'the windows-x86_64 source build requires Git Bash on a Windows x64 host with the MSVC 17 2022 toolchain\n' >&2; return 1 ;;
  esac
  _builder_require_cmake || return 1
  _builder_require_tool cl "enter the Visual Studio 17 2022 x64 toolchain with vcvars64.bat, then retry" || return 1
  _builder_require_tool patch "install patch in Git Bash to apply the pinned runtime patch" || return 1
  _stage_love || return 1
  _stage_common_deps "$target" || return 1
  _pins_query "dependencies" "$target" || return 1
  if ! _pins_read_rows "love_windows_megasource"; then
    rm -f -- "$_PIN_ROW_FILE"; return 1
  fi
  local mega_url="$_PIN_F2" mega_sha="$_PIN_F3" mega_bytes="$_PIN_F4" mega_commit="$_PIN_F5"
  rm -f -- "$_PIN_ROW_FILE"
  _stage_verified_source "love_windows_megasource" "$mega_commit" "$mega_url" "$mega_sha" "$mega_bytes" "CMakeLists.txt" "-" || return 1
  local mega_verified="$_STAGED_SOURCE"
  local repo=""
  repo="$(_builder_repo_root)"
  local mega_copy="$repo/tmp/runtime/build/windows-x86_64/source/megasource-$mega_commit"
  local mega_marker="$mega_copy/.portemon-runtime-source"
  local recreate="1"
  if [ -d "$mega_copy" ] && [ ! -L "$mega_copy" ] && [ -f "$mega_copy/CMakeLists.txt" ] && [ -d "$mega_copy/libs" ] && [ -f "$mega_marker" ]; then
    local m_commit="" m_sha=""
    m_commit="$(_builder_marker_get "$mega_marker" commit)"
    m_sha="$(_builder_marker_get "$mega_marker" archive)"
    if [ "$m_commit" = "$mega_commit" ] && [ "$m_sha" = "$mega_sha" ]; then
      recreate=""
    fi
  fi
  if [ -n "$recreate" ]; then
    if [ -e "$mega_copy" ] || [ -L "$mega_copy" ]; then
      if [ -L "$mega_copy" ] || [ ! -d "$mega_copy" ]; then
        printf 'cached Windows megasource at %s is invalid; remove it and retry\n' "$mega_copy" >&2
        return 1
      fi
    fi
    mkdir -p -- "$(dirname -- "$mega_copy")" || return 1
    local stage_copy=""
    stage_copy="$(mktemp -d "$(dirname -- "$mega_copy")/.megasource.XXXXXX")" || return 1
    if ! cp -R "$mega_verified/." "$stage_copy/" 1>&2; then
      rm -rf -- "$stage_copy"; return 1
    fi
    rm -f -- "$stage_copy/.portemon-source-pin"
    {
      printf 'commit\t%s\n' "$mega_commit"
      printf 'archive\t%s\n' "$mega_sha"
    } > "$stage_copy/.portemon-runtime-source"
    if [ -e "$mega_copy" ]; then
      local trash=""
      trash="$(mktemp -d "$(dirname -- "$mega_copy")/.trash-mega.XXXXXX")" || { rm -rf -- "$stage_copy"; return 1; }
      mv -- "$mega_copy" "$trash/old" || { rm -rf -- "$stage_copy" "$trash"; return 1; }
      if mv -- "$stage_copy" "$mega_copy"; then
        rm -rf -- "$trash"
      else
        mv -- "$trash/old" "$mega_copy" 2>/dev/null
        rm -rf -- "$stage_copy" "$trash"; return 1
      fi
    else
      mv -- "$stage_copy" "$mega_copy" || { rm -rf -- "$stage_copy"; return 1; }
    fi
  fi
  local love_copy="$mega_copy/libs/love"
  _prepare_patched_love "$_LOVE_SOURCE_DIR" "$repo/scripts/packaging/runtime.patch" "$love_copy" || return 1
  local workspace=""
  workspace="$(_builder_workspace "$target" "$profile")" || return 1
  mkdir -p -- "$workspace" || return 1
  local jobs=""
  jobs="$(_builder_jobs)" || return 1
  local n_source="" n_workspace="" n_runtime="" n_mbedtls="" n_json=""
  n_source="$(_native_path "$mega_copy")"
  n_workspace="$(_native_path "$workspace")"
  n_runtime="$(_native_path "$repo/runtime")"
  n_mbedtls="$(_native_path "$_MBEDTLS_DIR")"
  n_json="$(_native_path "$_JSON_INCLUDE_DIR")"
  _builder_run cmake -G "Visual Studio 17 2022" -A x64 \
    -S "$n_source" -B "$n_workspace" -DMEGA=ON \
    "-DPORTEMON_RUNTIME_SOURCE_DIR=$n_runtime" \
    "-DPORTEMON_RUNTIME_INPUT_DIGEST=$key" \
    "-DPORTEMON_ASSET_CONTRACT_SOURCE_DIGEST=$asset" \
    "-DPORTEMON_RUNTIME_TARGET=$target" \
    "-DPORTEMON_LOVE_COMMIT=$_LOVE_COMMIT_PIN" \
    "-DPORTEMON_MBEDTLS_SOURCE_DIR=$n_mbedtls" \
    "-DPORTEMON_JSON_INCLUDE_DIR=$n_json" \
    "-DCMAKE_POSITION_INDEPENDENT_CODE=ON" \
    "-DCMAKE_EXPORT_COMPILE_COMMANDS=ON" \
    "-DCMAKE_POLICY_VERSION_MINIMUM=3.5" || return 1
  _builder_run cmake --build "$n_workspace" --target love/love love/lovec --config Release --parallel "$jobs" || return 1
  # The PUC lua51 target is never built (LOVE links LuaJIT, whose install
  # step drops lua51.dll in bin/), but its install rule still runs and
  # fails the install when the expected DLL is missing. Stage LuaJIT's
  # DLL at the expected path; LOVE's own install rules install the same
  # file to the prefix root.
  local lua51_dll="$workspace/lua51/Release/lua51.dll"
  local luajit_dll="$workspace/bin/lua51.dll"
  if [ ! -f "$lua51_dll" ] && [ -f "$luajit_dll" ]; then
    mkdir -p -- "$(dirname -- "$lua51_dll")" || return 1
    cp -- "$luajit_dll" "$lua51_dll" || return 1
  fi
  local install_root="$workspace/install"
  rm -rf -- "$install_root"
  _builder_run cmake --install "$n_workspace" --config Release --prefix "$(_native_path "$install_root")" || return 1
  local exe_list="" exe_count=0 exe_path=""
  exe_list="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-exe-list.XXXXXX")" || return 1
  find "$install_root" -type f -name 'love.exe' > "$exe_list" 2>/dev/null
  exe_count="$(wc -l < "$exe_list" | tr -d ' ')"
  exe_path="$(head -n 1 "$exe_list")"
  rm -f -- "$exe_list"
  if [ "$exe_count" != "1" ]; then
    printf 'Windows MEGASOURCE install must contain exactly one love.exe\n' >&2
    return 1
  fi
  local exe_rel="${exe_path#"$install_root"/}"
  if [ "$exe_rel" != "love.exe" ]; then
    printf 'Windows MEGASOURCE layout is inconsistent with bin/love.exe: %s\n' "$exe_rel" >&2
    return 1
  fi
  local stage=""
  mkdir -p -- "$repo/tmp/runtime" || return 1
  stage="$(mktemp -d "$repo/tmp/runtime/.stage-windows.XXXXXX")" || return 1
  mkdir -p -- "$stage/bin" || { rm -rf -- "$stage"; return 1; }
  cp -- "$exe_path" "$stage/bin/love.exe" || { rm -rf -- "$stage"; return 1; }
  local scan="" entry="" base="" dest=""
  scan="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-win-scan.XXXXXX")" || { rm -rf -- "$stage"; return 1; }
  find "$install_root" -type f \( -name '*.dll' -o -name '*.txt' \) > "$scan" 2>/dev/null
  while IFS= read -r entry; do
    base="$(basename -- "$entry")"
    dest="$stage/bin/$base"
    if [ -e "$dest" ]; then
      printf 'Windows install contains duplicate payload name: %s\n' "$base" >&2
      rm -f -- "$scan"; rm -rf -- "$stage"; return 1
    fi
    cp -- "$entry" "$dest" || { rm -f -- "$scan"; rm -rf -- "$stage"; return 1; }
  done < "$scan"
  rm -f -- "$scan"
  printf '%s\n' "$stage"
  return 0
}

_apple_config_for() {
  case "$1" in
    macos-universal) _APPLE_PLATFORM="macos"; _APPLE_SDK_NAME="macosx"; _APPLE_ARCHS="arm64;x86_64"; _APPLE_DEPLOY="12.0" ;;
    ios-arm64) _APPLE_PLATFORM="ios"; _APPLE_SDK_NAME="iphoneos"; _APPLE_ARCHS="arm64"; _APPLE_DEPLOY="15.0" ;;
    ios-simulator-arm64) _APPLE_PLATFORM="ios"; _APPLE_SDK_NAME="iphonesimulator"; _APPLE_ARCHS="arm64"; _APPLE_DEPLOY="15.0" ;;
    ios-simulator-x86_64) _APPLE_PLATFORM="ios"; _APPLE_SDK_NAME="iphonesimulator"; _APPLE_ARCHS="x86_64"; _APPLE_DEPLOY="15.0" ;;
    *) return 1 ;;
  esac
  return 0
}

_stage_apple_source() {
  local platform="$1" repo=""
  repo="$(_builder_repo_root)"
  _pins_query "apple" || return 1
  if ! _pins_read_rows "love"; then
    rm -f -- "$_PIN_ROW_FILE"; return 1
  fi
  local love_url="$_PIN_F2" love_sha="$_PIN_F3"
  if ! _pins_read_rows "apple"; then
    rm -f -- "$_PIN_ROW_FILE"; return 1
  fi
  local apple_commit="$_PIN_F3"
  rm -f -- "$_PIN_ROW_FILE"
  _pins_query "love" || return 1
  if ! _pins_read_rows "love"; then
    rm -f -- "$_PIN_ROW_FILE"; return 1
  fi
  _LOVE_COMMIT_PIN="$_PIN_F2"
  rm -f -- "$_PIN_ROW_FILE"
  local runtime_patch="$repo/scripts/packaging/runtime.patch"
  local jit_patch="$repo/scripts/packaging/macos/jit.patch"
  local runtime_sha="" jit_sha="none"
  runtime_sha="$(sha256_file "$runtime_patch")" || return 1
  if [ "$platform" = "macos" ]; then
    jit_sha="$(sha256_file "$jit_patch")" || return 1
  fi
  local dest="$repo/tmp/runtime/build/apple-$platform/love-$_LOVE_COMMIT_PIN-$apple_commit-$jit_sha/source"
  local marker="$dest/.portemon-runtime-source"
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    if [ -L "$dest" ] || [ ! -d "$dest" ] || [ ! -f "$marker" ]; then
      printf 'staged Apple source at %s is invalid; remove it and retry\n' "$dest" >&2
      return 1
    fi
    local m_platform="" m_love="" m_apple="" m_runtime="" m_jit=""
    m_platform="$(_builder_marker_get "$marker" platform)"
    m_love="$(_builder_marker_get "$marker" loveSha)"
    m_apple="$(_builder_marker_get "$marker" appleCommit)"
    m_runtime="$(_builder_marker_get "$marker" runtimePatch)"
    m_jit="$(_builder_marker_get "$marker" jitPatch)"
    if [ "$m_platform" = "$platform" ] && [ "$m_love" = "$love_sha" ] && [ "$m_apple" = "$apple_commit" ] && \
       [ "$m_runtime" = "$runtime_sha" ] && [ "$m_jit" = "$jit_sha" ] && \
       _apply_patch_checked "$dest" "$runtime_patch" "reverse" && \
       { [ "$platform" != "macos" ] || _apply_patch_checked "$dest" "$jit_patch" "reverse"; }; then
      _APPLE_SOURCE_DIR="$dest"
      return 0
    fi
    _builder_log "recreating staged Apple source at $dest"
  fi
  mkdir -p -- "$(dirname -- "$dest")" || return 1
  local stage_tmp=""
  stage_tmp="$(mktemp -d "$(dirname -- "$dest")/.apple-source.XXXXXX")" || return 1
  local pristine="$stage_tmp/pristine"
  if ! _builder_run bash "$repo/scripts/packaging/stage_apple.sh" --platform "$platform" --output "$pristine"; then
    rm -rf -- "$stage_tmp"; return 1
  fi
  if ! ( cd "$pristine" && patch --dry-run --batch --forward --fuzz=0 -p1 -i "$runtime_patch" ) 1>&2; then
    rm -rf -- "$stage_tmp"; return 1
  fi
  if ! ( cd "$pristine" && patch --batch --forward --fuzz=0 -p1 -i "$runtime_patch" ) 1>&2; then
    rm -rf -- "$stage_tmp"; return 1
  fi
  if [ "$platform" = "macos" ]; then
    if ! ( cd "$pristine" && patch --dry-run --batch --forward --fuzz=0 -p1 -i "$jit_patch" ) 1>&2; then
      rm -rf -- "$stage_tmp"; return 1
    fi
    if ! ( cd "$pristine" && patch --batch --forward --fuzz=0 -p1 -i "$jit_patch" ) 1>&2; then
      rm -rf -- "$stage_tmp"; return 1
    fi
  fi
  {
    printf 'platform\t%s\n' "$platform"
    printf 'loveSha\t%s\n' "$love_sha"
    printf 'appleCommit\t%s\n' "$apple_commit"
    printf 'runtimePatch\t%s\n' "$runtime_sha"
    printf 'jitPatch\t%s\n' "$jit_sha"
  } > "$pristine/.portemon-runtime-source"
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    local trash=""
    trash="$(mktemp -d "$(dirname -- "$dest")/.trash-apple.XXXXXX")" || { rm -rf -- "$stage_tmp"; return 1; }
    rmdir -- "$trash" 2>/dev/null
    mv -- "$dest" "$trash" || { rm -rf -- "$stage_tmp"; return 1; }
    if mv -- "$pristine" "$dest"; then
      rm -rf -- "$trash" "$stage_tmp"
      _APPLE_SOURCE_DIR="$dest"
      return 0
    fi
    mv -- "$trash" "$dest" 2>/dev/null
    rm -rf -- "$stage_tmp"; return 1
  fi
  mv -- "$pristine" "$dest" || { rm -rf -- "$stage_tmp"; return 1; }
  rm -rf -- "$stage_tmp"
  _APPLE_SOURCE_DIR="$dest"
  return 0
}

_build_apple() {
  local target="$1" profile="$2" key="$3" asset="$4"
  if [ "$(uname -s)" != "Darwin" ]; then
    printf 'the %s source build requires macOS with Xcode\n' "$target" >&2
    return 1
  fi
  _apple_config_for "$target" || return 1
  _builder_require_cmake || return 1
  _builder_require_tool xcodebuild "install Xcode to build the Apple runtime" || return 1
  _builder_require_tool xcrun "install Xcode command-line tools to build the Apple runtime" || return 1
  _builder_require_tool lipo "install Xcode command-line tools to verify Apple slices" || return 1
  _builder_require_tool codesign "install Xcode command-line tools to sign the macOS runtime" || return 1
  _builder_require_tool patch "install patch to apply the pinned runtime patch" || return 1
  _stage_common_deps "$target" || return 1
  _stage_apple_source "$_APPLE_PLATFORM" || return 1
  local repo=""
  repo="$(_builder_repo_root)"
  local lua_include=""
  if [ "$_APPLE_PLATFORM" = "macos" ]; then
    lua_include="$_APPLE_SOURCE_DIR/platform/xcode/macosx/Frameworks/Lua.framework/Headers"
  else
    lua_include="$_APPLE_SOURCE_DIR/platform/xcode/ios/libraries/Lua.xcframework/ios-arm64/Headers"
  fi
  if [ ! -f "$lua_include/lua.h" ]; then
    printf 'pinned Apple dependencies omitted Lua headers for %s\n' "$target" >&2
    return 1
  fi
  local workspace=""
  workspace="$(_builder_workspace "$target" "$profile")" || return 1
  mkdir -p -- "$workspace" || return 1
  local jobs=""
  jobs="$(_builder_jobs)" || return 1
  _builder_run cmake -G Xcode -S "$repo/runtime" -B "$workspace" \
    "-DCMAKE_OSX_SYSROOT=$_APPLE_SDK_NAME" \
    "-DCMAKE_OSX_ARCHITECTURES=$_APPLE_ARCHS" \
    "-DCMAKE_OSX_DEPLOYMENT_TARGET=$_APPLE_DEPLOY" \
    "-DPORTEMON_LOVE_SOURCE_DIR=$_APPLE_SOURCE_DIR" \
    "-DPORTEMON_LUA_INCLUDE_DIR=$lua_include" \
    "-DPORTEMON_RUNTIME_INPUT_DIGEST=$key" \
    "-DPORTEMON_ASSET_CONTRACT_SOURCE_DIGEST=$asset" \
    "-DPORTEMON_RUNTIME_TARGET=$target" \
    "-DPORTEMON_LOVE_COMMIT=$_LOVE_COMMIT_PIN" \
    "-DPORTEMON_MBEDTLS_SOURCE_DIR=$_MBEDTLS_DIR" \
    "-DPORTEMON_JSON_INCLUDE_DIR=$_JSON_INCLUDE_DIR" \
    "-DCMAKE_BUILD_TYPE=Release" \
    "-DCMAKE_POSITION_INDEPENDENT_CODE=ON" || return 1
  _builder_run cmake --build "$workspace" --target portemon_runtime --config Release --parallel "$jobs" || return 1
  local lib_dir="$workspace/Release"
  if [ "$_APPLE_PLATFORM" != "macos" ]; then
    lib_dir="$workspace/Release-$_APPLE_SDK_NAME"
  fi
  local library="$lib_dir/libportemon_runtime.a"
  if [ ! -s "$library" ]; then
    printf 'Apple runtime build omitted its static archive for %s\n' "$target" >&2
    return 1
  fi
  local slices="" want_arch rest_archs=""
  slices="$(lipo -archs "$library" 2>/dev/null)"
  rest_archs="$_APPLE_ARCHS"
  while [ -n "$rest_archs" ]; do
    case "$rest_archs" in
      *";"*) want_arch="${rest_archs%%;*}"; rest_archs="${rest_archs#*;}" ;;
      *) want_arch="$rest_archs"; rest_archs="" ;;
    esac
    case " $slices " in
      *" $want_arch "*) ;;
      *) printf 'Apple runtime archive for %s is missing slice %s\n' "$target" "$want_arch" >&2; return 1 ;;
    esac
  done
  local products="$workspace/love-products" objects="$workspace/love-objects"
  rm -rf -- "$products" "$objects"
  local love_target="love-ios" only_active="YES"
  if [ "$_APPLE_PLATFORM" = "macos" ]; then
    love_target="love-macosx"; only_active="NO"
  fi
  local xcode_archs="${_APPLE_ARCHS//;/ }"
  _builder_run xcodebuild -project "$_APPLE_SOURCE_DIR/platform/xcode/love.xcodeproj" \
    -target "$love_target" -configuration Release -sdk "$_APPLE_SDK_NAME" \
    ARCHS="$xcode_archs" ONLY_ACTIVE_ARCH="$only_active" \
    "OTHER_CPLUSPLUSFLAGS=\$(inherited) -I$repo" \
    "OTHER_LDFLAGS=\$(inherited) -Wl,-force_load,$library" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= \
    "SYMROOT=$products" "OBJROOT=$objects" build || return 1
  local app_list="" app_count=0 app_path=""
  app_list="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-app-list.XXXXXX")" || return 1
  find "$products" -type d -name 'love.app' > "$app_list" 2>/dev/null
  app_count="$(wc -l < "$app_list" | tr -d ' ')"
  app_path="$(head -n 1 "$app_list")"
  rm -f -- "$app_list"
  if [ "$app_count" != "1" ]; then
    printf 'Xcode linked build must produce exactly one love.app for %s\n' "$target" >&2
    return 1
  fi
  local linked_host=""
  if [ "$_APPLE_PLATFORM" = "macos" ]; then
    linked_host="$app_path/Contents/MacOS/love"
  else
    linked_host="$app_path/love"
  fi
  if [ ! -f "$linked_host" ]; then
    printf 'Xcode linked application omitted its host for %s\n' "$target" >&2
    return 1
  fi
  mkdir -p -- "$repo/tmp/runtime" || return 1
  local stage=""
  stage="$(mktemp -d "$repo/tmp/runtime/.stage-apple.XXXXXX")" || return 1
  mkdir -p -- "$stage/lib" || { rm -rf -- "$stage"; return 1; }
  cp -- "$library" "$stage/lib/libportemon_runtime.a" || { rm -rf -- "$stage"; return 1; }
  if [ "$_APPLE_PLATFORM" = "macos" ]; then
    if command -v ditto >/dev/null 2>&1; then
      ditto "$app_path" "$stage/love.app" || { rm -rf -- "$stage"; return 1; }
    else
      cp -Rp -- "$app_path" "$stage/love.app" || { rm -rf -- "$stage"; return 1; }
    fi
    local entitlements="$_APPLE_SOURCE_DIR/platform/xcode/love.entitlements"
    if [ -f "$entitlements" ]; then
      _builder_run codesign --force --deep --sign - --entitlements "$entitlements" "$stage/love.app" || { rm -rf -- "$stage"; return 1; }
    else
      _builder_run codesign --force --deep --sign - "$stage/love.app" || { rm -rf -- "$stage"; return 1; }
    fi
  fi
  printf '%s\n' "$stage"
  return 0
}

_build_android() {
  local target="$1" profile="$2" key="$3" asset="$4"
  if [ "$(uname -s)" != "Linux" ]; then
    printf 'the %s source build requires a Linux x86_64 host with the pinned Android NDK\n' "$target" >&2
    return 1
  fi
  local abi="" cc_name="" cxx_name="" machine_word=""
  case "$target" in
    android-armeabi-v7a) abi="armeabi-v7a"; cc_name="armv7a-linux-androideabi21-clang"; cxx_name="armv7a-linux-androideabi21-clang++"; machine_word="ARM" ;;
    android-arm64-v8a) abi="arm64-v8a"; cc_name="aarch64-linux-android21-clang"; cxx_name="aarch64-linux-android21-clang++"; machine_word="AArch64" ;;
    android-x86_64) abi="x86_64"; cc_name="x86_64-linux-android21-clang"; cxx_name="x86_64-linux-android21-clang++"; machine_word="X86-64" ;;
    *) return 1 ;;
  esac
  _builder_require_cmake || return 1
  local ndk_root="${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-}}"
  if [ -z "$ndk_root" ]; then
    printf 'Android runtime build requires the pinned NDK (28.2.13676358) via ANDROID_NDK_HOME; install NDK r28c and set ANDROID_NDK_HOME\n' >&2
    return 1
  fi
  _pins_query "android_ndk" || return 1
  if ! _pins_read_rows "android_ndk"; then
    rm -f -- "$_PIN_ROW_FILE"; return 1
  fi
  local expected_ndk="$_PIN_F2"
  rm -f -- "$_PIN_ROW_FILE"
  if [ ! -f "$ndk_root/source.properties" ] || ! grep -q "Pkg.Revision = $expected_ndk" "$ndk_root/source.properties" 2>/dev/null; then
    printf 'Android runtime build requires NDK %s at %s\n' "$expected_ndk" "$ndk_root" >&2
    return 1
  fi
  local ndk_bin="$ndk_root/toolchains/llvm/prebuilt/linux-x86_64/bin"
  if [ ! -x "$ndk_bin/$cc_name" ] || [ ! -x "$ndk_bin/$cxx_name" ]; then
    printf 'Android NDK r28c omitted compilers for %s\n' "$abi" >&2
    return 1
  fi
  _stage_love || return 1
  _stage_common_deps "$target" || return 1
  _pins_query "love_android" || return 1
  if ! _pins_read_rows "love_android"; then
    rm -f -- "$_PIN_ROW_FILE"; return 1
  fi
  local android_commit="$_PIN_F2" android_url="$_PIN_F3" android_sha="$_PIN_F4"
  rm -f -- "$_PIN_ROW_FILE"
  _stage_verified_source "love_android" "$android_commit" "$android_url" "$android_sha" "" "love/src/jni/LuaJIT-2.1/src/lua.h" "love-android-$android_commit" || return 1
  local repo=""
  repo="$(_builder_repo_root)"
  local lua_include="$_STAGED_SOURCE/love/src/jni/LuaJIT-2.1/src"
  local workspace=""
  workspace="$(_builder_workspace "$target" "$profile")" || return 1
  mkdir -p -- "$workspace" || return 1
  local jobs=""
  jobs="$(_builder_jobs)" || return 1
  _builder_run cmake -S "$repo/runtime" -B "$workspace" \
    "-DCMAKE_TOOLCHAIN_FILE=$ndk_root/build/cmake/android.toolchain.cmake" \
    "-DANDROID_ABI=$abi" \
    "-DANDROID_PLATFORM=android-21" \
    "-DANDROID_STL=c++_shared" \
    "-DPORTEMON_LOVE_SOURCE_DIR=$_LOVE_SOURCE_DIR" \
    "-DPORTEMON_LUA_INCLUDE_DIR=$lua_include" \
    "-DPORTEMON_RUNTIME_INPUT_DIGEST=$key" \
    "-DPORTEMON_ASSET_CONTRACT_SOURCE_DIGEST=$asset" \
    "-DPORTEMON_RUNTIME_TARGET=$target" \
    "-DPORTEMON_LOVE_COMMIT=$_LOVE_COMMIT_PIN" \
    "-DPORTEMON_MBEDTLS_SOURCE_DIR=$_MBEDTLS_DIR" \
    "-DPORTEMON_JSON_INCLUDE_DIR=$_JSON_INCLUDE_DIR" \
    "-DCMAKE_BUILD_TYPE=Release" \
    "-DCMAKE_POSITION_INDEPENDENT_CODE=ON" || return 1
  _builder_run cmake --build "$workspace" --target portemon_runtime --parallel "$jobs" || return 1
  local library="$workspace/libportemon_runtime.a"
  if [ ! -s "$library" ]; then
    printf 'Android runtime build omitted its static archive for %s\n' "$abi" >&2
    return 1
  fi
  if [ -x "$ndk_bin/llvm-ar" ]; then
    local members=""
    members="$("$ndk_bin/llvm-ar" t "$library" 2>/dev/null)" || { printf 'Android runtime archive for %s is unreadable\n' "$abi" >&2; return 1; }
    if [ -z "$members" ]; then
      printf 'Android runtime archive for %s has no members\n' "$abi" >&2
      return 1
    fi
  fi
  if [ -x "$ndk_bin/llvm-readelf" ]; then
    local header=""
    header="$("$ndk_bin/llvm-readelf" -h "$library" 2>/dev/null)"
    case "$header" in
      *"$machine_word"*) ;;
      *) printf 'Android runtime archive for %s has an unexpected machine type\n' "$abi" >&2; return 1 ;;
    esac
  fi
  mkdir -p -- "$repo/tmp/runtime" || return 1
  local stage=""
  stage="$(mktemp -d "$repo/tmp/runtime/.stage-android.XXXXXX")" || return 1
  mkdir -p -- "$stage/lib/$abi" || { rm -rf -- "$stage"; return 1; }
  cp -- "$library" "$stage/lib/$abi/libportemon_runtime.a" || { rm -rf -- "$stage"; return 1; }
  printf '%s\n' "$stage"
  return 0
}

runtime_build() {
  local target="${1:-}" profile="${2:-}" key="${3:-}" asset="${4:-}"
  if [ $# -ne 4 ]; then
    printf 'usage: runtime_build TARGET PROFILE KEY ASSET\n' >&2
    return 2
  fi
  if command -v runtime_is_known_target >/dev/null 2>&1; then
    runtime_is_known_target "$target" || { printf 'unknown runtime target: %s\n' "$target" >&2; return 2; }
  else
    case "$target" in
      linux-x86_64|windows-x86_64|macos-universal|ios-arm64|ios-simulator-arm64|ios-simulator-x86_64|android-armeabi-v7a|android-arm64-v8a|android-x86_64) ;;
      *) printf 'unknown runtime target: %s\n' "$target" >&2; return 2 ;;
    esac
  fi
  _builder_log "building $target profile $profile"
  local status=0
  case "$profile" in
    release)
      case "$target" in
        linux-x86_64) _build_linux "$target" "$profile" "$key" "$asset" || status=$? ;;
        windows-x86_64) _build_windows "$target" "$profile" "$key" "$asset" || status=$? ;;
        macos-universal|ios-arm64|ios-simulator-arm64|ios-simulator-x86_64) _build_apple "$target" "$profile" "$key" "$asset" || status=$? ;;
        android-*) _build_android "$target" "$profile" "$key" "$asset" || status=$? ;;
      esac
      ;;
    host-tests-debug|host-tests-release|host-tests-sanitized|host-tests-tsan)
      if [ "$target" != "linux-x86_64" ]; then
        printf 'native host tests are available only for linux-x86_64\n' >&2
        return 1
      fi
      _build_linux "$target" "$profile" "$key" "$asset" || status=$?
      ;;
    *)
      printf 'unknown runtime build profile: %s\n' "$profile" >&2
      return 2
      ;;
  esac
  if [ "$status" -ne 0 ]; then
    return "$status"
  fi
  return 0
}
