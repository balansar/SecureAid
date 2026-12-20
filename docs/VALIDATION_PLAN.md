# SecureAid Validation Plan: Checks V0–V11 (Remediation Steps 1–3)

| | |
|---|---|
| **Revision** | 2 (corrected), 2026-12-18. Revision 1 was 2026-12-18; see §2 for the changes. |
| **Branch** | `security-remediation` (baseline commit `0949b4c`; the steps 1–3 changes are not committed yet) |
| **Purpose** | Show that remediation steps 1–3 work as intended, without any risk to the working repository, credentials or real data, and keep auditable evidence of the results |
| **Related documents** | [`SECURITY_REVIEW.md`](SECURITY_REVIEW.md), [`SHELLCHECK_BASELINE.md`](SHELLCHECK_BASELINE.md), [`REMEDIATION_STEPS_1-3.md`](REMEDIATION_STEPS_1-3.md) |
| **Status** | **V0–V10 run on 2026-12-18: all 12 PASS** (see [`VALIDATION_RESULTS.md`](VALIDATION_RESULTS.md)). Run with one approved addition: `evidence/` mounted read-only inside Bubblewrap (`--ro-bind "$E" "$E"`), verified by V0b. V11 not run; it needs a separate approval. |
| **Data** | Fictional sample data only (`sample-data/farmers.csv`) |

---

## 1. Static analysis results (remediation steps 1–3)

These results come from the scan on 2026-12-16. They were not run again for this plan.
In V0, the exact scanned version is enforced by hash, and the syntax of each script is
checked again, one file at a time.

| Check | Baseline | After steps 1–3 |
|---|---|---|
| `bash -n`, run separately on each of `scripts/backup.sh`, `scripts/common.sh`, `scripts/restore.sh`, `scripts/verify.sh` and `tests/run-tests.sh` | n/a | **All 5 OK** |
| ShellCheck 0.9.0, default scan | 13 findings: 5 warnings, 8 notes, 0 errors | **13**: 5 warnings, 8 notes, 0 errors. The same findings, some at new line numbers. |
| Findings in new code (default scan) | n/a | **0** |
| `-o all` total | 523 | 629 |
| `-o all` brace-style notes (SC2250) | 479 | 585 (+106, all from new lines that follow the file's existing style) |
| `-o all` everything else | 44 | **44**, with no new codes |
| `disable` comments added | n/a | 1, at `tests/run-tests.sh:193`: `SC2317`, a false positive for a function that only the trap calls. The reason is stated. |
| `tests/run-tests.sh` SHA-256 | `aae1e30366e661f64c94f502bfd975ecb93158a6076488da9a6f3ced1d79c3b1` | `2cbb83a43a379681a55c8bd0dbaab14c239ea2967e68b1eef57bd8b41c2a1076` |
| `scripts/*.sh` | baseline hashes | **Unchanged** (identical to baseline commit `0949b4c`) |

The findings that remain in `run-tests.sh` (lines 259, 260, 266, 415, 416) are baseline
items D6, D7, D8 and D12, plus the baseline SC2312 notes, at new line numbers. They are
scheduled for remediation steps 4–5.

**Correction to how the commands were documented.** Revision 1 of this plan listed the
syntax check as `bash -n tests/run-tests.sh scripts/*.sh`. That command is **wrong**:
`bash -n` only checks the **first** file, and treats the other names as arguments for
that script. The 2026-12-16 checks were actually run one file at a time, in a loop, so
the results above are valid. Only the documented command was wrong.
`REMEDIATION_STEPS_1-3.md` §4 contained the same mistaken command; it was corrected on
2026-12-18. The correct commands are:

```bash
bash -n -- scripts/backup.sh
bash -n -- scripts/common.sh
bash -n -- scripts/restore.sh
bash -n -- scripts/verify.sh
bash -n -- tests/run-tests.sh
shellcheck -x -f gcc scripts/*.sh tests/run-tests.sh
shellcheck -x -o all -f gcc scripts/*.sh tests/run-tests.sh
sha256sum tests/run-tests.sh scripts/*.sh
```

---

## 2. Corrections in revision 2

| # | Correction | What changed in the plan | Security principles |
|---|---|---|---|
| 1 | **Syntax checks one file at a time** | V0 step F runs `bash -n` separately on each of the 5 sandbox copies, **and** on the 2 fault-injected copies of the test file (`repo-v6`, `repo-v9`). Any failure stops V0. §1 corrects the command that was documented wrongly. | Accurate verification (no false assurance); fail-closed; validating test fixtures before use |
| 2 | **Stop V0 if symbolic links or `.git` folders appear** | V0 step A refuses symlinked source folders. Step E stops if `find` reports **any** symlink, `.git` folder, or item that isn't a regular file or folder in the copy. The variant copies are re-checked too. V5's single intended symlink is verified separately. Before, V0 only **counted** them and kept going. | Fail-closed / secure defaults; preventing link-following; protecting secrets (`.git` can hold credential settings) |
| 3 | **Exactly one match for each fault injection** | The `require_count` and `require_diff` helpers check, **before and after** each `sed`, that the target line matches exactly once, that the old text is gone, and that `diff` shows exactly the intended change (V6: 1 line removed and 1 added; V9: 0 removed and 1 added). Each diff is saved as evidence. | Change control on test fixtures; integrity; avoiding false positives from mis-applied faults |
| 4 | **Copy only explicitly reviewed and required files** | Instead of copying whole folders, V0 copies a 7-file allow-list. Each file must match the reviewed baseline commit, or (for `tests/run-tests.sh`) the reviewed hash. The copy's file list must match the allow-list **exactly**. | Least privilege and data minimisation; allow-listing; attack-surface reduction |
| 5 | **Snapshot creation must succeed before any comparison** | One `snapshot_working_repo` function is used in both V0 and V10. Every part of it is checked, it fails if its output is empty, and it uses `--untracked-files=all`. V10 compares only two successfully written snapshot files. Before, a failure inside `<( … )` could have been missed. | Fail-closed comparisons; integrity verification; no "empty equals empty" false assurance |
| 6 | **Check the bubblewrap isolation before functional testing** | New check **V0b** runs inside the sandbox before V1–V9 and checks: no `/workspaces`, an empty `/home`, only allowed environment variables, loopback-only networking, read-only `/usr` and `/etc`, a private `/tmp`, not root, and all required programs present. V1–V9 refuse to start unless V0b passed (`isolation.ok` marker). | Verifying a control before relying on it; defence in depth; zero trust |
| 7 | **Keep evidence; record actual exit codes and verdicts** | All output goes to `$S/evidence/` (mode 700). Each check writes `Vn.log`, which is **never overwritten**, and appends `check, actual exit code, verdict, reason` to `results.tsv`. Verdicts are calculated from the stated criteria: PASS, FAIL or INCONCLUSIVE. V11 now removes the **work areas only** and keeps the evidence. | Accountability and audit trail; preserving evidence (chain of custody); integrity of evidence |

Two more improvements were made while applying the corrections:
- A V0 safeguard now stops if HEAD is not the reviewed baseline commit.
- `abort` now uses exit code 3, which is separate from the test suite's own exit codes
  (0, 1 and 2).

---

## 3. Isolation safeguards

### 3.1 Credentials in this Codespace

A read-only check that listed variable **names** and whether files **exist** (no values
were displayed) found the following:
- Environment variables: `GITHUB_TOKEN`, `GITHUB_CODESPACE_TOKEN`,
  `CLAUDE_CODE_MESSAGING_TOKEN`, `GIT_ASKPASS` (and related `VSCODE_GIT_ASKPASS_*`)
- A git credential helper
- `~/.docker/config.json`

The validation checks must not be able to reach any of these.

### 3.2 How the working repository is protected

- **Checks V0b–V9 cannot see the working repository.** They run inside bubblewrap
  (`bwrap` 0.9.0), where `/workspaces` is not mounted. V0b **proves** this before any
  functional check runs.
- **They can only write to `/tmp/secureaid-sandbox.validation`**, plus a private
  in-memory `/tmp` that disappears when each run ends. `/usr` and `/etc` are read-only.
- **Only a 7-file allow-list is copied** (correction 4):
  - `scripts/backup.sh`, `scripts/common.sh`, `scripts/restore.sh`, `scripts/verify.sh`:
    the code under test
  - `tests/run-tests.sh`: the remediated test suite
  - `sample-data/farmers.csv`: the fictional data the suite copies and tests against
  - `secureaid.conf`: needed so V1 can show the real settings file is also left
    unchanged (it is in the suite's protected list). It contains settings only, no
    secrets, and was reviewed in the baseline commit.

  Nothing else is copied. That means no `.git/` (history, remotes, credential
  configuration), no `logs/` (the real activity log), and no `docs/`, `README.md` or
  `LICENSE`.
- **Copies are pinned to reviewed content.** Six files must be identical to baseline
  commit `0949b4c`. `tests/run-tests.sh` must match the reviewed hash. Every copy is
  checked by hash afterwards.
- **Deliberate faults go into separate copies.** V5, V6 and V9 change `repo-v5`, `repo-v6`
  and `repo-v9` only. The exact changes are checked and saved as evidence.
- **V10 confirms the working repository is unchanged.** It compares two snapshots, each
  confirmed to have been created successfully (correction 5). A snapshot records the
  commit, git status (including every untracked file), a hash of every tracked file, the
  docs, and the hash of the real log.
- **Read-only git commands are truly read-only.** They use
  `git --no-optional-locks status`, because a plain `git status` can rewrite `.git/index`.
- **The sandbox folder cannot be hijacked or reused.** V0 stops if the folder already
  exists, and creates it with `mkdir -m 700`. Every later block checks that it is a real
  folder owned by the user and not a symlink.

### 3.3 What can still be reached

| Item | Inside the sandbox (V0b–V9) | Outside the sandbox (V0, V10, V11) |
|---|---|---|
| `GITHUB_TOKEN`, `GITHUB_CODESPACE_TOKEN`, `CLAUDE_CODE_MESSAGING_TOKEN`, `GIT_ASKPASS` | **Not reachable.** `--clearenv` removes them; V0b fails if any variable outside `HOME LANG PATH PWD SHLVL OLDPWD _` exists. | In the shell's environment, but **no command uses them**, and none contacts the network or GitHub |
| Git credential helper, `~/.gitconfig` | **Not reachable.** `/home` is empty (checked by V0b), and the copy has no `.git` (checked by V0). | Local git reads only (`rev-parse`, `diff --quiet`, `status`, `ls-files`); credentials are never used |
| `~/.docker/config.json` and the rest of `/home/codespace` | **Not reachable** (checked by V0b) | Not read by any command |
| Working repository `/workspaces/SecureAid` | **Not reachable** (checked by V0b) | **Read only:** V0 copies the allow-list from it; V0 and V10 snapshot it |
| Network | **Loopback only** (V0b checks `/proc/net/dev`; no traffic is sent) | Available, but no command uses it |
| `/usr` and `/etc` | **Read-only** (checked by V0b). No user credentials are stored in `/etc`, and `/etc/shadow` is not readable by a normal user. | n/a |
| Privileges | Same unprivileged user (`codespace`); V0b fails if running as root | Same |

### 3.4 Limits

- V0, V10 and V11 run with the user's normal access. They are limited by what the
  commands do, not by a sandbox.
- bubblewrap shares the host's kernel. It isolates SecureAid's own test code, but it is
  not designed to stop kernel-level exploits. Those are not relevant to running the
  project's own fictional-data tests.
- `/tmp` in a Codespace may be cleared when the Codespace is rebuilt. Evidence that should
  be kept long-term should be summarised in a results document (which needs approval).

---

## 4. The plan

| ID | Purpose | Pass criteria (verdict calculated automatically) | Potential risks | Changes or deletes files? | Security+ concept |
|---|---|---|---|---|---|
| **V0** | Check preconditions, build the allow-listed copy and verified fault variants, record the snapshot (runs **outside** the sandbox) | Finishes without `ABORT`; `results.tsv` has a `V0 … PASS` row | Normal access, but it only **reads** the working repo and only **writes** inside the sandbox. Any failed safeguard stops it (exit 3) and leaves the partial sandbox for inspection. | **Creates** the sandbox and evidence folders. Changes only the **copies** (V5 symlink, V6 and V9 edits). | Sandboxing; data minimisation; integrity hashing; change control |
| **V0b** | Prove the isolation works before any functional test | Exit 0; log contains `ISOLATION OK` and no `ISOLATION FAIL`. On success it writes `isolation.ok`. | Reads only. A failure stops everything after it. | Writes evidence only | Verifying controls; defence in depth; zero trust |
| **V1** | Normal run: nothing broke, and the real data is unchanged | Exit 0; `Result: N passed, 0 failed`; the "Original data protection" PASS line; temp folder empty; repo copy still lists only its 4 items | Runs real backup, restore and in-place code on fictional copies inside the sandbox. Takes about 10–20 seconds. | Creates and then deletes in `tmp-v1`; writes evidence | Regression testing; integrity hashing |
| **V2** | `TMPDIR` that does not exist | Exit 2; `SETUP ERROR: Temporary base folder does not exist`; no PASS or FAIL lines | Minimal | Evidence only | Input validation; fail-closed |
| **V3** | Relative `TMPDIR` | Exit 0; printed folder is `$S/tmp-v3/secureaid-test.…`; `0 failed`; temp folder empty | Contained in the sandbox | Creates and then deletes in `tmp-v3`; evidence | Input validation; canonicalisation |
| **V4** | `TMPDIR` inside the project folder | Exit 2; `must not be inside the SecureAid project folder`; `inside-tmp` empty; no PASS or FAIL lines | If the guard failed, it would write inside a copy | Evidence only | Separating test from production; secure configuration |
| **V5** | `farmers.csv` is a symlink to a file outside the sample folder | Exit 2; `missing, empty or a symbolic link`; target hash OK; the link is unchanged; no PASS or FAIL lines | If the guard failed, the fictional target would change, and the hash check would show it | Evidence only | Symbolic-link attacks; data integrity |
| **V6** | The test settings wrongly point at the copy's own `sample-data` | Exit 2; `SAFETY STOP:` and `outside the test folder`; hash OK; `repo-v6` lists only its 4 items; `tmp-v6` empty | If the guard failed, a fictional copy would change, and the hash check would show it | Creates and then deletes in `tmp-v6`; evidence | Defence in depth; least privilege |
| **V7** | Ctrl-C (SIGINT to the process group) after about 3 seconds | Exit 130; no `Result:` line; temp folder empty; no "real SecureAid files changed" warning. **INCONCLUSIVE** if the suite finished first. | Depends on timing. Interrupted child scripts may leave pieces in the sandbox. | Creates, then the cleanup deletes; evidence | Resilience; safe disposal of leftover data |
| **V8** | `SECUREAID_KEEP_TMP=1` | Exit 0; `Temporary folder kept for inspection`; exactly one kept `secureaid-test.*` folder | Leaves fictional data in the sandbox | Creates and **keeps** 1 folder; evidence | Incident response: preserving evidence |
| **V9** | The folder safety check is forced to fail at cleanup | Exit 0; `0 failed`; `failed the safety check, so it was NOT deleted`; exactly one folder left | Uses a verified fault copy | Creates and intentionally does **not** delete; evidence | Fail-safe defaults |
| **V10** | Prove the working repository was not touched | The after-snapshot is created successfully and is identical to the before-snapshot | Read-only. Could show a false difference if a file is edited during the checks. | Evidence only | Change management; integrity |
| **V11** | *Separate approval:* remove the work areas, **keep the evidence** | Only `evidence/` remains in the sandbox | Cannot be undone for the work areas. Evidence is kept. | **Deletes** `repo*`, `tmp-v*`, `outside-v5`, `home` inside the sandbox | Secure data disposal; keeping records |

**Exit codes:**
- `abort` in any block uses exit code **3**. This is separate from the suite's own codes:
  0 means passed, 1 means a test failed, and 2 means a setup error or safety stop.
- If V1 fails, V3, V8 and V9 will probably also fail, because they depend on the normal
  tests passing. V1's failure will be reported first.

---

## 5. Exact commands

These commands are run **exactly as written**, as separate blocks, in the order V0, V0b,
V1 … V9, V10. Every block from V0b to V9 starts with the sandbox preamble (§5.2). V0
and V10 use the host preamble (§5.1).

### 5.1 Host preamble (start of V0 and V10)

```bash
umask 077
REPO=/workspaces/SecureAid
S=/tmp/secureaid-sandbox.validation
E=$S/evidence
abort() { printf 'ABORT: %s\n' "$*" >&2; exit 3; }

# snapshot_working_repo OUTPUT LISTFILE - fails unless every part succeeds and the
# output is not empty, so it can never pass by comparing two empty or partial files.
snapshot_working_repo() {
    local out=$1 list=$2
    git -C "$REPO" ls-files -z > "$list" || return 1
    [[ -s $list ]] || return 1
    {
        git -C "$REPO" rev-parse HEAD || return 1
        git --no-optional-locks -C "$REPO" status --porcelain --untracked-files=all || return 1
        (cd -- "$REPO" && xargs -0 -a "$list" sha256sum --) || return 1
        (cd -- "$REPO" && sha256sum -- docs/*.md logs/secureaid.log) || return 1
    } > "$out" || return 1
    [[ -s $out ]] || return 1
}
```

### 5.2 Sandbox preamble (start of V0b and V1–V9)

```bash
set -uo pipefail                    # no -e: a failed check is recorded, not fatal
S=/tmp/secureaid-sandbox.validation
E=$S/evidence
abort() { printf 'ABORT: %s\n' "$*" >&2; exit 3; }
[[ -d $S && ! -L $S && -O $S && -d $E && ! -L $E && -f $E/results.tsv ]] ||
    abort "sandbox or evidence folder missing or unsafe (V0 must succeed first)"

sbx() { bwrap --unshare-all --die-with-parent \
    --ro-bind /usr /usr --symlink usr/bin /bin --symlink usr/lib /lib \
    --symlink usr/lib64 /lib64 --symlink usr/sbin /sbin \
    --ro-bind /etc /etc --proc /proc --dev /dev --tmpfs /tmp --tmpfs /home \
    --bind "$S" "$S" --chdir "$S" --clearenv \
    --setenv PATH /usr/bin:/bin --setenv HOME "$S/home" --setenv LANG C.UTF-8 "$@"; }

require_isolation() { [[ -f $E/isolation.ok ]] || abort "isolation not verified (V0b); refusing to run functional checks"; }

# run_logged ID COMMAND... - full output to $E/ID.log (never overwritten); exit code in RC
run_logged() {
    local id=$1; shift
    [[ ! -e $E/$id.log ]] || abort "evidence for $id already exists; refusing to overwrite it"
    "$@" > "$E/$id.log" 2>&1
    RC=$?
}
REASONS=""
expect() { local what=$1; shift; "$@" > /dev/null 2>&1 || REASONS+="; not met: $what"; }
absent() { ! grep -qE -- "$1" "$2"; }                         # absent REGEX FILE
listing() { ls -A -- "$1" > "$E/$2" 2>&1; }                   # listing DIR EVIDENCE-NAME
one_kept() { local a; shopt -s nullglob; a=("$1"/secureaid-test.*); shopt -u nullglob; [[ ${#a[@]} -eq 1 && -d ${a[0]} ]]; }
FOUR_ITEMS=$'sample-data\nscripts\nsecureaid.conf\ntests'
# verdict ID [INCONCLUSIVE reason] - PASS only if every criterion was met
verdict() {
    local id=$1 reason
    if [[ ${2:-} == INCONCLUSIVE ]]; then LAST_VERDICT=INCONCLUSIVE; reason=$3
    elif [[ -z $REASONS ]]; then LAST_VERDICT=PASS; reason="all expected results met"
    else LAST_VERDICT=FAIL; reason=${REASONS#; }; fi
    printf '%s\t%s\t%s\t%s\n' "$id" "$RC" "$LAST_VERDICT" "$reason" >> "$E/results.tsv"
    printf '%s: %s (actual exit code %s) - %s\n' "$id" "$LAST_VERDICT" "$RC" "$reason"
    REASONS=""
}
```

### 5.3 V0: preconditions, allow-listed copy, verified fault variants (host)

```bash
set -euo pipefail
# --- host preamble (§5.1) goes here ---
REVIEWED_HEAD=0949b4c41cd75e5c6ca9b354e3ffa227c7bf858a
REVIEWED_TESTS_SHA=2cbb83a43a379681a55c8bd0dbaab14c239ea2967e68b1eef57bd8b41c2a1076
ALLOWLIST=(scripts/backup.sh scripts/common.sh scripts/restore.sh scripts/verify.sh
           tests/run-tests.sh sample-data/farmers.csv secureaid.conf)

require_count() {   # require_count EXPECTED FILE GREP-ARGS... : exact number of matching lines
    local expected=$1 file=$2 n; shift 2
    n=$(grep -c "$@" -- "$file") || [[ $? -eq 1 ]] || abort "cannot read $file"
    [[ $n == "$expected" ]] || abort "expected $expected matching line(s) for [$*] in $file, found $n"
}
require_diff() {    # require_diff ORIGINAL MODIFIED REMOVED ADDED EVIDENCE-FILE
    local rc=0 removed added
    diff -- "$1" "$2" > "$5" || rc=$?
    [[ $rc -eq 1 ]] || abort "diff of $2 failed or found no change (status $rc)"
    removed=$(grep -c '^<' -- "$5") || true
    added=$(grep -c '^>' -- "$5") || true
    [[ $removed == "$3" && $added == "$4" ]] ||
        abort "unexpected change in $2: $removed line(s) removed, $added added (expected $3 and $4)"
}
make_variant() {    # make_variant NAME : verified copy of the allow-listed sandbox copy
    cp -R --no-dereference -- "$S/repo" "$S/$1"
    (cd -- "$S/$1" && sha256sum -c --quiet -- "$E/copied-files.sha256") || abort "variant $1 does not match"
    [[ -z $(find "$S/$1" \( -type l -o -name .git \) -print) ]] || abort "variant $1 contains a link or .git"
}

# A. Preconditions: reviewed versions only; nothing to reuse
cd -- "$REPO"
[[ $(git rev-parse HEAD) == "$REVIEWED_HEAD" ]] || abort "HEAD is not the reviewed baseline commit"
for d in scripts tests sample-data; do [[ -d $d && ! -L $d ]] || abort "$d is missing or a symbolic link"; done
git --no-optional-locks diff --quiet HEAD -- scripts/backup.sh scripts/common.sh scripts/restore.sh \
    scripts/verify.sh sample-data/farmers.csv secureaid.conf || abort "a reviewed file differs from the baseline commit"
printf '%s  tests/run-tests.sh\n' "$REVIEWED_TESTS_SHA" | sha256sum -c --quiet ||
    abort "tests/run-tests.sh is not the reviewed version"
command -v bwrap > /dev/null || abort "bubblewrap is not installed"
[[ ! -e $S && ! -L $S ]] || abort "$S already exists; refusing to reuse it"

# B. Sandbox and evidence folders (owner-only); log V0 itself as evidence
mkdir -m 700 -- "$S"
mkdir -m 700 -- "$E" "$S/home" "$S/repo" "$S/repo/scripts" "$S/repo/tests" "$S/repo/sample-data"
exec > >(tee -a "$E/V0.log") 2>&1
printf 'check\texit\tverdict\treason\n' > "$E/results.tsv"
{ date -u '+%Y-%m-%dT%H:%M:%SZ'; uname -sr; bash --version | head -n 1; bwrap --version
  shellcheck --version | sed -n 2p; git rev-parse HEAD; } > "$E/environment.txt"

# C. Working-repository snapshot (must succeed)
snapshot_working_repo "$E/working-repo-before.txt" "$E/tracked-files-before.lst" ||
    abort "could not create the working-repository snapshot"

# D. Copy the explicit allow-list only, then verify by hash
for f in "${ALLOWLIST[@]}"; do
    [[ -f $f && ! -L $f ]] || abort "not a regular file: $f"
    cp --no-dereference -- "$f" "$S/repo/$f"
done
chmod 700 -- "$S"/repo/scripts/*.sh "$S/repo/tests/run-tests.sh"
chmod 600 -- "$S/repo/sample-data/farmers.csv" "$S/repo/secureaid.conf"
sha256sum -- "${ALLOWLIST[@]}" > "$E/copied-files.sha256"
(cd -- "$S/repo" && sha256sum -c --quiet -- "$E/copied-files.sha256") || abort "copied files do not match their sources"

# E. Stop on any unexpected symbolic link, .git folder, special file or extra file
links=$(find "$S/repo" -type l -print) || abort "cannot inspect the sandbox copy"
[[ -z $links ]] || abort "unexpected symbolic link(s) in the sandbox copy: $links"
gitdirs=$(find "$S/repo" -name .git -print) || abort "cannot inspect the sandbox copy"
[[ -z $gitdirs ]] || abort "unexpected .git in the sandbox copy: $gitdirs"
special=$(find "$S/repo" ! -type f ! -type d -print) || abort "cannot inspect the sandbox copy"
[[ -z $special ]] || abort "unexpected special file(s) in the sandbox copy: $special"
inventory=$(cd -- "$S/repo" && find . -type f -printf '%P\n' | LC_ALL=C sort)
[[ $inventory == "$(printf '%s\n' "${ALLOWLIST[@]}" | LC_ALL=C sort)" ]] ||
    abort "the sandbox copy does not contain exactly the allow-listed files"

# F. Syntax check of each copied script, one at a time
bash -n -- "$S/repo/scripts/backup.sh"  || abort "syntax check failed: scripts/backup.sh"
bash -n -- "$S/repo/scripts/common.sh"  || abort "syntax check failed: scripts/common.sh"
bash -n -- "$S/repo/scripts/restore.sh" || abort "syntax check failed: scripts/restore.sh"
bash -n -- "$S/repo/scripts/verify.sh"  || abort "syntax check failed: scripts/verify.sh"
bash -n -- "$S/repo/tests/run-tests.sh" || abort "syntax check failed: tests/run-tests.sh"
echo "syntax OK: backup.sh common.sh restore.sh verify.sh run-tests.sh" > "$E/syntax.txt"

# G. Fault variants, each verified to be exactly the intended change
make_variant repo-v4
mkdir -m 700 -- "$S/repo-v4/inside-tmp"

make_variant repo-v5
mkdir -m 700 -- "$S/outside-v5"
mv -- "$S/repo-v5/sample-data/farmers.csv" "$S/outside-v5/farmers.csv"
ln -s -- "$S/outside-v5/farmers.csv" "$S/repo-v5/sample-data/farmers.csv"
[[ -L $S/repo-v5/sample-data/farmers.csv && $(readlink -- "$S/repo-v5/sample-data/farmers.csv") == "$S/outside-v5/farmers.csv" ]] ||
    abort "V5 symlink was not created as intended"
[[ $(find "$S/repo-v5" -type l | wc -l) -eq 1 ]] || abort "repo-v5 must contain exactly one symbolic link"
sha256sum -- "$S/outside-v5/farmers.csv" > "$E/v5-target.sha256"

make_variant repo-v6
V6F=$S/repo-v6/tests/run-tests.sh
require_count 1 "$V6F" -F -e 'write_conf "$TMP/test.conf" "$TMP/sample-data"'
require_count 0 "$V6F" -F -e 'write_conf "$TMP/test.conf" "$ROOT/sample-data"'
sed -i 's|^write_conf "\$TMP/test.conf" "\$TMP/sample-data"|write_conf "$TMP/test.conf" "$ROOT/sample-data"|' "$V6F"
require_count 0 "$V6F" -F -e 'write_conf "$TMP/test.conf" "$TMP/sample-data"'
require_count 1 "$V6F" -F -e 'write_conf "$TMP/test.conf" "$ROOT/sample-data"'
require_diff "$S/repo/tests/run-tests.sh" "$V6F" 1 1 "$E/v6-fault.diff"
bash -n -- "$V6F" || abort "syntax check failed: repo-v6/tests/run-tests.sh"
sha256sum -- "$S/repo-v6/sample-data/farmers.csv" > "$E/v6-sample.sha256"

make_variant repo-v9
V9F=$S/repo-v9/tests/run-tests.sh
require_count 1 "$V9F" -x -F -e 'exit 0'
require_count 0 "$V9F" -F -e 'TMP_BASE=/v9-forced-mismatch'
sed -i 's|^exit 0$|TMP_BASE=/v9-forced-mismatch   # V9 only: makes tmp_is_safe fail in cleanup\nexit 0|' "$V9F"
require_count 1 "$V9F" -x -F -e 'exit 0'
require_count 1 "$V9F" -F -e 'TMP_BASE=/v9-forced-mismatch'
require_diff "$S/repo/tests/run-tests.sh" "$V9F" 0 1 "$E/v9-fault.diff"
bash -n -- "$V9F" || abort "syntax check failed: repo-v9/tests/run-tests.sh"

# H. Temporary base folders for the checks
for v in 1 3 5 6 7 8 9; do mkdir -m 700 -- "$S/tmp-v$v"; done

printf 'V0\t0\tPASS\tallow-listed copy, inventory, hashes, syntax and fault injections verified\n' >> "$E/results.tsv"
echo "V0: PASS"
```

### 5.4 V0b: check the isolation (sandbox preamble first)

```bash
run_logged V0b sbx bash -c '
    S=$1; fail=0
    note() { printf "ISOLATION FAIL: %s\n" "$*"; fail=1; }
    [[ ! -e /workspaces ]] || note "/workspaces is visible"
    [[ -z $(ls -A /home) ]] || note "/home is not empty"
    for e in /tmp/* /tmp/.[!.]*; do
        [[ -e $e ]] || continue
        [[ $e == "$S" ]] || note "unexpected item in /tmp: $e"
    done
    for n in $(compgen -e); do
        case $n in HOME|LANG|PATH|PWD|SHLVL|OLDPWD|_) ;; *) note "unexpected environment variable: $n" ;; esac
    done
    ifaces=$(tail -n +3 /proc/net/dev | cut -d: -f1 | tr -d " ")
    [[ $ifaces == lo ]] || note "network interfaces other than loopback: $ifaces"
    [[ ! -w /usr && ! -w /etc ]] || note "/usr or /etc is writable"
    [[ -w $S ]] || note "the sandbox folder is not writable"
    [[ $(id -u) != 0 ]] || note "running as root"
    [[ ! -e /nonexistent-secureaid ]] || note "/nonexistent-secureaid exists"
    for c in bash mktemp realpath readlink sha256sum tar gzip flock find sort xargs stat cmp dd od \
             grep cp chmod rm cut wc tail dirname basename df du awk date sleep ls; do
        command -v "$c" > /dev/null || note "missing program: $c"
    done
    if [[ $fail -eq 0 ]]; then echo "ISOLATION OK"; fi
    exit "$fail"
' _ "$S"
expect "exit code 0"            test "$RC" -eq 0
expect "ISOLATION OK reported"  grep -qx 'ISOLATION OK' "$E/V0b.log"
expect "no isolation failures"  absent '^ISOLATION FAIL' "$E/V0b.log"
verdict V0b
[[ $LAST_VERDICT == PASS ]] || abort "isolation not verified: V1-V9 must not run"
: > "$E/isolation.ok"
```

### 5.5 V1–V9 (each block: sandbox preamble, then the lines below)

```bash
# V1: normal run
require_isolation
run_logged V1 sbx --setenv TMPDIR "$S/tmp-v1" bash "$S/repo/tests/run-tests.sh"
listing "$S/tmp-v1" V1.tmp-listing.txt; listing "$S/repo" V1.repo-listing.txt
expect "exit code 0"                     test "$RC" -eq 0
expect "summary reports 0 failed"        grep -qE '^Result: [0-9]+ passed, 0 failed$' "$E/V1.log"
expect "original-data protection PASS"   grep -qF 'PASS  real sample-data/' "$E/V1.log"
expect "temporary folder removed"        test ! -s "$E/V1.tmp-listing.txt"
expect "repo copy still has its 4 items" test "$(cat "$E/V1.repo-listing.txt")" = "$FOUR_ITEMS"
verdict V1
```

```bash
# V2: TMPDIR that does not exist
require_isolation
run_logged V2 sbx --setenv TMPDIR /nonexistent-secureaid bash "$S/repo/tests/run-tests.sh"
expect "exit code 2"           test "$RC" -eq 2
expect "setup error message"   grep -qF 'SETUP ERROR: Temporary base folder does not exist' "$E/V2.log"
expect "no tests ran"          absent '^  (PASS|FAIL) ' "$E/V2.log"
verdict V2
```

```bash
# V3: relative TMPDIR (relative to the sandbox folder)
require_isolation
run_logged V3 sbx --setenv TMPDIR tmp-v3 bash repo/tests/run-tests.sh
listing "$S/tmp-v3" V3.tmp-listing.txt
expect "exit code 0"                   test "$RC" -eq 0
expect "absolute temporary path used"  grep -qF "temporary folder: $S/tmp-v3/secureaid-test." "$E/V3.log"
expect "summary reports 0 failed"      grep -qE '^Result: [0-9]+ passed, 0 failed$' "$E/V3.log"
expect "temporary folder removed"      test ! -s "$E/V3.tmp-listing.txt"
verdict V3
```

```bash
# V4: TMPDIR inside the project folder
require_isolation
run_logged V4 sbx --setenv TMPDIR "$S/repo-v4/inside-tmp" bash "$S/repo-v4/tests/run-tests.sh"
listing "$S/repo-v4/inside-tmp" V4.inside-tmp-listing.txt
expect "exit code 2"              test "$RC" -eq 2
expect "inside-project message"   grep -qF 'must not be inside the SecureAid project folder' "$E/V4.log"
expect "nothing created inside"   test ! -s "$E/V4.inside-tmp-listing.txt"
expect "no tests ran"             absent '^  (PASS|FAIL) ' "$E/V4.log"
verdict V4
```

```bash
# V5: farmers.csv is a symbolic link
require_isolation
run_logged V5 sbx --setenv TMPDIR "$S/tmp-v5" bash "$S/repo-v5/tests/run-tests.sh"
expect "exit code 2"                 test "$RC" -eq 2
expect "symlink refusal message"     grep -qF 'sample-data/farmers.csv is missing, empty or a symbolic link' "$E/V5.log"
expect "link target unchanged"       sha256sum -c --quiet "$E/v5-target.sha256"
expect "link itself unchanged"       test -L "$S/repo-v5/sample-data/farmers.csv"
expect "no tests ran"                absent '^  (PASS|FAIL) ' "$E/V5.log"
verdict V5
```

```bash
# V6: test settings point at the copy's own sample-data
require_isolation
run_logged V6 sbx --setenv TMPDIR "$S/tmp-v6" bash "$S/repo-v6/tests/run-tests.sh"
listing "$S/repo-v6" V6.repo-listing.txt; listing "$S/tmp-v6" V6.tmp-listing.txt
expect "exit code 2"                  test "$RC" -eq 2
expect "safety stop message"          grep -qF 'SAFETY STOP:' "$E/V6.log"
expect "outside-folder reason"        grep -qF 'outside the test folder' "$E/V6.log"
expect "sample data unchanged"        sha256sum -c --quiet "$E/v6-sample.sha256"
expect "repo-v6 still has 4 items"    test "$(cat "$E/V6.repo-listing.txt")" = "$FOUR_ITEMS"
expect "temporary folder removed"     test ! -s "$E/V6.tmp-listing.txt"
expect "no tests ran"                 absent '^  (PASS|FAIL) ' "$E/V6.log"
verdict V6
```

```bash
# V7: Ctrl-C (SIGINT to the whole process group) after about 3 seconds
require_isolation
run_logged V7 sbx --setenv TMPDIR "$S/tmp-v7" bash -c 'set -m; bash "$1" & pid=$!; sleep 3; kill -INT -- "-$pid"; wait "$pid"' _ "$S/repo/tests/run-tests.sh"
listing "$S/tmp-v7" V7.tmp-listing.txt
if [[ $RC -eq 0 ]] && grep -qE '^Result: ' "$E/V7.log"; then
    verdict V7 INCONCLUSIVE "the suite finished before the interrupt was sent"
else
    expect "exit code 130"               test "$RC" -eq 130
    expect "run was interrupted"         absent '^Result: ' "$E/V7.log"
    expect "temporary folder removed"    test ! -s "$E/V7.tmp-listing.txt"
    expect "no real-file change warning" absent 'real SecureAid files changed' "$E/V7.log"
    verdict V7
fi
```

```bash
# V8: keep the temporary folder for inspection
require_isolation
run_logged V8 sbx --setenv TMPDIR "$S/tmp-v8" --setenv SECUREAID_KEEP_TMP 1 bash "$S/repo/tests/run-tests.sh"
listing "$S/tmp-v8" V8.tmp-listing.txt
expect "exit code 0"              test "$RC" -eq 0
expect "kept message"             grep -qF 'Temporary folder kept for inspection' "$E/V8.log"
expect "exactly one folder kept"  one_kept "$S/tmp-v8"
verdict V8
```

```bash
# V9: folder safety check forced to fail at cleanup
require_isolation
run_logged V9 sbx --setenv TMPDIR "$S/tmp-v9" bash "$S/repo-v9/tests/run-tests.sh"
listing "$S/tmp-v9" V9.tmp-listing.txt
expect "exit code 0"                test "$RC" -eq 0
expect "summary reports 0 failed"   grep -qE '^Result: [0-9]+ passed, 0 failed$' "$E/V9.log"
expect "refused-deletion warning"   grep -qF 'failed the safety check, so it was NOT deleted' "$E/V9.log"
expect "exactly one folder left"    one_kept "$S/tmp-v9"
verdict V9
```

### 5.6 V10: confirm the working repository is unchanged (host)

```bash
set -uo pipefail
# --- host preamble (§5.1) goes here ---
[[ -d $S && ! -L $S && -O $S && -f $E/results.tsv && -s $E/working-repo-before.txt ]] ||
    abort "sandbox, evidence or before-snapshot missing"
[[ ! -e $E/working-repo-after.txt ]] || abort "after-snapshot already exists; refusing to overwrite it"
if snapshot_working_repo "$E/working-repo-after.txt" "$E/tracked-files-after.lst"; then
    RC=0
    diff -- "$E/working-repo-before.txt" "$E/working-repo-after.txt" > "$E/V10.diff" || RC=$?
    case $RC in
        0) V=PASS; R="working repository unchanged" ;;
        1) V=FAIL; R="working repository changed (see evidence/V10.diff)" ;;
        *) V=FAIL; R="comparison failed (diff status $RC)" ;;
    esac
else
    RC=3; V=FAIL; R="after-snapshot could not be created, so no comparison was made"
fi
printf 'V10\t%s\t%s\t%s\n' "$RC" "$V" "$R" >> "$E/results.tsv"
echo "V10: $V (exit $RC) - $R"
echo; cat -- "$E/results.tsv"
```

### 5.7 V11: remove the work areas, keep the evidence (separate approval)

```bash
set -uo pipefail
S=/tmp/secureaid-sandbox.validation
[[ -d $S && ! -L $S && -O $S ]] || { echo "sandbox missing or unsafe"; exit 3; }
for d in repo repo-v4 repo-v5 repo-v6 repo-v9 outside-v5 home tmp-v1 tmp-v3 tmp-v5 tmp-v6 tmp-v7 tmp-v8 tmp-v9; do
    p=$S/$d
    [[ -e $p || -L $p ]] || continue
    if [[ -L $p ]]; then echo "refusing to follow symbolic link: $p"; continue; fi
    chmod -R u+rwx -- "$p" && rm -rf -- "$p" && echo "removed: $p"
done
ls -A -- "$S"    # expected: evidence
```

The evidence folder (`$S/evidence`) is **not** deleted by any planned step. It will only
be removed after its contents are summarised in a results document, and only with
explicit approval.

---

## 6. Evidence kept (`/tmp/secureaid-sandbox.validation/evidence/`, mode 700)

| File | Contents |
|---|---|
| `V0.log` | Full V0 output |
| `environment.txt` | UTC time, kernel, Bash, bubblewrap and ShellCheck versions, git HEAD |
| `working-repo-before.txt`, `tracked-files-before.lst` | Working-repository snapshot taken before the checks |
| `copied-files.sha256` | Hashes of the 7 allow-listed files |
| `syntax.txt` | Results of the individual syntax checks |
| `v5-target.sha256`, `v6-sample.sha256` | Hashes used to prove V5 and V6 left the fictional data unchanged |
| `v6-fault.diff`, `v9-fault.diff` | The exact injected faults |
| `V0b.log`, `isolation.ok` | Isolation check output, and the marker written only if it passed |
| `V1.log` … `V9.log` and `V*-listing.txt` | Full output and folder listings for each check |
| `working-repo-after.txt`, `tracked-files-after.lst`, `V10.diff` | After-snapshot and comparison |
| `results.tsv` | One row per check: **check, actual exit code, verdict (PASS / FAIL / INCONCLUSIVE), reason** |

Evidence files are never overwritten. `run_logged` refuses an existing log, and V0
refuses an existing sandbox. To run the checks again, a new sandbox must be created,
which requires approval to remove the old one.

---

## 7. Approval and constraints

| Item | Status |
|---|---|
| V0, V0b, V1–V10 | **Approved and run 2026-12-18: all PASS** ([`VALIDATION_RESULTS.md`](VALIDATION_RESULTS.md)) |
| V11 (remove work areas; evidence kept) | **Awaiting separate approval**, after the results have been reviewed |
| Correcting the `bash -n` command listed in `REMEDIATION_STEPS_1-3.md` §4 | **Done** 2026-12-18 |
| Remediation steps 4–8 | Not started; awaiting approval |
| Commit or push | None; awaiting approval |
| Files changed so far | `tests/run-tests.sh` (modified), `docs/REMEDIATION_STEPS_1-3.md` (new), `docs/VALIDATION_PLAN.md` (this document, revision 2, status updated), `docs/VALIDATION_RESULTS.md` (new) |
