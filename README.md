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
│   └── USAGE.md          Step-by-step guide for non-technical staff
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

## Intended Users

Small nonprofit organizations, humanitarian initiatives, agricultural development programs, and community organizations with limited IT resources.

## Project Status

Currently in development. This project builds upon previous academic coursework in Linux administration and cybersecurity.

## Testing and Privacy

Testing will use fictional agricultural records. No real farmer records, confidential information, or personal data will be included.

## AI Transparency

AI assistance, code review, testing, technical decisions, and human contributions will be documented throughout development.

### AI Assistance Log

| Date | Contribution | Human role |
|---|---|---|
| 2026-12-11 | Claude Code (Claude Opus 5.5) reviewed the repository, proposed the backup design, and drafted `scripts/`, `tests/run-tests.sh`, `docs/USAGE.md`, `secureaid.conf` and `.gitignore`. | Project owner set requirements (Bash, timestamps, SHA-256, error handling, recovery, fictional data only), approved the design before any files were created, and reviews all changes before committing. |
