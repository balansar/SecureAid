# SecureAid Remediation Record: Steps 4–8

| | |
|---|---|
| **Date** | 2026-12-18 |
| **Branch** | `security-remediation`, on top of baseline commit `0949b4c` (not yet committed) |
| **Scope** | Steps 4–8 of [`SECURITY_REVIEW.md`](SECURITY_REVIEW.md) §6 |
| **Files changed** | `scripts/common.sh`, `scripts/backup.sh`, `scripts/restore.sh`, `tests/run-tests.sh`, `docs/USAGE.md`, `README.md`. `scripts/verify.sh` is unchanged. |
| **Data** | Fictional sample data only |
| **Result** | 99 passed, 0 failed, in a fresh isolated sandbox. All 8 deliberate breakages were detected. |

---

## 1. Fixes

| Step | Items | Fix | Where |
|---|---|---|---|
| 4 | C-4 | Restore tests save the exit code and require 0, plus a printed folder inside `$TMP/restored/` (`run_restore`, `restored_ok`) | `tests/run-tests.sh` |
| 4 | C-5 | Escape test searches the whole test folder for `escape.txt`, not just one path | `tests/run-tests.sh` |
| 4 | C-7 | `check_exit_msg` requires the exit code **and** the expected message. Every fixture is checked before use. The `../` archive is deleted before the link archive is built. The injection test also checks that the log has the literal `$(touch`. The unused `check_exit` was removed. | `tests/run-tests.sh` |
| 5 | C-3 | `make_backup_in` / `make_backup` require exit 0 and a printed path inside the expected folder. Damage tests use a new backup, never `FIRST`, and check that `FIRST` still verifies. | `tests/run-tests.sh` |
| 5 | C-6 | Retention checks that all 4 runs succeed, that exactly the newest 3 **by name** are kept, and that `.sha256` files match the backups one to one | `tests/run-tests.sh` |
| 5 | P-6 | Link fixture points at fictional `$TMP/outside-target.txt`. `flip_byte` checks the file size and that the byte changed. | `tests/run-tests.sh` |
| 5 | (extra) | New corruption tests: empty checksum file, cut-off archive with a matching checksum, files that don't match the per-file `MANIFEST` | `tests/run-tests.sh` |
| 6 | C-8 | `backup.sh --no-retention`. In-place restore uses it for the safety backup, then logs the skip and the safety backup path. | `backup.sh`, `restore.sh` |
| 7 | C-9, P-8 | `_norm_path` (`realpath -m -s`) and `_check_folder_settings`. The 4 folders must not overlap, compared as written **and** with links resolved. `SOURCE_DIR` must not be `/`, `$HOME`, the project folder (or a folder containing it), or `scripts/`. | `common.sh` |
| 8 | P-2 | Backup names in UTC (`date -u`). Warning if the clock is behind the newest backup. Restore folder names also in UTC. | `backup.sh`, `restore.sh` |
| 8 | P-3 | `move_no_clobber` (`mv -T -n`, then checks that the source is gone and the target exists). Used for both backup files and the restore folder. | `common.sh`, `backup.sh`, `restore.sh` |
| 8 | P-4 | In-place restore refuses (exit 4) if `SOURCE_DIR`, or any folder between it and a target file, is a symbolic link. This is checked before the confirmation prompt and the safety backup. | `restore.sh` |
| 8 | P-5 | Clear exit-3 message when `mktemp` fails. Cleanup deletes only real `.incomplete.*` folders inside the expected folder, never links. | `backup.sh`, `restore.sh` |

Safeguards from steps 1–3 (safe temp folder, setup checks, protection of the original
data) are unchanged.

## 2. Test evidence

The runs used the same Bubblewrap settings as V0b–V9: `--unshare-all`, `--clearenv`, an
empty `/home`, no `/workspaces`, read-only `/usr` and `/etc`, and **evidence mounted
read-only**. An isolation check ran before each suite run. A 7-file allow-listed copy
was made and verified by hash. Before and after each run, the hashes of the real
`sample-data/farmers.csv`, `secureaid.conf` and `logs/secureaid.log` were compared:
they were unchanged.

| Run | Sandbox (`evidence/` kept) | Result |
|---|---|---|
| 1 | `/tmp/secureaid-sandbox.steps4-8` (`R1.log`) | Exit 1: **98 passed, 1 failed** (see §3) |
| 2 | `/tmp/secureaid-sandbox.steps4-8-r2` (`R1.log`) | Exit 0: **99 passed, 0 failed**. Temp folder empty afterwards. |

**Static checks** were run before run 1. Run 2 followed a test-fixture fix only (§3):
- **Syntax:** `bash -n` passed for each of the 5 scripts, run one at a time.
- **ShellCheck:** no warnings at the `-S warning` level in the test suite.

**Mutation checks** ran in sandbox 2. The evidence is `M1`–`M8` `.diff` and `.log`. Each
breakage made the suite exit 1:

| ID | Breakage | Failed tests |
|---|---|---|
| M1 | Safety backup applies retention (C-8) | 3 |
| M2 | Local time instead of UTC (P-2) | 4 |
| M3 | Subfolder link guard removed (P-4) | 3 |
| M4 | Folder-setting checks removed (C-9, P-8) | 9 |
| M5 | Restore prints a path, then exits 1 (C-4) | 4 |
| M6 | Retention deletes the newest first (C-6) | 3 |
| M7 | Archive safety check removed (C-5, C-7) | 2 |
| M8 | Vague `mktemp` error (P-5) | 1 |

The `move_no_clobber` helper (P-3) is tested directly, but it was not mutated.

## 3. Initial failure and its resolution

- **Failed test (run 1):** "restore.sh refuses files that do not match the per-file
  MANIFEST". It got exit 4, but **not** the expected message.
- **Cause:** a **test-fixture bug**. The command
  `tar -czf … sample-data sample-data/farmers.csv …` added `farmers.csv` twice, so tar
  stored the second copy as a hard link. `restore.sh` correctly refused the archive as
  "a link or special file", before the manifest check was reached.
- **Significance:** the new `check_exit_msg` helper worked as intended (C-7). A test
  that only checked the exit code would have passed for the wrong reason.
- **Fix:** the fixture now uses `tar -czf … sample-data MANIFEST.sha256`. No script
  changed. Run 2, in a new sandbox, passed. Run 1's evidence is kept.

## 4. Remaining ShellCheck notes (default scan; `-o all` not re-run)

| Code | Count | File | Status |
|---|---|---|---|
| SC2034 | 4 warnings | `scripts/` | Pre-existing baseline (unused constants and defaults) |
| SC2206 | 1 warning | `scripts/common.sh` (`list_backups` glob) | Pre-existing baseline; deliberate glob expansion |
| SC2317 | 16 notes | `tests/run-tests.sh` | False positives: these functions are called only indirectly through `check "$@"` or the trap |
| SC2015 | 7 notes | `tests/run-tests.sh` | `A && B \|\| setup_error`: intended to stop if any setup step fails |
| SC2016 | 6 notes | `tests/run-tests.sh` | Intended single quotes (`bash -c` scripts; the literal `$(touch`) |

No `disable` comments were added in steps 4–8.

## 5. Not done

- Not committed or pushed.
- V11 and sandbox cleanup were not run, and all evidence is kept.
- `SECURITY_REVIEW.md` item statuses were not updated.
- ShellCheck `-o all` was not re-run.

## Evidence availability update

The original temporary sandbox logs are no longer accessible. Recorded test results are retained in this document but cannot currently be independently verified against the raw logs.
