#!/usr/bin/env bash
# Launch LÖVE with the data home selected by the development/test command.
# LÖVE 11.5 uses XDG_DATA_HOME on Linux, but PhysFS's user home on macOS.
# Give only the child process a private home; the calling shell is untouched.
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# Test-harness seam: runner self-tests point this at their generated fake
# love executable so nested launches stay recorded fakes. Production
# launches never set it and always resolve through the pinned runtime.
if [ -n "${PORTEMON_FAKE_LOVE:-}" ]; then
  if [ "$(uname -s)" = Darwin ] && [ -n "${XDG_DATA_HOME:-}" ]; then
    exec env HOME="$XDG_DATA_HOME" "$PORTEMON_FAKE_LOVE" "$@"
  fi
  exec "$PORTEMON_FAKE_LOVE" "$@"
fi
if [ "$(uname -s)" = Darwin ] && [ -n "${XDG_DATA_HOME:-}" ]; then
  case "$XDG_DATA_HOME" in
    /*) ;;
    *) echo "love: XDG_DATA_HOME must be an absolute path" >&2; exit 1 ;;
  esac
  mkdir -p -- "$XDG_DATA_HOME"
  exec env HOME="$XDG_DATA_HOME" python3 "$REPO_ROOT/scripts/runtime.py" exec -- "$@"
fi
exec python3 "$REPO_ROOT/scripts/runtime.py" exec -- "$@"
