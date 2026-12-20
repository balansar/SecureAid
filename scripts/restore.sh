#!/usr/bin/env bash
# restore.sh - recover files from a SecureAid backup.
#
# Usage:
#   scripts/restore.sh --list                       show available backups
#   scripts/restore.sh --contents BACKUP            show files inside a backup
#   scripts/restore.sh BACKUP [FILE...]             restore into a NEW folder (safe)
#   scripts/restore.sh --in-place BACKUP [FILE...]  put files back in SOURCE_DIR
#
# BACKUP is "latest", a backup name, or a path to a backup file.
# FILE is a path as stored in the backup, e.g. sample-data/farmers.csv.
# On success, the folder the files were restored to is printed on stdout.

# shellcheck source=scripts/common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"

STAGING=""
cleanup() {
    # Only ever delete our own hidden staging folder, never a link.
    if [[ -n $STAGING && $STAGING == "$RESTORE_DIR"/.incomplete.* && -d $STAGING && ! -L $STAGING ]]; then
        rm -rf -- "$STAGING"
    fi
}
trap cleanup EXIT

usage() {
    cat <<'EOF'
Usage:
  restore.sh --list                         Show available backups
  restore.sh --contents BACKUP              Show the files inside a backup
  restore.sh BACKUP [FILE...]               Restore into a new folder under RESTORE_DIR
  restore.sh --in-place [--yes] BACKUP [FILE...]
                                            Put files back into SOURCE_DIR (overwrites!)

BACKUP is "latest", a backup name (secureaid_YYYY-MM-DD_HH-MM-SS.tar.gz),
or a path to a backup file (for example a copy on a USB drive).
FILE is a path as shown by --contents, e.g. sample-data/farmers.csv.
Without FILE, everything in the backup is restored.

--in-place first takes a safety backup of your current files, then asks you
to type YES before overwriting anything. --yes skips the question (for scripts).
EOF
}

show_list() {
    local backups=() f size
    mapfile -t backups < <(list_backups)
    if (( ${#backups[@]} == 0 )); then
        printf 'No backups found in %s\n' "$BACKUP_DIR"
        return 0
    fi
    printf '%-42s %8s\n' "BACKUP" "SIZE"
    for f in "${backups[@]}"; do
        size=$(du -h -- "$f" | cut -f1)
        printf '%-42s %8s\n' "$(basename -- "$f")" "$size"
    done
    printf '\nOldest first. Use "latest" to pick the newest one.\n'
}

show_contents() {
    local entry
    while IFS= read -r entry; do
        if [[ $entry != MANIFEST.sha256 ]]; then
            printf '%s\n' "$entry"
        fi
    done < <(tar -tzf "$BACKUP_FILE")
}

# Refuse archives that could write outside the restore folder.
check_archive_safety() {
    local entry line
    while IFS= read -r entry; do
        if [[ $entry == /* || $entry =~ (^|/)\.\.(/|$) ]]; then
            die "$EXIT_INTEGRITY" "Unsafe path in backup: '$entry'. Refusing to restore from it."
        fi
    done < <(tar -tzf "$BACKUP_FILE")
    # Only regular files (-) and folders (d) are allowed. Links could be used
    # to redirect restored files to other places on the system.
    while IFS= read -r line; do
        case ${line:0:1} in
            - | d) ;;
            *) die "$EXIT_INTEGRITY" "Backup contains a link or special file: $line. Refusing to restore from it." ;;
        esac
    done < <(tar -tvzf "$BACKUP_FILE")
}

main() {
    local mode=restore in_place=0 assume_yes=0 positional=()
    while (( $# > 0 )); do
        case $1 in
            --list) mode=list ;;
            --contents) mode=contents ;;
            --in-place) in_place=1 ;;
            --yes) assume_yes=1 ;;
            -h | --help) usage; exit 0 ;;
            --) shift; positional+=("$@"); break ;;
            -*) usage >&2; die "$EXIT_USAGE" "Unknown option: $1" ;;
            *) positional+=("$1") ;;
        esac
        shift
    done

    load_config
    require_commands tar gzip sha256sum awk find mktemp cp

    if [[ $mode == list ]]; then
        show_list
        exit 0
    fi

    if (( ${#positional[@]} == 0 )); then
        usage >&2
        exit "$EXIT_USAGE"
    fi
    resolve_backup "${positional[0]}"

    if [[ $mode == contents ]]; then
        show_contents
        exit 0
    fi

    local members=("${positional[@]:1}")
    info "Restore requested from $(basename -- "$BACKUP_FILE")"

    # --- 1. Never restore from a damaged or unsafe backup ---------------------------
    verify_backup "$BACKUP_FILE" ||
        die "$EXIT_INTEGRITY" "Backup failed its integrity check. Refusing to restore from it. Try an older backup (restore.sh --list)."
    check_archive_safety

    # --- 2. Check that requested files are really in the backup -------------------
    local -A in_archive=()
    local entry m i
    while IFS= read -r entry; do
        in_archive[$entry]=1
    done < <(tar -tzf "$BACKUP_FILE")
    for i in "${!members[@]}"; do
        m=${members[i]#./}
        m=${m%/}
        if [[ -z $m || ( -z ${in_archive[$m]-} && -z ${in_archive[$m/]-} ) ]]; then
            die "$EXIT_USAGE" "'${members[i]}' is not in this backup. Use: restore.sh --contents $(basename -- "$BACKUP_FILE")"
        fi
        members[i]=$m
    done

    # --- 3. Extract into a hidden staging folder ---------------------------------------
    mkdir -p -- "$RESTORE_DIR" 2>/dev/null ||
        die "$EXIT_PRECONDITION" "Cannot create restore folder: $RESTORE_DIR"
    [[ -w $RESTORE_DIR ]] || die "$EXIT_PRECONDITION" "Restore folder is not writable: $RESTORE_DIR"
    make_private "$RESTORE_DIR"
    STAGING=$(mktemp -d -- "$RESTORE_DIR/.incomplete.XXXXXX") ||
        die "$EXIT_PRECONDITION" "Cannot create a staging folder in $RESTORE_DIR (disk full, quota or no permission?). Nothing was restored."

    local extract_list=()
    if (( ${#members[@]} > 0 )); then
        extract_list=(MANIFEST.sha256 "${members[@]}")
    fi
    # --no-same-owner / --no-same-permissions: restored files belong to you and
    # get private permissions, whatever the archive says.
    tar --extract --gzip --file "$BACKUP_FILE" --directory "$STAGING" \
        --no-same-owner --no-same-permissions -- "${extract_list[@]}"
    chmod -R go-rwx -- "$STAGING" 2>/dev/null || warn "Could not restrict permissions on restored files."

    # --- 4. Check every restored file against its recorded fingerprint ------------
    local check_opts=(--check --quiet --strict)
    if (( ${#members[@]} > 0 )); then
        check_opts+=(--ignore-missing)   # only some files were restored
    fi
    if ! (cd -- "$STAGING" && sha256sum "${check_opts[@]}" MANIFEST.sha256); then
        die "$EXIT_INTEGRITY" "Restored files do not match their recorded checksums. Nothing was kept."
    fi
    local restored_count
    restored_count=$(cd -- "$STAGING" && find . -type f ! -path ./MANIFEST.sha256 | wc -l)
    info "All $restored_count restored file(s) match their original SHA-256 fingerprints."

    if (( in_place == 0 )); then
        # --- 5a. Safe mode: keep restored files in their own new folder ----------
        local base final n=1
        base="$RESTORE_DIR/$(basename -- "$BACKUP_FILE" .tar.gz)_restored_$(date -u '+%Y-%m-%d_%H-%M-%S')"
        final=$base
        while [[ -e $final ]]; do
            n=$((n + 1))
            final="${base}_$n"
        done
        move_no_clobber "$STAGING" "$final" ||
            die "$EXIT_ERROR" "Could not move the restored files to $final (the name was taken meanwhile). Nothing was overwritten. Please try again."
        STAGING=""
        info "Files restored to: $final"
        info "Your current files were NOT changed. Compare them, then copy back what you need."
        printf '%s\n' "$final"
        exit 0
    fi

    # --- 5b. In-place mode: put files back into SOURCE_DIR --------------------------
    local target_parent src_name
    target_parent=$(dirname -- "$SOURCE_DIR")
    src_name=$(basename -- "$SOURCE_DIR")

    # The backup must belong to the configured SOURCE_DIR.
    if [[ -n $(find "$STAGING" -mindepth 1 -maxdepth 1 ! -name MANIFEST.sha256 ! -name "$src_name" -print -quit) ]]; then
        die "$EXIT_PRECONDITION" "This backup is not of '$src_name' (SOURCE_DIR). Restore it without --in-place instead."
    fi

    # Never write through a symbolic link: SOURCE_DIR itself, and every folder
    # between SOURCE_DIR and each file, must be a real folder (review item P-4).
    [[ ! -L $SOURCE_DIR ]] ||
        die "$EXIT_INTEGRITY" "SOURCE_DIR is a symbolic link: $SOURCE_DIR. Refusing to restore in place; restore without --in-place instead."
    local f d
    while IFS= read -r -d '' f; do
        d=$(dirname -- "$f")
        while [[ $d != . && $d != / ]]; do
            [[ ! -L $target_parent/$d ]] ||
                die "$EXIT_INTEGRITY" "$target_parent/$d is a symbolic link. Refusing to restore in place, because files could be written outside $SOURCE_DIR. Nothing was changed."
            d=$(dirname -- "$d")
        done
    done < <(cd -- "$STAGING" && find "$src_name" -type f -print0)

    if (( assume_yes == 0 )); then
        if [[ ! -t 0 ]]; then
            die "$EXIT_USAGE" "--in-place needs confirmation. Run it in a terminal, or add --yes."
        fi
        printf '\nThis will OVERWRITE %s file(s) in %s with the versions from %s.\n' \
            "$restored_count" "$SOURCE_DIR" "$(basename -- "$BACKUP_FILE")" >&2
        printf 'A safety backup of the current files will be made first.\n' >&2
        local answer
        read -r -p 'Type YES to continue: ' answer
        if [[ $answer != YES ]]; then
            die "$EXIT_ERROR" "Cancelled. Nothing was changed."
        fi
    fi

    # Safety backup, so the in-place restore itself can be undone. It skips
    # retention, so it can never delete the backup being restored (C-8).
    if [[ -d $SOURCE_DIR && -n $(find "$SOURCE_DIR" -type f -print -quit) ]]; then
        info "Taking a safety backup of the current files first..."
        local safety
        safety=$("$SECUREAID_SCRIPTS/backup.sh" --no-retention) ||
            die "$EXIT_ERROR" "Safety backup failed, so nothing was overwritten."
        info "Safety backup saved: $safety"
    else
        info "$SOURCE_DIR is missing or empty, so there is nothing to back up first."
    fi

    while IFS= read -r -d '' f; do
        mkdir -p -- "$target_parent/$(dirname -- "$f")"
        # --remove-destination: replace the file itself, never follow a link
        # that might have been placed where the file used to be.
        cp -p --remove-destination -- "$STAGING/$f" "$target_parent/$f"
    done < <(cd -- "$STAGING" && find "$src_name" -type f -print0)

    if ! (cd -- "$target_parent" && sha256sum "${check_opts[@]}" -- "$STAGING/MANIFEST.sha256"); then
        die "$EXIT_INTEGRITY" "Files in $SOURCE_DIR do not match the backup after restoring. Check them, and use the safety backup if needed."
    fi
    info "Restored $restored_count file(s) into $SOURCE_DIR and verified them."
    printf '%s\n' "$SOURCE_DIR"
}

main "$@"
