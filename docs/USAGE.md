# SecureAid Usage Guide

This guide explains how to back up, check, and recover files with SecureAid.
No programming knowledge is needed. You type the commands in a Linux terminal
from inside the `SecureAid` folder.

## 1. One-time setup

1. Open `secureaid.conf` in a text editor and check the settings:
   - `SOURCE_DIR`: the folder to protect (default: `sample-data`)
   - `BACKUP_DIR`: where backups are stored. Ideally a **different disk or
     USB drive**, for example `/media/usb-drive/secureaid-backups`
   - `KEEP_BACKUPS`: how many recent backups to keep (default: 7)
2. Make the settings file private:
   ```bash
   chmod 600 secureaid.conf
   ```
3. Run the automatic tests to confirm everything works on your computer:
   ```bash
   tests/run-tests.sh
   ```
   You should see `Result: 99 passed, 0 failed`.

## 2. Making a backup

```bash
scripts/backup.sh
```

This creates two files in `backups/`:

| File | What it is |
|---|---|
| `secureaid_2026-12-11_14-30-05.tar.gz` | The backup: a compressed copy of your folder |
| `secureaid_2026-12-11_14-30-05.tar.gz.sha256` | Its "fingerprint", used to detect damage |

The name tells you exactly when the backup was made (year-month-day, hour-minute-second),
in **UTC** (universal time), so daylight-saving changes cannot make a newer backup look older.
Backups made before this change used local time, so their names may be a few hours
different from the newer ones. If the computer's clock is behind the newest backup,
the backup is still made, but a warning tells you to check the date and time.
An existing backup is never overwritten: if the name is taken, the script stops (exit 1).

## 3. Checking backups

```bash
scripts/verify.sh            # check the newest backup
scripts/verify.sh --all      # check every backup
```

`OK` means the backup is exactly as it was when created. `CHECKSUM MISMATCH`
means it has been damaged or changed. Do not rely on that backup; use an older one.

It is good practice to run `scripts/verify.sh --all` once a week, and always
after copying backups to another drive.

You can also check a backup by hand with a standard Linux tool:
```bash
cd backups
sha256sum -c secureaid_2026-12-11_14-30-05.tar.gz.sha256
```

## 4. Recovering files

**Step 1: see what backups exist:**
```bash
scripts/restore.sh --list
```

**Step 2: see what is inside a backup:**
```bash
scripts/restore.sh --contents latest
```

**Step 3: restore.** Choose ONE of these:

```bash
# Safest: restore everything into a NEW folder under restored/.
# Your current files are not touched.
scripts/restore.sh latest

# Restore just one file into a new folder:
scripts/restore.sh latest sample-data/farmers.csv

# Restore from a specific (older) backup:
scripts/restore.sh secureaid_2026-12-11_14-30-05.tar.gz

# Restore from a copy on a USB drive (its .sha256 file must be next to it):
scripts/restore.sh /media/usb-drive/secureaid_2026-12-11_14-30-05.tar.gz
```

After a safe restore, open the new folder, check the files, and copy back
what you need.

**Putting files straight back (overwrites current files):**
```bash
scripts/restore.sh --in-place latest sample-data/farmers.csv
```
SecureAid first makes a safety backup of your current files, then asks you to
type `YES`. If you change your mind, the safety backup lets you undo it.
The safety backup never deletes old backups (it skips the `KEEP_BACKUPS` clean-up),
so the backup you are restoring from is always kept. Old backups are tidied up at the
next normal backup. In-place restore refuses (exit 4) if `SOURCE_DIR` or any folder
inside it has been replaced by a symbolic link, so files cannot be written elsewhere.

Every restore is checked automatically: the backup's fingerprint is verified
before anything is extracted, and every restored file is compared with its
original fingerprint afterwards.

## 5. Automatic nightly backups (optional)

Linux can run the backup on a schedule using `cron`. Run `crontab -e` and add
this line (change the path to where SecureAid is installed):

```
0 2 * * * /home/youruser/SecureAid/scripts/backup.sh >/dev/null 2>&1
```

This runs a backup every night at 2:00 a.m. Results are recorded in
`logs/secureaid.log`, so check that file regularly, or run
`scripts/verify.sh --all`.

## 6. The 3-2-1 rule

A backup on the same computer does not protect against theft, fire, or
ransomware. Aim for:

- **3** copies of important data (the original + 2 backups)
- on **2** different kinds of storage (e.g. computer + USB drive)
- with **1** copy kept off-site (e.g. a drive stored at another office)

When you copy backups to another drive, always copy the `.tar.gz` file **and**
its `.sha256` file, then run `scripts/verify.sh /path/to/the/copy.tar.gz`.

## 7. What the messages and exit codes mean

| Exit code | Meaning | What to do |
|---|---|---|
| 0 | Success | Nothing |
| 1 | Unexpected problem | Read the message and `logs/secureaid.log` |
| 2 | Command typed incorrectly | Run the script with `--help` |
| 3 | Setup problem (missing folder, no space, USB drive not connected, bad or overlapping folder settings, work folder cannot be created) | Fix the problem described in the message |
| 4 | Integrity problem: a backup is damaged, changed, or unsafe | Do **not** use that backup; try an older one and investigate |

## 8. Security notes

- **Backups are private.** Backup files, the log, and restored files are
  readable only by the account that created them (permissions 600/700).
  Files put back with `--in-place` also become private (600).
- **Backups are not encrypted** in this version. Anyone with access to the
  backup drive as an administrator, or who takes the drive, can read them.
  Store backup drives securely.
- **Checksums detect damage, not determined attackers.** Someone who can change
  both a backup and its `.sha256` file could hide their change. Keeping an
  off-site copy protects against this.
- **Folder settings are checked.** `SOURCE_DIR`, `BACKUP_DIR`, `LOG_DIR` and
  `RESTORE_DIR` must not be the same folder or inside each other (checked both as
  written and with links followed). `SOURCE_DIR` must not be `/`, your home folder,
  the SecureAid folder or its `scripts/` folder.
- **Never commit backups to Git.** The `.gitignore` file prevents this by default.
- **Use test data for practice.** Use only the fictional records in
  `sample-data/` when learning or testing.
