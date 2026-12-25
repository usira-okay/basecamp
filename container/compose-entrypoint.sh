#!/usr/bin/env bash

set -Eeuo pipefail

readonly CONFIG_DIR="${DOCKER_CONFIG_DIR:-/mnt/docker-config}"
readonly ENTRYPOINT_TARGET="/usr/local/bin/entrypoint.sh"

fail() {
    printf 'container startup failed: %s\n' "$*" >&2
    exit 1
}

run_as_root() {
    if [[ "$(id -u)" -eq 0 ]]; then
        "$@"
    else
        sudo -n "$@"
    fi
}

copy_config() {
    local source_name="$1"
    local target="$2"
    local owner="$3"
    local group="$4"
    local mode="$5"
    local source="${CONFIG_DIR}/${source_name}"

    [[ -f "${source}" ]] || fail "required Docker configuration '${source}' is not mounted"

    sed 's/\r$//' "${source}" | run_as_root tee "${target}" >/dev/null
    run_as_root chown "${owner}:${group}" "${target}"
    run_as_root chmod "${mode}" "${target}"
}

copy_config entrypoint.sh "${ENTRYPOINT_TARGET}" root root 0755

exec "${ENTRYPOINT_TARGET}" "$@"
