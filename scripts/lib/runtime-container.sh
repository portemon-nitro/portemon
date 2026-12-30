# Dev-machine container delegation: on a Linux host outside CI, the
# containerizable native operations (linux-x86_64 source build, check,
# test, formatting, fuzz) run inside the pinned build image from
# Containerfile.runtime instead of on the host toolchain. Sourcing this
# file only defines helpers; scripts/runtime.sh sources it alongside the
# other runtime helpers and dispatches through it.
#
# Selection is environment-driven; nothing about a particular machine
# (socket paths included) is baked in:
#   PORTEMON_RUNTIME_CONTAINER=off|on|auto (default auto; auto means
#     containerize unless CI is set, where the host toolchain is used)
#   PORTEMON_RUNTIME_CONTAINER_ENGINE=<command|path|unix://socket-url>
#     unset: probe podman, then docker, on PATH.
#     unix://...: talk to that podman service socket with the podman
#       client (e.g. unix:///run/user/1000/podman/podman.sock).
# Inside the container PORTEMON_RUNTIME_IN_CONTAINER=1 (set by the image
# and by the run invocation) forces the plain host path.
# Non-Linux targets and non-Linux hosts never delegate.

_RUNTIME_CONTAINER_CMD=()
_RUNTIME_CONTAINER_RESOLVED=""

_runtime_container_mode() {
  case "${PORTEMON_RUNTIME_CONTAINER:-auto}" in
    off|on) printf '%s\n' "${PORTEMON_RUNTIME_CONTAINER}" ;;
    *) printf 'auto\n' ;;
  esac
}

# True when TARGET (empty for gate operations) must run in a container.
_runtime_container_applies() {
  local target="$1"
  if [ "${PORTEMON_RUNTIME_IN_CONTAINER:-}" = "1" ]; then
    return 1
  fi
  if [ "$(uname -s)" != "Linux" ]; then
    return 1
  fi
  if [ -n "$target" ] && [ "$target" != "linux-x86_64" ]; then
    return 1
  fi
  local mode=""
  mode="$(_runtime_container_mode)"
  if [ "$mode" = "off" ]; then
    return 1
  fi
  if [ "$mode" = "auto" ] && [ -n "${CI:-}" ]; then
    return 1
  fi
  return 0
}

_runtime_container_probe() {
  [ "${#_RUNTIME_CONTAINER_CMD[@]}" -gt 0 ] || return 1
  "${_RUNTIME_CONTAINER_CMD[@]}" info >/dev/null 2>&1
}

# Socket clients read ~/.docker/config.json themselves; when it exists
# but is unreadable (e.g. in a sandbox with narrow grants), point the
# client at an empty config dir for this process instead of failing
# every pull. Registry auth is not needed for the public base images.
_runtime_container_client_config() {
  if [ "${#_RUNTIME_CONTAINER_CMD[@]}" -ge 3 ] && [ "${_RUNTIME_CONTAINER_CMD[1]:-}" = "--host" ] && [ -z "${DOCKER_CONFIG:-}" ] && ! ( : < "$HOME/.docker/config.json" ) 2>/dev/null; then
    local empty_config=""
    empty_config="$(mktemp -d "${TMPDIR:-/tmp}/portemon-docker-config.XXXXXX" 2>/dev/null)" && export DOCKER_CONFIG="$empty_config"
  fi
  return 0
}

# Resolves the engine command into _RUNTIME_CONTAINER_CMD (cached for
# this process). Returns non-zero when no usable engine exists.
_runtime_container_engine() {
  if [ "${_RUNTIME_CONTAINER_RESOLVED:-}" = "1" ]; then
    [ "${#_RUNTIME_CONTAINER_CMD[@]}" -gt 0 ]
    return $?
  fi
  _RUNTIME_CONTAINER_RESOLVED=1
  _RUNTIME_CONTAINER_CMD=()
  local override="${PORTEMON_RUNTIME_CONTAINER_ENGINE:-}"
  if [ -n "$override" ]; then
    case "$override" in
      unix://*) _RUNTIME_CONTAINER_CMD=(podman --host "$override") ;;
      *) _RUNTIME_CONTAINER_CMD=("$override") ;;
    esac
    if _runtime_container_probe; then
      _runtime_container_client_config
      return 0
    fi
    _RUNTIME_CONTAINER_CMD=()
    return 1
  fi
  local candidate=""
  for candidate in podman docker; do
    command -v "$candidate" >/dev/null 2>&1 || continue
    _RUNTIME_CONTAINER_CMD=("$candidate")
    if _runtime_container_probe; then
      _runtime_container_client_config
      return 0
    fi
  done
  _RUNTIME_CONTAINER_CMD=()
  return 1
}

# The image tag fingerprints Containerfile.runtime, so editing it
# rebuilds the image exactly once and old images stay cached.
_runtime_container_image_tag() {
  local digest=""
  digest="$(sha256_file "$PORTEMON_RUNTIME_REPO_ROOT/Containerfile.runtime" 2>/dev/null || printf 'unfingerprinted')"
  printf 'portemon-runtime-builder:%s\n' "${digest:0:16}"
}

_runtime_container_ensure_image() {
  local tag=""
  tag="$(_runtime_container_image_tag)"
  if "${_RUNTIME_CONTAINER_CMD[@]}" image inspect "$tag" >/dev/null 2>&1; then
    return 0
  fi
  local context=""
  context="$(mktemp -d "${TMPDIR:-/tmp}/portemon-runtime-image.XXXXXX")" || return 1
  local rc=0
  if cp -- "$PORTEMON_RUNTIME_REPO_ROOT/Containerfile.runtime" "$context/Containerfile.runtime"; then
    "${_RUNTIME_CONTAINER_CMD[@]}" build -t "$tag" -f "$context/Containerfile.runtime" "$context" || rc=$?
  else
    rc=1
  fi
  rm -rf -- "$context"
  return $rc
}

_runtime_container_missing_engine_message() {
  printf 'no usable container engine found: install podman or docker, point PORTEMON_RUNTIME_CONTAINER_ENGINE at an engine (a podman socket URL such as unix://%s/podman/podman.sock also works), or set PORTEMON_RUNTIME_CONTAINER=off to use the host toolchain\n' "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}" >&2
}

# Runs "$@" (a scripts/runtime.sh argv) inside the build image with the
# checkout and the runtime cache bind-mounted at their host paths, so
# artifacts and printed paths are host-valid. Stdout/stderr stream
# through; the container exit status is returned.
_runtime_container_run() {
  if ! _runtime_container_engine; then
    _runtime_container_missing_engine_message
    return 1
  fi
  if ! _runtime_container_ensure_image; then
    printf 'runtime container image preparation failed\n' >&2
    return 1
  fi
  local repo="$PORTEMON_RUNTIME_REPO_ROOT"
  local cache=""
  cache="$(runtime_cache_root)" || return 1
  mkdir -p -- "$cache" || return 1
  local tag=""
  tag="$(_runtime_container_image_tag)"
  local -a user_args=()
  case "${_RUNTIME_CONTAINER_CMD[0]:-}" in
    *docker)
      # A rootful daemon would otherwise write host-root-owned files
      # into the checkout; map the caller uid/gid through instead.
      # Rootless podman (local or socket) already maps container root
      # to the host caller, so it needs no --user.
      user_args=(--user "$(id -u):$(id -g)")
      ;;
  esac
  # label=disable keeps SELinux from denying the bind-mounted checkout
  # (host MCS categories vs the container's); the alternative shared
  # relabel (:z) would persistently relabel the whole tree.
  "${_RUNTIME_CONTAINER_CMD[@]}" run --rm \
    --security-opt label=disable \
    -v "$repo:$repo" \
    -v "$cache:$cache" \
    -w "$repo" \
    "${user_args[@]}" \
    -e PORTEMON_RUNTIME_IN_CONTAINER=1 \
    -e PORTEMON_RUNTIME_CACHE="$cache" \
    -e HOME=/tmp/portemon-home \
    "$tag" bash scripts/runtime.sh "$@"
}
