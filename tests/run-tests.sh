#!/usr/bin/env bash
# run-tests.sh - automated tests for SecureAid.
#
# Everything happens inside a new temporary folder that is deleted at the end.
# Your real sample-data/, backups/, logs/ and restored/ folders are not touched:
#   - the scripts are pointed at the temporary folder through SECUREAID_CONF;
#   - every destructive test step first checks that it is working inside the
#     temporary folder, and stops the whole run if it is not;
#   - the real files are fingerprinted (SHA-256) before and after the run, and
#     any change is reported as a failure.
#
# Usage: tests/run-tests.sh
#
# Exit codes:
#   0  all tests passed
#   1  at least one test failed
#   2  setup error or safety stop: the tests could not be run safely, so they
#      were not run (or the run was stopped). Do not trust partial results.
#
# Optional environment variables:
#   TMPDIR=/path           where the temporary folder is created (default /tmp)
#   SECUREAID_KEEP_TMP=1   keep the temporary folder afterwards for inspection
#                          (it only ever contains fictional test data)
#
# Do not run SecureAid backups or restores on this computer while the tests
# run: the protection check would (correctly) report the real files changed.

set -uo pipefail   # no -e: we want to keep going and count failures

readonly EXIT_TESTS_FAILED=1
readonly EXIT_SETUP_ERROR=2

# setup_error "message" - the tests cannot run safely; stop before testing.
setup_error() {
    printf '\nSETUP ERROR: %s\nThe tests were not run. Exit code %d.\n' "$*" "$EXIT_SETUP_ERROR" >&2
    exit "$EXIT_SETUP_ERROR"
}
# safety_stop "message" - a safety guard was triggered; stop immediately.
safety_stop() {
    printf '\nSAFETY STOP: %s\nThe test run was stopped to protect your files. Exit code %d.\n' \
        "$*" "$EXIT_SETUP_ERROR" >&2
    exit "$EXIT_SETUP_ERROR"
}

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P) ||
    setup_error "Cannot find the SecureAid project folder."
BACKUP="$ROOT/scripts/backup.sh"
VERIFY="$ROOT/scripts/verify.sh"
RESTORE="$ROOT/scripts/restore.sh"
SOURCE_SAMPLE="$ROOT/sample-data"

# --- Setup check: required programs -------------------------------------------
for cmd in bash mktemp realpath readlink sha256sum tar gzip flock find sort xargs \
    stat cmp dd od grep cp chmod rm cut wc tail dirname basename date tr env ln mv head; do
    command -v "$cmd" >/dev/null 2>&1 || setup_error "Required program is not installed: $cmd"
done

# --- Setup check: scripts under test ------------------------------------------
for script in "$BACKUP" "$VERIFY" "$RESTORE"; do
    [[ -f $script && -x $script ]] || setup_error "Script is missing or not executable: $script"
done
[[ -f $ROOT/scripts/common.sh && -r $ROOT/scripts/common.sh ]] ||
    setup_error "Shared helper file is missing or unreadable: $ROOT/scripts/common.sh"

# --- Setup check: the FICTIONAL sample data -------------------------------------
# A symbolic link would be copied as a link by "cp -R", so test edits and
# deletions could reach the real file it points to. Refuse links entirely.
[[ -d $SOURCE_SAMPLE && ! -L $SOURCE_SAMPLE ]] ||
    setup_error "sample-data/ is missing or is a symbolic link: $SOURCE_SAMPLE"
[[ -f $SOURCE_SAMPLE/farmers.csv && ! -L $SOURCE_SAMPLE/farmers.csv && -s $SOURCE_SAMPLE/farmers.csv ]] ||
    setup_error "sample-data/farmers.csv is missing, empty or a symbolic link."
SAMPLE_LINKS=$(find "$SOURCE_SAMPLE" -type l -print -quit) ||
    setup_error "Cannot read every item in sample-data/."
[[ -z $SAMPLE_LINKS ]] ||
    setup_error "sample-data/ contains a symbolic link ($SAMPLE_LINKS). Refusing to copy it into the test folder."

# --- Protection of the real project files ----------------------------------------
# These are fingerprinted before any test runs and checked again at the end.
PROTECTED_PATHS=(sample-data backups logs restored secureaid.conf)
PROTECTED_BEFORE=""
PROTECTED_CHECKED=0

# fingerprint_path PATH - print one line that changes if anything in PATH
# changes: names, types, permissions, sizes or file contents.
fingerprint_path() {
    local path=$1 target
    if [[ -L $path ]]; then
        target=$(readlink -- "$path") || return 1
        printf 'symlink:%s\n' "$target"
    elif [[ -d $path ]]; then
        (
            cd -- "$path" || exit 1
            find . -printf '%y %m %s %p\n' | LC_ALL=C sort || exit 1
            find . -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum -- || exit 1
        ) | sha256sum | cut -d ' ' -f 1
    elif [[ -e $path ]]; then
        sha256sum -- "$path" | cut -d ' ' -f 1
    else
        printf 'missing\n'
    fi
}

snapshot_protected() {
    local p fp
    for p in "${PROTECTED_PATHS[@]}"; do
        fp=$(fingerprint_path "$ROOT/$p") || return 1
        printf '%s %s\n' "$p" "$fp"
    done
}

# protected_unchanged - succeed if the real project files match the snapshot
# taken at the start; otherwise list what changed.
protected_unchanged() {
    local after line_before line_after
    PROTECTED_CHECKED=1
    if ! after=$(snapshot_protected); then
        printf '  Could not re-read the real project files to check them.\n'
        return 1
    fi
    [[ $after == "$PROTECTED_BEFORE" ]] && return 0
    while IFS= read -r line_before && IFS= read -r line_after <&3; do
        if [[ $line_before != "$line_after" ]]; then
            printf '  CHANGED: %s/%s\n' "$ROOT" "${line_before%% *}"
        fi
    done <<<"$PROTECTED_BEFORE" 3<<<"$after"
    return 1
}

PROTECTED_BEFORE=$(snapshot_protected) ||
    setup_error "Cannot read the real project files to fingerprint them before testing."

# --- Safe temporary folder ---------------------------------------------------------
# The base folder is resolved to an absolute, symlink-free path first. A relative
# TMPDIR would otherwise be read from the current folder by this file but from
# the project folder by the scripts (common.sh _abs_path).
TMP=""
TMP_BASE=$(realpath -e -- "${TMPDIR:-/tmp}" 2>/dev/null) ||
    setup_error "Temporary base folder does not exist: ${TMPDIR:-/tmp} (check TMPDIR)."
[[ -d $TMP_BASE && -w $TMP_BASE && $TMP_BASE != / ]] ||
    setup_error "Temporary base folder must be a writable folder other than /: $TMP_BASE"
case "$TMP_BASE/" in
    "$ROOT/"*) setup_error "TMPDIR must not be inside the SecureAid project folder: $TMP_BASE" ;;
    *) ;;   # outside the project: allowed
esac

# tmp_is_safe - succeed only if $TMP is exactly the folder this run created.
# Checked before the folder is used, and again before it is deleted.
tmp_is_safe() {
    [[ -n $TMP && $TMP == /?* ]] || return 1                     # set and absolute, not "/"
    [[ -d $TMP && ! -L $TMP && -O $TMP ]] || return 1             # real folder owned by us
    [[ $(basename -- "$TMP") == secureaid-test.?????? ]] || return 1
    [[ $(dirname -- "$TMP") == "$TMP_BASE" ]] || return 1
    case "$TMP/" in "$ROOT/"*) return 1 ;; *) ;; esac            # not inside the project
    case "$ROOT/" in "$TMP/"*) return 1 ;; *) ;; esac            # does not contain the project
    [[ $TMP != "${HOME:-}" ]] || return 1
    return 0
}

# assert_inside_tmp PATH... - stop the whole run unless every PATH (after
# resolving "..", and symbolic links) is inside the temporary folder.
assert_inside_tmp() {
    local p resolved
    for p in "$@"; do
        resolved=$(realpath -m -- "$p" 2>/dev/null) ||
            safety_stop "Cannot resolve the path '$p'."
        case "$resolved" in
            "$TMP"/?*) ;;
            *) safety_stop "'$p' resolves to '$resolved', which is outside the test folder $TMP." ;;
        esac
    done
}

# guarded_rm PATH... - delete test files or folders, but only inside $TMP.
guarded_rm() {
    assert_inside_tmp "$@"
    rm -rf -- "$@"
}

# assert_conf_inside_tmp FILE - every folder in the test settings file must be
# inside $TMP, so the scripts under test can only change the temporary copy.
assert_conf_inside_tmp() {
    local conf=$1 key value
    [[ -f $conf && ! -L $conf ]] || safety_stop "Test settings file is missing: $conf"
    for key in SOURCE_DIR BACKUP_DIR LOG_DIR RESTORE_DIR; do
        value=$(grep -E "^${key}=" -- "$conf" | tail -n 1) ||
            safety_stop "Test settings file has no $key line: $conf"
        value=${value#*=}
        [[ $value == /* ]] || safety_stop "$key in $conf is not an absolute path: '$value'"
        assert_inside_tmp "$value"
    done
}

# shellcheck disable=SC2317  # cleanup is called by the EXIT trap, not directly
cleanup() {
    if [[ -n $PROTECTED_BEFORE && $PROTECTED_CHECKED == 0 ]]; then
        # The run ended early (error or Ctrl-C): still check the real files.
        if ! protected_unchanged >&2; then
            printf 'WARNING: real SecureAid files changed during this run (listed above).\n' >&2
        fi
    fi
    if [[ ${SECUREAID_KEEP_TMP:-0} == 1 && -n $TMP ]]; then
        printf 'Temporary folder kept for inspection (fictional data only): %s\n' "$TMP" >&2
        return 0
    fi
    if tmp_is_safe; then
        # Undo read-only test folders so they can be removed. chmod -R does not
        # follow symbolic links found inside the folder.
        chmod -R u+rwx -- "$TMP" 2>/dev/null
        rm -rf -- "$TMP"
    elif [[ -n $TMP ]]; then
        printf 'WARNING: %s failed the safety check, so it was NOT deleted. Please inspect it.\n' "$TMP" >&2
    fi
}

TMP=$(mktemp -d -- "$TMP_BASE/secureaid-test.XXXXXX") ||
    { TMP=""; setup_error "Cannot create a temporary folder in $TMP_BASE (disk full or no permission?)."; }
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
tmp_is_safe || setup_error "The new temporary folder failed its safety check: $TMP"

OUT="$TMP/test-output.log"   # script messages go here to keep the screen tidy
: >"$OUT" || setup_error "Cannot write the test log: $OUT"

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); printf '  PASS  %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL  %s\n' "$1"; }
section() { printf '\n== %s\n' "$1"; }

# check "description" command...   -> passes if the command succeeds
check() {
    local desc=$1
    shift
    if "$@" >>"$OUT" 2>&1; then pass "$desc"; else fail "$desc"; fi
}

write_conf() {   # write_conf FILE SOURCE_DIR BACKUP_DIR [KEEP]; fails if not written
    cat >"$1" <<EOF || return 1
SOURCE_DIR=$2
BACKUP_DIR=$3
LOG_DIR=$TMP/logs
RESTORE_DIR=$TMP/restored
KEEP_BACKUPS=${4:-3}
MIN_FREE_MB=1
EOF
    chmod 600 -- "$1"
}

# conf FILE SOURCE_DIR BACKUP_DIR [KEEP] - write a test settings file or stop.
conf() { write_conf "$@" || setup_error "Could not write the test settings file: $1"; }

# check_exit_msg "description" CODE TEXT command... -> passes only if the command
# exits with CODE *and* its output contains TEXT, so a test cannot pass because
# of a different error that happens to share the same exit code.
check_exit_msg() {
    local desc=$1 want=$2 text=$3 got output
    shift 3
    output=$("$@" 2>&1)
    got=$?
    printf '%s\n' "$output" >>"$OUT"
    if [[ $got == "$want" ]] && grep -qF -- "$text" <<<"$output"; then
        pass "$desc"
    else
        fail "$desc (expected exit $want and '$text', got exit $got)"
    fi
}

# backup_names DIR - names of the backups in DIR, oldest first.
backup_names() {
    local f files=()
    shopt -s nullglob
    files=("$1"/secureaid_????-??-??_??-??-??.tar.gz)
    shopt -u nullglob
    for f in "${files[@]}"; do printf '%s\n' "${f##*/}"; done
}
count_names() { grep -c . <<<"$1"; }   # count_names "LINES"

# checksums_match DIR - the .sha256 files match the backups one to one.
checksums_match() {
    local dir=$1 f sums=() expected=()
    shopt -s nullglob
    for f in "$dir"/*.sha256; do sums+=("${f##*/}"); done
    shopt -u nullglob
    while IFS= read -r f; do [[ -n $f ]] && expected+=("$f.sha256"); done <<<"$(backup_names "$dir")"
    [[ ${#sums[@]} -gt 0 && "${sums[*]}" == "${expected[*]}" ]]
}

# new_names "BEFORE" "AFTER" - names in AFTER that are not in BEFORE.
new_names() {
    local n
    while IFS= read -r n; do
        if [[ -n $n ]] && ! grep -qxF -- "$n" <<<"$1"; then printf '%s\n' "$n"; fi
    done <<<"$2"
}

# make_backup_in DIR CONF - run backup.sh and require exit 0 and a printed path
# that is a new backup file (with its checksum) directly inside DIR.
# The path is stored in MB_PATH, so tests never guess which backup is newest.
MB_PATH=""
make_backup_in() {
    local dir=$1 conf=$2 out rc
    MB_PATH=""
    out=$(env SECUREAID_CONF="$conf" "$BACKUP" 2>>"$OUT")
    rc=$?
    if [[ $rc -ne 0 ]]; then
        printf 'make_backup: backup.sh exited %s\n' "$rc" >>"$OUT"
        return 1
    fi
    if [[ $(dirname -- "$out") != "$dir" || ! $(basename -- "$out") =~ ^secureaid_[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}-[0-9]{2}\.tar\.gz$ ||
        ! -f $out || -L $out || ! -s $out.sha256 ]]; then
        printf 'make_backup: unexpected backup path: %s\n' "$out" >>"$OUT"
        return 1
    fi
    MB_PATH=$out
}
make_backup() { make_backup_in "$TMP/backups" "$SECUREAID_CONF"; }

# run_restore ARGS... - run restore.sh in safe mode; keeps its exit code and
# printed folder. restored_ok requires exit 0 AND a real folder inside the test
# restore folder, so an empty or wrong path can never pass (review item C-4).
DEST=""
RESTORE_RC=0
run_restore() {
    RESTORE_RC=0
    DEST=$("$RESTORE" "$@" 2>>"$OUT") || RESTORE_RC=$?
}
restored_ok() {
    [[ $RESTORE_RC -eq 0 && $DEST == "$TMP/restored/"?* && $DEST != */../* && -d $DEST && ! -L $DEST ]]
}
restored_matches() { restored_ok && cmp -s -- "$DEST/sample-data/farmers.csv" "$ORIGINAL"; }

# flip_byte FILE - change the byte at offset 100 and confirm it changed.
# Fails (instead of silently doing nothing) if the file is too short.
flip_byte() {
    local file=$1 offset=100 size old new now
    size=$(stat -c %s -- "$file") || return 1
    (( size > offset )) || return 1
    old=$(dd if="$file" bs=1 skip="$offset" count=1 2>/dev/null | od -An -tx1 | tr -d ' \n') || return 1
    [[ $old =~ ^[0-9a-f]{2}$ ]] || return 1
    if [[ $old == ff ]]; then new=00; else new=ff; fi
    printf '%b' "\\x$new" | dd of="$file" bs=1 seek="$offset" conv=notrunc 2>/dev/null || return 1
    now=$(dd if="$file" bs=1 skip="$offset" count=1 2>/dev/null | od -An -tx1 | tr -d ' \n') || return 1
    [[ $now == "$new" ]]
}

# make_area DIR - a separate fictional copy of the sample data for one section.
make_area() {
    assert_inside_tmp "$1"
    mkdir -p -- "$1" && cp -R -- "$TMP/sample-data" "$1/sample-data" ||
        setup_error "Could not create the test area $1"
}

# folder_listing DIR - every item in DIR, to prove nothing was created or deleted.
folder_listing() { (cd -- "$1" && find . -printf '%y %p\n' | LC_ALL=C sort); }

# --- Test setup: copy the FICTIONAL sample data into the temp folder ---------
# Every step is checked: if setup fails, no test result could be trusted.
cp -R -- "$SOURCE_SAMPLE" "$TMP/sample-data" ||
    setup_error "Could not copy sample-data/ into the test folder."
[[ -d $TMP/sample-data && ! -L $TMP/sample-data ]] ||
    setup_error "The test copy of sample-data/ is not a real folder."
assert_inside_tmp "$TMP/sample-data" "$TMP/sample-data/farmers.csv"
ORIGINAL="$TMP/original-farmers.csv"
cp -- "$TMP/sample-data/farmers.csv" "$ORIGINAL" ||
    setup_error "Could not make the reference copy of farmers.csv."
cmp -s -- "$SOURCE_SAMPLE/farmers.csv" "$ORIGINAL" ||
    setup_error "The reference copy of farmers.csv does not match the original."
write_conf "$TMP/test.conf" "$TMP/sample-data" "$TMP/backups" ||
    setup_error "Could not write the test settings file: $TMP/test.conf"
export SECUREAID_CONF="$TMP/test.conf"
assert_conf_inside_tmp "$SECUREAID_CONF"
printf 'SecureAid tests (temporary folder: %s)\n' "$TMP"

# -------------------------------------------------------------------------------
section "Backup"
check "backup.sh succeeds and prints the path of the new backup" make_backup
FIRST=$MB_PATH
FIRST_NAME=$(basename -- "${FIRST:-none}")
check "backup name has a timestamp" \
    grep -Eq '^secureaid_[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}-[0-9]{2}\.tar\.gz$' <<<"$FIRST_NAME"
check "checksum file was created" test -f "$FIRST.sha256"
check "checksum works with the standard 'sha256sum -c' command" \
    bash -c 'cd "$1" && sha256sum -c --quiet "$2.sha256"' _ "$TMP/backups" "$FIRST_NAME"
LISTING=$(tar -tzf "$FIRST" 2>/dev/null)
check "backup contains sample-data/farmers.csv" grep -qx 'sample-data/farmers.csv' <<<"$LISTING"
check "backup contains per-file MANIFEST.sha256" grep -qx 'MANIFEST.sha256' <<<"$LISTING"
check "backup file is private (mode 600)" test "$(stat -c %a "$FIRST")" = 600
check "checksum file is private (mode 600)" test "$(stat -c %a "$FIRST.sha256")" = 600
check "backup folder is private (mode 700)" test "$(stat -c %a "$TMP/backups")" = 700
check "log file is private (mode 600)" test "$(stat -c %a "$TMP/logs/secureaid.log")" = 600
check "no unfinished work folders left behind" \
    test -z "$(find "$TMP/backups" -maxdepth 1 -name '.incomplete.*')"
check "activity was written to the log" grep -q 'Backup complete' "$TMP/logs/secureaid.log"

# -------------------------------------------------------------------------------
section "Verify"
check "verify.sh (newest backup) passes" "$VERIFY"
check "verify.sh by name passes" "$VERIFY" "$FIRST_NAME"
check "verify.sh --all passes" "$VERIFY" --all
check_exit_msg "verify.sh rejects a name that is not a backup" 2 "is not a SecureAid backup name" \
    "$VERIFY" "farmers.csv"

# -------------------------------------------------------------------------------
section "Restore into a new folder (safe mode)"
run_restore latest
check "restore.sh latest exits 0 and prints a new folder inside restored/" restored_ok
check "restored farmers.csv is identical to the original" restored_matches
check "original file was not touched" cmp -s "$TMP/sample-data/farmers.csv" "$ORIGINAL"

run_restore latest sample-data/farmers.csv
check "restoring a single file exits 0 and prints a new folder inside restored/" restored_ok
check "restored single file is identical to the original" restored_matches
check_exit_msg "restoring a file that is not in the backup fails" 2 "is not in this backup" \
    "$RESTORE" latest sample-data/does-not-exist.csv
check "--list shows the backup" bash -c '"$1" --list | grep -q "$2"' _ "$RESTORE" "$FIRST_NAME"
check "--contents shows farmers.csv" \
    bash -c '"$1" --contents latest | grep -qx sample-data/farmers.csv' _ "$RESTORE"

# -------------------------------------------------------------------------------
section "Error handling"
conf "$TMP/missing.conf" "$TMP/no-such-folder" "$TMP/backups"
check_exit_msg "backup fails clearly when the source folder is missing" 3 "Folder to back up not found" \
    env SECUREAID_CONF="$TMP/missing.conf" "$BACKUP"

mkdir -p "$TMP/empty-source"
conf "$TMP/empty.conf" "$TMP/empty-source" "$TMP/backups"
check_exit_msg "backup refuses an empty source folder" 3 "contains no files" \
    env SECUREAID_CONF="$TMP/empty.conf" "$BACKUP"

{ cat "$TMP/test.conf" && echo 'SOURCE_DRI=typo'; } >"$TMP/typo.conf" && chmod 600 "$TMP/typo.conf" ||
    setup_error "Could not write $TMP/typo.conf"
check_exit_msg "unknown setting in the settings file is rejected" 3 "Unknown setting" \
    env SECUREAID_CONF="$TMP/typo.conf" "$BACKUP"

conf "$TMP/inject.conf" "\$(touch $TMP/pwned)" "$TMP/backups"
check_exit_msg "a settings value containing \$(...) is treated as a plain folder name" 3 \
    "Folder to back up not found" env SECUREAID_CONF="$TMP/inject.conf" "$BACKUP"
check "settings file is never executed as code" test ! -e "$TMP/pwned"
check "the log shows the value literally, without running it" \
    grep -qF '$(touch' "$TMP/logs/secureaid.log"

conf "$TMP/inside.conf" "$TMP/sample-data" "$TMP/sample-data/backups"
check_exit_msg "backup folder inside the source folder is rejected" 3 \
    "must not be the same folder or inside each other" env SECUREAID_CONF="$TMP/inside.conf" "$BACKUP"

if [[ $EUID -ne 0 ]]; then
    mkdir -p "$TMP/readonly" && chmod 500 "$TMP/readonly"
    conf "$TMP/ro.conf" "$TMP/sample-data" "$TMP/readonly"
    check_exit_msg "backup fails clearly when the backup folder is not writable" 3 "not writable" \
        env SECUREAID_CONF="$TMP/ro.conf" "$BACKUP"
    chmod 700 "$TMP/readonly"
else
    printf '  SKIP  read-only folder test (running as root)\n'
fi

# -------------------------------------------------------------------------------
section "Tamper and damage detection"
# The damaged backup must be a NEW one: the reference backup FIRST is needed
# later and must never be damaged or deleted here (review item C-3).
DAMAGED=""
if make_backup && [[ $MB_PATH != "$FIRST" ]]; then
    DAMAGED=$MB_PATH
    pass "a separate backup was made for the damage tests"
else
    fail "could not make a separate backup for the damage tests (section skipped; reference backup untouched)"
fi
if [[ -n $DAMAGED ]] && flip_byte "$DAMAGED"; then
    check_exit_msg "verify.sh detects a single changed byte" 4 "CHECKSUM MISMATCH" "$VERIFY" latest
    check_exit_msg "verify.sh --all reports the damaged backup" 4 "FAILED verification" "$VERIFY" --all
    BEFORE=$(folder_listing "$TMP/restored")
    check_exit_msg "restore.sh refuses to restore from a damaged backup" 4 "failed its integrity check" \
        "$RESTORE" latest
    check "nothing was restored from the damaged backup" test "$(folder_listing "$TMP/restored")" = "$BEFORE"
    guarded_rm "$DAMAGED" "$DAMAGED.sha256"
elif [[ -n $DAMAGED ]]; then
    fail "could not damage the test backup (flip_byte failed)"
    guarded_rm "$DAMAGED" "$DAMAGED.sha256"
fi
check "the reference backup is still intact" "$VERIFY" "$FIRST_NAME"
check "flip_byte refuses a file that is too short" bash -c "$(declare -f flip_byte)"'
    printf short >"$1"; ! flip_byte "$1"' _ "$TMP/short-file"

NOSUM="$TMP/backups/secureaid_2000-01-01_00-00-00.tar.gz"
if cp -- "$FIRST" "$NOSUM" && [[ ! -e $NOSUM.sha256 ]]; then
    check_exit_msg "a backup without a checksum file fails verification" 4 "Checksum file is missing" \
        "$VERIFY" "$NOSUM"
else
    fail "fixture: could not create a backup without a checksum file"
fi
guarded_rm "$NOSUM"

BADSUM="$TMP/backups/secureaid_2000-01-02_00-00-00.tar.gz"
if cp -- "$FIRST" "$BADSUM" && : >"$BADSUM.sha256"; then
    check_exit_msg "an empty or damaged checksum file is detected" 4 "not in sha256sum format" \
        "$VERIFY" "$BADSUM"
else
    fail "fixture: could not create a backup with an empty checksum file"
fi
guarded_rm "$BADSUM" "$BADSUM.sha256"

TRUNC="$TMP/backups/secureaid_2000-01-03_00-00-00.tar.gz"
if head -c 200 -- "$FIRST" >"$TRUNC" && (cd "$TMP/backups" && sha256sum -- "${TRUNC##*/}" >"$TRUNC.sha256"); then
    check_exit_msg "a cut-off backup is detected even when its checksum matches" 4 \
        "cannot be read as a .tar.gz archive" "$VERIFY" "$TRUNC"
else
    fail "fixture: could not create a cut-off backup"
fi
guarded_rm "$TRUNC" "$TRUNC.sha256"

# A backup whose files do not match its own per-file MANIFEST must not be restored.
BADMF="$TMP/backups/secureaid_2000-01-04_00-00-00.tar.gz"
mkdir -p "$TMP/badmf/sample-data"
if cp -- "$ORIGINAL" "$TMP/badmf/sample-data/farmers.csv" &&
    (cd "$TMP/badmf" && sha256sum -- sample-data/farmers.csv >MANIFEST.sha256) &&
    echo "F997,Region X,CHANGED AFTER MANIFEST,0,0" >>"$TMP/badmf/sample-data/farmers.csv" &&
    (cd "$TMP/badmf" && tar -czf "$BADMF" sample-data MANIFEST.sha256) &&
    (cd "$TMP/backups" && sha256sum -- "${BADMF##*/}" >"$BADMF.sha256"); then
    BEFORE=$(folder_listing "$TMP/restored")
    check_exit_msg "restore.sh refuses files that do not match the per-file MANIFEST" 4 \
        "do not match their recorded checksums" "$RESTORE" "${BADMF##*/}"
    check "nothing was kept from that backup" test "$(folder_listing "$TMP/restored")" = "$BEFORE"
else
    fail "fixture: could not create a backup with a wrong MANIFEST"
fi
guarded_rm "$BADMF" "$BADMF.sha256"

# -------------------------------------------------------------------------------
section "Unsafe backup files are refused"
# Fixtures are self-contained: nothing refers to files outside $TMP.
mkdir -p "$TMP/evil/inner"
echo "not allowed" >"$TMP/evil/escape.txt"
: >"$TMP/evil/inner/MANIFEST.sha256"
EVIL="$TMP/backups/secureaid_1999-01-01_00-00-00.tar.gz"
if (cd "$TMP/evil/inner" && tar -czPf "$EVIL" ../escape.txt MANIFEST.sha256) &&
    (cd "$TMP/backups" && sha256sum -- "${EVIL##*/}" >"$EVIL.sha256") &&
    tar -tzf "$EVIL" | grep -qx '../escape.txt'; then
    check_exit_msg "archive with '../' paths is refused" 4 "Unsafe path" "$RESTORE" "${EVIL##*/}"
else
    fail "fixture: could not create the '../' archive"
fi
check "no escape.txt was written anywhere in the test folder" \
    test -z "$(find "$TMP" -name escape.txt ! -path "$TMP/evil/*" -print -quit)"
guarded_rm "$EVIL" "$EVIL.sha256"

echo "fictional link target" >"$TMP/outside-target.txt"
if ln -s -- "$TMP/outside-target.txt" "$TMP/evil/inner/link" &&
    (cd "$TMP/evil/inner" && tar -czf "$EVIL" link MANIFEST.sha256) &&
    (cd "$TMP/backups" && sha256sum -- "${EVIL##*/}" >"$EVIL.sha256") &&
    tar -tvzf "$EVIL" | grep -q '^l'; then
    check_exit_msg "archive containing a symbolic link is refused" 4 "link or special file" \
        "$RESTORE" "${EVIL##*/}"
else
    fail "fixture: could not create the symbolic-link archive"
fi
check "the link target was not changed" grep -qx 'fictional link target' "$TMP/outside-target.txt"
guarded_rm "$EVIL" "$EVIL.sha256"

# -------------------------------------------------------------------------------
section "In-place recovery"
# Destructive section: prove again that the settings and the data being edited,
# overwritten and deleted are the temporary copy, not the real sample-data/.
assert_conf_inside_tmp "$SECUREAID_CONF"
assert_inside_tmp "$TMP/sample-data" "$TMP/sample-data/farmers.csv"
echo "F999,Region Z,ACCIDENTAL EDIT,0,0" >>"$TMP/sample-data/farmers.csv"
check_exit_msg "--in-place without --yes refuses when it cannot ask" 2 "needs confirmation" \
    "$RESTORE" --in-place "$FIRST_NAME" </dev/null
check "file is unchanged after the refusal" grep -q 'ACCIDENTAL EDIT' "$TMP/sample-data/farmers.csv"
NAMES_BEFORE=$(backup_names "$TMP/backups")
check "--in-place --yes restores the file" "$RESTORE" --in-place --yes "$FIRST_NAME"
check "farmers.csv is back to its original content" cmp -s "$TMP/sample-data/farmers.csv" "$ORIGINAL"
SAFETY=$(new_names "$NAMES_BEFORE" "$(backup_names "$TMP/backups")")
check "exactly one safety backup was made" test "$(count_names "$SAFETY")" = 1
check "the safety backup contains the edited file" \
    bash -c 'tar -xzOf "$1" sample-data/farmers.csv | grep -q "ACCIDENTAL EDIT"' _ "$TMP/backups/$SAFETY"
check "the backup being restored still exists" test -f "$FIRST" -a -f "$FIRST.sha256"

guarded_rm "$TMP/sample-data"
check "whole folder can be recovered after it was deleted" \
    "$RESTORE" --in-place --yes "$FIRST_NAME"
check "recovered farmers.csv matches the original" cmp -s "$TMP/sample-data/farmers.csv" "$ORIGINAL"

# -------------------------------------------------------------------------------
section "Retention (KEEP_BACKUPS=3)"
# Each run must succeed, and the kept backups must be exactly the newest three
# of these runs (review item C-6).
RET_NAMES=()
for _ in 1 2 3 4; do
    if make_backup; then RET_NAMES+=("$(basename -- "$MB_PATH")"); fi
done
check "all 4 backups succeeded" test "${#RET_NAMES[@]}" = 4
check "exactly the newest 3 backups are kept" \
    test "$(backup_names "$TMP/backups")" = "$(printf '%s\n' "${RET_NAMES[@]:1}")"
check "checksum files match the kept backups one to one" checksums_match "$TMP/backups"
check "all kept backups still verify" "$VERIFY" --all

# -------------------------------------------------------------------------------
section "Safety backups never delete the backup being restored (KEEP_BACKUPS=2)"
C8="$TMP/c8"
make_area "$C8"
conf "$C8/test.conf" "$C8/sample-data" "$C8/backups" 2
C8_OLD="" C8_NEW=""
make_backup_in "$C8/backups" "$C8/test.conf" && C8_OLD=$MB_PATH
make_backup_in "$C8/backups" "$C8/test.conf" && C8_NEW=$MB_PATH
check "two backups were made" test -n "$C8_OLD" -a -n "$C8_NEW" -a "$C8_OLD" != "$C8_NEW"
echo "F998,Region Y,EDIT BEFORE RESTORE,0,0" >>"$C8/sample-data/farmers.csv"
check "in-place restore of the OLDER backup succeeds" \
    env SECUREAID_CONF="$C8/test.conf" "$RESTORE" --in-place --yes "${C8_OLD##*/}"
check "the older backup still exists with its checksum" test -f "$C8_OLD" -a -f "$C8_OLD.sha256"
check "the older backup still passes verify.sh" env SECUREAID_CONF="$C8/test.conf" "$VERIFY" "${C8_OLD##*/}"
check "the log records that retention was skipped for the safety backup" \
    grep -qF 'Retention skipped' "$TMP/logs/secureaid.log"
check "the next normal backup applies retention again" make_backup_in "$C8/backups" "$C8/test.conf"
check "only 2 backups remain afterwards" test "$(count_names "$(backup_names "$C8/backups")")" = 2

# -------------------------------------------------------------------------------
section "Dangerous or overlapping folder settings are refused"
# verify.sh loads the same settings but never writes to SOURCE_DIR, so even a
# failed check here could not change any files.
OVERLAP="must not be the same folder or inside each other"
conf "$TMP/c9-dotdot.conf" "$TMP/sample-data" "$TMP/sample-data/../sample-data/backups"
check_exit_msg "BACKUP_DIR hidden inside SOURCE_DIR with '..' is refused" 3 "$OVERLAP" \
    env SECUREAID_CONF="$TMP/c9-dotdot.conf" "$VERIFY"
mkdir -p "$TMP/c9-src" "$TMP/c9-backups" && echo fictional >"$TMP/c9-src/a.txt" &&
    ln -s -- "$TMP/c9-backups" "$TMP/c9-src/backups-link" || setup_error "Could not create the C-9 link fixture"
conf "$TMP/c9-link.conf" "$TMP/c9-src" "$TMP/c9-src/backups-link"
check_exit_msg "BACKUP_DIR reached through a link inside SOURCE_DIR is refused" 3 "$OVERLAP" \
    env SECUREAID_CONF="$TMP/c9-link.conf" "$VERIFY"
{ cat "$TMP/test.conf" && echo "RESTORE_DIR=$TMP/sample-data/restored"; } >"$TMP/c9-restore.conf" ||
    setup_error "Could not write $TMP/c9-restore.conf"
check_exit_msg "RESTORE_DIR inside SOURCE_DIR is refused" 3 "$OVERLAP" \
    env SECUREAID_CONF="$TMP/c9-restore.conf" "$VERIFY"
{ cat "$TMP/test.conf" && echo "LOG_DIR=$TMP/backups/logs"; } >"$TMP/c9-log.conf" ||
    setup_error "Could not write $TMP/c9-log.conf"
check_exit_msg "LOG_DIR inside BACKUP_DIR is refused" 3 "$OVERLAP" \
    env SECUREAID_CONF="$TMP/c9-log.conf" "$VERIFY"
conf "$TMP/c9-root.conf" "/" "$TMP/backups"
check_exit_msg "SOURCE_DIR=/ is refused" 3 "must not be the root folder" \
    env SECUREAID_CONF="$TMP/c9-root.conf" "$VERIFY"
conf "$TMP/c9-project.conf" "$ROOT" "$TMP/backups"
check_exit_msg "SOURCE_DIR = the project folder is refused" 3 "must not be the SecureAid project folder" \
    env SECUREAID_CONF="$TMP/c9-project.conf" "$VERIFY"
conf "$TMP/c9-scripts.conf" "$ROOT/scripts" "$TMP/backups"
check_exit_msg "SOURCE_DIR = the scripts folder is refused" 3 "must not be the SecureAid scripts folder" \
    env SECUREAID_CONF="$TMP/c9-scripts.conf" "$VERIFY"
if [[ -n ${HOME:-} && -d $HOME ]]; then
    conf "$TMP/c9-home.conf" "$HOME" "$TMP/backups"
    check_exit_msg "SOURCE_DIR = the home folder is refused" 3 "must not be your home folder" \
        env SECUREAID_CONF="$TMP/c9-home.conf" "$VERIFY"
else
    printf '  SKIP  home folder test (HOME is not set)\n'
fi
check "the normal test settings are still accepted" "$VERIFY" --all

# -------------------------------------------------------------------------------
section "Timestamps and name collisions"
# A fake clock answers only "date -u +%Y-%m-%d_%H-%M-%S", so these tests also
# prove backup names use UTC. A fake sleep keeps the retries fast.
FAKE="$TMP/fakebin"
REAL_DATE=$(command -v date) || setup_error "Cannot find the date program."
mkdir -p "$FAKE" && cat >"$FAKE/date" <<EOF && printf '#!/usr/bin/env bash\nexit 0\n' >"$FAKE/sleep" &&
#!/usr/bin/env bash
if [[ \${1:-} == -u && \${2:-} == '+%Y-%m-%d_%H-%M-%S' && \$# -eq 2 ]]; then
    printf '%s\n' "\$FAKE_TS"
    exit 0
fi
exec '$REAL_DATE' "\$@"
EOF
    chmod 700 "$FAKE/date" "$FAKE/sleep" || setup_error "Could not create the fake clock."
P2="$TMP/p2"
make_area "$P2"
mkdir -m 700 -- "$P2/backups"
conf "$P2/test.conf" "$P2/sample-data" "$P2/backups"
echo placeholder >"$P2/backups/secureaid_2001-01-01_00-00-00.tar.gz"
check_exit_msg "a backup name that is already taken is never overwritten" 1 "already exists" \
    env PATH="$FAKE:$PATH" FAKE_TS=2001-01-01_00-00-00 SECUREAID_CONF="$P2/test.conf" "$BACKUP"
check "the existing file with that name is unchanged" grep -qx placeholder "$P2/backups/secureaid_2001-01-01_00-00-00.tar.gz"
check "no extra backup or work folder was left behind" \
    test "$(cd "$P2/backups" && find . -mindepth 1 ! -name .secureaid.lock)" = "./secureaid_2001-01-01_00-00-00.tar.gz"
echo placeholder >"$P2/backups/secureaid_2030-01-01_00-00-00.tar.gz"
check_exit_msg "a clock behind the newest backup is reported, and the backup is still made" 0 \
    "earlier than the newest existing backup" \
    env PATH="$FAKE:$PATH" FAKE_TS=2020-06-01_00-00-00 SECUREAID_CONF="$P2/test.conf" "$BACKUP"
check "that backup verifies" env SECUREAID_CONF="$P2/test.conf" "$VERIFY" secureaid_2020-06-01_00-00-00.tar.gz
check "the newer-named file was not removed" test -f "$P2/backups/secureaid_2030-01-01_00-00-00.tar.gz"

# move_no_clobber is the helper used for every final move (review item P-3).
P3="$TMP/p3"
mkdir -p "$P3/src-dir" "$P3/taken-dir" && echo a >"$P3/src-dir/a.txt" && echo keep >"$P3/taken-file" &&
    echo new >"$P3/src-file" || setup_error "Could not create the move fixtures."
mnc() { bash -c 'source "$1" && move_no_clobber "$2" "$3"' _ "$ROOT/scripts/common.sh" "$@"; }
mnc_refused() { ! mnc "$@"; }
check "moving onto an existing folder is refused" mnc_refused "$P3/src-dir" "$P3/taken-dir"
check "nothing was moved inside the existing folder" test -z "$(find "$P3/taken-dir" -mindepth 1 -print -quit)"
check "moving onto an existing file is refused" mnc_refused "$P3/src-file" "$P3/taken-file"
check "the existing file is unchanged" grep -qx keep "$P3/taken-file"
check "moving to a free name works" mnc "$P3/src-file" "$P3/free-name"
check "after the move only the new name exists" test ! -e "$P3/src-file" -a -f "$P3/free-name"

# -------------------------------------------------------------------------------
section "In-place restore never writes through symbolic links"
P4="$TMP/p4"
make_area "$P4"
mkdir -p "$P4/sample-data/sub" "$P4/outside" && echo "fictional note" >"$P4/sample-data/sub/notes.txt" ||
    setup_error "Could not create the P-4 fixtures."
conf "$P4/test.conf" "$P4/sample-data" "$P4/backups"
if make_backup_in "$P4/backups" "$P4/test.conf"; then
    P4_NAME=${MB_PATH##*/}
    guarded_rm "$P4/sample-data/sub"
    ln -s -- "$P4/outside" "$P4/sample-data/sub"
    check_exit_msg "a symbolic-linked subfolder is refused" 4 "is a symbolic link" \
        env SECUREAID_CONF="$P4/test.conf" "$RESTORE" --in-place --yes "$P4_NAME"
    check "nothing was written through the link" test -z "$(find "$P4/outside" -mindepth 1 -print -quit)"
    check "it was refused before the safety backup" test "$(count_names "$(backup_names "$P4/backups")")" = 1
    rm -f -- "$P4/sample-data/sub"
    mv -T -- "$P4/sample-data" "$P4/real-data" && ln -s -- "$P4/real-data" "$P4/sample-data"
    check_exit_msg "a symbolic-linked SOURCE_DIR is refused" 4 "SOURCE_DIR is a symbolic link" \
        env SECUREAID_CONF="$P4/test.conf" "$RESTORE" --in-place --yes "$P4_NAME"
    check "the files behind the link are unchanged" cmp -s "$P4/real-data/farmers.csv" "$ORIGINAL"
else
    fail "fixture: could not make the backup for the symbolic-link tests"
fi

# -------------------------------------------------------------------------------
section "Clear errors when a work folder cannot be created"
MKT="$TMP/fakebin-mktemp"
mkdir -p "$MKT" && printf '#!/usr/bin/env bash\nexit 1\n' >"$MKT/mktemp" && chmod 700 "$MKT/mktemp" ||
    setup_error "Could not create the fake mktemp."
BEFORE=$(folder_listing "$TMP/backups")
check_exit_msg "backup.sh explains that it cannot create its work folder" 3 "Cannot create a work folder" \
    env PATH="$MKT:$PATH" "$BACKUP"
check "nothing in the backup folder was created or deleted" test "$(folder_listing "$TMP/backups")" = "$BEFORE"
BEFORE=$(folder_listing "$TMP/restored")
check_exit_msg "restore.sh explains that it cannot create its staging folder" 3 "Cannot create a staging folder" \
    env PATH="$MKT:$PATH" "$RESTORE" latest
check "nothing in the restore folder was created or deleted" test "$(folder_listing "$TMP/restored")" = "$BEFORE"

# -------------------------------------------------------------------------------
section "Original data protection"
if protected_unchanged; then
    pass "real sample-data/, backups/, logs/, restored/ and secureaid.conf are unchanged"
else
    fail "real SecureAid files CHANGED during the test run (listed above)"
fi

# -------------------------------------------------------------------------------
printf '\nResult: %d passed, %d failed\n' "$PASS" "$FAIL"
if (( FAIL > 0 )); then
    printf '\nScript messages from the test run:\n'
    cat "$OUT"
    exit "$EXIT_TESTS_FAILED"
fi
exit 0
