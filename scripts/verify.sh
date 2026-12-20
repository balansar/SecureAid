#!/usr/bin/env bash
# verify.sh - check that backups have not been damaged or changed.
#
# Usage:
#   scripts/verify.sh                 check the newest backup
#   scripts/verify.sh latest          same as above
#   scripts/verify.sh --all           check every backup
#   scripts/verify.sh NAME_OR_PATH    check one backup
#
# Exit code 0 = all checked backups are OK, 4 = at least one failed.

# shellcheck source=scripts/common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"

usage() {
    cat <<'EOF'
Usage: verify.sh [latest | --all | BACKUP]

Recalculates each backup's SHA-256 fingerprint and compares it with the one
saved when the backup was made. Any difference means the backup is damaged
or was changed, and it should not be trusted.
EOF
}

main() {
    local target=${1:-latest}
    case $target in
        -h | --help) usage; exit 0 ;;
    esac
    if (( $# > 1 )); then
        usage >&2
        exit "$EXIT_USAGE"
    fi

    load_config
    require_commands sha256sum tar gzip awk

    if [[ $target == --all ]]; then
        local backups=() f failures=0
        mapfile -t backups < <(list_backups)
        (( ${#backups[@]} > 0 )) || die "$EXIT_PRECONDITION" "No backups found in $BACKUP_DIR"
        for f in "${backups[@]}"; do
            if ! verify_backup "$f"; then
                failures=$((failures + 1))
            fi
        done
        if (( failures > 0 )); then
            die "$EXIT_INTEGRITY" "$failures of ${#backups[@]} backup(s) FAILED verification."
        fi
        info "All ${#backups[@]} backup(s) passed verification."
        exit 0
    fi

    resolve_backup "$target"
    if verify_backup "$BACKUP_FILE"; then
        exit 0
    fi
    exit "$EXIT_INTEGRITY"
}

main "$@"
