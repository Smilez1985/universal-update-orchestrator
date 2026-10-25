# uuo — universal update orchestrator

*Deutsche Fassung: [README-de.md](README-de.md)*

**Status: 0.1.0, first release** (version in `VERSION`). This repository
contains design, roadmap and changelog plus the orchestrator, library,
bundled modules and tests. These were imported from a running update routine
and parameterised, plus the installer and the module templates (status:
[docs/ROADMAP.md](docs/ROADMAP.md)). Installer and update run have run on a
Raspberry Pi with DietPi. Design documents are in German.

---

## What this is

A weekly update and backup routine for single-board computers
(DietPi/Debian). It backs up first, then updates the system, then every
piece of software that ships its own module.

- **A module is a file.** uuo reads `modules/` and runs every file
  `NN-<name>.sh` in numeric order. There is no list to maintain.
- **Backup first.** If the backup fails, uuo waits, tries a repair (for
  example re-mounting the target) and backs up again. If that still
  fails, it pauses all updates until released and reports loudly.
- **A failing module does not stop the chain.** The exception is the
  backup. The exit code is the number of failed modules.
- **Every run is logged in full**, success included.

## What uuo ships and what it does not

| Part | Where | Content |
|---|---|---|
| Orchestrator | `uuo` | run control |
| Library | `modules/lib_common.sh` | logging, backup, rollback, service checks, apt gates |
| Backup | `modules/10-update_fullbackup.sh` | data snapshot every run, full image on system change |
| System | `modules/20-update_system.sh` | apt + dietpi-update |
| pishrink | `modules/25-update_pishrink.sh` | keeps the shrinking tool current |
| PC part | `pc/` | shrinks the image on a PC (WSL), not on the device |
| Installer | `install.sh` | installation, takeover of an existing routine, removal |
| Templates | `templates/` | module and backup templates, cron, configuration, login notice, logrotate |

**uuo does not ship modules for specific software (web server, password
service, …).** Whoever uses uuo builds their module from the template and
ships it with their software:

```sh
cp templates/modul.sh.template /opt/uuo/modules/50-update_myprog.sh
#   in the header: uuo-modul: myprog, uuo-projekt: <project>
cp templates/modul.conf.template /etc/uuo/module/myprog.conf
#   fill in: QUELLE_ART, ZIEL, DIENST, check command, source
```

The flow (fetch → check against the real configuration → back up → swap
→ verify → roll back if needed) lives in the template and is not
rewritten. One example is
woa-l with `90-update_briefkasten.sh`.

## Order numbers

| Number | Purpose |
|---|---|
| `10` | backup, always first |
| `20–29` | operating system and backup tools |
| `30–79` | services with their own binary swap |
| `90–98` | modules of other projects |
| `99` | reserved for uuo |

## Requirements

bash, sudo, cron, apt. So far only tested on the device the code was
taken from (DietPi, arm64).

## Installation

```sh
sudo bash install.sh --dry-run     # shows what would happen, changes nothing
sudo bash install.sh               # installs or brings it up to the repo state
sudo bash install.sh --uninstall [--bestand-zurueck]
```

A second run changes nothing. If the installer finds the old routine
(`update_orchestrator.sh` with a fixed module list), it takes it over: run
the backup on its own, save the old state to `/var/lib/uuo/vor-uuo-<time>/`,
rename the modules with an order number, replace cron and check that uuo
detects exactly the same modules. Otherwise it rolls back.
Log: `/var/lib/uuo/logs/install-<time>.log`. An existing
`/etc/uuo/uuo.conf` is left untouched.

### Backup target

Not everyone has a NAS. On a terminal the installer asks where to back up
to and checks the target before writing anything (writes and reads a probe
file):

| Target | Settings without a terminal |
|---|---|
| `smb` (NAS) | `UUO_ZIEL_HOST`, `UUO_ZIEL_FREIGABE`, `UUO_ZIEL_CRED` (credentials file, 0600) |
| `usb` (drive) | `UUO_ZIEL_UUID` (`lsblk -o NAME,UUID`) |
| `lokal` (directory) | `UUO_ZIEL_VERZ` |

Mount point for `smb` and `usb`: `/mnt/uuo-ziel`, override with `UUO_ZIEL_MNT`.

```sh
sudo UUO_ZIEL_UUID=<uuid> bash install.sh --ziel usb
sudo bash install.sh --ziel-neu     # choose a new target, the old config is saved
```

A target is never guessed: without one the installer sets none up, and uuo
pauses updates until one is chosen. A directory on the system's own SD card
works but does not protect against that card failing. The PC part (`pc/`)
only works with a NAS.

## Usage

```sh
DRY_RUN=1 bash uuo                 # dry run, changes nothing
DRY_RUN=1 MODULES="system" bash uuo
bash uuo                           # live
```

More switches: `--nur caddy,system` (the backup still runs first),
`--ohne-sicherung`, `--liste`, `--version`, `--freigeben` (lifts the
pause after a failed backup, rc 10), `--quittieren` (marks the login
notice as read), `--erzwingen caddy` (fetch again even at the same version),
`--staende caddy` and `--rollback caddy [stand]` (list or restore a
module's backups), `--aufraeumen` (free space, keeps what a
running job needs), `--herunterfahren [--neustart]` or `sd`. If uuo is already running, a
second call exits with rc 75.

Tests: locally `bash tests/betroffen.sh` (only what the change touches; counter-checks only for new or changed tests). The full suite `bash tests/alle.sh` runs in GitHub CI.

## Documents

- [docs/DESIGN.md](docs/DESIGN.md): decisions and rules
- [docs/ROADMAP.md](docs/ROADMAP.md): what is missing
- [CHANGELOG.md](CHANGELOG.md): what changed
