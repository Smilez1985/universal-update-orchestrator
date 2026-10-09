# Roadmap — universal-update-orchestrator

Nur Vorhaben, nach Priorität.

## 1. Gerüst
- `git init`, ci/ und Tests wie woa-l
- Modulvorlagen unter `templates/` (siehe 8)

## 2. Kern
- `uuo`: Modulerkennung `NN-<name>.sh` mit Protokoll der nicht erkannten Dateien (U1–U3)
- Auswahl `--nur` ohne Umgehen der Sicherung; `MODULES=` weiter lesbar (U4)
- Sperre im Skript (flock)
- Protokoll mit Kopf, Laufzeit je Modul und Bilanz (U6); logrotate-Regel

## 3. Sicherung als Sperre
- fullbackup: rc 10 (kein Anker) / 11 (Teilsicherung) statt nur 0/1
- fullbackup: `--reparieren` (Ziel prüfen, Freigabe neu einhängen)
- uuo: warten → reparieren → erneut → pausieren + melden (U5)
- `uuo --freigeben` hebt die Pause auf (U5)

## 4. Meldung
- Shell-Meldung über `profile.d` bis zur Quittung (U7)
- Melderverzeichnis `melder/`; Melder für woa-l (liegt bei woa-l)
- Wiederholter gleicher Fehler wird gemeldet

## 5. Installer / Uninstaller
- `install.sh` idempotent mit `--dry-run`, VERSION ins System (U11)
- Übernahme des Bestands `migrate_from pre-uuo` (U12)
- `--uninstall` (U13)

## 6. Zustand
- `--zustand` in den Bestandsmodulen, Zustandstabelle am Laufende (U9)

## 7. Mitgelieferte Module (E9)
- Modulkopf (U3) in fullbackup, system, pishrink
- pishrink-Modul legt pishrink fürs PC-Teil neben die Sicherung
- `pihole-shrink.sh`: pishrink aus dem pishrink-Modul statt eigenem Download

## 8. Vorlagen (U16)
- `modul.sh.template` mit `QUELLE_ART` github-release / apt / skript / eigener-updater, aus den Live-Modulen abgeleitet
- `sicherung.sh.template` (rc 10/11, `--reparieren`)
- Architektur ermitteln statt fest `arm64`; Pfade nur über die Konfig
- Test: Ein aus der Vorlage gebautes Modul läuft im Trockenlauf durch

## 9. woa-l
- woa-l-Installer ruft `install.sh` auf, baut `90-update_briefkasten.sh` aus der Vorlage und legt es mit seinem Melder ab
- Briefkasten-Prüfer: DB-Pfad und Versionsleser reparieren
