#!/usr/bin/env bash
# Canonical runtime release assembly: archive one verified source-built
# installation per target and merge a complete set into the pin that
# runtime/canonical.tsv records. Private to the manual release workflow
# and its fixture tests; all identity, receipt, layout, and probe rules
# come from the sourced runtime command.

_release_repo_root() {
  printf '%s\n' "$(cd -- "$(dirname -- "${BASH_SOURCE[0]:-$0}")/../.." 2>/dev/null && pwd)"
}

_RELEASE_TARGETS_SORTED="android-arm64-v8a android-armeabi-v7a android-x86_64 ios-arm64 ios-simulator-arm64 ios-simulator-x86_64 linux-x86_64 macos-universal windows-x86_64"

_release_usage_error() {
  printf 'runtime-release: %s\n' "$1" >&2
  return 2
}

_release_require_runtime() {
  local root="$1"
  if ! command -v runtime_validate_install >/dev/null 2>&1; then
    # shellcheck disable=SC1090
    . "$root/scripts/runtime.sh"
  fi
  if ! command -v runtime_validate_install >/dev/null 2>&1 || ! command -v runtime_validate_layout >/dev/null 2>&1 || ! command -v runtime_validate_pin >/dev/null 2>&1 || ! command -v runtime_probe >/dev/null 2>&1; then
    printf 'runtime-release: runtime validators are unavailable\n' >&2
    return 1
  fi
  return 0
}

_release_version_ok() {
  local version="$1"
  case "$version" in
    ""|*[!0-9]*|0*) return 1 ;;
  esac
  return 0
}

_release_output_is_fresh() {
  local output="$1"
  if [ -L "$output" ]; then
    printf 'runtime-release: output is a symbolic link: %s\n' "$output" >&2
    return 1
  fi
  if [ -e "$output" ] && [ ! -d "$output" ]; then
    printf 'runtime-release: output is not a directory: %s\n' "$output" >&2
    return 1
  fi
  if [ -d "$output" ]; then
    local existing=""
    existing="$(find "$output" -mindepth 1 -maxdepth 1 -print 2>/dev/null | head -n 1)"
    if [ -n "$existing" ]; then
      printf 'runtime-release: output directory is not fresh: %s\n' "$output" >&2
      return 1
    fi
  fi
  return 0
}

# _release_parity ROOT EXTRACTED TMPDIR
# The extracted payload must carry exactly the source payload (the
# installation root minus its receipt): same relative entries, same
# link targets, same regular-file bytes, same executable bits.
_release_parity() {
  local root="$1" extracted="$2" tmpdir="$3"
  local root_file="$tmpdir/parity-root.txt" extracted_file="$tmpdir/parity-extracted.txt"
  local root_sorted="$tmpdir/parity-root-sorted.txt" extracted_sorted="$tmpdir/parity-extracted-sorted.txt"
  local root_rel="$tmpdir/parity-root-rel.txt" extracted_rel="$tmpdir/parity-extracted-rel.txt"
  local root_rel_sorted="$tmpdir/parity-root-rel-sorted.txt" extracted_rel_sorted="$tmpdir/parity-extracted-rel-sorted.txt"
  find "$root" -mindepth 1 ! -path "$root/.portemon-runtime" -print0 > "$root_file" 2>/dev/null || return 1
  find "$extracted" -mindepth 1 -print0 > "$extracted_file" 2>/dev/null || return 1
  LC_ALL=C sort -z -- "$root_file" > "$root_sorted" 2>/dev/null || return 1
  LC_ALL=C sort -z -- "$extracted_file" > "$extracted_sorted" 2>/dev/null || return 1
  local path="" rel=""
  while IFS= read -r -d '' path; do
    printf '%s\0' "${path#"$root"/}" >> "$root_rel"
  done < "$root_sorted"
  while IFS= read -r -d '' path; do
    printf '%s\0' "${path#"$extracted"/}" >> "$extracted_rel"
  done < "$extracted_sorted"
  LC_ALL=C sort -z -- "$root_rel" > "$root_rel_sorted" 2>/dev/null || return 1
  LC_ALL=C sort -z -- "$extracted_rel" > "$extracted_rel_sorted" 2>/dev/null || return 1
  if ! cmp -s -- "$root_rel_sorted" "$extracted_rel_sorted"; then
    printf 'runtime-release: extracted payload entries differ from the verified installation\n' >&2
    return 1
  fi
  while IFS= read -r -d '' path; do
    rel="${path#"$root"/}"
    if [ -L "$path" ]; then
      if [ ! -L "$extracted/$rel" ] || [ "$(readlink -- "$path")" != "$(readlink -- "$extracted/$rel")" ]; then
        printf 'runtime-release: extracted link differs: %s\n' "$rel" >&2
        return 1
      fi
    elif [ -d "$path" ]; then
      if [ ! -d "$extracted/$rel" ] || [ -L "$extracted/$rel" ]; then
        printf 'runtime-release: extracted directory differs: %s\n' "$rel" >&2
        return 1
      fi
    elif [ -f "$path" ]; then
      if [ ! -f "$extracted/$rel" ] || [ -L "$extracted/$rel" ]; then
        printf 'runtime-release: extracted file is missing: %s\n' "$rel" >&2
        return 1
      fi
      if [ "$(sha256_file "$path")" != "$(sha256_file "$extracted/$rel")" ]; then
        printf 'runtime-release: extracted bytes differ: %s\n' "$rel" >&2
        return 1
      fi
      if [ -x "$path" ] && [ ! -x "$extracted/$rel" ]; then
        printf 'runtime-release: extracted file lost its executable bit: %s\n' "$rel" >&2
        return 1
      fi
      if [ ! -x "$path" ] && [ -x "$extracted/$rel" ]; then
        printf 'runtime-release: extracted file gained an executable bit: %s\n' "$rel" >&2
        return 1
      fi
    else
      printf 'runtime-release: verified installation contains a non-regular entry: %s\n' "$rel" >&2
      return 1
    fi
  done < "$root_sorted"
  return 0
}

_release_archive() {
  local target="" root="" output=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --target)
        if [ -n "$target" ] || [ $# -lt 2 ]; then _release_usage_error "usage: archive --target ID --root PATH --output DIR"; return 2; fi
        target="$2"; shift 2 ;;
      --root)
        if [ -n "$root" ] || [ $# -lt 2 ]; then _release_usage_error "usage: archive --target ID --root PATH --output DIR"; return 2; fi
        root="$2"; shift 2 ;;
      --output)
        if [ -n "$output" ] || [ $# -lt 2 ]; then _release_usage_error "usage: archive --target ID --root PATH --output DIR"; return 2; fi
        output="$2"; shift 2 ;;
      *)
        _release_usage_error "usage: archive --target ID --root PATH --output DIR"
        return 2 ;;
    esac
  done
  if [ -z "$target" ] || [ -z "$root" ] || [ -z "$output" ]; then
    _release_usage_error "usage: archive --target ID --root PATH --output DIR"
    return 2
  fi
  local repo=""
  repo="$(_release_repo_root)"
  _release_require_runtime "$repo" || return 1
  if ! runtime_is_known_target "$target"; then
    printf 'runtime-release: unknown runtime target: %s\n' "$target" >&2
    return 2
  fi
  case "$root" in
    */) root="${root%/}" ;;
  esac
  if ! _release_output_is_fresh "$output"; then
    return 1
  fi
  local key="" asset="" expected_love=""
  if ! key="$(native_key "$repo" 2>/dev/null)"; then
    printf 'runtime-release: cannot fingerprint the native runtime inputs\n' >&2
    return 1
  fi
  if ! asset="$(asset_key "$repo" 2>/dev/null)"; then
    printf 'runtime-release: cannot fingerprint the asset contract source\n' >&2
    return 1
  fi
  if ! expected_love="$(runtime_pinned_love_commit "$repo" 2>/dev/null)"; then
    printf 'runtime-release: cannot read the pinned engine commit\n' >&2
    return 1
  fi
  local validated_love=""
  if ! validated_love="$(runtime_validate_install "$root" "$target" "$key" "$asset" "local")"; then
    return 1
  fi
  if [ "$validated_love" != "$expected_love" ]; then
    printf 'runtime-release: installation engine commit does not match the pin\n' >&2
    return 1
  fi
  local tmpdir=""
  tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/portemon-runtime-release.XXXXXX")" || return 1
  local archive_name="runtime-$target.tar.gz"
  local archive_path="$tmpdir/$archive_name"
  local status=0
  if ! tar -czf "$archive_path" --exclude='.portemon-runtime' --exclude='./.portemon-runtime' -C "$root" . 2>/dev/null; then
    printf 'runtime-release: cannot archive target %s\n' "$target" >&2
    status=1
  fi
  local extracted="$tmpdir/extracted"
  if [ "$status" -eq 0 ]; then
    mkdir -p -- "$extracted" || status=1
  fi
  if [ "$status" -eq 0 ]; then
    local list_file="$tmpdir/members.txt" tv_file="$tmpdir/members-tv.txt"
    if ! tar -tzf "$archive_path" > "$list_file" 2>/dev/null || ! tar -tvzf "$archive_path" > "$tv_file" 2>/dev/null; then
      printf 'runtime-release: archive cannot be listed for target %s\n' "$target" >&2
      status=1
    else
      local member="" stripped=""
      while IFS= read -r member || [ -n "$member" ]; do
        stripped="$member"
        while case "$stripped" in ./*) true ;; *) false ;; esac; do
          stripped="${stripped#./}"
        done
        case "$stripped" in
          .portemon-runtime|*/.portemon-runtime|*.nds|*.love|*.cpp)
            printf 'runtime-release: archive contains a forbidden member: %s\n' "$member" >&2
            status=1 ;;
        esac
      done < "$list_file"
      if [ "$status" -eq 0 ] && ! runtime_validate_tar_members "$list_file" "$tv_file" "$extracted"; then
        status=1
      fi
    fi
  fi
  if [ "$status" -eq 0 ]; then
    if ! tar -xzf "$archive_path" -C "$extracted" 2>/dev/null; then
      printf 'runtime-release: archive cannot be extracted for target %s\n' "$target" >&2
      status=1
    elif ! runtime_validate_layout "$extracted" "$target"; then
      printf 'runtime-release: extracted layout is incomplete for target %s\n' "$target" >&2
      status=1
    elif ! _release_parity "$root" "$extracted" "$tmpdir"; then
      status=1
    fi
  fi
  if [ "$status" -eq 0 ]; then
    local host_target=""
    host_target="$(runtime_host_target 2>/dev/null || true)"
    if [ "$target" = "$host_target" ] && runtime_is_runnable_target "$target"; then
      if ! runtime_probe "$extracted" "$target" "$key" "$asset" "$expected_love"; then
        printf 'runtime-release: extracted host probe failed for target %s\n' "$target" >&2
        status=1
      fi
    fi
    if [ "$status" -eq 0 ] && [ "$target" = "linux-x86_64" ] && [ "$host_target" = "linux-x86_64" ] && command -v ldd >/dev/null 2>&1; then
      local relpath=""
      for relpath in "libexec/love" "lib/liblove.so"; do
        if [ -f "$extracted/$relpath" ]; then
          local ldd_out=""
          ldd_out="$(ldd "$extracted/$relpath" 2>/dev/null || true)"
          case "$ldd_out" in
            *"not found"*)
              printf 'runtime-release: extracted host has an unresolved shared library: %s\n' "$relpath" >&2
              status=1 ;;
          esac
        fi
      done
    fi
  fi
  if [ "$status" -ne 0 ]; then
    rm -rf -- "$tmpdir"
    return 1
  fi
  local archive_sha=""
  archive_sha="$(sha256_file "$archive_path")" || { rm -rf -- "$tmpdir"; return 1; }
  local metadata_path="$tmpdir/runtime-$target.tsv"
  {
    printf 'schema\t1\n'
    printf 'input\t%s\n' "$key"
    printf 'asset\t%s\n' "$asset"
    printf 'love\t%s\n' "$expected_love"
    printf 'target\t%s\t%s\n' "$target" "$archive_sha"
  } > "$metadata_path" || { rm -rf -- "$tmpdir"; return 1; }
  if ! _release_output_is_fresh "$output"; then
    rm -rf -- "$tmpdir"
    return 1
  fi
  mkdir -p -- "$output" || { rm -rf -- "$tmpdir"; return 1; }
  if ! mv -- "$archive_path" "$output/$archive_name" || ! mv -- "$metadata_path" "$output/runtime-$target.tsv"; then
    rm -f -- "$output/$archive_name" "$output/runtime-$target.tsv"
    rm -rf -- "$tmpdir"
    return 1
  fi
  rm -rf -- "$tmpdir"
  return 0
}

_RELEASE_META_INPUT=""
_RELEASE_META_ASSET=""
_RELEASE_META_LOVE=""
_RELEASE_META_SHA=""

_release_parse_metadata() {
  local file="$1" target="$2"
  _RELEASE_META_INPUT=""; _RELEASE_META_ASSET=""; _RELEASE_META_LOVE=""; _RELEASE_META_SHA=""
  if [ -L "$file" ] || [ ! -f "$file" ]; then
    printf 'runtime-release: metadata is missing: %s\n' "$file" >&2
    return 1
  fi
  local cr=""
  cr="$(printf '\r')"
  if grep -q "$cr" "$file" 2>/dev/null; then
    printf 'runtime-release: metadata contains a carriage return: %s\n' "$file" >&2
    return 1
  fi
  local tab=""
  tab="$(printf '\t')"
  local row=0 f1="" f2="" f3="" f4=""
  while IFS="$tab" read -r f1 f2 f3 f4 || [ -n "$f1" ] || [ -n "$f2" ] || [ -n "$f3" ] || [ -n "$f4" ]; do
    row=$((row + 1))
    if [ -n "$f4" ]; then
      printf 'runtime-release: metadata row is malformed: %s\n' "$file" >&2
      return 1
    fi
    case "$row" in
      1)
        if [ "$f1" != "schema" ] || [ "$f2" != "1" ] || [ -n "$f3" ]; then
          printf 'runtime-release: metadata schema row is malformed: %s\n' "$file" >&2; return 1
        fi ;;
      2)
        if [ "$f1" != "input" ] || [ -n "$f3" ] || ! runtime_hex_ok "$f2" 64; then
          printf 'runtime-release: metadata input row is malformed: %s\n' "$file" >&2; return 1
        fi
        _RELEASE_META_INPUT="$f2" ;;
      3)
        if [ "$f1" != "asset" ] || [ -n "$f3" ] || ! runtime_hex_ok "$f2" 64; then
          printf 'runtime-release: metadata asset row is malformed: %s\n' "$file" >&2; return 1
        fi
        _RELEASE_META_ASSET="$f2" ;;
      4)
        if [ "$f1" != "love" ] || [ -n "$f3" ] || ! runtime_hex_ok "$f2" 40; then
          printf 'runtime-release: metadata love row is malformed: %s\n' "$file" >&2; return 1
        fi
        _RELEASE_META_LOVE="$f2" ;;
      5)
        if [ "$f1" != "target" ] || [ "$f2" != "$target" ] || ! runtime_hex_ok "$f3" 64; then
          printf 'runtime-release: metadata target row is malformed: %s\n' "$file" >&2; return 1
        fi
        _RELEASE_META_SHA="$f3" ;;
      *)
        printf 'runtime-release: metadata has extra rows: %s\n' "$file" >&2
        return 1 ;;
    esac
  done < "$file"
  if [ "$row" -ne 5 ]; then
    printf 'runtime-release: metadata is incomplete: %s\n' "$file" >&2
    return 1
  fi
  return 0
}

_release_pin() {
  local version="" input="" output=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --version)
        if [ -n "$version" ] || [ $# -lt 2 ]; then _release_usage_error "usage: pin --version N --input DIR --output PATH"; return 2; fi
        version="$2"; shift 2 ;;
      --input)
        if [ -n "$input" ] || [ $# -lt 2 ]; then _release_usage_error "usage: pin --version N --input DIR --output PATH"; return 2; fi
        input="$2"; shift 2 ;;
      --output)
        if [ -n "$output" ] || [ $# -lt 2 ]; then _release_usage_error "usage: pin --version N --input DIR --output PATH"; return 2; fi
        output="$2"; shift 2 ;;
      *)
        _release_usage_error "usage: pin --version N --input DIR --output PATH"
        return 2 ;;
    esac
  done
  if [ -z "$input" ] || [ -z "$output" ]; then
    _release_usage_error "usage: pin --version N --input DIR --output PATH"
    return 2
  fi
  if ! _release_version_ok "$version"; then
    printf 'runtime-release: version must be a positive decimal integer: %s\n' "$version" >&2
    return 2
  fi
  local repo=""
  repo="$(_release_repo_root)"
  _release_require_runtime "$repo" || return 1
  if [ -L "$input" ] || [ ! -d "$input" ]; then
    printf 'runtime-release: pin input is not a directory: %s\n' "$input" >&2
    return 1
  fi
  case "$input" in
    */) input="${input%/}" ;;
  esac
  if [ -e "$output" ] || [ -L "$output" ]; then
    printf 'runtime-release: pin output already exists: %s\n' "$output" >&2
    return 1
  fi
  local output_dir=""
  output_dir="$(dirname -- "$output")"
  if [ ! -d "$output_dir" ]; then
    printf 'runtime-release: pin output directory is missing: %s\n' "$output_dir" >&2
    return 1
  fi
  local key="" asset="" expected_love=""
  if ! key="$(native_key "$repo" 2>/dev/null)"; then
    printf 'runtime-release: cannot fingerprint the native runtime inputs\n' >&2
    return 1
  fi
  if ! asset="$(asset_key "$repo" 2>/dev/null)"; then
    printf 'runtime-release: cannot fingerprint the asset contract source\n' >&2
    return 1
  fi
  if ! expected_love="$(runtime_pinned_love_commit "$repo" 2>/dev/null)"; then
    printf 'runtime-release: cannot read the pinned engine commit\n' >&2
    return 1
  fi
  local tmpdir=""
  tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/portemon-runtime-pin.XXXXXX")" || return 1
  local status=0
  local entry="" base_name="" target="" known=""
  if ! find "$input" -mindepth 1 -maxdepth 1 -print0 > "$tmpdir/entries0.txt" 2>/dev/null; then
    rm -rf -- "$tmpdir"
    return 1
  fi
  local count=0
  while IFS= read -r -d '' entry; do
    count=$((count + 1))
    if [ -L "$entry" ] || [ ! -f "$entry" ]; then
      printf 'runtime-release: pin input contains a non-regular entry: %s\n' "$entry" >&2
      status=1
    fi
    base_name="$(basename -- "$entry")"
    known=""
    for target in $_RELEASE_TARGETS_SORTED; do
      case "$base_name" in
        "runtime-$target.tar.gz"|"runtime-$target.tsv") known="1" ;;
      esac
    done
    if [ -z "$known" ]; then
      printf 'runtime-release: pin input contains an unexpected file: %s\n' "$base_name" >&2
      status=1
    fi
  done < "$tmpdir/entries0.txt"
  if [ "$count" -ne 18 ]; then
    printf 'runtime-release: pin input must contain exactly one archive and metadata pair per target\n' >&2
    status=1
  fi
  if [ "$status" -eq 0 ]; then
    for target in $_RELEASE_TARGETS_SORTED; do
      if [ ! -f "$input/runtime-$target.tar.gz" ] || [ ! -f "$input/runtime-$target.tsv" ]; then
        printf 'runtime-release: pin input is missing the pair for target %s\n' "$target" >&2
        status=1
      fi
    done
  fi
  local pin_input="" pin_asset="" pin_love=""
  local sha_file="$tmpdir/target-shas.txt"
  : > "$sha_file"
  if [ "$status" -eq 0 ]; then
    for target in $_RELEASE_TARGETS_SORTED; do
      if ! _release_parse_metadata "$input/runtime-$target.tsv" "$target"; then
        status=1
        break
      fi
      if [ -z "$pin_input" ]; then
        pin_input="$_RELEASE_META_INPUT"
        pin_asset="$_RELEASE_META_ASSET"
        pin_love="$_RELEASE_META_LOVE"
      elif [ "$_RELEASE_META_INPUT" != "$pin_input" ] || [ "$_RELEASE_META_ASSET" != "$pin_asset" ] || [ "$_RELEASE_META_LOVE" != "$pin_love" ]; then
        printf 'runtime-release: metadata identity is mixed across targets\n' >&2
        status=1
        break
      fi
      local actual_sha=""
      actual_sha="$(sha256_file "$input/runtime-$target.tar.gz")" || { status=1; break; }
      if [ "$actual_sha" != "$_RELEASE_META_SHA" ]; then
        printf 'runtime-release: archive checksum does not match its metadata for target %s\n' "$target" >&2
        status=1
        break
      fi
      printf '%s\t%s\n' "$target" "$actual_sha" >> "$sha_file"
    done
  fi
  if [ "$status" -eq 0 ]; then
    if [ "$pin_input" != "$key" ] || [ "$pin_asset" != "$asset" ] || [ "$pin_love" != "$expected_love" ]; then
      printf 'runtime-release: metadata identity does not match the current source\n' >&2
      status=1
    fi
  fi
  if [ "$status" -ne 0 ]; then
    rm -rf -- "$tmpdir"
    return 1
  fi
  local proposed=""
  proposed="$(mktemp "$output_dir/.canonical-publish.XXXXXX")" || { rm -rf -- "$tmpdir"; return 1; }
  {
    printf 'schema\t1\n'
    printf 'release\truntime-v%s\n' "$version"
    printf 'input\t%s\n' "$pin_input"
    printf 'asset\t%s\n' "$pin_asset"
    printf 'love\t%s\n' "$pin_love"
    while IFS="$(printf '\t')" read -r target actual_sha; do
      printf 'target\t%s\t%s\n' "$target" "$actual_sha"
    done < "$sha_file"
  } > "$proposed" || { rm -f -- "$proposed"; rm -rf -- "$tmpdir"; return 1; }
  if ! runtime_validate_pin "$proposed"; then
    rm -f -- "$proposed"
    rm -rf -- "$tmpdir"
    return 1
  fi
  if [ -e "$output" ] || [ -L "$output" ]; then
    rm -f -- "$proposed"
    rm -rf -- "$tmpdir"
    return 1
  fi
  if ! mv -- "$proposed" "$output"; then
    rm -f -- "$proposed"
    rm -rf -- "$tmpdir"
    return 1
  fi
  rm -rf -- "$tmpdir"
  return 0
}

_release_main() {
  local command="${1:-}"
  if [ $# -gt 0 ]; then
    shift
  fi
  case "$command" in
    archive)
      _release_archive "$@"
      return $? ;;
    pin)
      _release_pin "$@"
      return $? ;;
    *)
      _release_usage_error "unknown runtime-release command: ${command:-<none>}"
      return 2 ;;
  esac
}

if [ "${BASH_SOURCE[0]:-}" = "${0:-}" ]; then
  _release_main "$@"
  exit $?
fi
