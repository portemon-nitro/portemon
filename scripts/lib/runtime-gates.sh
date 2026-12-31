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

# Gate scope beyond the native build inputs is_native_input_path owns:
# native tests, formatting policy, tooling, packaging, workflows, and the
# guidance files that carry native policy. The canonical declaration is
# deliberately absent: promoting it changes no native input.
_runtime_gate_relevant_path() {
  local path="$1"
  if command -v is_native_input_path >/dev/null 2>&1 && is_native_input_path "$path"; then
    return 0
  fi
  case "$path" in
    runtime/tests/*|runtime/.clang-format|runtime/.clang-tidy|runtime/api.lua|runtime/AGENTS.md)
      return 0 ;;
    AGENTS.md|tests/AGENTS.md|Containerfile|Containerfile.runtime)
      return 0 ;;
    scripts/runtime.sh|scripts/runtime_test.sh|scripts/lint.sh|scripts/run.bat|scripts/pack_love.py|scripts/test_packaging.py|scripts/build_linux.sh|scripts/build_macos.sh|scripts/build_ios.sh|scripts/build_android.sh|scripts/build_windows.ps1)
      return 0 ;;
    scripts/lib/runtime-gates.sh|scripts/lib/runtime-inputs.sh|scripts/lib/runtime-build.sh|scripts/lib/runtime-container.sh|scripts/lib/runtime-release.sh|scripts/lib/runtime-pins.cmake|scripts/lib/producer-inputs.sh|scripts/lib/love.sh|scripts/lib/repo-setup.sh|scripts/lib/scope.sh|scripts/hooks/pre-commit)
      return 0 ;;
    scripts/packaging/producer-roots.txt|scripts/packaging/producer_inputs.py|scripts/packaging/stage_apple.sh|scripts/packaging/runtime-probe/*|scripts/packaging/runtime-host-test/*)
      return 0 ;;
    scripts/ci/source_scope.py|scripts/ci/source_scope_test.py)
      return 0 ;;
    app/tests/runtime_module_test.lua|app/tests/build_info_test.lua|romdump/tests/producer_fingerprint_test.lua)
      return 0 ;;
    .github/workflows/ci.yml|.github/workflows/runtime.yml|.github/workflows/release.yml)
      return 0 ;;
  esac
  return 1
}

# Classifies local (or, with --base, committed) changes against the shared
# gate scope. Exit 0 relevant, 1 none, 2 error. Uses Git path lists only:
# no hashing, tool discovery, or native enumeration.
runtime_changes() {
  local base=""
  if [ $# -eq 0 ]; then
    base=""
  elif [ $# -eq 2 ] && [ "$1" = "--base" ]; then
    base="$2"
    case "$base" in
      ""|-*) printf 'runtime changes: --base requires a revision\n' >&2; return 2 ;;
    esac
  else
    printf 'usage: runtime changes [--base REV]\n' >&2
    return 2
  fi
  local repo=""
  repo="$(_runtime_gate_repo_root)"
  if [ -z "$repo" ] || [ ! -d "$repo" ]; then
    printf 'runtime changes: repository root is missing\n' >&2
    return 2
  fi
  local tmpdir=""
  tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/portemon-runtime-changes.XXXXXX")" || return 2
  local status=0
  if ! git -C "$repo" rev-parse --git-dir >/dev/null 2>&1; then
    printf 'runtime changes: not a Git repository: %s\n' "$repo" >&2
    rm -rf -- "$tmpdir"
    return 2
  fi
  git -C "$repo" diff --name-only -z --no-renames > "$tmpdir/unstaged" 2>/dev/null || status=2
  if [ "$status" -eq 0 ]; then
    git -C "$repo" diff --cached --name-only -z --no-renames > "$tmpdir/staged" 2>/dev/null || status=2
  fi
  if [ "$status" -eq 0 ]; then
    git -C "$repo" ls-files --others --exclude-standard -z > "$tmpdir/untracked" 2>/dev/null || status=2
  fi
  if [ "$status" -eq 0 ] && [ -n "$base" ]; then
    if ! git -C "$repo" rev-parse --verify --quiet "${base}^{commit}" >/dev/null 2>&1; then
      printf 'runtime changes: base revision is not a commit: %s\n' "$base" >&2
      status=2
    elif ! git -C "$repo" rev-parse --verify --quiet "HEAD^{commit}" >/dev/null 2>&1; then
      printf 'runtime changes: HEAD is not a commit\n' >&2
      status=2
    else
      git -C "$repo" diff --name-only -z --no-renames "$base" HEAD > "$tmpdir/base" 2>/dev/null || status=2
    fi
  fi
  if [ "$status" -ne 0 ]; then
    printf 'runtime changes: cannot enumerate repository changes\n' >&2
    rm -rf -- "$tmpdir"
    return 2
  fi
  local found=1 list="" path=""
  for list in unstaged staged untracked base; do
    [ -f "$tmpdir/$list" ] || continue
    while IFS= read -r -d '' path; do
      if _runtime_gate_relevant_path "$path"; then
        found=0
        break
      fi
    done < "$tmpdir/$list"
    [ "$found" -eq 0 ] && break
  done
  rm -rf -- "$tmpdir"
  return $found
}

_runtime_gate_format_applicable() {
  case "$1" in
    runtime/src/*.cpp|runtime/src/*.hpp|runtime/src/*.h|runtime/tests/*.cpp|runtime/tests/*.hpp|runtime/tests/*.h|runtime/digest_config.h|runtime/src/runtime_identity.cpp.in)
      return 0 ;;
  esac
  return 1
}

_runtime_gate_assumed_rel() {
  case "$1" in
    *.cpp.in) printf '%s\n' "${1%.in}" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

_runtime_gate_require_format_tool() {
  if ! command -v clang-format >/dev/null 2>&1; then
    printf 'native formatting requires pinned LLVM 20.1.8 clang-format; install LLVM 20.1.8 and put it on PATH\n' >&2
    return 1
  fi
  local out=""
  out="$(clang-format --version 2>/dev/null)"
  case "$out" in
    *"20.1.8"*) return 0 ;;
  esac
  printf 'native formatting requires pinned LLVM 20.1.8 clang-format; install LLVM 20.1.8 and put it on PATH\n' >&2
  return 1
}

# Writes NUL-separated repository-relative owned C++ paths for REPO.
_runtime_gate_owned_rel_list() {
  local repo="$1" out="$2" find_out=""
  find_out="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-owned.XXXXXX")" || return 1
  if ! find "$repo/runtime/src" "$repo/runtime/tests" -type f \( -name '*.cpp' -o -name '*.hpp' -o -name '*.h' \) -print0 > "$find_out" 2>/dev/null; then
    rm -f -- "$find_out"
    return 1
  fi
  local file="" rel=""
  while IFS= read -r -d '' file; do
    rel="${file#"$repo"/}"
    printf '%s\0' "$rel" >> "$out"
  done < "$find_out"
  rm -f -- "$find_out"
  if [ -f "$repo/runtime/digest_config.h" ] && [ ! -L "$repo/runtime/digest_config.h" ]; then
    printf '%s\0' "runtime/digest_config.h" >> "$out"
  fi
  if [ -f "$repo/runtime/src/runtime_identity.cpp.in" ] && [ ! -L "$repo/runtime/src/runtime_identity.cpp.in" ]; then
    printf '%s\0' "runtime/src/runtime_identity.cpp.in" >> "$out"
  fi
  return 0
}

_runtime_gate_list_contains() {
  local wanted="$1" list_file="$2" path=""
  while IFS= read -r -d '' path; do
    if [ "$path" = "$wanted" ]; then
      return 0
    fi
  done < "$list_file"
  return 1
}

_runtime_gate_list_nonempty() {
  local list_file="$1" path=""
  while IFS= read -r -d '' path; do
    return 0
  done < "$list_file"
  return 1
}

# Formats changed owned C++ in the worktree and checks staged bytes
# against the staged style. Check mode checks both views; plain mode
# formats the worktree in place and never writes the index.
runtime_format_changed() {
  local check=""
  if [ $# -eq 0 ]; then
    check=""
  elif [ $# -eq 1 ] && [ "$1" = "--check" ]; then
    check="1"
  else
    printf 'usage: runtime format-changed [--check]\n' >&2
    return 2
  fi
  local repo=""
  repo="$(_runtime_gate_repo_root)"
  local tmpdir=""
  tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/portemon-runtime-format.XXXXXX")" || return 1
  local status=0
  git -C "$repo" diff --name-only -z --no-renames > "$tmpdir/unstaged" 2>/dev/null || status=1
  if [ "$status" -eq 0 ]; then
    git -C "$repo" diff --cached --name-only -z --no-renames > "$tmpdir/staged" 2>/dev/null || status=1
  fi
  if [ "$status" -eq 0 ]; then
    git -C "$repo" ls-files --others --exclude-standard -z > "$tmpdir/untracked" 2>/dev/null || status=1
  fi
  if [ "$status" -ne 0 ]; then
    printf 'runtime format-changed: cannot enumerate repository changes\n' >&2
    rm -rf -- "$tmpdir"
    return 1
  fi
  local unmerged=""
  if ! unmerged="$(git -C "$repo" ls-files -u 2>/dev/null)"; then
    printf 'runtime format-changed: cannot read the index\n' >&2
    rm -rf -- "$tmpdir"
    return 1
  fi
  if [ -n "$unmerged" ]; then
    printf 'runtime format-changed: the index has unmerged entries\n' >&2
    rm -rf -- "$tmpdir"
    return 1
  fi
  : > "$tmpdir/worktree-raw"
  : > "$tmpdir/staged-raw"
  local path=""
  while IFS= read -r -d '' path; do
    if _runtime_gate_format_applicable "$path" && [ -f "$repo/$path" ] && [ ! -L "$repo/$path" ]; then
      printf '%s\0' "$path" >> "$tmpdir/worktree-raw"
    fi
  done < "$tmpdir/unstaged"
  while IFS= read -r -d '' path; do
    if _runtime_gate_format_applicable "$path" && [ -f "$repo/$path" ] && [ ! -L "$repo/$path" ]; then
      printf '%s\0' "$path" >> "$tmpdir/worktree-raw"
    fi
  done < "$tmpdir/untracked"
  while IFS= read -r -d '' path; do
    if _runtime_gate_format_applicable "$path" && [ -f "$repo/$path" ] && [ ! -L "$repo/$path" ]; then
      printf '%s\0' "$path" >> "$tmpdir/worktree-raw"
    fi
  done < "$tmpdir/staged"
  while IFS= read -r -d '' path; do
    if _runtime_gate_format_applicable "$path" && git -C "$repo" cat-file -e ":$path" 2>/dev/null; then
      printf '%s\0' "$path" >> "$tmpdir/staged-raw"
    fi
  done < "$tmpdir/staged"
  if _runtime_gate_list_contains "runtime/.clang-format" "$tmpdir/unstaged" || _runtime_gate_list_contains "runtime/.clang-format" "$tmpdir/untracked" || _runtime_gate_list_contains "runtime/.clang-format" "$tmpdir/staged"; then
    _runtime_gate_owned_rel_list "$repo" "$tmpdir/worktree-raw" || status=1
  fi
  if _runtime_gate_list_contains "runtime/.clang-format" "$tmpdir/staged"; then
    : > "$tmpdir/owned"
    _runtime_gate_owned_rel_list "$repo" "$tmpdir/owned" || status=1
    while IFS= read -r -d '' path; do
      if git -C "$repo" cat-file -e ":$path" 2>/dev/null; then
        printf '%s\0' "$path" >> "$tmpdir/staged-raw"
      fi
    done < "$tmpdir/owned"
  fi
  if [ "$status" -ne 0 ]; then
    rm -rf -- "$tmpdir"
    return 1
  fi
  LC_ALL=C sort -z -u -- "$tmpdir/worktree-raw" > "$tmpdir/worktree" 2>/dev/null || { rm -rf -- "$tmpdir"; return 1; }
  LC_ALL=C sort -z -u -- "$tmpdir/staged-raw" > "$tmpdir/staged-candidates" 2>/dev/null || { rm -rf -- "$tmpdir"; return 1; }
  local has_worktree=0 has_staged=0
  if _runtime_gate_list_nonempty "$tmpdir/worktree"; then has_worktree=1; fi
  if _runtime_gate_list_nonempty "$tmpdir/staged-candidates"; then has_staged=1; fi
  if [ "$has_worktree" -eq 0 ] && [ "$has_staged" -eq 0 ]; then
    rm -rf -- "$tmpdir"
    return 0
  fi
  # Dev-machine delegation once work exists, mirroring the formatter
  # requirement below: a changeless invocation never needs an engine.
  if command -v _runtime_container_applies >/dev/null 2>&1 && _runtime_container_applies ""; then
    rm -rf -- "$tmpdir"
    if [ -n "$check" ]; then
      _runtime_container_run format-changed --check
    else
      _runtime_container_run format-changed
    fi
    return $?
  fi
  if ! _runtime_gate_require_format_tool; then
    rm -rf -- "$tmpdir"
    return 1
  fi
  local worktree_style="$repo/runtime/.clang-format"
  if [ "$has_worktree" -eq 1 ] && { [ ! -f "$worktree_style" ] || [ -L "$worktree_style" ]; }; then
    printf 'runtime format-changed: formatting policy is missing: runtime/.clang-format\n' >&2
    rm -rf -- "$tmpdir"
    return 1
  fi
  local staged_style="$tmpdir/staged.clang-format"
  if [ "$has_staged" -eq 1 ]; then
    if ! git -C "$repo" show ":runtime/.clang-format" > "$staged_style" 2>/dev/null; then
      printf 'runtime format-changed: staged formatting policy is missing: runtime/.clang-format\n' >&2
      rm -rf -- "$tmpdir"
      return 1
    fi
  fi
  local rel="" assumed=""
  while IFS= read -r -d '' rel; do
    assumed="$repo/$(_runtime_gate_assumed_rel "$rel")"
    if [ -n "$check" ]; then
      if ! clang-format --dry-run --Werror --style="file:$worktree_style" --assume-filename="$assumed" "$repo/$rel" 1>&2; then
        printf 'clang-format rejected %s\n' "$rel" >&2
        status=1
      fi
    else
      if ! clang-format -i --style="file:$worktree_style" --assume-filename="$assumed" "$repo/$rel" 1>&2; then
        printf 'clang-format rejected %s\n' "$rel" >&2
        status=1
      fi
    fi
  done < "$tmpdir/worktree"
  while IFS= read -r -d '' rel; do
    assumed="$repo/$(_runtime_gate_assumed_rel "$rel")"
    if ! git -C "$repo" show ":$rel" > "$tmpdir/blob" 2>/dev/null; then
      printf 'runtime format-changed: staged bytes are missing: %s\n' "$rel" >&2
      status=1
      continue
    fi
    if ! clang-format --dry-run --Werror --style="file:$staged_style" --assume-filename="$assumed" < "$tmpdir/blob" 1>&2; then
      printf 'clang-format rejected staged %s\n' "$rel" >&2
      status=1
    fi
  done < "$tmpdir/staged-candidates"
  rm -rf -- "$tmpdir"
  return $status
}

# Checks every owned C++ file in the worktree. This is the formatting
# owner the full explicit check reuses.
runtime_format_all() {
  if [ $# -ne 1 ] || [ "$1" != "--check" ]; then
    printf 'usage: runtime format-all --check\n' >&2
    return 2
  fi
  local repo=""
  repo="$(_runtime_gate_repo_root)"
  local tmpdir=""
  tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/portemon-runtime-format-all.XXXXXX")" || return 1
  : > "$tmpdir/owned"
  if ! _runtime_gate_owned_rel_list "$repo" "$tmpdir/owned"; then
    rm -rf -- "$tmpdir"
    return 1
  fi
  LC_ALL=C sort -z -u -- "$tmpdir/owned" > "$tmpdir/owned-sorted" 2>/dev/null || { rm -rf -- "$tmpdir"; return 1; }
  if ! _runtime_gate_list_nonempty "$tmpdir/owned-sorted"; then
    rm -rf -- "$tmpdir"
    return 0
  fi
  if ! _runtime_gate_require_format_tool; then
    rm -rf -- "$tmpdir"
    return 1
  fi
  local style="$repo/runtime/.clang-format"
  if [ ! -f "$style" ] || [ -L "$style" ]; then
    printf 'runtime format-all: formatting policy is missing: runtime/.clang-format\n' >&2
    rm -rf -- "$tmpdir"
    return 1
  fi
  local status=0 rel="" assumed=""
  while IFS= read -r -d '' rel; do
    assumed="$repo/$(_runtime_gate_assumed_rel "$rel")"
    if ! clang-format --dry-run --Werror --style="file:$style" --assume-filename="$assumed" "$repo/$rel" 1>&2; then
      printf 'clang-format rejected %s\n' "$rel" >&2
      status=1
    fi
  done < "$tmpdir/owned-sorted"
  rm -rf -- "$tmpdir"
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
  find "$repo/runtime/src" "$repo/runtime/tests" -type f -name '*.cpp' \
    ! -path "$repo/runtime/tests/fuzz/*" > "$expected_files" 2>/dev/null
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
  find "$repo/runtime/src" "$repo/runtime/tests" -type f -name '*.cpp' \
    ! -path "$repo/runtime/tests/fuzz/*" -print0 > "$cpp_list" 2>/dev/null || { rm -f -- "$cpp_list"; return 1; }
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
  runtime_format_all --check || return 1
  local build_out="" build_dir=""
  build_out="$(runtime_build linux-x86_64 host-tests-release "$key" "$asset")" || return 1
  build_dir="$(printf '%s\n' "$build_out" | tail -n 1)"
  _runtime_gate_tidy_check "$repo" "$build_dir" || return 1
  return 0
}

runtime_fuzz() {
  local seconds="${1:-10}"
  case "$seconds" in
    ""|*[!0-9]*) printf 'usage: runtime fuzz [SECONDS]\n' >&2; return 2 ;;
  esac
  if [ "$seconds" -eq 0 ]; then
    printf 'usage: runtime fuzz [SECONDS] (positive integer)\n' >&2
    return 2
  fi
  if [ "$(uname -s)" != "Linux" ]; then
    printf 'native fuzz targets require the Linux x86_64 host\n' >&2
    return 1
  fi
  case "$(uname -m)" in
    x86_64|amd64) ;;
    *) printf 'native fuzz targets require the Linux x86_64 host\n' >&2; return 1 ;;
  esac
  if ! command -v native_key >/dev/null 2>&1 || ! command -v runtime_build >/dev/null 2>&1; then
    printf 'native fuzz helpers are unavailable\n' >&2
    return 1
  fi
  local repo=""
  repo="$(_runtime_gate_repo_root)"
  local key="" asset=""
  key="$(native_key "$repo")" || return 1
  asset="$(asset_key "$repo")" || return 1
  local build_out="" workspace=""
  build_out="$(_LOCK_HELD_LIST=""; _BUILDER_LOCK_LIST=""; export PORTEMON_RUNTIME_FUZZ=ON; runtime_build linux-x86_64 host-tests-sanitized "$key" "$asset")" || return 1
  workspace="$(printf '%s\n' "$build_out" | tail -n 1)"
  local status=0 target="" exe=""
  for target in lz nitro snapshot; do
    exe="$(find "$workspace" -type f -name "portemon_runtime_fuzz_$target" 2>/dev/null | head -n 1)"
    if [ -z "$exe" ]; then
      printf 'fuzz target was not built: portemon_runtime_fuzz_%s\n' "$target" >&2
      return 1
    fi
    ASAN_OPTIONS="detect_leaks=1:halt_on_error=1:fast_unwind_on_malloc=0" UBSAN_OPTIONS="halt_on_error=1" \
      "$exe" -max_total_time="$seconds" "$repo/runtime/tests/fuzz/corpus/$target" || status=1
  done
  return $status
}

runtime_test() {
  local sanitizers="" thread_sanitizers=""
  if [ $# -eq 1 ] && [ "$1" = "--sanitizers" ]; then
    sanitizers="1"
  elif [ $# -eq 1 ] && [ "$1" = "--thread-sanitizers" ]; then
    thread_sanitizers="1"
  elif [ $# -ne 0 ]; then
    printf 'usage: runtime_test [--sanitizers|--thread-sanitizers]\n' >&2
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
  if [ -n "$thread_sanitizers" ]; then
    runtime_build linux-x86_64 host-tests-tsan "$key" "$asset" >/dev/null || return 1
  elif [ -n "$sanitizers" ]; then
    runtime_build linux-x86_64 host-tests-sanitized "$key" "$asset" >/dev/null || return 1
  else
    runtime_build linux-x86_64 host-tests-debug "$key" "$asset" >/dev/null || return 1
    runtime_build linux-x86_64 host-tests-release "$key" "$asset" >/dev/null || return 1
  fi
  return 0
}
