#!/usr/bin/env bash
# run-tests.sh - automated tests for SecureAid.
#
# Everything happens inside a new temporary folder that is deleted at the end.
# Your real sample-data/, backups/, logs/ and restored/ folders are not touched:
# the scripts are pointed at the temporary folder through SECUREAID_CONF.
#
# Usage: tests/run-tests.sh
# Exit code 0 = all tests passed.

set -uo pipefail   # no -e: we want to keep going and count failures

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
BACKUP="$ROOT/scripts/backup.sh"
VERIFY="$ROOT/scripts/verify.sh"
RESTORE="$ROOT/scripts/restore.sh"

TMP=$(mktemp -d "${TMPDIR:-/tmp}/secureaid-test.XXXXXX")
trap 'rm -rf -- "$TMP"' EXIT
OUT="$TMP/test-output.log"   # script messages go here to keep the screen tidy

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
# check_exit "description" CODE command...   -> passes if it exits with CODE
check_exit() {
    local desc=$1 want=$2 got
    shift 2
    "$@" >>"$OUT" 2>&1
    got=$?
    if [[ $got == "$want" ]]; then pass "$desc"; else fail "$desc (expected exit $want, got $got)"; fi
}

write_conf() {   # write_conf FILE SOURCE_DIR BACKUP_DIR [KEEP]
    cat >"$1" <<EOF
SOURCE_DIR=$2
BACKUP_DIR=$3
LOG_DIR=$TMP/logs
RESTORE_DIR=$TMP/restored
KEEP_BACKUPS=${4:-3}
MIN_FREE_MB=1
EOF
    chmod 600 "$1"
}

newest_backup() { ls -1 "$TMP/backups"/secureaid_*.tar.gz 2>/dev/null | tail -n 1; }
count_backups() { ls -1 "$TMP/backups"/secureaid_*.tar.gz 2>/dev/null | wc -l; }

flip_byte() {   # change one byte in the middle of a file
    local file=$1 offset=100 old new
    old=$(dd if="$file" bs=1 skip="$offset" count=1 2>/dev/null | od -An -tx1 | tr -d ' \n')
    if [[ $old == ff ]]; then new=00; else new=ff; fi
    printf "\\x$new" | dd of="$file" bs=1 seek="$offset" conv=notrunc 2>/dev/null
}

# --- Test setup: copy the FICTIONAL sample data into the temp folder ---------
cp -R "$ROOT/sample-data" "$TMP/sample-data"
ORIGINAL="$TMP/original-farmers.csv"
cp "$TMP/sample-data/farmers.csv" "$ORIGINAL"
write_conf "$TMP/test.conf" "$TMP/sample-data" "$TMP/backups"
export SECUREAID_CONF="$TMP/test.conf"
printf 'SecureAid tests (temporary folder: %s)\n' "$TMP"

# -------------------------------------------------------------------------------
section "Backup"
check "backup.sh succeeds" "$BACKUP"
FIRST=$(newest_backup)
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
check_exit "verify.sh rejects a name that is not a backup" 2 "$VERIFY" "farmers.csv"

# -------------------------------------------------------------------------------
section "Restore into a new folder (safe mode)"
DEST=$("$RESTORE" latest 2>>"$OUT")
check "restore.sh latest succeeds" test -d "$DEST"
check "restored farmers.csv is identical to the original" \
    cmp -s "$DEST/sample-data/farmers.csv" "$ORIGINAL"
check "original file was not touched" cmp -s "$TMP/sample-data/farmers.csv" "$ORIGINAL"

DEST=$("$RESTORE" latest sample-data/farmers.csv 2>>"$OUT")
check "restoring a single file succeeds" cmp -s "$DEST/sample-data/farmers.csv" "$ORIGINAL"
check_exit "restoring a file that is not in the backup fails" 2 \
    "$RESTORE" latest sample-data/does-not-exist.csv
check "--list shows the backup" bash -c '"$1" --list | grep -q "$2"' _ "$RESTORE" "$FIRST_NAME"
check "--contents shows farmers.csv" \
    bash -c '"$1" --contents latest | grep -qx sample-data/farmers.csv' _ "$RESTORE"

# -------------------------------------------------------------------------------
section "Error handling"
write_conf "$TMP/missing.conf" "$TMP/no-such-folder" "$TMP/backups"
check_exit "backup fails clearly when the source folder is missing" 3 \
    env SECUREAID_CONF="$TMP/missing.conf" "$BACKUP"

mkdir -p "$TMP/empty-source"
write_conf "$TMP/empty.conf" "$TMP/empty-source" "$TMP/backups"
check_exit "backup refuses an empty source folder" 3 \
    env SECUREAID_CONF="$TMP/empty.conf" "$BACKUP"

{ cat "$TMP/test.conf"; echo 'SOURCE_DRI=typo'; } >"$TMP/typo.conf"
chmod 600 "$TMP/typo.conf"
check_exit "unknown setting in the settings file is rejected" 3 \
    env SECUREAID_CONF="$TMP/typo.conf" "$BACKUP"

write_conf "$TMP/inject.conf" "\$(touch $TMP/pwned)" "$TMP/backups"
env SECUREAID_CONF="$TMP/inject.conf" "$BACKUP" >>"$OUT" 2>&1
check "settings file is never executed as code" test ! -e "$TMP/pwned"

write_conf "$TMP/inside.conf" "$TMP/sample-data" "$TMP/sample-data/backups"
check_exit "backup folder inside the source folder is rejected" 3 \
    env SECUREAID_CONF="$TMP/inside.conf" "$BACKUP"

if [[ $EUID -ne 0 ]]; then
    mkdir -p "$TMP/readonly"
    chmod 500 "$TMP/readonly"
    write_conf "$TMP/ro.conf" "$TMP/sample-data" "$TMP/readonly"
    check_exit "backup fails clearly when the backup folder is not writable" 3 \
        env SECUREAID_CONF="$TMP/ro.conf" "$BACKUP"
    chmod 700 "$TMP/readonly"
else
    printf '  SKIP  read-only folder test (running as root)\n'
fi

# -------------------------------------------------------------------------------
section "Tamper and damage detection"
"$BACKUP" >>"$OUT" 2>&1
DAMAGED=$(newest_backup)
flip_byte "$DAMAGED"
check_exit "verify.sh detects a single changed byte" 4 "$VERIFY" latest
check_exit "verify.sh --all reports the damaged backup" 4 "$VERIFY" --all
BEFORE=$(find "$TMP/restored" -mindepth 1 -maxdepth 1 | wc -l)
check_exit "restore.sh refuses to restore from a damaged backup" 4 "$RESTORE" latest
check "nothing was restored from the damaged backup" \
    test "$(find "$TMP/restored" -mindepth 1 -maxdepth 1 | wc -l)" = "$BEFORE"
rm -f -- "$DAMAGED" "$DAMAGED.sha256"

NOSUM="$TMP/backups/secureaid_2000-01-01_00-00-00.tar.gz"
cp "$FIRST" "$NOSUM"
check_exit "a backup without a checksum file fails verification" 4 "$VERIFY" "$NOSUM"
rm -f -- "$NOSUM"

# -------------------------------------------------------------------------------
section "Unsafe backup files are refused"
mkdir -p "$TMP/evil/inner"
echo "not allowed" >"$TMP/evil/escape.txt"
: >"$TMP/evil/inner/MANIFEST.sha256"
EVIL="$TMP/backups/secureaid_1999-01-01_00-00-00.tar.gz"
(cd "$TMP/evil/inner" && tar -czPf "$EVIL" ../escape.txt MANIFEST.sha256)
(cd "$TMP/backups" && sha256sum "$(basename "$EVIL")" >"$EVIL.sha256")
check_exit "archive with '../' paths is refused" 4 "$RESTORE" "$(basename "$EVIL")"
check "no file was written outside the restore folder" test ! -e "$TMP/escape.txt"

ln -s /etc/passwd "$TMP/evil/inner/link"
(cd "$TMP/evil/inner" && tar -czf "$EVIL" link MANIFEST.sha256)
(cd "$TMP/backups" && sha256sum "$(basename "$EVIL")" >"$EVIL.sha256")
check_exit "archive containing a symbolic link is refused" 4 "$RESTORE" "$(basename "$EVIL")"
rm -f -- "$EVIL" "$EVIL.sha256"

# -------------------------------------------------------------------------------
section "In-place recovery"
echo "F999,Region Z,ACCIDENTAL EDIT,0,0" >>"$TMP/sample-data/farmers.csv"
check_exit "--in-place without --yes refuses when it cannot ask" 2 \
    "$RESTORE" --in-place "$FIRST_NAME" </dev/null
check "file is unchanged after the refusal" grep -q 'ACCIDENTAL EDIT' "$TMP/sample-data/farmers.csv"
COUNT_BEFORE=$(count_backups)
check "--in-place --yes restores the file" "$RESTORE" --in-place --yes "$FIRST_NAME"
check "farmers.csv is back to its original content" cmp -s "$TMP/sample-data/farmers.csv" "$ORIGINAL"
check "a safety backup of the edited file was made first" \
    bash -c 'tar -xzOf "$1" sample-data/farmers.csv | grep -q "ACCIDENTAL EDIT"' _ "$(newest_backup)"
check "safety backup increased the backup count" test "$(count_backups)" -gt "$COUNT_BEFORE"

rm -rf -- "$TMP/sample-data"
check "whole folder can be recovered after it was deleted" \
    "$RESTORE" --in-place --yes "$FIRST_NAME"
check "recovered farmers.csv matches the original" cmp -s "$TMP/sample-data/farmers.csv" "$ORIGINAL"

# -------------------------------------------------------------------------------
section "Retention (KEEP_BACKUPS=3)"
for _ in 1 2 3 4; do "$BACKUP" >>"$OUT" 2>&1; done
check "only the newest 3 backups are kept" test "$(count_backups)" = 3
check "every kept backup has its checksum file" \
    test "$(ls -1 "$TMP/backups"/*.sha256 | wc -l)" = 3
check "all kept backups still verify" "$VERIFY" --all

# -------------------------------------------------------------------------------
printf '\nResult: %d passed, %d failed\n' "$PASS" "$FAIL"
if (( FAIL > 0 )); then
    printf '\nScript messages from the test run:\n'
    cat "$OUT"
    exit 1
fi
