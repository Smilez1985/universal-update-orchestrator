# Changelog

Alle nennenswerten Änderungen an diesem Projekt. Format nach
[Keep a Changelog](https://keepachangelog.com/de/1.1.0/), Versionen nach
[SemVer](https://semver.org/lang/de/) mit der Abweichung aus
`docs/DESIGN.md`: Ein Versionssprung bricht nie eine laufende Installation.

## [Unreleased]

### Hinzugefügt
- Design, Roadmap und Changelog als Blaupause
- Orchestrator `uuo` und Bibliothek `modules/lib_common.sh` aus dem laufenden Bestand
- Mitgelieferte Module: Sicherung (`10-update_fullbackup.sh`), System (`20-update_system.sh`), pishrink (`25-update_pishrink.sh`)
- PC-Teil `pc/` zum Verkleinern des Abbilds unter WSL
- Vorlage für den Cron-Eintrag
- README auf Deutsch und Englisch
