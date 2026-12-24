#!/usr/bin/env bash
# Launch LÖVE with the data home selected by the development/test command.
# LÖVE 11.5 uses XDG_DATA_HOME on Linux, but PhysFS's user home on macOS;
# the runtime command maps the data home only for the launched child.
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
exec "$REPO_ROOT/scripts/runtime.sh" exec -- "$@"
