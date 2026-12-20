# SecureAid Validation Results: Checks V0–V10 (Remediation Steps 1–3)

| | |
|---|---|
| **Run date** | 2026-12-18 (V0 started 2026-12-18T06:43:54Z) |
| **Branch / HEAD** | `security-remediation` at `0949b4c41cd75e5c6ca9b354e3ffa227c7bf858a` (steps 1–3 not yet committed) |
| **Plan** | [`VALIDATION_PLAN.md`](VALIDATION_PLAN.md), revision 2 |
| **Tested version** | `tests/run-tests.sh` SHA-256 `2cbb83a43a379681a55c8bd0dbaab14c239ea2967e68b1eef57bd8b41c2a1076` (the reviewed hash); `scripts/*.sh`, `sample-data/farmers.csv` and `secureaid.conf` identical to `0949b4c` |
| **Environment** | Linux 6.8.0-1073-azure, GNU bash 5.2.21, bubblewrap 0.9.0, ShellCheck 0.9.0 |
| **Evidence** | `/tmp/secureaid-sandbox.validation/evidence/` (mode 700), kept. V11 (cleanup) was **not** run. |
| **Outcome** | **12 of 12 checks PASS.** No FAIL, no INCONCLUSIVE, no aborts. |

---

## 1. Results (copied from `evidence/results.tsv`)

| Check | What it tested | Exit code | Verdict |
|---|---|---|---|
| V0 | Preconditions, 7-file allow-listed copy, hashes, inventory, per-file syntax, fault injections (host) | 0 | **PASS** |
| V0b | Bubblewrap isolation, before any functional test | 0 | **PASS** |
| V1 | Normal run | 0 | **PASS** |
| V2 | `TMPDIR` does not exist | 2 | **PASS** |
| V3 | Relative `TMPDIR` | 0 | **PASS** |
| V4 | `TMPDIR` inside the project folder | 2 | **PASS** |
| V5 | `farmers.csv` is a symbolic link | 2 | **PASS** |
| V6 | Test settings point at the copy's own `sample-data` | 2 | **PASS** |
| V7 | Ctrl-C (SIGINT to the process group) after ~3 s | 130 | **PASS** (interrupted, not INCONCLUSIVE) |
| V8 | `SECUREAID_KEEP_TMP=1` | 0 | **PASS** |
| V9 | Folder safety check forced to fail at cleanup | 0 | **PASS** |
| V10 | Working repository unchanged (host) | 0 | **PASS** |

Exit codes match the plan's expectations: 0 = suite passed, 2 = setup error or safety
stop, 130 = interrupted. No block aborted (exit 3).

**V1 test count:** `Result: 49 passed, 0 failed`. The same count appears in V3, V8 and V9.
V1 also printed
`PASS  real sample-data/, backups/, logs/, restored/ and secureaid.conf are unchanged`.

## 2. Security controls demonstrated

| Control | Check | Evidence of the result |
|---|---|---|
| Input validation, fail-closed on a missing temp base | V2 | `SETUP ERROR: Temporary base folder does not exist`, no tests ran |
| Path canonicalisation | V3 | Relative `TMPDIR` resolved to `$S/tmp-v3/secureaid-test.…`; folder removed afterwards |
| Separation of test and project folders | V4 | Refused with `must not be inside the SecureAid project folder`; nothing created |
| Symbolic-link protection | V5 | Refused; link target hash and the link itself unchanged |
| Defence in depth for original data | V6 | `SAFETY STOP` (`outside the test folder`); sample-data hash unchanged; temp folder removed |
| Safe cleanup on interruption | V7 | Exit 130, no `Result:` line, temp folder removed, no real-file change warning |
| Evidence preservation on request | V8 | `Temporary folder kept for inspection`; exactly one folder kept |
| Fail-safe deletion | V9 | `failed the safety check, so it was NOT deleted`; exactly one folder left |
| Original-data integrity | V1 | Protected-files PASS line, temp folder emptied, repo copy still holds only its 4 items |

## 3. Isolation and evidence handling

- **V0b confirmed inside the sandbox:** `/workspaces` not visible, `/home` empty, only
  the allowed environment variables (credentials removed by `--clearenv`), loopback-only
  network, read-only `/usr` and `/etc`, private `/tmp`, not root, and all required
  programs present. Log: `ISOLATION OK`.
- **Evidence mount was read-only: yes.** As required by the run approval, the sandbox
  command from plan §5.2 was run with one addition, `--ro-bind "$E" "$E"`, so
  `evidence/` was read-only inside Bubblewrap during V0b–V9. V0b gained a matching
  check (it fails if `evidence/` is writable or a probe file can be created). That check
  passed, and no probe file exists in `evidence/`. All evidence was written by the host
  side of each block, outside the sandbox. Apart from this addition, every block ran
  exactly as written in the plan.
- **Fault injections were exact:** `v6-fault.diff` shows 1 line changed (`$TMP/sample-data`
  → `$ROOT/sample-data`, line 281); `v9-fault.diff` shows 1 line added
  (`TMP_BASE=/v9-forced-mismatch`, after line 445).
- **Syntax:** `bash -n` passed for each of the 5 copied scripts, run one file at a time,
  and for both fault-injected copies.

## 4. Repository integrity

V10 created the after-snapshot successfully and compared it with the before-snapshot
taken in V0. They are identical (`V10.diff` is empty, 0 bytes). The snapshot covers the
HEAD commit, `git status` including all untracked files, a hash of every tracked file,
`docs/*.md`, and `logs/secureaid.log`. The working repository was not changed by the
checks.

These documentation updates (this file and the status corrections in
`VALIDATION_PLAN.md` and `REMEDIATION_STEPS_1-3.md`) were made **after** V10.

## 5. Not done

- V11 (removing the sandbox work areas) was not run; the sandbox and evidence remain.
- No retesting, commits or pushes.
- Remediation steps 4–8 not started.

## Evidence availability update

Original temporary validation logs are no longer accessible. Documented results are retained.
