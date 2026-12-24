# Lua producer source census and receipt digest.
# Sourcing this file only defines helpers. sha256_file comes from
# runtime-inputs.sh, which runtime.sh sources first.

producer_key() {
  local root="$1"
  local roots_file="$root/scripts/packaging/producer-roots.txt"
  if [ -L "$roots_file" ] || [ ! -f "$roots_file" ]; then
    printf 'producer roots list is missing: scripts/packaging/producer-roots.txt\n' >&2
    return 1
  fi
  local list_file
  list_file="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-producer.XXXXXX")" || return 1
  local roots_file_seen=""
  local cr
  cr="$(printf '\r')"
  local line
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      *"$cr"*)
        printf 'producer roots list contains a carriage return\n' >&2
        rm -f -- "$list_file"; return 1
        ;;
    esac
    if [ -z "$line" ]; then
      printf 'producer roots list contains a blank line\n' >&2
      rm -f -- "$list_file"; return 1
    fi
    case "$roots_file_seen" in
      *"|$line|"*)
        printf 'producer roots list repeats a root: %s\n' "$line" >&2
        rm -f -- "$list_file"; return 1
    esac
    roots_file_seen="$roots_file_seen|$line|"
    if ! _runtime_check_relative_path "$line"; then
      rm -f -- "$list_file"; return 1
    fi
    if ! _runtime_collect_tree "$root" "$line" "$list_file"; then
      rm -f -- "$list_file"; return 1
    fi
  done < "$roots_file"
  # Drop the packaged stamp itself from the census. A symlinked or
  # non-regular stamp was already rejected while collecting its tree.
  local filtered
  filtered="$(mktemp "${TMPDIR:-/tmp}/portemon-runtime-producer-filtered.XXXXXX")" || { rm -f -- "$list_file"; return 1; }
  local entry
  while IFS= read -r -d '' entry; do
    if [ "$entry" != "data/manifests/producer_stamp.lua" ]; then
      printf '%s\0' "$entry" >> "$filtered"
    fi
  done < "$list_file"
  rm -f -- "$list_file"
  local digest
  digest="$(_runtime_digest_records "$root" "$filtered")"
  local code=$?
  rm -f -- "$filtered"
  if [ $code -ne 0 ]; then
    return 1
  fi
  printf 'd%s\n' "$digest"
}
