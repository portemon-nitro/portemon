# Explicit native verification: formatting, static analysis against
# the real compilation database, and native host tests.
# Sourcing this file only defines helpers.

_runtime_gate_repo_root() {
  if [ -n "${PORTEMON_RUNTIME_REPO_ROOT:-}" ] && [ -d "$PORTEMON_RUNTIME_REPO_ROOT" ]; then
    printf '%s\n' "$PORTEMON_RUNTIME_REPO_ROOT"
    return 0
  fi
  printf '%s\n' "$(cd -- "$(dirname -- "${BASH_SOURCE[0]:-$0}")/../.." 2>/dev/null && pwd)"
}

_runtime_gate_require_tools() {
  local tool
  for tool in cmake clang clang++ ninja clang-format clang-tidy; do
    if ! command -v "$tool" >/dev/null 2>&1; then
      printf 'native gate requires pinned LLVM 20.1.8 %s; install LLVM 20.1.8 and put it on PATH\n' "$tool" >&2
      return 1
    fi
    case "$tool" in
      clang|clang++|clang-format|clang-tidy)
        local out=""
        out="$("$tool" --version 2>/dev/null)"
        case "$out" in
          *"20.1.8"*) ;;
          *) printf 'native gate requires pinned LLVM 20.1.8 %s; install LLVM 20.1.8 and put it on PATH\n' "$tool" >&2; return 1 ;;
        esac
        ;;
      cmake)
        local version="" major="" minor=""
        version="$(cmake --version 2>/dev/null | head -n 1 | awk '{print $3}')"
        major="${version%%.*}"
        minor="${version#*.}"
        minor="${minor%%.*}"
        case "$minor" in *[!0-9]*|"") minor=0 ;; esac
        case "$major" in *[!0-9]*|"") printf 'native gate requires CMake 3.20 or newer\n' >&2; return 1 ;; esac
        if [ "$major" -lt 3 ] || { [ "$major" -eq 3 ] && [ "$minor" -lt 20 ]; }; then
          printf 'native gate requires CMake 3.20 or newer (found %s)\n' "$version" >&2
          return 1
        fi
        ;;
    esac
  done
  return 0
}

_runtime_gate_normalize_file() {
  local file="$1" dir="" base=""
  dir="$(dirname -- "$file")"
  base="$(basename -- "$file")"
  ( cd "$dir" 2>/dev/null && printf '%s/%s\n' "$(pwd -P)" "$base" )
}

_runtime_gate_format_check() {
  local repo="$1"
  local list_file=""
  list_file="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-format-list.XXXXXX")" || return 1
  find "$repo/runtime/src" "$repo/runtime/tests" -type f \( -name '*.cpp' -o -name '*.hpp' -o -name '*.h' \) -print0 > "$list_file" 2>/dev/null || { rm -f -- "$list_file"; return 1; }
  local status=0 file=""
  while IFS= read -r -d '' file; do
    if ! clang-format --dry-run --Werror "$file" 1>&2; then
      printf 'clang-format rejected %s\n' "${file#"$repo"/}" >&2
      status=1
    fi
  done < "$list_file"
  rm -f -- "$list_file"
  if [ -f "$repo/runtime/src/runtime_identity.cpp.in" ]; then
    if ! clang-format --dry-run --Werror --assume-filename="$repo/runtime/src/runtime_identity.cpp" "$repo/runtime/src/runtime_identity.cpp.in" 1>&2; then
      printf 'clang-format rejected runtime/src/runtime_identity.cpp.in\n' >&2
      status=1
    fi
  fi
  return $status
}

_runtime_gate_tidy_check() {
  local repo="$1" build_dir="$2"
  local compile_db="$build_dir/compile_commands.json"
  if [ ! -f "$compile_db" ]; then
    printf 'CMake did not emit the native compilation database\n' >&2
    return 1
  fi
  local db_files="" expected_files="" db_sorted="" expected_sorted="" missing=""
  db_files="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-db-files.XXXXXX")" || return 1
  expected_files="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-expected-files.XXXXXX")" || return 1
  db_sorted="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-db-sorted.XXXXXX")" || return 1
  expected_sorted="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-expected-sorted.XXXXXX")" || return 1
  missing="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-missing-files.XXXXXX")" || { rm -f -- "$db_files" "$expected_files" "$db_sorted" "$expected_sorted"; return 1; }
  if ! cmake -DMODE=compile_db -DCOMPILE_DB="$compile_db" -DOUTPUT_FILE="$db_files" -P "$repo/scripts/lib/runtime-pins.cmake" 1>&2; then
    rm -f -- "$db_files" "$expected_files" "$db_sorted" "$expected_sorted" "$missing"
    return 1
  fi
  find "$repo/runtime/src" "$repo/runtime/tests" -type f -name '*.cpp' > "$expected_files" 2>/dev/null
  local file="" normalized=""
  local raw_db="$db_files" norm_db=""
  norm_db="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-db-norm.XXXXXX")" || { rm -f -- "$db_files" "$expected_files" "$db_sorted" "$expected_sorted" "$missing"; return 1; }
  while IFS= read -r file || [ -n "$file" ]; do
    [ -n "$file" ] || continue
    normalized="$(_runtime_gate_normalize_file "$file")"
    if [ -n "$normalized" ]; then
      printf '%s\n' "$normalized" >> "$norm_db"
    else
      printf '%s\n' "$file" >> "$norm_db"
    fi
  done < "$raw_db"
  rm -f -- "$raw_db"
  local norm_expected=""
  norm_expected="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-expected-norm.XXXXXX")" || { rm -f -- "$norm_db" "$expected_files" "$db_sorted" "$expected_sorted" "$missing"; return 1; }
  while IFS= read -r file || [ -n "$file" ]; do
    [ -n "$file" ] || continue
    normalized="$(_runtime_gate_normalize_file "$file")"
    if [ -n "$normalized" ]; then
      printf '%s\n' "$normalized" >> "$norm_expected"
    else
      printf '%s\n' "$file" >> "$norm_expected"
    fi
  done < "$expected_files"
  rm -f -- "$expected_files"
  LC_ALL=C sort -u -- "$norm_db" > "$db_sorted" || { rm -f -- "$norm_db" "$norm_expected" "$db_sorted" "$expected_sorted" "$missing"; return 1; }
  LC_ALL=C sort -u -- "$norm_expected" > "$expected_sorted" || { rm -f -- "$norm_db" "$norm_expected" "$db_sorted" "$expected_sorted" "$missing"; return 1; }
  rm -f -- "$norm_db" "$norm_expected"
  comm -23 "$expected_sorted" "$db_sorted" > "$missing"
  if [ -s "$missing" ]; then
    printf 'native compilation database omits owned sources:\n' >&2
    head -n 20 "$missing" >&2
    rm -f -- "$db_sorted" "$expected_sorted" "$missing"
    return 1
  fi
  rm -f -- "$db_sorted" "$expected_sorted" "$missing"
  local cpp_list=""
  cpp_list="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-tidy-list.XXXXXX")" || return 1
  find "$repo/runtime/src" "$repo/runtime/tests" -type f -name '*.cpp' -print0 > "$cpp_list" 2>/dev/null || { rm -f -- "$cpp_list"; return 1; }
  local status=0
  xargs -0 -P 4 -n 1 clang-tidy -p "$build_dir" < "$cpp_list" 1>&2 || status=$?
  rm -f -- "$cpp_list"
  if [ "$status" -ne 0 ]; then
    printf 'clang-tidy reported diagnostics\n' >&2
    return 1
  fi
  return 0
}

runtime_check() {
  local repo=""
  repo="$(_runtime_gate_repo_root)"
  if [ "$(uname -s)" != "Linux" ]; then
    printf 'native check requires the Linux x86_64 reference host\n' >&2
    return 1
  fi
  case "$(uname -m)" in
    x86_64|amd64) ;;
    *) printf 'native check requires the Linux x86_64 reference host\n' >&2; return 1 ;;
  esac
  _runtime_gate_require_tools || return 1
  if ! command -v native_key >/dev/null 2>&1 || ! command -v runtime_build >/dev/null 2>&1; then
    printf 'native check helpers are unavailable\n' >&2
    return 1
  fi
  local key="" asset=""
  key="$(native_key "$repo")" || return 1
  asset="$(asset_key "$repo")" || return 1
  _runtime_gate_format_check "$repo" || return 1
  local build_out="" build_dir=""
  build_out="$(runtime_build linux-x86_64 host-tests-release "$key" "$asset")" || return 1
  build_dir="$(printf '%s\n' "$build_out" | tail -n 1)"
  _runtime_gate_tidy_check "$repo" "$build_dir" || return 1
  return 0
}

runtime_test() {
  local sanitizers=""
  if [ $# -eq 1 ] && [ "$1" = "--sanitizers" ]; then
    sanitizers="1"
  elif [ $# -ne 0 ]; then
    printf 'usage: runtime_test [--sanitizers]\n' >&2
    return 2
  fi
  local repo=""
  repo="$(_runtime_gate_repo_root)"
  if [ "$(uname -s)" != "Linux" ]; then
    printf 'native tests require the Linux x86_64 host fixture runner\n' >&2
    return 1
  fi
  case "$(uname -m)" in
    x86_64|amd64) ;;
    *) printf 'native tests require the Linux x86_64 host fixture runner\n' >&2; return 1 ;;
  esac
  _runtime_gate_require_tools || return 1
  if ! command -v native_key >/dev/null 2>&1 || ! command -v runtime_build >/dev/null 2>&1; then
    printf 'native test helpers are unavailable\n' >&2
    return 1
  fi
  local key="" asset=""
  key="$(native_key "$repo")" || return 1
  asset="$(asset_key "$repo")" || return 1
  if [ -n "$sanitizers" ]; then
    runtime_build linux-x86_64 host-tests-sanitized "$key" "$asset" >/dev/null || return 1
  else
    runtime_build linux-x86_64 host-tests-debug "$key" "$asset" >/dev/null || return 1
    runtime_build linux-x86_64 host-tests-release "$key" "$asset" >/dev/null || return 1
  fi
  return 0
}
