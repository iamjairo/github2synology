#!/bin/bash
# Entrypoint for the github2synology Docker image.
#
# Runs github2synology.sh once immediately (unless RUN_ON_START=false) and
# then repeats it every RUN_INTERVAL seconds (default: daily) until the
# container is stopped. Set RUN_ONCE=true to run a single pass and exit
# (useful for `docker run --rm` or an external scheduler/cron on the host).
set -eo pipefail

RUN_INTERVAL="${RUN_INTERVAL:-86400}"
RUN_ONCE="${RUN_ONCE:-false}"
RUN_ON_START="${RUN_ON_START:-true}"
SSH_DIR="${HOME}/.ssh"

log() {
    printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1"
}

setup_ssh() {
    [ "${CLONE_PROTOCOL:-ssh}" = "ssh" ] || return 0

    mkdir -p "${SSH_DIR}"
    chmod 700 "${SSH_DIR}"

    # allow injecting a private key via env var if the .ssh volume isn't mounted
    if [ -n "${SSH_PRIVATE_KEY:-}" ] && [ ! -f "${SSH_DIR}/id_ed25519" ] && [ ! -f "${SSH_DIR}/id_rsa" ]; then
        printf '%s\n' "${SSH_PRIVATE_KEY}" > "${SSH_DIR}/id_ed25519"
        chmod 600 "${SSH_DIR}/id_ed25519"
    fi

    if [ ! -f "${SSH_DIR}/known_hosts" ] || ! grep -q "github.com" "${SSH_DIR}/known_hosts" 2>/dev/null; then
        log "Populating known_hosts for github.com"
        ssh-keyscan -H github.com >> "${SSH_DIR}/known_hosts" 2>/dev/null || true
    fi
}

run_backup() {
    log "Starting backup run"
    if /app/github2synology.sh; then
        date -u +%FT%TZ > "${BACKUP_PATH:-/backup}/.last-success" 2>/dev/null || true
        log "Backup run finished successfully"
    else
        log "Backup run finished with errors (see above)"
    fi
}

setup_ssh

if [ "${RUN_ONCE}" = "true" ]; then
    run_backup
    exit 0
fi

if [ "${RUN_ON_START}" = "true" ]; then
    run_backup
fi

log "Scheduling further runs every ${RUN_INTERVAL} seconds"
while true; do
    sleep "${RUN_INTERVAL}"
    run_backup
done
