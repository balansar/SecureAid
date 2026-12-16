# SecureAid ShellCheck Baseline (before remediation)

This is the static-analysis baseline taken **before** any remediation. After
remediation, run the same commands again and compare the results with this file
(see section 7).

Related document: [`SECURITY_REVIEW.md`](SECURITY_REVIEW.md). Issue IDs such as C-6
or P-2 refer to that review.

## 1. Environment

| Item | Value |
|---|---|
| Date | 2026-12-16 |
| ShellCheck | 0.9.0 (Ubuntu package `shellcheck` 0.9.0-1, amd64) |
| OS | Ubuntu 24.04.5 LTS (GitHub Codespace) |
| Bash | GNU bash 5.2.21(1)-release |
| Git HEAD | `eeb0ec2` (the scanned scripts are **not yet tracked by Git**, so the file hashes below identify the exact versions) |
| `.shellcheckrc` | none |

### Files scanned (SHA-256)

```
03fd4de4d0859c6a9368598d4b10d04194b6afd942f9d2eebd0c1f16c551d51f  scripts/backup.sh
20ba1f38b0b17cee0e5e421bfcefc839253698d7f8843a6f703c9416958101b0  scripts/common.sh
e87c5f0480ba9d40a029b2c799d42c685ffc8119125926e1a2c77f477a3bee2d  scripts/restore.sh
21d86f0ff785622e167d6c8748deed9e506d1c54bca1be4bdf61222c459d62e5  scripts/verify.sh
aae1e30366e661f64c94f502bfd975ecb93158a6076488da9a6f3ced1d79c3b1  tests/run-tests.sh
```

## 2. Commands used

All of these commands are read-only. ShellCheck only analyses the scripts; it does
not run them. No backup, verify or restore script was run, and the test suite was
not run.

```bash
# Installation (the only change made to the system)
sudo apt-get update -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq shellcheck
shellcheck --version

# Scan 1: default checks (this is the baseline to compare against)
shellcheck -x -f gcc scripts/*.sh tests/run-tests.sh

# Scan 2: all optional checks (extra detail)
shellcheck -x -o all -f gcc scripts/*.sh tests/run-tests.sh

# Record the exact files scanned
sha256sum scripts/*.sh tests/run-tests.sh
```

`-x` lets ShellCheck follow the `source …/common.sh` line. The existing
`# shellcheck source=scripts/common.sh` comment resolves it correctly, so no
SC1091 ("not following") message appears.

## 3. Results summary

| Scan | Total | error | warning | info | style |
|---|---|---|---|---|---|
| Default (`shellcheck -x`) | **13** (exit code 1) | 0 | 5 | 8 | 0 |
| Optional (`-o all`) | 523 lines in total. 479 are SC2250 (brace style); 44 are other findings, and 13 of those are the default findings above | 0 | 5 | 518 | 0 |

**No error-level findings.** Most findings are false positives or style notes,
which is expected for scripts that already use `set -Eeuo pipefail`, quoting and
`--`. The findings with real security or reliability value are the
**SC2312 fail-open patterns** in section 5.1. They support issues in
`SECURITY_REVIEW.md` and add one new item, **SC-N1**.

### How severity is assessed here

ShellCheck's own severity (error, warning, info, style) describes code quality. The
**security severity** column is my assessment for SecureAid:

| Security severity | Meaning |
|---|---|
| **Medium** | Can make a safety check fail open (silently pass) under realistic failure conditions |
| **Low** | A reliability or robustness weakness with limited impact |
| **None** | A false positive, or style only |

## 4. Default scan findings (13)

| # | File:line | Code | ShellCheck severity | Verdict | Security severity |
|---|---|---|---|---|---|
| D1 | `scripts/backup.sh:104` | SC2034 | warning | True positive (loop variable `attempt` is never used) | None |
| D2 | `scripts/common.sh:19` | SC2034 | warning | False positive: `EXIT_ERROR` is used in `backup.sh:111` and `restore.sh:210,218` | None |
| D3 | `scripts/common.sh:26` | SC2034 | warning | False positive: `SECUREAID_SCRIPTS` is used in `restore.sh:217` | None |
| D4 | `scripts/common.sh:31` | SC2034 | warning | False positive: `BACKUP_PREFIX` is used in `backup.sh:106` | None |
| D5 | `scripts/common.sh:197` | SC2206 | warning | Intended: the unquoted `$BACKUP_GLOB` must be expanded as a pattern | Low |
| D6 | `tests/run-tests.sh:55` | SC2012 | info | True positive: reads `ls` output | Low |
| D7 | `tests/run-tests.sh:56` | SC2012 | info | True positive: reads `ls` output | Low |
| D8 | `tests/run-tests.sh:62` | SC2059 | info | True positive, but `$new` can only be `00` or `ff` | None |
| D9 | `tests/run-tests.sh:82` | SC2016 | info | False positive: intended `bash -c '…' _ args` pattern | None |
| D10 | `tests/run-tests.sh:113` | SC2016 | info | False positive (same pattern) | None |
| D11 | `tests/run-tests.sh:115` | SC2016 | info | False positive (same pattern) | None |
| D12 | `tests/run-tests.sh:197` | SC2016 | info | False positive (same pattern) | None |
| D13 | `tests/run-tests.sh:210` | SC2012 | info | True positive: reads `ls` output | Low |

### Details and recommended fixes

**D1: unused loop variable** (`scripts/backup.sh:104`)
- **Impact:** None.
- **Recommended fix:** Rename `attempt` to `_`, or use the attempt number in the
  log message.

**D2–D4: variables reported as unused in `common.sh`** (`scripts/common.sh:19`, `26`, `31`)
- **Impact:** None. ShellCheck checks `common.sh` on its own, so it cannot see the
  scripts that source it and use these variables. Deleting them because of this
  warning would break `backup.sh` and `restore.sh`.
- **Recommended fix:** Add `# shellcheck disable=SC2034  # used by scripts that source this file`
  above each variable, or once at the top of the file. Do **not** delete the
  variables.

**D5: unquoted pattern in an array** (`scripts/common.sh:197`)
- **Code:** `files=("$BACKUP_DIR"/$BACKUP_GLOB)`
- **Impact:** Low. `BACKUP_GLOB` is a `readonly` constant with no spaces, and the
  results are also checked against `BACKUP_REGEX` (lines 199-203). The risk is
  limited to a future edit making `BACKUP_GLOB` contain spaces, which would change
  which files can be listed and **deleted by retention**.
- **Recommended fix:** Write the pattern directly
  (`"$BACKUP_DIR"/secureaid_????-??-??_??-??-??.tar.gz`), or keep the code and add a
  `disable=SC2206` comment explaining why. Keep the regex check.

**D6, D7, D13: reading `ls` output** (`tests/run-tests.sh:55`, `56`, `210`)
- **Impact:** Low (test reliability).
  - If `TMPDIR` contains a newline, the output is split wrongly.
  - The helpers depend on the order in which `ls` sorts names (see P-2).
  - `ls` errors are hidden (`2>/dev/null`), so a missing folder looks like
    "0 backups".
  - These are the helpers behind the retention false positive **C-6** and the
    ordering assumption at line 197.
- **Recommended fix:**
  - Replace them with the `make_backup` helper (which uses the path `backup.sh`
    prints) and a glob-based count:
    `shopt -s nullglob; local a=("$TMP/backups"/secureaid_*.tar.gz); echo "${#a[@]}"`.
  - For checksum files, count `.sha256` files that match a kept backup.

**D8: variable in a `printf` format string** (`tests/run-tests.sh:62`)
- **Impact:** None. `$new` can only be `00` or `ff`.
- **Recommended fix:** `printf '%b' "\\x$new"` (a clean pattern), as part of the
  `flip_byte` hardening in P-6.

**D9–D12: single quotes around `$1` and `$2`** (`tests/run-tests.sh:82`, `113`, `115`, `197`)
- **Impact:** None. The single quotes are **intended and safer**: they pass paths as
  arguments instead of building them into the command text, which prevents
  injection.
- **Recommended fix:** Add `# shellcheck disable=SC2016  # arguments passed as $1/$2 on purpose`.
  Don't switch to double quotes.

## 5. Optional scan (`-o all`): findings that matter for security

### 5.1 SC2312: a failure hidden inside command substitution (fail-open risk)

SC2312 flags cases where a command fails inside `$(…)` or `< <(…)` but the failure
is ignored, because the outer command only sees empty output. Whether that is
dangerous depends on what empty output means at each place:

- **Fail-safe:** empty output makes the surrounding check fail.
- **Fail-open:** empty output makes the surrounding check pass, or skips a
  protection.

| File:line | Code fragment | When the inner command fails… | Verdict | Security severity |
|---|---|---|---|---|
| `scripts/restore.sh:75` | `check_archive_safety`: `done < <(tar -tzf …)` | No entries are checked, so the **path check passes** | Fail-open | **Medium** |
| `scripts/restore.sh:83` | `check_archive_safety`: `done < <(tar -tvzf …)` | No entries are checked, so the **link check passes** | Fail-open | **Medium** |
| `scripts/restore.sh:215` | `-n $(find "$SOURCE_DIR" -type f -print -quit)` | Treated as "empty", so the **safety backup is skipped** before files are overwritten | Fail-open | **Medium** (new: SC-N1) |
| `scripts/restore.sh:196` | `-n $(find "$STAGING" … ! -name "$src_name" …)` | The "backup belongs to SOURCE_DIR" check passes | Fail-open, but the folder was just created by the script | Low |
| `scripts/restore.sh:134` | `in_archive` built from `tar -tzf` | The list is empty, so requested files are rejected | Fail-safe | None |
| `scripts/restore.sh:65` | `show_contents` | The listing is empty (display only) | Fail-safe | None |
| `scripts/restore.sh:229` | `< <(cd "$STAGING" && find …)` | Nothing is copied; the check at line 231 catches it | Fail-safe | None |
| `scripts/restore.sh:46`, `backup.sh:46`, `verify.sh:40` | `mapfile < <(list_backups)` | The backup list is empty | Mostly fail-safe; for retention, nothing is deleted | Low |
| `scripts/backup.sh:84` | `-z $(find "$SOURCE_DIR" …)` | Treated as "empty", so the backup is refused | Fail-safe | None |
| `tests/run-tests.sh:86-89`, `91`, `162`, `197-198`, `208`, `210` | `test "$(stat …)" = 600`, counts, `tar -xzOf` | Mostly fail-safe (the test fails), but contributes to **C-6** and **C-7** | Mostly fail-safe | Low |

**`restore.sh:75` and `83` (fail-open archive safety checks):**
- **Mitigation already in place:** `verify_backup` already checked the archive with
  `tar -tzf` (`common.sh:256`) and with the SHA-256 checksum just before these
  checks (`restore.sh:125`), so in practice `tar` failing here is unlikely.
- **Why fix it anyway:** a safety check should fail closed. A `tar` failure at this
  point (out of memory, a file replaced between the two reads, a `tar` version
  difference) would silently skip the `../`, absolute-path and symlink checks.
- **Recommended fix:**
  - Save the listing first: `listing=$(tar -tvzf "$BACKUP_FILE") || die "$EXIT_INTEGRITY" "Cannot list backup contents"`.
  - Then loop over `<<<"$listing"`.
  - Also die if the listing is empty.
- **How to validate:** Add a fake `tar` on `PATH` that succeeds for `-tzf` inside
  `verify_backup` but fails for `-tvzf`. `restore.sh` must exit 4 and extract
  nothing. This is a mutation test, run in a disposable copy only.

**SC-N1, `restore.sh:215` (new issue, potential, Medium): the safety backup is skipped when `find` fails**
- **Problem:**
  - If `SOURCE_DIR` exists but cannot be fully listed (for example, a folder with
    write and execute permission but no read permission), `find` fails and prints
    nothing.
  - `restore.sh` then logs "missing or empty" and **overwrites files without taking
    a safety backup**.
- **Recommended fix:**
  - Run `find` on its own and check its exit code.
  - If it fails, die with "Cannot read SOURCE_DIR; refusing in-place restore without
    a safety backup".
  - Only skip the safety backup when `SOURCE_DIR` truly does not exist, or `find`
    succeeded and found no files.
- **How to validate:** In a disposable copy, use a fictional `SOURCE_DIR` with mode
  `300` (not run as root). The in-place restore must exit non-zero, and the files
  must be unchanged.

### 5.2 SC2310: `set -e` is switched off inside functions called from conditions

These appear at `backup.sh:147`, `restore.sh:125`, `verify.sh:43` (×2) and
`verify.sh:55`. All five are calls to `verify_backup` inside `if` or `||`. Bash
switches off `set -e` inside a function called this way.
- **Verdict:** By design and documented (`common.sh:225-226`). Every step in
  `verify_backup` checks its own result and returns `EXIT_INTEGRITY`.
- **Security severity:** Low (a maintenance risk). A future step added to
  `verify_backup` without its own check would silently continue.
- **Recommended fix:** Add a comment inside `verify_backup` saying that every new
  step must check its own result. Optionally add `# shellcheck disable=SC2310` at
  the call sites, with that reason.

### 5.3 SC2249: `case` without a default branch

These appear at `backup.sh:88` and `verify.sh:27`.
- **Verdict:** Intended. Both `case` statements only test for one specific match.
- **Security severity:** None.
- **Recommended fix:** Optionally add `*) ;;` for clarity.

### 5.4 SC2250: braces around variable names (479 notes)

Examples: `$TMP` instead of `${TMP}`. Purely style, with no security impact. There is
**no plan to change these.** Rewriting 479 lines would bury the real fixes in noise.

## 6. Recommended actions (nothing has been applied)

| Priority | Action | Files | Links to |
|---|---|---|---|
| 1 | Make the archive safety checks fail closed | `scripts/restore.sh:69-84` | §5.1, `SECURITY_REVIEW.md` C-5 |
| 2 | SC-N1: refuse in-place restore when `SOURCE_DIR` can't be listed | `scripts/restore.sh:215-221` | §5.1, C-8 |
| 3 | Replace `ls`-based test helpers with `make_backup` and glob counts | `tests/run-tests.sh:55-56`, `210` | D6, D7, D13, C-6, P-2 |
| 4 | Explain intended exceptions with `disable` comments (SC2034 in `common.sh`, SC2016, SC2206) | `scripts/common.sh`, `tests/run-tests.sh` | D2–D5, D9–D12 |
| 5 | Small cleanups (`_` loop variable, `printf '%b'`) | `scripts/backup.sh:104`, `tests/run-tests.sh:62` | D1, D8 |

SC-N1 and the fail-open archive checks will be added to `SECURITY_REVIEW.md` when
remediation is approved. They are not yet listed there.

## 7. Post-remediation comparison criteria

Run the commands in section 2 again after remediation, and record the new file
hashes. Remediation is acceptable when:

1. **Default scan:** 0 errors and 0 warnings. Every remaining info finding has a
   `disable` comment that explains why.
2. **No new findings:** no new codes or lines appear compared with section 4,
   except for code that was intentionally added.
3. **SC2312:** no SC2312 remains at `restore.sh:75`, `83` or `215`, or at their new
   line numbers, and no SC2312 appears in any new safety check.
4. **`disable` comments:** each one is on a single line and states its reason; there
   is no file-wide `disable=all`.
5. **SC2250:** the count does not have to fall (style only), but it should not rise
   much.
6. **Hashes:** the new SHA-256 hashes differ only for the files that were meant to
   change.

## 8. Constraints for this baseline

- The only change to the system was installing the `shellcheck` package with apt
  (approved).
- No project files were changed. This document is the only file added.
- No backup, verify or restore scripts were run, and the test suite was not run.
- Nothing was committed or pushed. Only fictional sample data exists in the
  repository.
