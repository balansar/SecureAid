#!/usr/bin/env bash
# backup.sh - create a timestamped, SHA-256-verified backup of SOURCE_DIR.
#
# Usage: scripts/backup.sh [--no-retention]
#
# Result (in BACKUP_DIR):
#   secureaid_YYYY-MM-DD_HH-MM-SS.tar.gz         the backup
#   secureaid_YYYY-MM-DD_HH-MM-SS.tar.gz.sha256  its SHA-256 fingerprint
# On success, the path of the new backup is printed on stdout.

# shellcheck source=scripts/common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"

WORK_DIR=""
cleanup() {
    # Remove the unfinished work folder if the script stops early, but only if
    # it really is one of our own hidden work folders (never a link).
    if [[ -n $WORK_DIR && $WORK_DIR == "$BACKUP_DIR"/.incomplete.* && -d $WORK_DIR && ! -L $WORK_DIR ]]; then
        rm -rf -- "$WORK_DIR"
    fi
}
trap cleanup EXIT

usage() {
    cat <<'EOF'
Usage: backup.sh [--no-retention]

Creates a timestamped backup of SOURCE_DIR (see secureaid.conf), records its
SHA-256 checksum, verifies it, and removes backups older than the newest
KEEP_BACKUPS.

--no-retention  keep all existing backups this time (used for the safety
                backup taken before an in-place restore, so the backup being
                restored is never deleted). Old backups are tidied up at the
                next normal backup.
EOF
}

check_free_space() {
    local avail_kb src_kb need_kb
    avail_kb=$(df -Pk -- "$BACKUP_DIR" | awk 'NR == 2 {print $4}')
    src_kb=$(du -sk -- "$SOURCE_DIR" | awk '{print $1}')
    # The uncompressed size is a safe upper estimate of the backup size.
    need_kb=$((src_kb + MIN_FREE_MB * 1024))
    if (( avail_kb < need_kb )); then
        die "$EXIT_PRECONDITION" "Not enough free space in $BACKUP_DIR: need about $((need_kb / 1024)) MB, only $((avail_kb / 1024)) MB available."
    fi
}

apply_retention() {
    local newest=$1 backups=() count excess i
    mapfile -t backups < <(list_backups)
    count=${#backups[@]}
    if (( count <= KEEP_BACKUPS )); then
        return 0
    fi
    excess=$((count - KEEP_BACKUPS))
    for ((i = 0; i < excess; i++)); do
        if [[ $(basename -- "${backups[i]}") == "$newest" ]]; then
            continue   # never delete the backup we just made
        fi
        rm -f -- "${backups[i]}" "${backups[i]}.sha256"
        info "Removed old backup (keeping newest $KEEP_BACKUPS): $(basename -- "${backups[i]}")"
    done
}

main() {
    local retention=1
    while (( $# > 0 )); do
        case $1 in
            -h | --help) usage; exit 0 ;;
            --no-retention) retention=0 ;;
            *) usage >&2; exit "$EXIT_USAGE" ;;
        esac
        shift
    done

    load_config
    require_commands tar gzip sha256sum flock df du find sort xargs awk mktemp

    # --- Pre-flight checks: fail early with a clear message -------------------
    [[ -d $SOURCE_DIR ]] ||
        die "$EXIT_PRECONDITION" "Folder to back up not found: $SOURCE_DIR (check SOURCE_DIR in $CONF_FILE)"
    [[ -r $SOURCE_DIR && -x $SOURCE_DIR ]] ||
        die "$EXIT_PRECONDITION" "No permission to read folder: $SOURCE_DIR"

    local src_parent src_name
    src_parent=$(dirname -- "$SOURCE_DIR")
    src_name=$(basename -- "$SOURCE_DIR")

    # An empty source often means a drive is not mounted. Backing it up would
    # produce a useless backup and could push good backups out of retention.
    if [[ -z $(find "$SOURCE_DIR" -type f -print -quit) ]]; then
        die "$EXIT_PRECONDITION" "Folder to back up contains no files: $SOURCE_DIR. Nothing was backed up."
    fi

    case "$BACKUP_DIR/" in
        "$SOURCE_DIR/"*)
            die "$EXIT_PRECONDITION" "BACKUP_DIR must not be inside SOURCE_DIR (backups would include older backups)." ;;
    esac

    mkdir -p -- "$BACKUP_DIR" 2>/dev/null ||
        die "$EXIT_PRECONDITION" "Cannot create backup folder: $BACKUP_DIR. If it is on a USB drive, is the drive connected?"
    [[ -w $BACKUP_DIR ]] ||
        die "$EXIT_PRECONDITION" "Backup folder is not writable: $BACKUP_DIR"
    make_private "$BACKUP_DIR"

    acquire_lock
    check_free_space

    # --- Choose a unique timestamped name ---------------------------------------
    local ts name attempt
    for attempt in 1 2 3; do
        ts=$(date -u '+%Y-%m-%d_%H-%M-%S')
        name="${BACKUP_PREFIX}${ts}.tar.gz"
        [[ -e $BACKUP_DIR/$name ]] || break
        sleep 1   # a backup was already made this second
    done
    [[ ! -e $BACKUP_DIR/$name && ! -e $BACKUP_DIR/$name.sha256 ]] ||
        die "$EXIT_ERROR" "A backup named $name already exists. Please try again."

    # If the clock is behind the newest backup (clock changed or wrong), the
    # new backup will sort as older. It is still made and never removed by
    # retention, but "latest" will not pick it, so tell the user.
    local newest_existing
    newest_existing=$(list_backups | tail -n 1)
    if [[ -n $newest_existing && $(basename -- "$newest_existing") > "$name" ]]; then
        warn "The system clock (UTC) is earlier than the newest existing backup ($(basename -- "$newest_existing")). This backup will not be treated as 'latest'. Please check the date and time settings."
    fi

    info "Starting backup of $SOURCE_DIR"

    # Everything is built in a hidden work folder first. Only a finished and
    # verified backup is moved into place, so a crash or power cut never
    # leaves a half-written file that looks like a real backup.
    WORK_DIR=$(mktemp -d -- "$BACKUP_DIR/.incomplete.XXXXXX") ||
        die "$EXIT_PRECONDITION" "Cannot create a work folder in $BACKUP_DIR (disk full, quota or no permission?). Nothing was backed up."

    # --- Decide what to include ---------------------------------------------------
    # Only regular files and folders are backed up. Symbolic links and special
    # files are skipped: links could point anywhere on the system.
    local skipped
    skipped=$(cd -- "$src_parent" && find "$src_name" ! -type f ! -type d | wc -l)
    if (( skipped > 0 )); then
        warn "Skipping $skipped item(s) that are not regular files or folders (for example symbolic links)."
    fi
    (cd -- "$src_parent" && find "$src_name" \( -type f -o -type d \) -print0 | LC_ALL=C sort -z) \
        >"$WORK_DIR/filelist"

    # --- Per-file fingerprints (used to check restored files later) ------------
    (cd -- "$src_parent" && find "$src_name" -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum --) \
        >"$WORK_DIR/MANIFEST.sha256"
    local file_count
    file_count=$(wc -l <"$WORK_DIR/MANIFEST.sha256")

    # --- Create the archive ----------------------------------------------------------
    tar --create --gzip --file "$WORK_DIR/$name" \
        --no-recursion --null \
        --directory "$src_parent" --files-from "$WORK_DIR/filelist" \
        --directory "$WORK_DIR" MANIFEST.sha256

    # --- Whole-backup fingerprint (sha256sum format, so it can be checked by hand)
    (cd -- "$WORK_DIR" && sha256sum -- "$name") >"$WORK_DIR/$name.sha256"

    # --- Verify before trusting it -----------------------------------------------------
    verify_backup "$WORK_DIR/$name" ||
        die "$EXIT_INTEGRITY" "The new backup failed verification and was NOT saved."

    make_private "$WORK_DIR/$name" "$WORK_DIR/$name.sha256"

    # Never overwrite an existing file, even if one appeared since the check.
    move_no_clobber "$WORK_DIR/$name" "$BACKUP_DIR/$name" ||
        die "$EXIT_ERROR" "A backup named $name appeared while this backup was being made. Nothing was overwritten. Please try again."
    move_no_clobber "$WORK_DIR/$name.sha256" "$BACKUP_DIR/$name.sha256" ||
        die "$EXIT_ERROR" "Could not save the checksum file $name.sha256 (the name is already taken). The backup $name cannot be verified; please check $BACKUP_DIR."

    local size
    size=$(du -h -- "$BACKUP_DIR/$name" | cut -f1)
    info "Backup complete: $BACKUP_DIR/$name ($file_count file(s), $size)"

    # Old backups are removed only AFTER the new one is safely in place.
    if (( retention == 1 )); then
        apply_retention "$name"
    else
        info "Retention skipped for this backup (--no-retention). Old backups will be tidied up at the next normal backup."
    fi

    printf '%s\n' "$BACKUP_DIR/$name"
}

main "$@"
