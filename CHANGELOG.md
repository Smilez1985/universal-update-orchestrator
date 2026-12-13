# Changelog

Alle nennenswerten Änderungen an diesem Projekt. Format nach
[Keep a Changelog](https://keepachangelog.com/de/1.1.0/), Versionen nach
[SemVer](https://semver.org/lang/de/) mit der Abweichung aus
`docs/DESIGN.md`: Ein Versionssprung bricht nie eine laufende Installation.

## [0.1.1] - 2026-12-13

### Behoben
- Systemmodul: `apt-get upgrade` laeuft mit `--with-new-pkgs`. Ohne den Schalter bleibt ein Kernel-Update liegen, weil es neue Pakete (`linux-base-<ver>`, `linux-image-<ver>`) braucht -- apt meldet dann "zurueckgehalten" und endet trotzdem mit rc=0 (gemessen 04.12. und 11.12.2026 auf einem DietPi, Debian 13)
- Systemmodul: nach dem Upgrade wird nachgesehen, welche Pakete offen blieben, und ein anstehender Neustart (`/run/reboot-required`) gemeldet. Ein zum ersten Mal offenes Paket ist eine Warnung (Phasen-Updates halten Pakete tagelang zurueck, ohne dass etwas defekt ist); als Fehler zaehlt es erst, wenn es im naechsten Lauf immer noch offen ist
- Systemmodul: gehaltene Pakete (`apt-mark showhold`) werden im Befund von offenen getrennt genannt
- Systemmodul auf `uuo-fassung: 0.0.2` gehoben: der Inhalt hat sich geaendert, die Fassung stand noch auf 0.0.1 -- der Installer ersetzte die Datei mit der Warnung "Inhalt geaendert ohne neue Fassung"

## [0.1.0] - 2026-10-25

### Hinzugefügt
- Das Sicherungsmodul legt mit `--ablegen` eine Datei samt Prüfsumme neben die Sicherung
- Das pishrink-Modul legt pishrink für das PC-Teil neben die Sicherung
- Sicherungsziel wählbar: NAS (`smb`), USB-Datenträger (`usb`, per UUID) oder Verzeichnis (`lokal`)
- `install.sh` fragt das Sicherungsziel ab bzw. nimmt es mit `--ziel`, prüft es vor dem Schreiben und ändert es nur mit `--ziel-neu`
- Einhängestelle des Sicherungsziels mit `UUO_ZIEL_MNT` wählbar (Vorgabe `/mnt/uuo-ziel`)
- Warnung, wenn das Ziel auf dem Systemdatenträger liegt oder ein USB-Ziel FAT32 ist
- Beispielkonfiguration für caddy zur Modulvorlage (`templates/beispiele/caddy.conf.example`)
- Beispielkonfiguration für headscale zur Modulvorlage (`templates/beispiele/headscale.conf.example`), Prüfung gegen eine Kopie der Datenbank
- Beispielkonfiguration für vaultwarden zur Modulvorlage (`templates/beispiele/vaultwarden.conf.example`)
- Beispielkonfiguration für Pi-hole zur Modulvorlage (`templates/beispiele/pihole.conf.example`)
- Modulvorlage: Einhängestelle `update_noetig` entscheidet bei eigenem Updater, ob es etwas zu tun gibt; „nicht feststellbar“ bricht ab
- Modulvorlage: eigener Updater sichert Konfiguration und Programm als Paar mit einem Stempel und rollt gestuft zurück (erst das Programm, dann die Konfiguration)
- Modulvorlage: `DIENST_STOPPEN=0` lässt den Dienst während des Updaters laufen
- Der Installer stellt Rollback-Befehle des Bestands (z. B. `pihole-rollback`) bei der Übernahme auf `uuo --rollback` um; der gewohnte Aufruf bleibt
- `uuo --staende` fragt Bestandsmodule ohne diesen Befehl mit `--list-backups`
- Modulvorlage: Programm aus einem Container-Image über ein apt-Paket legen (`BINAER_QUELLE="container"`), ohne Docker
- `db_sichern_mariadb` in der Bibliothek: Datenbank vor dem Tausch sichern, mit demselben Stempel wie das Programm
- Einhängestelle `nach_rueckweg` in der Modulvorlage: nennt nach einem Rollback, was er nicht zurückholt
- Einhängestelle `pruef_vorbereiten` und Platzhalter `{pruefdir}` in der Modulvorlage: die Prüfung kann mit Kopien von Daten arbeiten statt mit den echten
- Die Bilanz nennt je Modul, ob ein Rollback lief und ob er gelang
- `uuo --staende <modul>` und `uuo --rollback <modul> [stand]`: gesicherte Stände zeigen und zurückholen
- `uuo --erzwingen <modul>`: Neubezug auch bei gleicher Fassung
- Kurzbefehl `cls` (wie `clear`), nur wo es ihn noch nicht gibt
- `uuo --aufraeumen`: Temp, Journal, apt, rotierte Logs und Cache leeren; was ein laufender Lauf braucht, bleibt stehen
- `uuo --herunterfahren [--neustart]` und Kurzbefehl `sd`: Dienste in einstellbarer Reihenfolge stoppen, dann aus
- Der Installer legt ein eigenes Arbeitsverzeichnis für die Module an
- Design, Roadmap und Changelog als Blaupause
- Orchestrator `uuo` und Bibliothek `modules/lib_common.sh` aus dem laufenden Bestand
- Mitgelieferte Module: Sicherung (`10-update_fullbackup.sh`), System (`20-update_system.sh`), pishrink (`25-update_pishrink.sh`)
- PC-Teil `pc/` zum Verkleinern des Abbilds unter WSL
- Vorlage für den Cron-Eintrag
- README auf Deutsch und Englisch
- `uuo` erkennt Module am Dateinamen `NN-<name>.sh`, ohne Liste, und nennt im Protokoll, was es nicht als Modul erkennt
- `--nur`, `--ohne-sicherung`, `--trocken`, `--liste`, `--version`
- Sperre im Orchestrator selbst; ein zweiter Lauf endet mit rc 75
- Protokollkopf mit Fassung, Rechner, Aufrufart sowie Laufzeit je Modul und gesamt
- Modulkopf (`uuo-modul`, `uuo-fassung`, `uuo-projekt`, `uuo-rolle`) in den mitgelieferten Modulen
- Scheitert die Sicherung ohne Rollback-Anker, wartet uuo, ruft die Reparatur des Moduls auf und versucht es erneut; danach pausiert es alle Updates
- `uuo --freigeben` hebt die Pause auf
- Das Sicherungsmodul meldet rc 10 ohne Rollback-Anker und rc 11 bei Teilsicherung und kennt `--reparieren`
- Meldung bei Fehler, Teilsicherung und Pause: erscheint beim Anmelden in der Shell, bis sie mit `uuo --quittieren` quittiert ist
- Meldewege als Dateien im Verzeichnis `melder/`, wie die Module
- Scheitert ein Modul zweimal in Folge mit demselben Fehler, wird das eigens gemeldet

- `install.sh`: Installation mit `--dry-run`, ein zweiter Lauf ändert nichts; legt Programm, Module, Konfiguration, Cron, Anmeldemeldung und logrotate-Regel an und schreibt ein Protokoll
- `install.sh` übernimmt die bestehende Routine: Sicherung, Bestand sichern, Module umbenennen, Cron ersetzen, Prüfung mit Rückweg
- `install.sh --uninstall` entfernt nur, was zu uuo gehört; `--bestand-zurueck` holt die alte Routine zurück
- `uuo` ohne Pfad aufrufbar
- Protokoll der Update-Routine wird monatlich rotiert, 12 bleiben
- Modulvorlage `templates/modul.sh.template` mit Konfiguration: Lieferformen GitHub-Release, apt, Einzelskript und eigener Updater, Prüfung gegen die echte Konfiguration vor dem Tausch, Rollback
- Sicherungsvorlage `templates/sicherung.sh.template` mit Konfiguration: Datenstand, wahlweise Vollstand, Reparatur

### Geändert
- Die Sicherung benennt Arbeits-Image, Datenstand und Vollimage nach dem Gerätenamen (`HOST_NAME`, Vorgabe `hostname -s`) statt fest; ein gesetztes `IMG_NAME` bleibt
- Die Historie der Sicherung räumt nur noch Stände dieses Geräts mit Zeitstempel weg, nicht die eines Geräts mit ähnlichem Namen auf demselben Ziel
- PC-Teil heißt `pi-shrink` (`pc/pi-shrink.sh`, `.cmd`, `.conf.example`); eine vorhandene `/etc/pihole-shrink.conf` und `.cred` gelten weiter, solange es die neuen nicht gibt
- Modulvorlage, eigener Updater: Sicherungen heißen `<name>-konfig.<stempel>.tgz` und `<programm>.<stempel>`; Stände unter den alten Namen bleiben wählbar
- Modulvorlage, eigener Updater: meldet der Updater einen Fehler, rollt das Modul sofort zurück; die übrigen Module laufen weiter
- Scheitert apt in einem Modul aus der Vorlage, rollt nur dieses Modul zurück und bricht ab; die übrigen Module laufen weiter
- Die Modulvorlage sichert vor dem Laden statt nach der Prüfung
- Die Prüfkopie bekommt Eigentümer und Rechte des Originals; kann der Dienstbenutzer sie nicht ausführen, sagt die Meldung das
- Alte Schalter wie `FORCE_CADDY=1` wirken in Modulen aus der Vorlage weiter
- Ort der Datenbank-Snapshots der Sicherung einstellbar (`SNAP_BASIS`, Vorgabe weiter `/var/tmp`)
- Der Installer ersetzt mitgelieferte Module nach Inhalt (sha256) statt nur nach Fassung; vor Ort geänderte Module bei gleicher Fassung bleiben, ersetzte geänderte werden vorher gesichert
- Die Sicherung läuft auch bei Auswahl einzelner Module zuerst; abschalten nur mit `--ohne-sicherung`
- Der Cron-Eintrag sperrt nicht mehr selbst; die Sperre liegt allein in uuo
- Eine bestehende Sicherungskonfiguration ohne `ZIEL_ART` gilt weiter als NAS-Ziel
- Das PC-Teil lädt pishrink nicht mehr selbst; es nimmt die abgelegte Fassung nur bei passender Prüfsumme und arbeitet sonst mit der vorhandenen weiter

### Behoben
- `uuo --staende` zeigt bei Bestandsmodulen kein „Unbekannte Option“ mehr vor den gesicherten Ständen
- Gesicherte Stände werden nach dem Zeitstempel im Namen sortiert statt nach dem Dateidatum: `--staende` zeigt die richtige Reihenfolge, `--rollback` ohne Stand nimmt den jüngsten, und das Aufräumen löscht nicht mehr die gerade angelegte Sicherung

[Unreleased]: https://github.com/Smilez1985/universal-update-orchestrator/compare/v0.1.1...HEAD
[0.1.1]: https://github.com/Smilez1985/universal-update-orchestrator/releases/tag/v0.1.1
[0.1.0]: https://github.com/Smilez1985/universal-update-orchestrator/releases/tag/v0.1.0
