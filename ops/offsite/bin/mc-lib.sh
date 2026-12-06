#!/bin/bash
# SPDX-License-Identifier: MIT
# Shared paths for the rootless maintenance scripts. Sourced by mc-offsite,
# which is installed in the same directory (~/.local/bin).
#
# MC_LOCK is the maintenance lock shared with backup and update jobs.
# MC_BACKUP_DIR is the directory that holds daily-*.tar.zst archives.

# shellcheck disable=SC2034 # read by the sourcing script
export MC_LOCK="${MC_LOCK:-${HOME}/.local/state/minecraft-dev/maintenance.lock}"
# shellcheck disable=SC2034
export MC_BACKUP_DIR="${MC_BACKUP_DIR:-${HOME}/backups/minecraft}"

log() {
    local tag
    tag="$(basename "${0:-mc-maint}")"
    logger -t "$tag" -- "$*" 2>/dev/null || true
    printf '%s\n' "$*"
}
