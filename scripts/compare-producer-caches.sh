#!/usr/bin/env bash
# Compare producer caches built from the same ROM by two trees.
#
# Build mode (default):
#   scripts/compare-producer-caches.sh <rom.nds-or.zip> [options]
#     builds the complete cache in a detached worktree of --ref (default:
#     master, the retired Lua producer) and in --branch-dir (default: this
#     checkout, including uncommitted changes), each under its own
#     PORTEMON_SAVE_DIR inside --out (default: .agents/tmp/producer-compare),
#     then compares the per-game cache trees file by file.
# Compare-only mode:
#   scripts/compare-producer-caches.sh --compare-only <dirA> <dirB> [options]
#     compares two already-built cache trees; no ROM or build needed.
#
# Options:
#   --ref <git-ref>        ref for tree A (default: master)
#   --branch-dir <dir>     tree B checkout (default: this repository)
#   --out <dir>            output root for save dirs, worktree and reports
#   --allow-file <file>    one unexplained path or path prefix per line
#                          ('#' comments allowed); matching diffs are listed
#                          as allowed and do not fail the comparison
#   --keep-worktree        do not remove the --ref worktree afterwards
#
# Reports (same.txt, only-a.txt, only-b.txt, different.txt, allowed.txt,
# summary.txt) are written under <out>/report. Exit status: 0 when every
# difference is allowed or absent, 1 on unexplained differences, 2 on
# usage or build failure.
set -euo pipefail

usage() {
  echo "usage: scripts/compare-producer-caches.sh <rom> [--ref <ref>] [--branch-dir <dir>] [--out <dir>] [--allow-file <file>] [--keep-worktree]" >&2
  echo "   or: scripts/compare-producer-caches.sh --compare-only <dirA> <dirB> [--out <dir>] [--allow-file <file>]" >&2
}

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
rom=""
ref="master"
branch_dir="$repo_root"
out_dir="$repo_root/.agents/tmp/producer-compare"
allow_file=""
compare_only=0
keep_worktree=0
dir_a=""
dir_b=""

while [ $# -gt 0 ]; do
  case "$1" in
    --compare-only)
      compare_only=1
      shift
      [ $# -ge 2 ] || { usage; exit 2; }
      dir_a="$1"; dir_b="$2"; shift 2
      ;;
    --ref) [ $# -ge 2 ] || { usage; exit 2; }; ref="$2"; shift 2 ;;
    --branch-dir) [ $# -ge 2 ] || { usage; exit 2; }; branch_dir="$2"; shift 2 ;;
    --out) [ $# -ge 2 ] || { usage; exit 2; }; out_dir="$2"; shift 2 ;;
    --allow-file) [ $# -ge 2 ] || { usage; exit 2; }; allow_file="$2"; shift 2 ;;
    --keep-worktree) keep_worktree=1; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) echo "unknown option: $1" >&2; usage; exit 2 ;;
    *)
      [ -z "$rom" ] || { echo "unexpected argument: $1" >&2; usage; exit 2; }
      rom="$1"; shift
      ;;
  esac
done

if [ "$compare_only" -eq 1 ]; then
  [ -z "$rom" ] || { echo "--compare-only takes no ROM argument" >&2; usage; exit 2; }
else
  [ -n "$rom" ] || { usage; exit 2; }
  [ -f "$rom" ] || { echo "ROM not found: $rom" >&2; exit 2; }
  rom="$(cd "$(dirname "$rom")" && pwd)/$(basename "$rom")"
fi
[ -n "$allow_file" ] && [ -f "$allow_file" ] || { [ -z "$allow_file" ] || { echo "allow file not found: $allow_file" >&2; exit 2; }; }

mkdir -p "$out_dir/report"
report_dir="$out_dir/report"
worktree_dir="$out_dir/master-worktree"
created_worktree=0
cleanup() {
  if [ "$created_worktree" -eq 1 ] && [ "$keep_worktree" -eq 0 ]; then
    git -C "$repo_root" worktree remove --force "$worktree_dir" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

# Print the compared cache tree for a save dir: the per-game directory the
# build populated (heartgold preferred, soulsilver otherwise).
cache_tree() {
  local save_dir="$1"
  local base="$save_dir/love/portemon"
  if [ -d "$base/heartgold" ]; then
    echo "$base/heartgold"
  elif [ -d "$base/soulsilver" ]; then
    echo "$base/soulsilver"
  else
    ls "$base" >&2 2>/dev/null || echo "no save dir at $save_dir" >&2
    return 1
  fi
}

build_tree() {
  local label="$1" tree_dir="$2" save_dir="$3"
  echo "== building $label cache in $tree_dir (save dir: $save_dir)"
  mkdir -p "$save_dir"
  if ! (cd "$tree_dir" && PORTEMON_SAVE_DIR="$save_dir" scripts/buildcache.sh "$rom"); then
    echo "cache build failed for $label" >&2
    return 1
  fi
  cache_tree "$save_dir"
}

if [ "$compare_only" -eq 0 ]; then
  if [ -e "$worktree_dir" ]; then
    echo "worktree path already exists: $worktree_dir (remove it or pass --keep-worktree with a reused --out)" >&2
    exit 2
  fi
  git -C "$repo_root" worktree add --detach "$worktree_dir" "$ref" >/dev/null
  created_worktree=1
  dir_a="$(build_tree "A ($ref)" "$worktree_dir" "$out_dir/save-a")" || exit 2
  dir_b="$(build_tree "B (branch)" "$branch_dir" "$out_dir/save-b")" || exit 2
fi

[ -d "$dir_a" ] || { echo "tree A not found: $dir_a" >&2; exit 2; }
[ -d "$dir_b" ] || { echo "tree B not found: $dir_b" >&2; exit 2; }

list_files() {
  (cd "$1" && find . -type f -printf '%P\n' | LC_ALL=C sort)
}
list_files "$dir_a" > "$out_dir/list-a.txt"
list_files "$dir_b" > "$out_dir/list-b.txt"
comm -23 "$out_dir/list-a.txt" "$out_dir/list-b.txt" > "$report_dir/only-a.txt"
comm -13 "$out_dir/list-a.txt" "$out_dir/list-b.txt" > "$report_dir/only-b.txt"
comm -12 "$out_dir/list-a.txt" "$out_dir/list-b.txt" > "$out_dir/common.txt"

: > "$report_dir/same.txt"
: > "$report_dir/different.txt"
while IFS= read -r rel; do
  if cmp -s -- "$dir_a/$rel" "$dir_b/$rel"; then
    echo "$rel" >> "$report_dir/same.txt"
  else
    echo "$rel" >> "$report_dir/different.txt"
  fi
done < "$out_dir/common.txt"

# Split unexplained diffs from allow-listed ones. An allow entry matches a
# path exactly or as a directory prefix.
: > "$report_dir/allowed.txt"
: > "$out_dir/unexplained.txt"
is_allowed() {
  [ -n "$allow_file" ] || return 1
  local rel="$1" entry
  while IFS= read -r entry || [ -n "$entry" ]; do
    case "$entry" in ''|'#'*) continue ;; esac
    entry="${entry%/}"
    if [ "$rel" = "$entry" ]; then return 0; fi
    case "$rel" in "$entry"/*) return 0 ;; esac
  done < "$allow_file"
  return 1
}
for kind in only-a only-b different; do
  while IFS= read -r rel; do
    if is_allowed "$rel"; then
      echo "$kind $rel" >> "$report_dir/allowed.txt"
    else
      echo "$kind $rel" >> "$out_dir/unexplained.txt"
    fi
  done < "$report_dir/$kind.txt"
done

count() { wc -l < "$1" | tr -d ' '; }
{
  echo "tree A: $dir_a"
  echo "tree B: $dir_b"
  echo "same:       $(count "$report_dir/same.txt")"
  echo "only-a:     $(count "$report_dir/only-a.txt")"
  echo "only-b:     $(count "$report_dir/only-b.txt")"
  echo "different:  $(count "$report_dir/different.txt")"
  echo "allowed:    $(count "$report_dir/allowed.txt")"
  echo "unexplained: $(count "$out_dir/unexplained.txt")"
} > "$report_dir/summary.txt"
cat "$report_dir/summary.txt"

if [ -s "$out_dir/unexplained.txt" ]; then
  echo "unexplained differences (see $report_dir):" >&2
  cat "$out_dir/unexplained.txt" >&2
  exit 1
fi
echo "compare clean: no unexplained differences"
