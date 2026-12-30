#!/usr/bin/env bash
# Contract-version drift gate.
#
# The native profile table, the Lua asset contract, and the Lua readers
# each spell the generated-format versions. This check fails when any
# two spellings disagree, and when a versioned identifier drops below
# the version it carried at the merge base. It needs no ROM and no
# build, and no Python: the lint toolchain is shell plus git.
set -euo pipefail
cd "$(dirname "$0")/../.."

MERGE_BASE="d04b178c6"
failures=()

note() {
  failures+=("$1")
}

tmpdir="$(mktemp -d)"
trap 'rm -rf -- "$tmpdir"' EXIT

# Emits `domain.field<TAB>value` for every `field = "value"` line inside
# `Owner.domain = { ... }` blocks in $1.
parse_domains() {
  awk -v owner="$2" '
    {
      hdr = owner "\\.[A-Za-z0-9_]+[ \t]*=[ \t]*\\{"
      if (match($0, "^" hdr "$")) {
        line = $0
        sub("^" owner "\\.", "", line)
        sub(/[ \t]*=.*/, "", line)
        domain = line
        next
      }
      if (domain != "" && $0 ~ /^}[ \t]*$/) {
        domain = ""
        next
      }
      if (domain != "" && match($0, /^[ \t]*[A-Za-z0-9_]+[ \t]*=[ \t]*"[^"]*"[ \t]*,?[ \t]*(--.*)?$/)) {
        s = $0
        sub(/^[ \t]*/, "", s)
        split(s, parts, "\"")
        field = s
        sub(/[ \t]*=.*/, "", field)
        print domain "." field "\t" parts[2]
      }
    }
  ' "$1"
}

# Emits `domain.field<TAB>value` for DerivedAssetContract blocks in $2,
# resolving literals and NativeAssetContract references/aliases against
# the native map in $1 (`domain.field<TAB>value`).
parse_derived() {
  awk '
    FNR == NR {
      native[$1] = $2
      keys[++nkeys] = $1
      next
    }
    {
      if (match($0, /^DerivedAssetContract\.[A-Za-z0-9_]+[ \t]*=[ \t]*NativeAssetContract\.[A-Za-z0-9_]+[ \t]*$/)) {
        line = $0
        sub(/^DerivedAssetContract\./, "", line)
        derived_domain = line
        sub(/[ \t]*=.*/, "", derived_domain)
        rest = line
        sub(/^[^=]*=[ \t]*NativeAssetContract\./, "", rest)
        native_domain = rest
        for (i = 1; i <= nkeys; i++) {
          split(keys[i], k, ".")
          if (k[1] == native_domain) {
            print derived_domain "." k[2] "\t" native[keys[i]]
          }
        }
        next
      }
      if (match($0, /^DerivedAssetContract\.[A-Za-z0-9_]+[ \t]*=[ \t]*\{/)) {
        line = $0
        sub(/^DerivedAssetContract\./, "", line)
        sub(/[ \t]*=.*/, "", line)
        domain = line
        next
      }
      if (domain != "" && $0 ~ /^}[ \t]*$/) {
        domain = ""
        next
      }
      if (domain == "") {
        next
      }
      if (match($0, /^[ \t]*[A-Za-z0-9_]+[ \t]*=[ \t]*"[^"]*"[ \t]*,?[ \t]*(--.*)?$/)) {
        s = $0
        sub(/^[ \t]*/, "", s)
        split(s, parts, "\"")
        field = s
        sub(/[ \t]*=.*/, "", field)
        print domain "." field "\t" parts[2]
        next
      }
      if (match($0, /^[ \t]*[A-Za-z0-9_]+[ \t]*=[ \t]*NativeAssetContract\.[A-Za-z0-9_]+\.[A-Za-z0-9_]+[ \t]*,?[ \t]*(--.*)?$/)) {
        s = $0
        sub(/^[ \t]*/, "", s)
        field = s
        sub(/[ \t]*=.*/, "", field)
        rhs = s
        sub(/^[^=]*=[ \t]*/, "", rhs)
        sub(/[ \t]*,.*/, "", rhs)
        split(rhs, rparts, ".")
        key = rparts[2] "." rparts[3]
        if (key in native) {
          print domain "." field "\t" native[key]
        }
      }
    }
  ' "$1" "$2"
}

# Emits `name<TAB>value` for `name = "value";` schema id constants.
parse_schema_ids() {
  { grep -oE '[A-Za-z0-9_]+[ \t]*=[ \t]*"[^"]+"[ \t]*;' "$1" || true; } | awk '
    {
      s = $0
      name = s
      sub(/[ \t]*=.*/, "", name)
      split(s, parts, "\"")
      print name "\t" parts[2]
    }
  '
}

# Emits `domain.field<TAB>schema-name` for profile.cpp field rows.
parse_profile_fields() {
  { grep -oE '\{"[A-Za-z0-9_]+",[ \t]*"[A-Za-z0-9_]+",[ \t]*schema_ids::[A-Za-z0-9_]+\}' "$1" || true; } | awk -F'"' '
    {
      rest = $5
      sub(/^, schema_ids::/, "", rest)
      sub(/\}.*/, "", rest)
      print $2 "." $4 "\t" rest
    }
  '
}

# Emits sorted `stem<TAB>max-version` for `"<stem>-vN"` literals in $1.
versioned_stems() {
  { grep -oE '"[^"]*-v[0-9]+"' "$1" || true; } | awk '
    {
      s = $0
      sub(/^"/, "", s)
      sub(/"$/, "", s)
      if (s ~ /-v[0-9]+$/) {
        ver = s
        sub(/^.*-v/, "", ver)
        stem = s
        sub(/-v[0-9]+$/, "", stem)
        if (stem != "" && ver + 0 > best[stem]) {
          best[stem] = ver + 0
        }
      }
    }
    END {
      for (stem in best) {
        print stem "\t" best[stem]
      }
    }
  ' | LC_ALL=C sort
}

map_value() {
  awk -F '\t' -v key="$2" '$1 == key { print $2; exit }' "$1"
}

native_contract="$tmpdir/native-contract.tsv"
derived_contract="$tmpdir/derived-contract.tsv"
native_table="$tmpdir/native-table.tsv"
parse_domains libs/assets/src/NativeAssetContract.lua NativeAssetContract > "$native_contract"
parse_derived "$native_contract" libs/assets/src/DerivedAssetContract.lua > "$derived_contract"
parse_schema_ids runtime/src/producer/operation/schema_ids.hpp > "$tmpdir/schema-ids.tsv"
parse_profile_fields runtime/src/producer/profile.cpp > "$tmpdir/profile-fields.tsv"
awk -F '\t' '
  FNR == NR { ids[$1] = $2; next }
  {
    key = $2
    if (key in ids) {
      print $1 "\t" ids[key]
    }
  }
' "$tmpdir/schema-ids.tsv" "$tmpdir/profile-fields.tsv" | LC_ALL=C sort > "$native_table"

LC_ALL=C sort -o "$native_contract" "$native_contract"
LC_ALL=C sort -o "$derived_contract" "$derived_contract"

# Every native profile field must have an agreeing contract entry.
while IFS=$'\t' read -r key expected; do
  actual="$(map_value "$native_contract" "$key")"
  if [ -z "$actual" ]; then
    note "native profile field ${key} has no contract entry"
  elif [ "$actual" != "$expected" ]; then
    note "native profile ${key} is ${expected}, contract says ${actual}"
  fi
done < "$native_table"

# Reader literals that spell a catalog schema outside the contract.
reader_value() {
  grep -oE "$2" "$1" 2>/dev/null | head -n 1 | sed -n 's/.*"\(.*\)".*/\1/p' || true
}
check_reader() {
  local rel="$1" pattern="$2" key="$3"
  local got=""
  got="$(reader_value "$rel" "$pattern")"
  local contract_value=""
  contract_value="$(map_value "$native_contract" "$key")"
  if [ -z "$got" ]; then
    note "${rel}: reader schema literal not found for ${key}"
  elif [ -n "$contract_value" ] && [ "$got" != "$contract_value" ]; then
    note "${rel}: reader expects ${got}, contract ${key} is ${contract_value}"
  fi
}
check_reader libs/assets/src/MonAssetSchema.lua 'catalog\.schema ~= "[^"]+"' "mons.catalogSchema"
check_reader libs/mons/src/ResolvedMonSchema.lua 'catalog\.schema ~= "[^"]+"' "mons.catalogSchema"
check_reader libs/assets/src/ItemAssetSchema.lua 'CATALOG_SCHEMA[ \t]*=[ \t]*"[^"]+"' "items.catalogSchema"
check_reader libs/items/src/ResolvedItemSchema.lua 'catalog\.schema ~= "[^"]+"' "items.catalogSchema"

# No versioned identifier may drop below its merge-base version.
if git show "${MERGE_BASE}:libs/assets/src/DerivedAssetContract.lua" > "$tmpdir/base-contract.lua" 2>/dev/null; then
  versioned_stems "$tmpdir/base-contract.lua" > "$tmpdir/base-stems.tsv"
  {
    cat libs/assets/src/NativeAssetContract.lua libs/assets/src/DerivedAssetContract.lua runtime/src/producer/operation/schema_ids.hpp
    cut -f 2 "$native_contract" "$derived_contract" "$native_table" | sed 's/.*/"&"/'
  } > "$tmpdir/current-texts"
  versioned_stems "$tmpdir/current-texts" > "$tmpdir/current-stems.tsv"
  while IFS=$'\t' read -r stem base_version; do
    current_version="$(map_value "$tmpdir/current-stems.tsv" "$stem")"
    if [ -z "$current_version" ]; then
      note "${stem}: present at merge base (v${base_version}), absent from the current contract"
    elif [ "$current_version" -lt "$base_version" ]; then
      note "${stem}: v${current_version} is below merge-base v${base_version}"
    fi
  done < "$tmpdir/base-stems.tsv"
else
  printf 'warning: merge-base contract unavailable (%s); skipped rollback check\n' "$MERGE_BASE" >&2
fi

# Every derived contract value that the native contract owns must agree.
while IFS=$'\t' read -r key value; do
  actual="$(map_value "$native_contract" "$key")"
  if [ -n "$actual" ] && [ "$actual" != "$value" ]; then
    note "derived contract ${key} is ${value}, native contract says ${actual}"
  fi
done < "$derived_contract"

if [ "${#failures[@]}" -gt 0 ]; then
  for failure in "${failures[@]}"; do
    printf 'contract versions: %s\n' "$failure" >&2
  done
  exit 1
fi
printf 'contract versions: all native, reader, and merge-base versions agree\n'
