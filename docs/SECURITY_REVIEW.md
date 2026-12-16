# SecureAid Security Review and Remediation Plan

| | |
|---|---|
| **Date** | 2026-12-16 |
| **Scope** | `tests/run-tests.sh`, `scripts/common.sh`, `scripts/backup.sh`, `scripts/verify.sh`, `scripts/restore.sh`, `secureaid.conf` |
| **Method** | Manual review, then a line-by-line static review of the code (no code was executed) |
| **Data** | Only fictional sample data (`sample-data/farmers.csv`, fictional farmers and regions) is used or referenced |
| **Status** | **Proposal only. No fixes have been made yet.** Remediation waits for explicit approval. |

Line numbers refer to the working tree on the review date, before any remediation.

---

## 1. Summary

SecureAid backs up, verifies and restores records for humanitarian field work. The
scripts already have good protections. The main weaknesses are in the **automated
test suite**:

- It does not check whether its own setup steps worked.
- It deletes folders whose paths it has not checked.
- Some tests can report **PASS even when the protection they test is broken**.

The review also found one data-loss risk in the restore workflow (C-8) and several
path-validation gaps in the scripts.

| Category | Count |
|---|---|
| Confirmed issues | 10 (6 High, 3 Medium, 1 Low) |
| Potential issues | 8 (1 High, 4 Medium, 3 Low) |

### How issues are classified

- **Confirmed issue**: reading the code shows a definite code path that leads to the
  problem; no unusual conditions are needed. Confirmed issues were found by reading
  the code, not by running it. Each one will also be shown by a failing test or a
  mutation test before it is fixed (see section 7).
- **Potential issue**: the problem only happens under certain conditions, for example
  a particular environment, clock behaviour, privileges, or an attacker with write
  access. These are defence-in-depth improvements.

### Severity

- **High**: could delete or damage data, or a test can falsely report PASS for a
  security protection.
- **Medium**: a reliability gap with a realistic trigger, or results that are
  misleading.
- **Low**: hardening or clarity.

---

## 2. Original manual findings, and what the review concluded

| # | Manual finding | Conclusion | Mapped to |
|---|---|---|---|
| M1 | Unchecked temporary folder creation | **Confirmed** | C-1, P-1 |
| M2 | Recursive deletion | **Confirmed** | C-1, C-10 |
| M3 | Unchecked test setup commands | **Confirmed** | C-2, C-7 |
| M4 | Backup corruption testing | **Confirmed** | C-3, P-6 |
| M5 | Restore exit codes | **Confirmed** | C-4, C-5 |
| M6 | Timestamp collisions | **Partly confirmed.** Collisions are mostly prevented already; ordering by local time is a potential issue | P-2, P-3 |
| M7 | Retention testing | **Confirmed**, plus a related data-loss risk | C-6, C-8 |

The review also found issues that were not in the manual findings: C-5 (a test that
always passes), C-8, C-9, P-4, P-7 and P-8.

---

## 3. Safeguards already in place

These are working protections. The remediation keeps all of them.

| Safeguard | Location |
|---|---|
| The settings file is read as text and never run as code; unknown keys are rejected | `scripts/common.sh:101-130` |
| Private permissions by default (`umask 077`, `make_private`) | `scripts/common.sh:16`, `158-167` |
| Strict shell mode in the scripts (`set -Eeuo pipefail`) and an error trap | `scripts/common.sh:12`, `70-74` |
| A missing config file stops the script (it cannot silently fall back to the real config) | `scripts/common.sh:102` |
| A lock stops two backups running at the same time | `scripts/common.sh:184-190`, `scripts/backup.sh:99` |
| Backups are built in a hidden `.incomplete.*` folder, checked, and only then moved into place | `scripts/backup.sh:115-153` |
| Old backups are removed only after the new one is checked; the new one is never removed | `scripts/backup.sh:44-59`, `160` |
| Empty source folders are refused (often a sign that a drive is not mounted) | `scripts/backup.sh:84-86` |
| Backup names are retried 3 times if taken, then checked once more | `scripts/backup.sh:104-111` |
| Only correctly named backups are listed or deleted | `scripts/common.sh:194-204` |
| Each backup has a SHA-256 checksum plus a per-file manifest | `scripts/common.sh:227-266`, `scripts/backup.sh:132-144` |
| Restores refuse damaged backups, absolute or `../` paths, links and special files | `scripts/restore.sh:69-84`, `125-127` |
| Restored files are checked against the manifest before they are kept | `scripts/restore.sh:162-168` |
| In-place restore asks for confirmation, takes a safety backup, and uses `--remove-destination` | `scripts/restore.sh:200-228` |
| Restore folder names get a `_n` suffix if the name is taken | `scripts/restore.sh:175-181` |
| Test suite: `mktemp -d` creates a unique, private folder; `rm` paths are quoted and use `--` | `tests/run-tests.sh:18-19` |
| Test suite: works on a copy of the sample data, selected through `SECUREAID_CONF` | `tests/run-tests.sh:66-70` |
| `restore.sh` prints a path only on success | `scripts/restore.sh:186` |
| `.gitignore` keeps backups, logs and restored files out of Git | `.gitignore` |

---

## 4. Confirmed issues

### C-1 (High): The temporary folder is not checked, so later paths can point at `/`

- **Files and lines:** `tests/run-tests.sh:11`, `18-20`, `66-69`, `200`
- **Manual findings:** M1, M2
- **Problem:**
  - The test runner uses `set -uo pipefail` without `-e`.
  - If `mktemp` fails (for example `TMPDIR` points to a missing or full disk), `TMP`
    becomes an empty string. `set -u` does not catch this, because the variable is
    set, just empty.
  - Every later path then starts at the filesystem root: `OUT=/test-output.log`,
    `cp -R … /sample-data`, `/test.conf`, and line 200 runs
    `rm -rf -- "/sample-data"`.
- **Existing safeguards:**
  - The EXIT trap would run `rm -rf -- ""`, which deletes nothing.
  - As a normal user, writes to `/` usually fail with "permission denied".
- **Remaining risk:** If the suite runs as root (common in CI containers; lines
  141-150 show root runs are expected), it would create files and delete
  `/sample-data` at the filesystem root.
- **Proposed fix** (`tests/run-tests.sh:18-19`):
  - Stop with exit code 2 ("setup error") if `mktemp` fails.
  - Refuse a symlink, then turn the path into an absolute one with `cd … && pwd -P`.
  - Add a `tmp_is_safe` check. It requires the path to: be absolute and not `/`; be a
    real folder (not a symlink); be owned by the current user; have a name matching
    `secureaid-test.??????`; not be inside the project folder; and not be `$HOME`.
  - Set the cleanup trap only after this check passes.
  - Add `assert_inside_tmp` before line 200 (see C-10).
- **Validation criteria:**
  - With `TMPDIR=/nonexistent`, the suite exits 2, prints no PASS lines, and creates
    nothing outside `TMPDIR`.
  - With `TMPDIR` set to a symlink or to a folder inside the project, the suite exits
    2 before any test runs.

### C-2 (High): Test setup commands are not checked

- **File and lines:** `tests/run-tests.sh:66-70`
- **Manual finding:** M3
- **Problem:** The steps that copy the sample data, save the reference copy and write
  the config are never checked. If any of them fails, every test still runs, against
  missing or incomplete data.
- **Existing safeguard:** If the config is missing, `load_config` stops with exit 3
  (`scripts/common.sh:102`), so the scripts never use the real `secureaid.conf` by
  accident.
- **Remaining risk:** Combined with C-7, a broken setup can produce misleading PASS
  results.
- **Proposed fix:**
  - Wrap lines 66-70 in a `setup_or_die` helper that exits 2 on failure.
  - Add checks before any test runs:
    - the scripts exist and can be run;
    - the required programs are installed (`tar`, `gzip`, `sha256sum`, `flock`,
      GNU `stat`, `realpath`);
    - `sample-data` contains at least one file;
    - the reference copy (`ORIGINAL`) is not empty.
- **Validation criteria:** In a throwaway copy of the repo with `sample-data`
  removed, the suite exits 2 and prints no PASS lines.

### C-3 (Medium): The corruption test can damage and delete the reference backup

- **File and lines:** `tests/run-tests.sh:154-163`, `58-63`
- **Manual finding:** M4
- **Problem:**
  - Line 154 ignores the exit code of `backup.sh`. If that backup fails,
    `newest_backup` returns `FIRST`, the reference backup made at the start.
  - `flip_byte` then corrupts `FIRST`, and line 163 deletes it.
  - The in-place tests (lines 190-203) need `FIRST_NAME`, so they fail with misleading
    messages.
- **Existing safeguards:**
  - `backup.sh` only moves a backup into place after checking it.
  - Restore refuses damaged backups.
  - Failures here make the suite fail rather than falsely pass.
- **Proposed fix:**
  - Add a `make_backup` helper. It requires exit code 0, reads the backup path that
    `backup.sh` prints, and requires that path to be a file inside `$TMP/backups/`.
  - Line 154: use `make_backup`, require `DAMAGED != FIRST`, and stop the section
    otherwise.
- **Validation criteria:** When a shim makes the line-154 backup fail, the section
  stops, `FIRST` and its `.sha256` file still exist and pass `verify.sh`, and the
  reported failure names the backup step.

### C-4 (Medium): Restore exit codes are ignored

- **File and lines:** `tests/run-tests.sh:103-104`, `109-110`
- **Manual finding:** M5
- **Problem:**
  - `DEST=$("$RESTORE" …)` throws away the exit code; the test only checks
    `test -d "$DEST"`.
  - If `DEST` is empty, line 110 compares against `/sample-data/farmers.csv` from the
    filesystem root. A stale file left there (for example by C-1) could make the test
    pass falsely.
- **Existing safeguard:** `restore.sh` prints a path only on success
  (`scripts/restore.sh:186`), so an empty `DEST` usually makes the test fail.
- **Proposed fix:** Save the exit code and require 0. Require `DEST` to start with
  `$TMP/restored/`.
- **Validation criteria:** A modified copy of `restore.sh` that prints a valid-looking
  path and then exits 1 makes the test FAIL.

### C-5 (High): The "no file written outside the restore folder" test always passes

- **File and line:** `tests/run-tests.sh:179`
- **Manual finding:** M5 (related; not in the original list)
- **Problem:**
  - Restores extract into `$TMP/restored/.incomplete.XXXXXX`
    (`scripts/restore.sh:149`).
  - An archive entry `../escape.txt` would therefore land in
    `$TMP/restored/escape.txt`.
  - The test checks `$TMP/escape.txt`, so it passes **whether or not** path-escape
    protection works.
- **Existing safeguard:** `check_archive_safety` (`scripts/restore.sh:69-84`) refuses
  the archive before extracting it, and GNU tar also refuses `..` entries by default.
  The protection itself works; the test does not prove it.
- **Proposed fix:** Replace line 179 with a check that
  `find "$TMP" -name escape.txt ! -path "$TMP/evil/*"` finds nothing.
- **Validation criteria:** In a copy of `restore.sh` with `check_archive_safety`
  disabled and `--absolute-names` added to `tar`, this test FAILs.

### C-6 (High): The retention test can pass when retention never ran

- **File and lines:** `tests/run-tests.sh:207-211`
- **Manual finding:** M7
- **Problem:**
  - Two backups exist before the loop (`FIRST` and the safety backup from line 194).
  - The four `backup.sh` runs at line 207 are not checked. If only **one** of them
    succeeds, there are exactly 3 backups, so "only the newest 3 backups are kept"
    passes without retention having run.
  - The test also does not check **which** backups were kept, or that each `.sha256`
    file has a matching backup.
- **Existing safeguards:** Retention only runs after the new backup is checked, never
  removes the new backup (`scripts/backup.sh:44-59`), and `KEEP_BACKUPS` must be at
  least 1 (`scripts/common.sh:136`).
- **Proposed fix:**
  - Use `make_backup` in the loop and save the four names it returns.
  - Check that the backups kept are **exactly** the last three.
  - Check that the `.sha256` files match the kept backups one to one, with none left
    over.
- **Validation criteria:**
  - A shim that makes 3 of the 4 runs fail makes the test FAIL.
  - A changed `apply_retention` that deletes newest-first makes the test FAIL.

### C-7 (High): Negative tests only check an exit code that many errors share

- **File and lines:** `tests/run-tests.sh` lines 99, 111, 120-121, 125-126,
  130-131, 134-135, 138-139, 145-146, 157-160, 167, 176-178, 181-184, 190-191
- **Manual finding:** M3
- **Problem:** Many different failures produce the same exit code (3, 4 or 2), so a
  test can pass for the wrong reason. For example:
  - **Lines 134-135:** "settings file is never executed as code" passes even if
    `backup.sh` never ran.
  - **Lines 181-184:** the symlink test passes if creating the checksum at line 183
    failed, because that also gives exit 4. It also passes if the `../` archive from
    line 176 is still there.
  - **Lines 145-146:** the read-only folder test passes for any exit-3 error, such as a
    config problem.
- **Proposed fix:**
  - Add a `check_exit_msg DESC CODE PATTERN CMD…` helper that checks the exit code
    **and** an expected message in the output. Examples: `Unsafe path`,
    `link or special file`, `CHECKSUM MISMATCH`, `Checksum file is missing`,
    `Folder to back up not found`, `must not be inside`, `not writable`,
    `Unknown setting`.
  - Check that each test fixture (archive and checksum) was created before it is used.
  - Delete `EVIL` and its checksum before building the second archive.
  - The injection test also checks for exit 3 and that the log contains the literal
    text `$(touch`.
- **Validation criteria:** Breaking each fixture on purpose (empty `.sha256`, missing
  archive, or `backup.sh` not executable) makes the matching test FAIL instead of PASS.

### C-8 (High): A safety backup can delete the backup being restored

- **Files and lines:** `scripts/restore.sh:215-218`, `scripts/backup.sh:44-59`, `160`
- **Manual finding:** M7 (related; not in the original list)
- **Problem:**
  - Before an in-place restore, `restore.sh` runs `backup.sh` to take a safety backup.
  - `backup.sh` then applies retention, which removes the oldest backups.
  - If you restore the oldest backup while already at the `KEEP_BACKUPS` limit, that
    known-good backup is deleted and replaced by a backup of the damaged state. With
    `KEEP_BACKUPS=1`, every other backup is deleted.
- **Existing safeguard:** The restore itself still finishes, because the files are
  already extracted and checked in the staging folder. The backup file is lost,
  though.
- **Proposed fix:** Add a `--no-retention` option to `backup.sh`, and have
  `restore.sh:217` use it for safety backups. Log that retention was skipped, and
  apply it on the next normal backup.
- **Validation criteria:** With `KEEP_BACKUPS=2`, make two backups, then restore the
  older one in place with `--yes`. The older backup still exists and passes
  `verify.sh`.

### C-9 (Medium): Folder overlap checks compare text, not real paths

- **Files and lines:** `scripts/common.sh:78-87`, `141-144`; `scripts/backup.sh:88-91`
- **Problem:**
  - `_abs_path` does not resolve `..` or symlinks, so the check that the backup folder
    is not inside the source folder can be bypassed. Example (fictional config):
    `BACKUP_DIR=sample-data/../sample-data/backups`.
  - The result is backups inside backups, and retention working on files inside the
    data being backed up.
- **Existing safeguard:** A plain `BACKUP_DIR=sample-data/backups` is rejected.
- **Proposed fix:**
  - Resolve all four folder settings with `realpath -m --` in `load_config`.
  - Refuse any overlap between `SOURCE_DIR`, `BACKUP_DIR`, `RESTORE_DIR` and
    `LOG_DIR`, in either direction (see also P-8).
- **Validation criteria:** Configs using `..`, or a symlink inside the source that
  points to the backup folder, exit 3 with a "must not be inside" message.

### C-10 (Low): The test cleanup trusts `TMP` and ignores signals

- **File and lines:** `tests/run-tests.sh:19`, `143-147`, `163`, `168`, `185`, `200`
- **Manual finding:** M2
- **Problem:**
  - The EXIT trap runs `rm -rf` without checking the path again.
  - Interrupt signals (INT, TERM, HUP) are not trapped explicitly.
  - Folders made read-only by a test (line 143) could block cleanup if a later change
    puts files in them.
  - The evidence is deleted when tests fail.
- **Proposed fix:**
  - Add a `safe_cleanup` function: run `tmp_is_safe` again, then `chmod -R u+rwx`,
    then `rm -rf`.
  - Trap EXIT, INT, TERM and HUP (exit 130 or 143 on signals).
  - Add `assert_inside_tmp PATH` (uses `realpath -m` and requires the `$TMP/` prefix)
    before every `rm` in the test file.
  - Add an optional `SECUREAID_KEEP_TMP=1` setting that keeps the folder for
    investigation.
- **Validation criteria:**
  - When `tmp_is_safe` is forced to fail, `rm` is never called.
  - An interrupted run in a throwaway copy leaves no `secureaid-test.*` folder.
  - With `KEEP_TMP=1`, the folder is kept and its path is printed.

---

## 5. Potential issues

### P-1 (Medium): A relative `TMPDIR` makes the test and the scripts disagree

- **Files and lines:** `tests/run-tests.sh:18`, `scripts/common.sh:78-87`
- **Condition:** `TMPDIR` is set to a relative path.
- **Risk:** The test resolves `TMP` from the current directory, but the scripts
  resolve it from the project folder. The test could then check different folders
  from the ones the scripts change.
- **Proposed fix:** Turning the path into an absolute one in C-1 covers this.
- **Validation criteria:** With `TMPDIR=relative/dir`, the suite either runs entirely
  under one absolute path or exits 2.

### P-2 (Medium): Ordering by local time can choose the wrong "latest" backup

- **Files and lines:** `scripts/backup.sh:105`, `scripts/common.sh:194-211`,
  `tests/run-tests.sh:55-56`, `197`
- **Manual finding:** M6
- **Condition:** The clock goes back, for example at the end of daylight saving time,
  or after an NTP correction or a device with the wrong clock.
- **Risk:** A new backup gets a name that sorts as older. `latest` then restores an
  older backup, and retention may delete the backup that is actually newest.
- **Existing safeguards:** The lock and the name retries prevent same-second
  collisions.
- **Proposed fix:**
  - Name backups in UTC (`date -u`). The name format stays the same; document the
    one-time time shift.
  - In the tests, use the path `backup.sh` prints instead of sorting with `ls`.
  - Add a fake `date` command on `PATH` for timing tests, instead of relying on real
    `sleep 1` calls.
- **Validation criteria:**
  - With the fake `date` returning the same second three times, `backup.sh` exits 1
    with "already exists".
  - With the fake clock going backwards, the test documents and checks the chosen
    behaviour.

### P-3 (Low): A final name can be taken between the check and the move

- **Files and lines:** `scripts/backup.sh:107-111`, `152-153`;
  `scripts/restore.sh:178-182`
- **Manual finding:** M6
- **Condition:** Another process outside SecureAid's lock creates the target name
  between the check and the `mv`.
- **Risk:** `mv` overwrites an existing backup, or moves the staging folder *inside*
  an existing folder.
- **Proposed fix:** Use `mv -T -n` (`--no-target-directory --no-clobber`), then check
  that the source is gone and the target is correct.
- **Validation criteria:** If the target name already exists as a folder, the script
  exits non-zero with a clear message, and nothing ends up nested inside that folder.

### P-4 (Medium): In-place restore writes through symlinked subfolders

- **File and lines:** `scripts/restore.sh:191-229`
- **Condition:** A subfolder of `SOURCE_DIR`, or `SOURCE_DIR` itself, has been
  replaced by a symlink (by mistake or by someone with write access).
- **Risk:** `mkdir -p` and `cp` write files to wherever the symlink points.
  `--remove-destination` only protects the last part of the path.
- **Proposed fix:** Before copying, refuse with exit 4 if `SOURCE_DIR` or any parent
  folder of a target file is a symlink.
- **Validation criteria:** With fictional `$TMP/sample-data/sub` pointing to
  `$TMP/outside`, the in-place restore exits 4 and `$TMP/outside` is unchanged.

### P-5 (Low): Work-folder creation in the scripts fails with a vague message

- **Files and lines:** `scripts/backup.sh:15-20`, `118`; `scripts/restore.sh:18-22`,
  `149`
- **Condition:** `mktemp` fails inside a folder that is otherwise writable (for example
  a full disk or a quota limit).
- **Risk:** The user sees the generic "Unexpected problem" message (exit 1) instead of
  a clear cause. The cleanup also runs `rm -rf` on whatever the variable contains.
- **Proposed fix:**
  - `WORK_DIR=$(mktemp …) || die "$EXIT_PRECONDITION" "Cannot create work folder in …"`,
    and the same for `STAGING`.
  - In cleanup, only delete when the path matches `"$BACKUP_DIR"/.incomplete.*` (or
    the `RESTORE_DIR` equivalent) and is not a symlink.
- **Validation criteria:** With a fake `mktemp` that always fails, the scripts exit 3
  with the clear message and nothing is deleted.

### P-6 (Low): Test fixtures are not self-contained

- **File and lines:** `tests/run-tests.sh:58-63`, `181`
- **Condition:** A regression in the archive safety checks, or a backup smaller than
  100 bytes.
- **Risk:**
  - The symlink fixture points at the real `/etc/passwd`. It is only read, never
    written, but the test should not reference real system files.
  - `flip_byte` does not check the file size or that the byte actually changed.
- **Proposed fix:**
  - Point the symlink at a fictional `$TMP/outside-target.txt`.
  - Make `flip_byte` check that the file size is greater than the offset, and re-read
    the byte to confirm it changed.
- **Validation criteria:** The fixture contains no path outside `$TMP`, and
  `flip_byte` returns non-zero when given a file that is too short.

### P-7 (High): Nothing proves the original sample data was left untouched

- **File and lines:** `tests/run-tests.sh:189`, `194`, `200-202`
- **Condition:** Any future mistake in `TMP`, in `SECUREAID_CONF` handling, or in
  `write_conf`.
- **Risk:** The destructive steps (appending edits, in-place restore, `rm -rf` of
  `sample-data`) are only safe if they act on the copy. No test checks this.
- **Proposed fix:**
  - At the start, record a SHA-256 fingerprint of `$ROOT/sample-data` (sorted file
    list plus per-file hashes). Also record a listing of `$ROOT/backups`,
    `$ROOT/logs` and `$ROOT/restored` (names, sizes, modification times).
  - Compare both again on exit. Any difference marks the whole run FAILED with a clear
    message.
  - Use `assert_inside_tmp` before every destructive step, and check that the
    in-place restore's log names `$TMP/sample-data` as its target.
- **Validation criteria:** In a **throwaway clone only**, deliberately point the test
  config at the clone's own `sample-data`. The guard stops the run before anything is
  changed, and the fingerprint check reports FAIL.

### P-8 (Medium): Dangerous folder settings are not refused

- **Files and lines:** `scripts/common.sh:132-144`, `scripts/restore.sh:191-193`
- **Condition:** A wrong setting, such as `SOURCE_DIR=/`, `$HOME` or the project
  folder, or `RESTORE_DIR`/`LOG_DIR` inside `SOURCE_DIR`.
- **Risk:**
  - In-place restore and backups act on far more than intended.
  - Staging folders or logs end up inside safety backups.
- **Proposed fix:** As part of C-9, refuse `/`, `$HOME`, the project folder and
  `scripts/` as `SOURCE_DIR`, and refuse any overlap between the four folders.
- **Validation criteria:** Each of these settings exits 3 with its own message.

---

## 6. Remediation plan (priority order)

Fail-safe behaviour and protection of the original data come first.

| Step | Items | Files |
|---|---|---|
| 0 | Commit the current state as a baseline so each fix is a reviewable diff (needs your approval) | none |
| 1 | C-1, P-1, C-10: safe temp folder, checked cleanup, `assert_inside_tmp` | `tests/run-tests.sh` |
| 2 | C-2: setup checks and the exit-2 setup error | `tests/run-tests.sh` |
| 3 | P-7: fingerprint check and path guards for the original data | `tests/run-tests.sh` |
| 4 | C-5, C-7, C-4: remove false passes | `tests/run-tests.sh` |
| 5 | C-3, C-6, P-6: `make_backup`, retention by name, self-contained fixtures | `tests/run-tests.sh` |
| 6 | C-8: `--no-retention` for safety backups | `scripts/backup.sh`, `scripts/restore.sh`, `docs/USAGE.md` |
| 7 | C-9, P-8: resolved paths and overlap checks | `scripts/common.sh`, `scripts/backup.sh` |
| 8 | P-2, P-3, P-4, P-5: UTC names, `mv -T -n`, symlinked-folder guard, clear `mktemp` errors | `scripts/*.sh`, `docs/USAGE.md` |

---

## 7. Validation approach

1. **Static analysis:** `shellcheck` on all scripts, with no new warnings.
2. **Isolation:** all test runs happen in a disposable copy of the repo under `/tmp`,
   never in the working repo.
3. **Mutation tests:** for each confirmed issue, apply the deliberate breakage
   described under "Validation criteria" to a temporary copy, and confirm the suite
   reports **FAIL**. A test that still passes under its mutation is not accepted.
4. **Regression:** the unmodified suite reports 0 failures, and the sample-data
   fingerprint is identical before and after the run.
5. **Exit codes:** 0 means all passed, 1 means a test failed, 2 means a setup error.
   These are documented at the top of `tests/run-tests.sh`.

---

## 8. Constraints for this review

- Only fictional sample data is used. No real beneficiary or farmer records are
  referenced.
- At this stage, no existing files were changed, no tests or destructive commands were
  run, and nothing was committed or pushed.
- Remediation will start only after explicit approval of specific items.
