# Raw source census and SHA-256 record digests for runtime identities.
# Sourcing this file only defines helpers; it changes no shell options,
# working directory, or environment beyond its own function definitions.

sha256_file() {
  local file="$1" out=""
  if command -v sha256sum >/dev/null 2>&1; then
    out="$(sha256sum -- "$file" 2>/dev/null | awk '{print $1}')"
  elif command -v shasum >/dev/null 2>&1; then
    out="$(shasum -a 256 -- "$file" 2>/dev/null | awk '{print $1}')"
  else
    printf 'sha256_file: no SHA-256 tool (sha256sum or shasum) is available\n' >&2
    return 1
  fi
  # The pipeline reports awk's status, so validate the digest itself:
  # exactly 64 lowercase hex characters, or no output and a failure.
  if [ "${#out}" -ne 64 ]; then
    return 1
  fi
  case "$out" in
    *[!0-9a-f]*) return 1 ;;
  esac
  printf '%s\n' "$out"
}

_runtime_check_relative_path() {
  local rel="$1"
  local nl tab cr bs
  nl="
"
  tab="$(printf '\t')"
  cr="$(printf '\r')"
  bs="$(printf '\\')"
  case "$rel" in
    ""|/*|*"$nl"*|*"$tab"*|*"$cr"*|*"$bs"*)
      printf 'invalid source path: %s\n' "$rel" >&2
      return 1
      ;;
  esac
  case "$rel" in
    *:*)
      # A colon is only rejected as a drive prefix (X:...), not in names.
      case "$rel" in
        ?:*) printf 'invalid source path: %s\n' "$rel" >&2; return 1 ;;
      esac
      ;;
  esac
  local rest="$rel" part
  while [ -n "$rest" ]; do
    case "$rest" in
      */*) part="${rest%%/*}"; rest="${rest#*/}" ;;
      *) part="$rest"; rest="" ;;
    esac
    if [ -z "$part" ] || [ "$part" = "." ] || [ "$part" = ".." ]; then
      printf 'invalid source path: %s\n' "$rel" >&2
      return 1
    fi
  done
  if command -v iconv >/dev/null 2>&1; then
    if ! printf '%s' "$rel" | LC_ALL=C iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1; then
      printf 'source path is not valid UTF-8: %s\n' "$rel" >&2
      return 1
    fi
  fi
  return 0
}

_runtime_check_no_symlink_components() {
  local root="$1" rel="$2"
  local cur="$root" rest="$rel" part
  while [ -n "$rest" ]; do
    case "$rest" in
      */*) part="${rest%%/*}"; rest="${rest#*/}" ;;
      *) part="$rest"; rest="" ;;
    esac
    cur="$cur/$part"
    if [ -L "$cur" ]; then
      printf 'source path contains a symbolic link: %s\n' "$rel" >&2
      return 1
    fi
  done
  return 0
}

# _runtime_digest_records ROOT COLLECTED_LIST_FILE
# COLLECTED_LIST_FILE holds NUL-separated repository-relative paths.
# Records are "path<TAB>sha256<LF>" in byte order; prints the hex digest.
_runtime_digest_records() {
  local root="$1" list_file="$2"
  local sorted_file records_file
  sorted_file="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-paths.XXXXXX")" || return 1
  records_file="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-records.XXXXXX")" || { rm -f -- "$sorted_file"; return 1; }
  if ! LC_ALL=C sort -z -u -- "$list_file" > "$sorted_file" 2>/dev/null; then
    printf 'cannot sort source path census\n' >&2
    rm -f -- "$sorted_file" "$records_file"
    return 1
  fi
  local hash_tool=""
  if command -v sha256sum >/dev/null 2>&1; then
    hash_tool="sha256sum"
  elif command -v shasum >/dev/null 2>&1; then
    hash_tool="shasum"
  else
    printf 'sha256_file: no SHA-256 tool (sha256sum or shasum) is available\n' >&2
    rm -f -- "$sorted_file" "$records_file"
    return 1
  fi
  local batch_output
  batch_output="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-hashes.XXXXXX")" || { rm -f -- "$sorted_file" "$records_file"; return 1; }
  local rel digest line batch_index batch_count
  local batch_args batch_rels
  exec 9< "$sorted_file" 2>/dev/null || { rm -f -- "$sorted_file" "$records_file" "$batch_output"; return 1; }
  while :; do
    batch_args=()
    batch_rels=()
    batch_count=0
    while [ "$batch_count" -lt 64 ] && IFS= read -r -d '' rel <&9; do
      if ! _runtime_check_relative_path "$rel"; then
        exec 9<&-
        rm -f -- "$sorted_file" "$records_file" "$batch_output"
        return 1
      fi
      if [ -L "$root/$rel" ] || [ ! -f "$root/$rel" ]; then
        printf 'source path is not a regular file: %s\n' "$rel" >&2
        exec 9<&-
        rm -f -- "$sorted_file" "$records_file" "$batch_output"
        return 1
      fi
      batch_args+=("$root/$rel")
      batch_rels+=("$rel")
      batch_count=$((batch_count + 1))
    done
    if [ "$batch_count" -eq 0 ]; then
      break
    fi
    local hash_status=0
    if [ "$hash_tool" = "sha256sum" ]; then
      sha256sum -- "${batch_args[@]}" > "$batch_output" 2>/dev/null || hash_status=$?
    else
      shasum -a 256 -- "${batch_args[@]}" > "$batch_output" 2>/dev/null || hash_status=$?
    fi
    batch_index=0
    while IFS= read -r line || [ -n "$line" ]; do
      batch_index=$((batch_index + 1))
      case "$line" in
        \\*) line="${line#\\}" ;;
      esac
      digest="${line:0:64}"
      if [ "$batch_index" -gt "$batch_count" ]; then
        printf 'cannot hash source file: %s\n' "${batch_rels[$((batch_count - 1))]}" >&2
        exec 9<&-
        rm -f -- "$sorted_file" "$records_file" "$batch_output"
        return 1
      fi
      case "$digest" in
        *[!0-9a-f]*|'')
          printf 'cannot hash source file: %s\n' "${batch_rels[$((batch_index - 1))]}" >&2
          exec 9<&-
          rm -f -- "$sorted_file" "$records_file" "$batch_output"
          return 1
          ;;
      esac
      if [ "$hash_status" -ne 0 ] || [ "${#digest}" -ne 64 ]; then
        printf 'cannot hash source file: %s\n' "${batch_rels[$((batch_index - 1))]}" >&2
        exec 9<&-
        rm -f -- "$sorted_file" "$records_file" "$batch_output"
        return 1
      fi
      printf '%s\t%s\n' "${batch_rels[$((batch_index - 1))]}" "$digest" >> "$records_file"
    done < "$batch_output"
    if [ "$hash_status" -ne 0 ] || [ "$batch_index" -ne "$batch_count" ]; then
      printf 'cannot hash source file: %s\n' "${batch_rels[0]}" >&2
      exec 9<&-
      rm -f -- "$sorted_file" "$records_file" "$batch_output"
      return 1
    fi
  done
  exec 9<&-
  rm -f -- "$batch_output"
  sha256_file "$records_file"
  local code=$?
  rm -f -- "$sorted_file" "$records_file"
  return $code
}

# _runtime_collect_tree ROOT PREFIX OUT_LIST
# Appends NUL-separated relative paths for every regular file under
# ROOT/PREFIX, rejecting symlinks, non-regular files, and bad names.
# Returns nonzero on any failure; OUT_LIST entries may be partial then.
_runtime_collect_tree() {
  local root="$1" prefix="$2" out="$3"
  local dir="$root/$prefix"
  if [ -L "$dir" ] || [ ! -d "$dir" ]; then
    printf 'required source directory is missing or a symbolic link: %s\n' "$prefix" >&2
    return 1
  fi
  if ! _runtime_check_no_symlink_components "$root" "$prefix"; then
    return 1
  fi
  local scan rel
  scan="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-scan.XXXXXX")" || return 1
  if ! find "$dir" -mindepth 1 -print0 > "$scan" 2>/dev/null; then
    printf 'cannot enumerate source directory: %s\n' "$prefix" >&2
    rm -f -- "$scan"
    return 1
  fi
  # The find above prints non-directories only; verify every entry kind.
  while IFS= read -r -d '' path; do
    rel="${path#"$root"/}"
    if [ -L "$path" ]; then
      printf 'source path is a symbolic link: %s\n' "$rel" >&2
      rm -f -- "$scan"
      return 1
    fi
    if [ -d "$path" ]; then
      continue
    fi
    if [ ! -f "$path" ]; then
      printf 'source path is not a regular file: %s\n' "$rel" >&2
      rm -f -- "$scan"
      return 1
    fi
    if ! _runtime_check_relative_path "$rel"; then
      rm -f -- "$scan"
      return 1
    fi
    printf '%s\0' "$rel" >> "$out"
  done < "$scan"
  rm -f -- "$scan"
  return 0
}

# The single explicit native-input file list: is_native_input_path and
# native_key both derive their census from this one variable.
_runtime_native_input_files="Containerfile.runtime runtime/CMakeLists.txt runtime/digest_config.h scripts/lib/runtime-inputs.sh scripts/lib/runtime-build.sh scripts/lib/runtime-pins.cmake scripts/packaging/pins.json scripts/packaging/stage_apple.sh scripts/packaging/runtime.patch scripts/packaging/macos/jit.patch libs/assets/src/NativeAssetContract.lua"

is_native_input_path() {
  local path="$1" file
  for file in $_runtime_native_input_files; do
    if [ "$path" = "$file" ]; then
      return 0
    fi
  done
  case "$path" in
    runtime/src/*) return 0 ;;
  esac
  return 1
}

native_key() {
  local root="$1"
  if [ -z "$root" ] || [ ! -d "$root" ]; then
    printf 'native_key: repository root is missing: %s\n' "$root" >&2
    return 1
  fi
  local list_file rel
  list_file="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-native.XXXXXX")" || return 1
  local required_list
  required_list="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-required.XXXXXX")" || { rm -f -- "$list_file"; return 1; }
  for rel in $_runtime_native_input_files; do
    printf '%s\n' "$rel"
  done > "$required_list"
  while IFS= read -r rel; do
    if ! _runtime_check_no_symlink_components "$root" "$rel"; then
      rm -f -- "$required_list" "$list_file"
      return 1
    fi
    if [ -L "$root/$rel" ] || [ ! -f "$root/$rel" ]; then
      printf 'required native input is missing: %s\n' "$rel" >&2
      rm -f -- "$required_list" "$list_file"
      return 1
    fi
    printf '%s\0' "$rel" >> "$list_file"
  done < "$required_list"
  rm -f -- "$required_list"
  if ! _runtime_collect_tree "$root" "runtime/src" "$list_file"; then
    rm -f -- "$list_file"
    return 1
  fi
  # At least one implementation source must be present.
  local found_cpp=0 entry
  while IFS= read -r -d '' entry; do
    case "$entry" in runtime/src/*.cpp) found_cpp=1 ;; esac
  done < "$list_file"
  if [ "$found_cpp" -ne 1 ]; then
    printf 'native input census has no runtime implementation source\n' >&2
    rm -f -- "$list_file"
    return 1
  fi
  local key
  key="$(_runtime_digest_records "$root" "$list_file")"
  local code=$?
  rm -f -- "$list_file"
  if [ $code -ne 0 ]; then
    return 1
  fi
  printf '%s\n' "$key"
}

asset_key() {
  local root="$1"
  local file="$root/libs/assets/src/NativeAssetContract.lua"
  if [ -L "$file" ] || [ ! -f "$file" ]; then
    printf 'asset contract source is missing: libs/assets/src/NativeAssetContract.lua\n' >&2
    return 1
  fi
  if ! _runtime_check_no_symlink_components "$root" "libs/assets/src/NativeAssetContract.lua"; then
    return 1
  fi
  sha256_file "$file"
}

runtime_cache_root() {
  if [ -n "${PORTEMON_RUNTIME_CACHE:-}" ]; then
    printf '%s\n' "$PORTEMON_RUNTIME_CACHE"
  elif [ -n "${XDG_CACHE_HOME:-}" ]; then
    printf '%s/portemon/runtime\n' "$XDG_CACHE_HOME"
  elif [ -n "${HOME:-}" ]; then
    printf '%s/.cache/portemon/runtime\n' "$HOME"
  else
    printf 'runtime cache root requires PORTEMON_RUNTIME_CACHE, XDG_CACHE_HOME, or HOME\n' >&2
    return 1
  fi
}

# The engine commit recorded by a source build, read through the CMake pin
# helper (MODE=love) from the checked-in pin file's love entry. This path
# requires CMake; warm resolution never calls it. Build-time embedding
# goes through the same helper; this only names the expected receipt value.
runtime_pinned_love_commit() {
  local root="$1"
  local script="$root/scripts/lib/runtime-pins.cmake"
  if [ -L "$script" ] || [ ! -f "$script" ]; then
    printf 'dependency pin helper is missing: scripts/lib/runtime-pins.cmake\n' >&2
    return 1
  fi
  if ! command -v cmake >/dev/null 2>&1; then
    printf 'cmake is required to read the pinned LÖVE engine commit\n' >&2
    return 1
  fi
  local rows
  rows="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-pins.XXXXXX")" || return 1
  if ! cmake -DMODE=love -DOUTPUT_FILE="$rows" -P "$script" 1>&2; then
    rm -f -- "$rows"
    return 1
  fi
  local tab f1="" f2="" f3="" f4=""
  tab="$(printf '\t')"
  local commit=""
  while IFS="$tab" read -r f1 f2 f3 f4 || [ -n "$f1" ]; do
    if [ "$f1" = "love" ] && [ -z "$commit" ]; then
      commit="$f2"
    fi
  done < "$rows"
  rm -f -- "$rows"
  case "$commit" in
    ????????????????????????????????????????)
      case "$commit" in
        *[!0-9a-f]*) printf 'dependency pins do not name the LÖVE engine commit\n' >&2; return 1 ;;
      esac
      ;;
    *) printf 'dependency pins do not name the LÖVE engine commit\n' >&2; return 1 ;;
  esac
  printf '%s\n' "$commit"
}
