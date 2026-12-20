#!/usr/bin/env bash
# common.sh - shared helpers used by backup.sh, verify.sh and restore.sh.
#
# This file is "sourced" (loaded) by the other scripts. It is not meant to be
# run on its own.

# --- Safety settings -------------------------------------------------------
# -e  stop at the first command that fails
# -u  treat use of an undefined variable as an error (catches typos)
# -o pipefail  a pipeline fails if ANY command in it fails, not just the last
# -E  make the ERR trap below work inside functions too
set -Eeuo pipefail

# New files and folders are readable/writable by the owner only (mode 600/700).
# Backups may contain sensitive records, so other users should not read them.
umask 077

# --- Exit codes --------------------------------------------------------------
readonly EXIT_ERROR=1         # general / unexpected failure
readonly EXIT_USAGE=2         # wrong command-line arguments
readonly EXIT_PRECONDITION=3  # setup problem: missing folder, no space, bad settings
readonly EXIT_INTEGRITY=4     # a backup is damaged, tampered with, or unsafe

# --- Locations ---------------------------------------------------------------
SECUREAID_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
SECUREAID_SCRIPTS="$SECUREAID_ROOT/scripts"
# SECUREAID_CONF lets you (or the test suite) use a different settings file.
CONF_FILE="${SECUREAID_CONF:-$SECUREAID_ROOT/secureaid.conf}"

# Backup names look like: secureaid_2026-12-11_14-30-05.tar.gz (UTC time, so
# daylight-saving changes cannot make a newer backup sort as older).
readonly BACKUP_PREFIX="secureaid_"
readonly BACKUP_GLOB='secureaid_????-??-??_??-??-??.tar.gz'
readonly BACKUP_REGEX='^secureaid_[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}-[0-9]{2}\.tar\.gz$'

# --- Default settings (overridden by the settings file) -----------------------
SOURCE_DIR="sample-data"
BACKUP_DIR="backups"
LOG_DIR="logs"
RESTORE_DIR="restored"
KEEP_BACKUPS=7
MIN_FREE_MB=50
LOG_FILE=""
BACKUP_FILE=""   # set by resolve_backup

# --- Logging -------------------------------------------------------------------
# Messages go to the screen (stderr) and, once the log folder is known, to the
# log file. stdout is kept for results other programs might use (e.g. a path).
_log() {
    local level=$1
    shift
    local line
    line="$(date '+%Y-%m-%d %H:%M:%S') [$level] $*"
    printf '%s\n' "$line" >&2
    if [[ -n $LOG_FILE ]]; then
        printf '%s\n' "$line" >>"$LOG_FILE" 2>/dev/null || true
    fi
}
info() { _log INFO "$@"; }
warn() { _log WARN "$@"; }

# die EXIT_CODE "message" - log an error and stop.
die() {
    local code=$1
    shift
    _log ERROR "$@"
    exit "$code"
}

# Called automatically if any command fails unexpectedly.
on_unexpected_error() {
    local code=$1 line=$2
    _log ERROR "Unexpected problem (exit code $code) near line $line of $(basename -- "$0"). The operation was stopped."
}
trap 'on_unexpected_error $? $LINENO' ERR

# --- Settings --------------------------------------------------------------------
# Turn a relative path into an absolute one based on the project folder.
_abs_path() {
    local p=$1
    if [[ $p != / ]]; then
        p=${p%/}
    fi
    case $p in
        /*) printf '%s' "$p" ;;
        *) printf '%s/%s' "$SECUREAID_ROOT" "$p" ;;
    esac
}

# Normalise a folder setting: make it absolute and remove "." and "..", but
# keep symbolic links as written (so they can still be detected later).
_norm_path() {
    realpath -m -s -- "$(_abs_path "$1")"
}

# _same_or_inside A B - succeed if folder A is B itself or inside B.
_same_or_inside() {
    [[ $2 == / || $1 == "$2" || $1 == "$2"/* ]]
}

# Refuse dangerous or overlapping folder settings (review items C-9, P-8).
# Each pair is compared twice: as written (".." removed) and with symbolic
# links resolved, so neither ".." nor a link can hide an overlap.
_check_folder_settings() {
    local names=(SOURCE_DIR BACKUP_DIR LOG_DIR RESTORE_DIR) n i j a b form pa pb
    local -A real=()
    for n in "${names[@]}"; do
        real[$n]=$(realpath -m -- "${!n}") || die "$EXIT_PRECONDITION" "Cannot resolve the $n setting: ${!n}"
    done

    if [[ $SOURCE_DIR == / || ${real[SOURCE_DIR]} == / ]]; then
        die "$EXIT_PRECONDITION" "SOURCE_DIR must not be the root folder (/)."
    fi
    if [[ -n ${HOME:-} && ( $SOURCE_DIR == "${HOME%/}" || ${real[SOURCE_DIR]} == "$(realpath -m -- "$HOME")" ) ]]; then
        die "$EXIT_PRECONDITION" "SOURCE_DIR must not be your home folder ($HOME). Choose the specific folder to back up."
    fi
    if _same_or_inside "$SECUREAID_ROOT" "${real[SOURCE_DIR]}" || _same_or_inside "$SECUREAID_ROOT" "$SOURCE_DIR"; then
        die "$EXIT_PRECONDITION" "SOURCE_DIR must not be the SecureAid project folder or a folder that contains it: $SOURCE_DIR"
    fi
    if _same_or_inside "${real[SOURCE_DIR]}" "$SECUREAID_SCRIPTS" || _same_or_inside "$SOURCE_DIR" "$SECUREAID_SCRIPTS"; then
        die "$EXIT_PRECONDITION" "SOURCE_DIR must not be the SecureAid scripts folder: $SOURCE_DIR"
    fi

    for ((i = 0; i < ${#names[@]}; i++)); do
        for ((j = i + 1; j < ${#names[@]}; j++)); do
            a=${names[i]} b=${names[j]}
            for form in written resolved; do
                if [[ $form == written ]]; then pa=${!a} pb=${!b}; else pa=${real[$a]} pb=${real[$b]}; fi
                if _same_or_inside "$pa" "$pb" || _same_or_inside "$pb" "$pa"; then
                    die "$EXIT_PRECONDITION" "Folder settings overlap: $a ($pa) and $b ($pb) must not be the same folder or inside each other."
                fi
            done
        done
    done
}

# Warn if other users could change the settings file (they could redirect
# backups somewhere else).
_check_config_permissions() {
    local perms
    perms=$(stat -c '%a' -- "$CONF_FILE")
    if (( 8#$perms & 8#022 )); then
        warn "Settings file $CONF_FILE can be changed by other users (mode $perms). Recommended: chmod 600 $CONF_FILE"
    fi
}

# Read KEY=value lines. The file is parsed as text and is NEVER executed,
# so a damaged or malicious settings file cannot run commands.
load_config() {
    [[ -f $CONF_FILE ]] || die "$EXIT_PRECONDITION" "Settings file not found: $CONF_FILE"
    [[ -r $CONF_FILE ]] || die "$EXIT_PRECONDITION" "Settings file is not readable: $CONF_FILE"
    _check_config_permissions

    local line key value n=0
    while IFS= read -r line || [[ -n $line ]]; do
        n=$((n + 1))
        line=${line%$'\r'}   # tolerate files edited on Windows
        if [[ $line =~ ^[[:space:]]*(#|$) ]]; then
            continue
        fi
        if [[ ! $line =~ ^[[:space:]]*([A-Z_]+)[[:space:]]*=[[:space:]]*(.*)$ ]]; then
            die "$EXIT_PRECONDITION" "Settings file line $n is not in KEY=value form: $line"
        fi
        key=${BASH_REMATCH[1]}
        value=${BASH_REMATCH[2]}
        value=${value%"${value##*[![:space:]]}"}   # trim trailing spaces
        if [[ $value =~ ^\"(.*)\"$ || $value =~ ^\'(.*)\'$ ]]; then
            value=${BASH_REMATCH[1]}               # remove surrounding quotes
        fi
        case $key in
            SOURCE_DIR | BACKUP_DIR | LOG_DIR | RESTORE_DIR | KEEP_BACKUPS | MIN_FREE_MB)
                printf -v "$key" '%s' "$value"
                ;;
            *)
                die "$EXIT_PRECONDITION" "Unknown setting '$key' on line $n of $CONF_FILE"
                ;;
        esac
    done <"$CONF_FILE"

    local name
    for name in SOURCE_DIR BACKUP_DIR LOG_DIR RESTORE_DIR; do
        [[ -n ${!name} ]] || die "$EXIT_PRECONDITION" "Setting $name must not be empty."
    done
    [[ $KEEP_BACKUPS =~ ^[1-9][0-9]*$ ]] ||
        die "$EXIT_PRECONDITION" "KEEP_BACKUPS must be a whole number of 1 or more (got '$KEEP_BACKUPS')."
    [[ $MIN_FREE_MB =~ ^[0-9]+$ ]] ||
        die "$EXIT_PRECONDITION" "MIN_FREE_MB must be a whole number (got '$MIN_FREE_MB')."

    for name in SOURCE_DIR BACKUP_DIR LOG_DIR RESTORE_DIR; do
        printf -v "$name" '%s' "$(_norm_path "${!name}")" ||
            die "$EXIT_PRECONDITION" "Cannot understand the $name setting: ${!name}"
    done
    _check_folder_settings

    mkdir -p -- "$LOG_DIR" 2>/dev/null ||
        die "$EXIT_PRECONDITION" "Cannot create log folder: $LOG_DIR"
    [[ -w $LOG_DIR ]] || die "$EXIT_PRECONDITION" "Log folder is not writable: $LOG_DIR"
    LOG_FILE="$LOG_DIR/secureaid.log"
    touch -- "$LOG_FILE" 2>/dev/null || die "$EXIT_PRECONDITION" "Cannot write log file: $LOG_FILE"
    make_private "$LOG_DIR" "$LOG_FILE"
}

# Restrict files/folders to their owner (folders 700, files 600).
# umask already does this for NEW files; this also fixes existing ones and
# protects against systems where umask is not applied. Some drives (e.g.
# FAT-formatted USB sticks) do not support permissions, so we only warn.
make_private() {
    local p
    for p in "$@"; do
        if [[ -d $p ]]; then
            chmod 700 -- "$p" 2>/dev/null || warn "Could not restrict permissions on folder: $p"
        elif [[ -e $p ]]; then
            chmod 600 -- "$p" 2>/dev/null || warn "Could not restrict permissions on file: $p"
        fi
    done
}

# --- Checks ------------------------------------------------------------------------
require_commands() {
    local cmd missing=()
    for cmd in "$@"; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            missing+=("$cmd")
        fi
    done
    if (( ${#missing[@]} > 0 )); then
        die "$EXIT_PRECONDITION" "Required program(s) not installed: ${missing[*]}"
    fi
}

# Prevent two backups from running at the same time (e.g. a scheduled run and
# a manual run). The lock is released automatically when the script exits.
acquire_lock() {
    local lock_file="$BACKUP_DIR/.secureaid.lock"
    exec {LOCK_FD}>"$lock_file" ||
        die "$EXIT_PRECONDITION" "Cannot create lock file: $lock_file"
    flock -n "$LOCK_FD" ||
        die "$EXIT_PRECONDITION" "Another SecureAid backup is already running. Try again later."
}

# move_no_clobber SRC DST - move SRC to exactly DST, never overwriting or moving
# into an existing file or folder (review item P-3). Returns 1 if DST is taken.
move_no_clobber() {
    local src=$1 dst=$2
    if [[ -e $dst || -L $dst ]]; then
        return 1
    fi
    mv -T -n -- "$src" "$dst" 2>/dev/null || return 1
    [[ ! -e $src && ! -L $src && -e $dst ]]
}

# --- Backups -------------------------------------------------------------------------
# Print full paths of all backups, oldest first (the timestamp sorts by name).
list_backups() {
    local f files=()
    shopt -s nullglob
    files=("$BACKUP_DIR"/$BACKUP_GLOB)
    shopt -u nullglob
    for f in "${files[@]}"; do
        if [[ $(basename -- "$f") =~ $BACKUP_REGEX ]]; then
            printf '%s\n' "$f"
        fi
    done
}

# Turn "latest", a backup name, or a path into a full path stored in BACKUP_FILE.
resolve_backup() {
    local arg=$1 name
    if [[ $arg == latest ]]; then
        BACKUP_FILE=$(list_backups | tail -n 1)
        [[ -n $BACKUP_FILE ]] || die "$EXIT_PRECONDITION" "No backups found in $BACKUP_DIR"
        return 0
    fi
    name=$(basename -- "$arg")
    [[ $name =~ $BACKUP_REGEX ]] ||
        die "$EXIT_USAGE" "'$arg' is not a SecureAid backup name (expected secureaid_YYYY-MM-DD_HH-MM-SS.tar.gz)"
    if [[ $arg == */* ]]; then
        BACKUP_FILE=$arg              # a path, e.g. a copy on a USB drive
    else
        BACKUP_FILE="$BACKUP_DIR/$name"
    fi
    [[ -f $BACKUP_FILE ]] || die "$EXIT_PRECONDITION" "Backup not found: $BACKUP_FILE"
}

# Check a backup's integrity. Returns 0 if OK, EXIT_INTEGRITY if not.
# Always call it as "if verify_backup ...", so a failure is handled, not fatal.
verify_backup() {
    local archive=$1
    local sum_file="$archive.sha256" name expected listed_name actual
    name=$(basename -- "$archive")

    if [[ ! -f $sum_file ]]; then
        _log ERROR "Checksum file is missing: $sum_file"
        return "$EXIT_INTEGRITY"
    fi
    read -r expected listed_name <"$sum_file" || true
    listed_name=${listed_name#\*}
    if [[ ! ${expected:-} =~ ^[0-9a-f]{64}$ ]]; then
        _log ERROR "Checksum file is damaged or not in sha256sum format: $sum_file"
        return "$EXIT_INTEGRITY"
    fi
    if [[ ${listed_name:-} != "$name" ]]; then
        _log ERROR "Checksum file $sum_file belongs to '${listed_name:-?}', not '$name'."
        return "$EXIT_INTEGRITY"
    fi
    if ! actual=$(sha256sum -- "$archive" | awk '{print $1}'); then
        _log ERROR "Could not read backup file: $archive"
        return "$EXIT_INTEGRITY"
    fi
    if [[ $actual != "$expected" ]]; then
        _log ERROR "CHECKSUM MISMATCH for $name - the backup has been changed or damaged."
        _log ERROR "  expected: $expected"
        _log ERROR "  actual:   $actual"
        return "$EXIT_INTEGRITY"
    fi
    if ! tar -tzf "$archive" >/dev/null 2>&1; then
        _log ERROR "Backup $name cannot be read as a .tar.gz archive."
        return "$EXIT_INTEGRITY"
    fi
    if ! tar -xzOf "$archive" MANIFEST.sha256 >/dev/null 2>&1; then
        _log ERROR "Backup $name has no MANIFEST.sha256 (per-file checksums)."
        return "$EXIT_INTEGRITY"
    fi
    info "OK: $name passed its SHA-256 integrity check."
    return 0
}
