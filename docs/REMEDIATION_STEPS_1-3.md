# SecureAid Remediation Record: Steps 1–3

| | |
|---|---|
| **Date** | 2026-12-16 |
| **Branch** | `security-remediation`, on top of the baseline commit `0949b4c` (not yet committed) |
| **Approved scope** | Steps 1–3 of [`SECURITY_REVIEW.md`](SECURITY_REVIEW.md) §6: safe temporary folder (C-1, P-1, C-10), setup checks (C-2), protection of the original sample data (P-7) |
| **File changed** | `tests/run-tests.sh` only (243 lines added, 16 removed). `scripts/*.sh` are unchanged. |
| **Checks run** | `bash -n` and ShellCheck on 2026-12-16. Functional validation V0–V10 was run on 2026-12-18: **all 12 checks PASS** (see [`VALIDATION_RESULTS.md`](VALIDATION_RESULTS.md)). |

Line numbers labelled "original" refer to the baseline commit. All other line numbers
refer to the revised `tests/run-tests.sh`.

---

## Step 1: Safe temporary folder handling (C-1, P-1, C-10)

### 1.1 Check the temporary base folder before using it

- **Original weakness** (original line 18): `"${TMPDIR:-/tmp}"` was used exactly as
  given.
- **Associated risk:**
  - A **relative** `TMPDIR` gave the test runner and the scripts different folders.
    The test resolves a relative path from the current folder, but `common.sh`
    resolves it from the project folder.
  - A `TMPDIR` **inside the project** would create test folders among the real files.
- **Original code:**
  ```bash
  TMP=$(mktemp -d "${TMPDIR:-/tmp}/secureaid-test.XXXXXX")
  ```
- **Revised code** (lines 133-144):
  ```bash
  TMP=""
  TMP_BASE=$(realpath -e -- "${TMPDIR:-/tmp}" 2>/dev/null) ||
      setup_error "Temporary base folder does not exist: ${TMPDIR:-/tmp} (check TMPDIR)."
  [[ -d $TMP_BASE && -w $TMP_BASE && $TMP_BASE != / ]] ||
      setup_error "Temporary base folder must be a writable folder other than /: $TMP_BASE"
  case "$TMP_BASE/" in
      "$ROOT/"*) setup_error "TMPDIR must not be inside the SecureAid project folder: $TMP_BASE" ;;
      *) ;;   # outside the project: allowed
  esac
  ```
- **Why it is safer:**
  - The base folder becomes one absolute path with symlinks resolved, so the test
    runner and the scripts always agree on where they are working.
  - Unsafe locations are refused **before anything is created**.
- **Principles:** input validation; canonicalisation before checking a path; fail
  early.

### 1.2 Check that the temporary folder was created, and that it is the right one

- **Original weakness** (original lines 11, 18): `mktemp` failure was ignored (no
  `set -e`), so `TMP` could be an empty string.
- **Associated risk:** Every later path would start at the filesystem root:
  `/test-output.log`, `/sample-data`, `/test.conf`, and original line 200 would run
  `rm -rf -- "/sample-data"`. That is serious when the suite runs as root, as it
  often does in CI containers.
- **Original code:**
  ```bash
  TMP=$(mktemp -d "${TMPDIR:-/tmp}/secureaid-test.XXXXXX")
  trap 'rm -rf -- "$TMP"' EXIT
  OUT="$TMP/test-output.log"
  ```
- **Revised code** (lines 148-159 and 215-224):
  ```bash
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
  …
  TMP=$(mktemp -d -- "$TMP_BASE/secureaid-test.XXXXXX") ||
      { TMP=""; setup_error "Cannot create a temporary folder in $TMP_BASE (disk full or no permission?)."; }
  trap cleanup EXIT
  …
  tmp_is_safe || setup_error "The new temporary folder failed its safety check: $TMP"

  OUT="$TMP/test-output.log"
  : >"$OUT" || setup_error "Cannot write the test log: $OUT"
  ```
- **Why it is safer:**
  - The run stops (exit 2) instead of continuing with an empty or unexpected path.
  - The folder must match exactly what this run created: the right name pattern, in
    the expected base folder, owned by the current user, not a symlink.
  - The check also refuses a folder that **contains** the project, so deleting it
    could never delete the project.
  - `--` stops a `TMPDIR` starting with `-` from being read as an option.
- **Principles:** fail-safe defaults; secure failure; complete mediation (every use of
  the path depends on the check).

### 1.3 Check the folder again before deleting it, and handle interruptions

- **Original weakness** (original line 19): the EXIT trap deleted whatever `TMP`
  contained, without checking it. Interrupt signals were not handled explicitly.
  Read-only test folders could block cleanup. Failed runs lost their evidence.
- **Associated risk:** A wrong or empty `TMP` would be deleted with `rm -rf`. A
  Ctrl-C or `kill` could leave fictional test data behind.
- **Original code:**
  ```bash
  trap 'rm -rf -- "$TMP"' EXIT
  ```
- **Revised code** (lines 194-220):
  ```bash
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
          chmod -R u+rwx -- "$TMP" 2>/dev/null
          rm -rf -- "$TMP"
      elif [[ -n $TMP ]]; then
          printf 'WARNING: %s failed the safety check, so it was NOT deleted. Please inspect it.\n' "$TMP" >&2
      fi
  }
  …
  trap cleanup EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  trap 'exit 129' HUP
  ```
- **Why it is safer:**
  - Deletion happens only if the folder passes the same check again **at the moment
    of deletion**. Otherwise the folder is kept and a warning is shown, because
    keeping a folder by mistake is harmless while deleting the wrong one is not.
  - INT, TERM and HUP exit with the standard codes (130, 143, 129), which runs the
    same checked cleanup.
  - GNU `chmod -R` does not follow symlinks it finds inside the folder, so making
    test folders writable again cannot affect files outside the folder (for example
    the test's link to `/etc/passwd`).
  - `SECUREAID_KEEP_TMP=1` keeps the folder for investigating failures. It only ever
    contains fictional data, in a mode-700 folder.
- **Principles:** fail-safe defaults; defence in depth (checked at creation and again
  at deletion); preserving evidence for incident analysis.

### 1.4 Only delete inside the temporary folder

- **Original weakness** (original lines 163, 168, 185, 200): `rm -f` and `rm -rf` ran
  on paths built from variables, without checking where they pointed.
- **Associated risk:**
  - An empty or wrong variable could delete files outside the test folder.
  - **A real bug found during the fix:** if the backup at original line 154 had
    failed, `DAMAGED` would have been empty. `rm -f -- "" ".sha256"` would then have
    tried to delete a file called `.sha256` **in the current folder**.
- **Original code:**
  ```bash
  rm -f -- "$DAMAGED" "$DAMAGED.sha256"
  rm -f -- "$NOSUM"
  rm -f -- "$EVIL" "$EVIL.sha256"
  rm -rf -- "$TMP/sample-data"
  ```
- **Revised code** (lines 161-177; used at lines 377, 382, 399 and 418):
  ```bash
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
  guarded_rm() {
      assert_inside_tmp "$@"
      rm -rf -- "$@"
  }
  …
  guarded_rm "$DAMAGED" "$DAMAGED.sha256"
  guarded_rm "$NOSUM"
  guarded_rm "$EVIL" "$EVIL.sha256"
  guarded_rm "$TMP/sample-data"
  ```
- **Why it is safer:**
  - Every path is resolved (`..` and symlinks included) and must be strictly inside
    `$TMP`. `$TMP` itself and anything outside it are refused.
  - An empty variable now leads to a **safety stop** (exit 2) instead of deleting
    something in the current folder.
- **Principles:** least privilege (deletion is limited to one folder);
  canonicalisation; complete mediation.

---

## Step 2: Error handling and setup checks (C-2)

### 2.1 A separate exit code for setup errors

- **Original weakness** (original lines 9, 214-219): there was only "0 = passed",
  and `exit 1` on failure. A run that could not set itself up looked the same as a
  run whose tests failed.
- **Associated risk:** Operators and CI cannot tell "the protections are broken" apart
  from "the test environment is broken". Partial results might be trusted.
- **Original code:**
  ```bash
  # Exit code 0 = all tests passed.
  …
  if (( FAIL > 0 )); then … exit 1; fi
  ```
- **Revised code** (lines 13-43 and 439-446):
  ```bash
  readonly EXIT_TESTS_FAILED=1
  readonly EXIT_SETUP_ERROR=2
  setup_error() { printf '\nSETUP ERROR: %s\nThe tests were not run. Exit code %d.\n' "$*" "$EXIT_SETUP_ERROR" >&2; exit "$EXIT_SETUP_ERROR"; }
  safety_stop() { printf '\nSAFETY STOP: %s\nThe test run was stopped to protect your files. …' …; exit "$EXIT_SETUP_ERROR"; }
  …
      exit "$EXIT_TESTS_FAILED"
  fi
  exit 0
  ```
  (Shown in condensed form; the full functions are at lines 34-43.)
- **Why it is safer:** Results are clear: 0 means passed, 1 means a test failed, 2
  means the run could not be trusted. The explicit `exit 0` no longer depends on the
  status of the last command.
- **Principles:** secure failure; clear and auditable outcomes.

### 2.2 Check prerequisites before testing

- **Original weakness:** missing programs or scripts that could not be run were only
  noticed as confusing test failures.
- **Associated risk:** Misleading results, and with C-7, possible false passes.
- **Revised code** (lines 45-63):
  ```bash
  ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P) ||
      setup_error "Cannot find the SecureAid project folder."
  …
  for cmd in bash mktemp realpath readlink sha256sum tar gzip flock find sort xargs \
      stat cmp dd od grep cp chmod rm cut wc tail dirname basename; do
      command -v "$cmd" >/dev/null 2>&1 || setup_error "Required program is not installed: $cmd"
  done
  for script in "$BACKUP" "$VERIFY" "$RESTORE"; do
      [[ -f $script && -x $script ]] || setup_error "Script is missing or not executable: $script"
  done
  [[ -f $ROOT/scripts/common.sh && -r $ROOT/scripts/common.sh ]] || setup_error …
  ```
- **Why it is safer:** The run stops early with a specific reason, before anything is
  created.
- **Principles:** fail early; input and environment validation.

### 2.3 Check each setup step

- **Original weakness** (original lines 43-53, 66-70): `cp -R`, `cp` and
  `write_conf` could fail silently. `write_conf` also ignored a failed write.
- **Associated risk:** The tests would run against missing data or settings, and
  their results could not be trusted.
- **Original code:**
  ```bash
  cp -R "$ROOT/sample-data" "$TMP/sample-data"
  ORIGINAL="$TMP/original-farmers.csv"
  cp "$TMP/sample-data/farmers.csv" "$ORIGINAL"
  write_conf "$TMP/test.conf" "$TMP/sample-data" "$TMP/backups"
  export SECUREAID_CONF="$TMP/test.conf"
  ```
- **Revised code** (lines 247-256 and 268-285):
  ```bash
  write_conf() {
      cat >"$1" <<EOF || return 1
  …
  EOF
      chmod 600 -- "$1"
  }
  …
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
  ```
- **Why it is safer:**
  - Every setup step must succeed.
  - The reference copy is compared byte for byte with the original, so every later
    comparison uses a trustworthy reference.
  - `write_conf` now reports failure. Later calls that ignore its result are left for
    step 4 (C-7), as agreed.
- **Principles:** secure failure; integrity checking.

---

## Step 3: Protecting the original sample data (P-7)

### 3.1 Refuse symbolic links in the sample data

- **Original weakness** (original line 66): `cp -R` copies symbolic links as links.
- **Associated risk:** If `sample-data/` or a file inside it were a symlink, the test
  copy would also point at the **real** file. The edit at original line 189, the
  in-place restore, and `rm -rf` at original line 200 could then change or delete
  real data. This was a gap not listed in the review; it was found while making this
  fix.
- **Revised code** (lines 65-76):
  ```bash
  [[ -d $SOURCE_SAMPLE && ! -L $SOURCE_SAMPLE ]] ||
      setup_error "sample-data/ is missing or is a symbolic link: $SOURCE_SAMPLE"
  [[ -f $SOURCE_SAMPLE/farmers.csv && ! -L $SOURCE_SAMPLE/farmers.csv && -s $SOURCE_SAMPLE/farmers.csv ]] ||
      setup_error "sample-data/farmers.csv is missing, empty or a symbolic link."
  SAMPLE_LINKS=$(find "$SOURCE_SAMPLE" -type l -print -quit) ||
      setup_error "Cannot read every item in sample-data/."
  [[ -z $SAMPLE_LINKS ]] ||
      setup_error "sample-data/ contains a symbolic link ($SAMPLE_LINKS). Refusing to copy it into the test folder."
  ```
- **Why it is safer:**
  - The test copy can only contain real, independent files.
  - The `find` result is checked, so a read error stops the run (fail closed)
    instead of looking like "no links found". This avoids the SC2312 pattern from
    the ShellCheck baseline.
- **Principles:** isolation of test data; fail closed.

### 3.2 The scripts' settings must point into the temporary folder

- **Original weakness:** nothing confirmed that `SECUREAID_CONF` sent the scripts to
  the temporary copy.
- **Associated risk:** A mistake in `write_conf` or in the settings file would point
  backups, in-place restores and logs at the real project folders.
- **Revised code** (lines 181-192; called at lines 284 and 405):
  ```bash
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
  ```
- **Why it is safer:**
  - All four folders the scripts can write to are checked before any test runs, and
    again just before the destructive section.
  - The **last** matching line is used, the same way `common.sh` reads the file.
- **Principles:** complete mediation; least privilege; defence in depth.

### 3.3 Checks just before the destructive steps

- **Original weakness** (original lines 188-202): the tests edited, overwrote and
  deleted `sample-data` assuming the path was the test copy.
- **Associated risk:** If any earlier assumption was wrong, the real data would be
  damaged.
- **Original code:**
  ```bash
  section "In-place recovery"
  echo "F999,Region Z,ACCIDENTAL EDIT,0,0" >>"$TMP/sample-data/farmers.csv"
  …
  rm -rf -- "$TMP/sample-data"
  ```
- **Revised code** (lines 402-407 and 418):
  ```bash
  section "In-place recovery"
  assert_conf_inside_tmp "$SECUREAID_CONF"
  assert_inside_tmp "$TMP/sample-data" "$TMP/sample-data/farmers.csv"
  echo "F999,Region Z,ACCIDENTAL EDIT,0,0" >>"$TMP/sample-data/farmers.csv"
  …
  guarded_rm "$TMP/sample-data"
  ```
- **Why it is safer:** The checks run right next to the actions they protect. That
  narrows the gap between checking and acting, and the run stops if anything has
  drifted.
- **Principles:** complete mediation; minimising the check-to-use gap.

### 3.4 Fingerprint the real files before and after the run

- **Original weakness:** nothing proved that the tests left the real project files
  unchanged.
- **Associated risk:** Accidental changes to real data could go unnoticed.
- **Revised code** (lines 78-131 and 431-437; also checked in `cleanup` if the run
  ends early):
  ```bash
  PROTECTED_PATHS=(sample-data backups logs restored secureaid.conf)
  fingerprint_path() {   # names, types, permissions, sizes and SHA-256 of every file
      …
      ( cd -- "$path" || exit 1
        find . -printf '%y %m %s %p\n' | LC_ALL=C sort || exit 1
        find . -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum -- || exit 1
      ) | sha256sum | cut -d ' ' -f 1
      …
  }
  PROTECTED_BEFORE=$(snapshot_protected) ||
      setup_error "Cannot read the real project files to fingerprint them before testing."
  …
  section "Original data protection"
  if protected_unchanged; then
      pass "real sample-data/, backups/, logs/, restored/ and secureaid.conf are unchanged"
  else
      fail "real SecureAid files CHANGED during the test run (listed above)"
  fi
  ```
- **Why it is safer:**
  - The real `sample-data/`, `backups/`, `logs/`, `restored/` and `secureaid.conf`
    are fingerprinted **before the temporary folder is even created**, and checked
    again at the end.
  - Any added, removed, changed or re-permissioned file makes the run FAIL, and the
    output names the changed item.
  - Folders that did not exist are recorded as `missing`, so creating them is also
    detected.
  - The fingerprint only **reads** the real files. It never writes or locks them.
- **Principles:** integrity verification; detective controls alongside preventive
  ones (defence in depth); auditability.

---

## 4. Static analysis results (after steps 1–3)

Commands, the same as in the baseline:

```bash
# syntax only; nothing is executed. One file per call: bash -n checks only its first file.
bash -n -- scripts/backup.sh
bash -n -- scripts/common.sh
bash -n -- scripts/restore.sh
bash -n -- scripts/verify.sh
bash -n -- tests/run-tests.sh
shellcheck -x -f gcc scripts/*.sh tests/run-tests.sh
shellcheck -x -o all -f gcc scripts/*.sh tests/run-tests.sh
```

| Check | Baseline | After steps 1–3 | Notes |
|---|---|---|---|
| `bash -n` (all 5 files) | n/a | **OK** | |
| ShellCheck default: total | 13 | **13** | The same 13 findings. Those in `run-tests.sh` moved to new line numbers. |
| ShellCheck default: warnings / notes | 5 / 8 | **5 / 8** | All 5 warnings are in `scripts/`, which was not changed |
| Findings in new code (default) | n/a | **0** | |
| `-o all`: total | 523 | 629 | |
| `-o all`: SC2250 (brace style) | 479 | 585 | **+106**, all from new lines that follow the file's existing brace-free style |
| `-o all`: all other findings | 44 | **44** | No new findings apart from brace style |

ShellCheck findings that came up on the new code during this work, and how they were
resolved (not hidden):

| Code | Where | Resolution |
|---|---|---|
| SC2317 (unreachable) | `cleanup` | False positive: the function is only called by the `trap`. A `disable` comment with this reason was added on one line. |
| SC2312 (failure masked) | `readlink` in `fingerprint_path` | Fixed: the result is now checked (`|| return 1`) |
| SC2249 (no default `case`) | 3 new `case` statements | Fixed: explicit `*) ;;` branches |

The baseline findings D1–D13 are unchanged, as agreed. They belong to later steps.

## 5. What was not done, and how to validate further

- **Functional tests were not run as part of this step**, as instructed. They were run
  later, on 2026-12-18, as checks V0–V10 of `VALIDATION_PLAN.md`: all 12 PASS. See
  [`VALIDATION_RESULTS.md`](VALIDATION_RESULTS.md).
- **Behaviour change to expect:** if the backup at the "Tamper and damage detection"
  section fails, the run now ends with a **SAFETY STOP (exit 2)** at line 377,
  because `DAMAGED` is empty. Before, it continued and could delete files. This is
  intended fail-safe behaviour; step 5 (C-3) will add a clearer message.
- **Requirement:** GNU `find` (`-printf`) and GNU `realpath`. Both are present on the
  target Linux systems.
- **Known limitation:** running a real SecureAid backup or restore **while** the
  tests run will (correctly) be reported as a change to the real files.

Proposed functional validation, **to run only with approval**, in a disposable copy
of the repository under `/tmp` (never in the working repository):

| # | Scenario | Expected result |
|---|---|---|
| V1 | Normal run | Exit 0. "Original data protection" passes. No `secureaid-test.*` folder left behind. |
| V2 | `TMPDIR=/nonexistent` | Exit 2 (SETUP ERROR), no PASS lines, nothing created |
| V3 | `TMPDIR=relative/dir` (existing) | Runs entirely under the resolved absolute path |
| V4 | `TMPDIR` inside the copied project | Exit 2 before anything is created |
| V5 | `sample-data/farmers.csv` replaced by a symlink (in the copy) | Exit 2; the link target is unchanged |
| V6 | `write_conf` changed so `SOURCE_DIR` points at the copy's real `sample-data` | Exit 2 (SAFETY STOP) before any test runs; the fingerprint is unchanged |
| V7 | Ctrl-C (SIGINT) during the run | Exit 130, temporary folder removed, protection check printed |
| V8 | `SECUREAID_KEEP_TMP=1` | Folder kept, and its path printed |
| V9 | `tmp_is_safe` forced to fail during cleanup | Folder **not** deleted, warning printed |
