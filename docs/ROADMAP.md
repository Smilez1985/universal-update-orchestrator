# Roadmap — universal-update-orchestrator

Nur Vorhaben, nach Priorität.


## 2. Kern
- logrotate-Regel (U6)
- Rollback ja/nein je Modul in der Bilanz (U6)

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
