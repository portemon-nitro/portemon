#!/usr/bin/env bash
# Run one packaged smoke command with an owned platform user-data environment.
set -euo pipefail

platform="$1"
root="$2"
shift 2
smoke_environment_text="$(
  python3 "$(dirname "${BASH_SOURCE[0]}")/smoke_environment.py" \
    --platform "$platform" --root "$root" --format env
)"
smoke_environment=()
while IFS= read -r line; do
  [[ -n "$line" ]] && smoke_environment+=("$line")
done <<< "$smoke_environment_text"
exec env "${smoke_environment[@]}" "$@"
