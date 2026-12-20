# SecureAid

Secure Linux backup automation for nonprofits and underserved communities.

## Project Overview

SecureAid is a Linux-based backup automation project designed to help small nonprofit organizations and humanitarian initiatives protect critical information using affordable, accessible technology.

## Problem Statement

Small nonprofit organizations, including those supporting smallholder farmers, may have limited financial resources and technical infrastructure. Accidental data loss, hardware failure, and cybersecurity incidents can disrupt essential services.

## Project Objectives

- Automate file backups using Bash scripting.
- Protect sensitive organizational information.
- Verify backup integrity.
- Enable reliable file recovery.
- Reduce manual administrative work.
- Provide accessible technical documentation.

## Technologies

- Linux
- Bash scripting
- GitHub
- Claude Code (AI-assisted development)
- SHA-256 integrity verification (`sha256sum`)
- Standard tools only: `tar`, `gzip`, `sha256sum`, `flock` (no extra software to install)

## Quick Start

```bash
tests/run-tests.sh                              # check everything works (uses a temporary folder)
scripts/backup.sh                               # make a timestamped backup of sample-data/
scripts/verify.sh --all                         # check every backup for damage
scripts/restore.sh --list                       # list backups
scripts/restore.sh latest sample-data/farmers.csv   # recover a file into restored/
```

See [docs/USAGE.md](docs/USAGE.md) for the full, step-by-step guide.

## Project Structure

```
SecureAid/
├── secureaid.conf        Settings: what to back up, where, how many backups to keep
├── scripts/
│   ├── common.sh         Shared helpers: settings, logging, error handling, integrity checks
│   ├── backup.sh         Creates a timestamped .tar.gz backup and its .sha256 checksum
│   ├── verify.sh         Checks backups for damage or tampering
│   └── restore.sh        Recovers all files or single files, with verification
├── tests/
│   └── run-tests.sh      Automated tests in a temporary folder
├── docs/
│   ├── USAGE.md          Step-by-step guide for non-technical staff
│   └── *.md              Security review, remediation records, validation plan and results
└── sample-data/
    └── farmers.csv       Fictional records used for testing
```

## Features

- **Timestamped backups:** `secureaid_YYYY-MM-DD_HH-MM-SS.tar.gz`, sortable by name.
- **Two-layer SHA-256 verification:** a checksum for each backup file, plus a
  per-file manifest inside the backup to confirm every restored file.
- **Safe by default:** restores go to a new folder; overwriting requires
  `--in-place`, a typed confirmation, and makes a safety backup first.
- **Error handling:** clear messages, a log file, exit codes, a lock against
  overlapping runs, free-space checks, and no half-written backups.
- **Automatic cleanup:** keeps the newest `KEEP_BACKUPS` backups, deleting old
  ones only after a new backup has been verified.
- **Privacy:** backups, logs and restored files are readable by their owner only,
  and are excluded from Git.

## Security Features

- **Integrity:** SHA-256 checksum for each backup plus a per-file manifest; damaged,
  cut-off or tampered backups are refused (exit 4) and nothing is restored from them.
- **Safe restore:** restores go to a new folder by default; in-place restore needs
  `--in-place` and confirmation, takes a safety backup first, and refuses archives with
  `../` paths, links or special files, and symbolic-linked target folders.
- **Retention safety:** old backups are removed only after a new backup is verified;
  safety backups skip retention, so the backup being restored is never deleted.
- **Collision-safe names:** UTC timestamps; existing files are never overwritten.
- **Safe settings:** the settings file is read as text, never run; unknown keys,
  overlapping folders and dangerous `SOURCE_DIR` values (`/`, home, project) are refused.
- **Privacy:** owner-only permissions (600/700) on backups, logs and restored files.

## Limitations

- Backups are **not encrypted**; protect the backup drive.
- Checksums detect damage, not an attacker who can change both a backup and its `.sha256`.
- A link created between the in-place symlink check and the copy is not detected.
- If the clock is behind the newest backup, the new backup is not chosen as `latest`
  (a warning is shown).
- Tested on Linux with GNU tools (`realpath`, `find -printf`, `mv -T -n`).

## Test Results (2026-12-18)

All tests use fictional data in an isolated Bubblewrap sandbox (no network, no access
to the working repository or credentials).

| Check | Result |
|---|---|
| `bash -n`, each of the 5 scripts separately | All OK |
| ShellCheck (default) | 0 warnings in the test suite; 5 pre-existing warnings in `scripts/`; notes listed in [docs/REMEDIATION_STEPS_4-8.md](docs/REMEDIATION_STEPS_4-8.md) |
| `tests/run-tests.sh` (after steps 4–8) | **99 passed, 0 failed** |
| Mutation checks (8 deliberate breakages) | All 8 detected by the suite |
| Validation V0–V10 (steps 1–3) | 12 of 12 PASS ([docs/VALIDATION_RESULTS.md](docs/VALIDATION_RESULTS.md)) |

## Intended Users

Small nonprofit organizations, humanitarian initiatives, agricultural development programs, and community organizations with limited IT resources.

## Project Status

MVP. Security remediation steps 1–8 from [docs/SECURITY_REVIEW.md](docs/SECURITY_REVIEW.md) are implemented and tested
(not yet committed). This project builds upon previous academic coursework in Linux administration and cybersecurity.

## Testing and Privacy

Testing will use fictional agricultural records. No real farmer records, confidential information, or personal data will be included.

## AI Transparency

AI assistance, code review, testing, technical decisions, and human contributions will be documented throughout development.

### AI Assistance Log

| Date | Contribution | Human role |
|---|---|---|
| 2026-12-11 | Claude Code (Claude Opus 5.5) reviewed the repository, proposed the backup design, and drafted `scripts/`, `tests/run-tests.sh`, `docs/USAGE.md`, `secureaid.conf` and `.gitignore`. | Project owner set requirements (Bash, timestamps, SHA-256, error handling, recovery, fictional data only), approved the design before any files were created, and reviews all changes before committing. |
