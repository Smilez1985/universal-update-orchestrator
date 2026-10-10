# Roadmap — universal-update-orchestrator

Nur Vorhaben, nach Priorität.


## 2. Kern
- logrotate-Regel (U6)
- Rollback ja/nein je Modul in der Bilanz (U6)

## 3. Sicherung als Sperre
- Lauf mit gescheiterter Sicherung einmal echt auf dem Gerät auslösen (NAS kurz weg)
- Sicherungsziel usb und lokal einmal echt auf dem Gerät (USB-Platte, SD-Karte)

## 4. Meldung
- Melder für woa-l (liegt bei woa-l, `melder/50-woa-l.sh`)

## 5. Installer / Uninstaller
- Trockenlauf und Übernahme einmal echt auf dem pihole (dabei Arbeitsverzeichnis 0711 und Prüfkopie als caddy echt messen)
- Bezug über das höchste `vX.Y.Z`-Tag mit sha256 (Aufruf ohne geklontes Repo)

## 6. Zustand
- `--zustand` in den Bestandsmodulen, Zustandstabelle am Laufende (U9)

## 7. Mitgelieferte Module (E9)
- Einmal echt auf dem Gerät: pishrink-Ablage auf dem NAS, PC-Teil holt sie

## 8. Vorlagen (U16)
- vaultwarden und pihole als ausgefüllte Konfigurationen nachbauen und gegen das Original im Trockenlauf vergleichen (caddy und headscale liegen vor)
- headscale-Beispiel einmal echt auf dem Gerät im Trockenlauf, dazu configtest gegen die Datenbank-Kopie
- `fullbackup` auf die Sicherungsvorlage umstellen
- Lieferform Container-Registry (vaultwarden holt das Binary aus dem Image) als eigene `QUELLE_ART` oder Einhängestelle

## 9. woa-l
- Kurzbefehle (U19, `cls`) im woa-l-Installer übernehmen, nur wo es sie nicht gibt
- woa-l-Installer ruft `install.sh` auf, baut `90-update_briefkasten.sh` aus der Vorlage und legt es mit seinem Melder ab
- Briefkasten-Prüfer: DB-Pfad und Versionsleser reparieren
