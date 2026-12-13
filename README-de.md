# uuo — universal update orchestrator

*English version: [README.md](README.md)*

**Status: 0.1.0, erstes Release** (Fassung in `VERSION`). Das Repo enthält
Design, Roadmap und Changelog sowie Orchestrator, Bibliothek, die
mitgelieferten Module und Tests. Diese sind aus einer laufenden Update-Routine
übernommen und variablisiert, dazu der Installer und die Modulvorlagen
(Stand: [docs/ROADMAP.md](docs/ROADMAP.md)). Installer und Update-Lauf sind
auf einem Raspberry Pi mit DietPi echt gelaufen.

---

## Was das ist

Eine wöchentliche Update- und Sicherungsroutine für Einplatinenrechner
(DietPi/Debian). Sie sichert zuerst, aktualisiert dann das System und
danach jede Software, die ein eigenes Modul mitbringt.

- **Ein Modul ist eine Datei.** uuo liest `modules/` und führt jede
  Datei `NN-<name>.sh` in der Reihenfolge der Zahl aus. Es gibt keine
  Liste, die jemand pflegen muss.
- **Erst sichern.** Scheitert die Sicherung, wartet uuo, versucht eine
  Reparatur (z. B. das Ziel neu einzuhängen) und sichert erneut. Gelingt
  es dann nicht, pausiert uuo alle Updates bis zur Freigabe und meldet
  das laut.
- **Ein gescheitertes Modul hält die Kette nicht an.** Die Ausnahme ist
  die Sicherung. Der Exitcode ist die Zahl der gescheiterten Module.
- **Jeder Lauf wird vollständig protokolliert**, auch bei Erfolg.

## Was uuo mitbringt und was nicht

| Teil | Wo | Inhalt |
|---|---|---|
| Orchestrator | `uuo` | Ablaufsteuerung |
| Bibliothek | `modules/lib_common.sh` | Protokoll, Sicherung, Rollback, Dienstprüfung, apt-Gates |
| Sicherung | `modules/10-update_fullbackup.sh` | Datenstand je Lauf, Vollabbild bei Systemänderung |
| System | `modules/20-update_system.sh` | apt + dietpi-update |
| pishrink | `modules/25-update_pishrink.sh` | hält das Verkleinerungswerkzeug aktuell |
| PC-Teil | `pc/` | verkleinert das Abbild auf einem PC (WSL), nicht auf dem Gerät |
| Installer | `install.sh` | Installation, Übernahme einer bestehenden Routine, Deinstallation |
| Vorlagen | `templates/` | Modul- und Sicherungsvorlage, Cron, Konfiguration, Anmeldemeldung, logrotate |

**Module für eine bestimmte Software (Webserver, Passwortdienst, …)
liefert uuo nicht mit.** Wer uuo nutzt, baut sein Modul aus der Vorlage
und liefert es mit seiner Software aus:

```sh
cp templates/modul.sh.template /opt/uuo/modules/50-update_meinprog.sh
#   im Kopf: uuo-modul: meinprog, uuo-projekt: <projekt>
cp templates/modul.conf.template /etc/uuo/module/meinprog.conf
#   ausfüllen: QUELLE_ART, ZIEL, DIENST, Prüfbefehl, Quelle
```

Der Ablauf (laden → gegen die echte Konfiguration prüfen → sichern →
tauschen → prüfen → ggf. Rollback) steht in der Vorlage und wird nicht
neu geschrieben. Ein
Beispiel ist woa-l mit `90-update_briefkasten.sh`.

## Ordnungszahlen

| Zahl | Zweck |
|---|---|
| `10` | Sicherung, läuft immer zuerst |
| `20–29` | Betriebssystem und Werkzeuge der Sicherung |
| `30–79` | Dienste mit eigenem Binärtausch |
| `90–98` | Module fremder Projekte |
| `99` | reserviert für uuo |

## So baust du ein Modul

uuo bringt drei Module und vier ausgearbeitete Beispiele mit. Alles andere ist
eine Datei, die du schreibst — das ist der Entwurf, keine Lücke: **ein Modul ist
eine Datei** `modules/NN-<name>.sh`, ausgeführt in der Reihenfolge des
Dateinamens. Es gibt kein Register, keine Plugin-Schnittstelle und keinen Dienst,
den man neu starten müsste.

### Was du brauchst

| Teil | Pfad | Zweck |
|---|---|---|
| Gerüst | `templates/modul.sh.template` | Gate → sichern → laden → prüfen → tauschen → prüfen → Rollback bei Fehlschlag. Konfiguration ausfüllen, den Ablauf nicht neu schreiben. |
| Konfiguration | `templates/modul.conf.template` | gehört nach `/etc/uuo/module/<name>.conf` |
| Ausgearbeitete Beispiele | `templates/beispiele/*.conf.example` | caddy, headscale, pihole, vaultwarden — je eine Quellart |
| Bibliothek | `modules/lib_common.sh` | `log`/`log_ok`/`log_warn`/`log_err`, `run`, `backup_file`, `restore_file`, `service_healthy`, `apt_upgrade_available`, `db_sichern_mariadb`, … |

### Fünf Schritte

1. **Ordnungszahl wählen.** `10` Sicherung · `20–29` System und Sicherungswerkzeuge ·
   `30–79` Dienste · `90–98` Module anderer Projekte · `99` für uuo reserviert.
2. **Gerüst kopieren**, z. B. `cp templates/modul.sh.template
   $UUO_HOME/modules/40-update_vaultwarden.sh`, und **nur den Kopf** ausfüllen:
   `# uuo-modul: <name>`, `# uuo-fassung: <x.y.z>`, `# uuo-projekt: <projekt>`.
3. **`/etc/uuo/module/<name>.conf` anlegen** nach `modul.conf.template` und eine
   `QUELLE_ART` wählen: `github-release`, `apt`, `skript` oder `eigener-updater`.
4. **Was deine Software zusätzlich braucht**, gehört in eine der Einhängestellen
   (`update_noetig`, `vor_sicherung`, `pruef_vorbereiten`, `vor_tausch`,
   `nach_tausch`, `zusatz_pruefung`, `nach_rueckweg`) — nie in eine Kopie des
   Ablaufs.
5. **Vor dem nächsten Freitag belegen:**
   ```sh
   uuo --liste            # wird das Modul erkannt, an der richtigen Stelle?
   uuo --trocken          # ganze Kette, ändert nichts
   uuo --nur <name>       # ein Modul echt, die Sicherung läuft trotzdem
   uuo --staende <name>   # was gesichert wurde
   ```
   Exitcodes: `0` in Ordnung / nichts zu tun, `1` Fehler (Bestand unverändert
   oder Rollback gelaufen), `2` Aufruffehler.

### Ein Modul, das nur prüft

Nicht jedes Modul installiert etwas. Ein Modul darf auch nur nachsehen und
melden — ob ein Dienst antwortet, welche Protokollfassung er spricht, wie voll
die Platte ist. Dann braucht es **keine Quellart**: ein gewöhnliches Skript,
`lib_common.sh` eingebunden, `OK`/`WARNUNG`/`FEHLER` ins Protokoll, Exit `0`
oder `1`. Am Gerüst muss dafür nichts geändert werden.

### Für eine KI, die an diesem Repository arbeitet

Ein Agent kann ein Modul selbst bauen. Was er wissen muss — und was er nicht
überspringen darf:

- **Erst `templates/modul.sh.template` und ein Beispiel lesen.** Der Kopf der
  Vorlage nennt die drei Schritte und die Exitcodes; die Beispiele zeigen, wie
  eine ausgefüllte Konfiguration aussieht. Keinen eigenen Ablauf erfinden.
- **Datei schreiben, Rechte setzen.** `chmod 755 modules/NN-update_<name>.sh` —
  uuo erkennt nur ausführbare Dateien, die auf `^[0-9]{2}-[a-z0-9_-]+\.sh$`
  passen.
- **Der Kopf ist die Schnittstelle.** `uuo-modul`, `uuo-fassung` und
  `uuo-projekt` werden von `uuo --liste`, vom Installer („ersetzen oder
  stehen lassen") und vom Deinstaller („meins oder fremd") gelesen. Ein Modul
  mit `uuo-projekt: uuo` wird bei einem Installerlauf ersetzt; eines, das ein
  anderes Projekt nennt, bleibt unangetastet.
- **Bei Inhaltsänderung `uuo-fassung` anheben.** Sonst warnt der Installer
  „geändert ohne neue Fassung", und der Vergleich „vor Ort ist neuer" greift
  nicht mehr.
- **Messen, nicht behaupten.** `log_warn` mit dem gemessenen Wert, `log_err`
  nur bei einem echten Befund. „Nicht messbar" ist nicht „nichts gefunden" —
  sag, welches von beiden es ist.
- **Vor der Behauptung belegen:** `uuo --liste`, `uuo --trocken`, dann ein
  echter Lauf dieses einen Moduls mit `uuo --nur <name>` — und das Protokoll
  lesen (`$UUO_LOG_FILE`), nicht nur den Exitcode.

## Voraussetzungen

bash, sudo, cron, apt. Getestet bisher nur auf dem Gerät, von dem der
Bestand stammt (DietPi, arm64).

## Installation

```sh
sudo bash install.sh --dry-run     # zeigt, was geschähe, ändert nichts
sudo bash install.sh               # installiert bzw. bringt auf den Stand des Repos
sudo bash install.sh --uninstall [--bestand-zurueck]
```

Ein zweiter Lauf ändert nichts. Findet der Installer die alte Routine
(`update_orchestrator.sh` mit fester Modulliste), übernimmt er sie: erst
die Sicherung einzeln, dann den Bestand nach `/var/lib/uuo/vor-uuo-<zeit>/`
sichern, die Module mit Ordnungszahl umbenennen, Cron ersetzen und prüfen,
dass uuo genau dieselben Module erkennt. Sonst geht er den Rückweg.
Protokoll: `/var/lib/uuo/logs/install-<zeit>.log`. Eine vorhandene
`/etc/uuo/uuo.conf` bleibt unverändert.

### Sicherungsziel

Nicht jeder hat ein NAS. Der Installer fragt am Terminal, wohin gesichert
wird, und prüft das Ziel, bevor er etwas einträgt (Probedatei schreiben
und lesen):

| Ziel | Angaben ohne Terminal |
|---|---|
| `smb` (NAS) | `UUO_ZIEL_HOST`, `UUO_ZIEL_FREIGABE`, `UUO_ZIEL_CRED` (Zugangsdatei, 0600) |
| `usb` (Datenträger) | `UUO_ZIEL_UUID` (`lsblk -o NAME,UUID`) |
| `lokal` (Verzeichnis) | `UUO_ZIEL_VERZ` |

Einhängestelle für `smb` und `usb`: `/mnt/uuo-ziel`, änderbar mit `UUO_ZIEL_MNT`.

```sh
sudo UUO_ZIEL_UUID=<uuid> bash install.sh --ziel usb
sudo bash install.sh --ziel-neu     # Ziel neu wählen, die alte Konfiguration wird gesichert
```

Ein Ziel wird nie geraten: Ohne Angabe richtet der Installer keines ein,
und uuo pausiert die Updates, bis eines gewählt ist. Ein Verzeichnis auf
der SD-Karte des Systems geht, schützt aber nicht gegen den Ausfall der
Karte. Das PC-Teil (`pc/`) arbeitet nur mit einem NAS.

## Aufruf

```sh
DRY_RUN=1 bash uuo                 # Trockenlauf, ändert nichts
DRY_RUN=1 MODULES="system" bash uuo
bash uuo                           # scharf
```

Weitere Schalter: `--nur caddy,system` (die Sicherung läuft trotzdem
zuerst), `--ohne-sicherung`, `--liste`, `--version`, `--freigeben`
(hebt die Pause nach gescheiterter Sicherung auf, rc 10),
`--quittieren` (Meldung beim Anmelden als gelesen markieren),
`--erzwingen caddy` (Neubezug auch bei gleicher Fassung),
`--staende caddy` und `--rollback caddy [stand]` (Sicherungen eines
Moduls zeigen bzw. zurückholen), `--aufraeumen` (Platz schaffen, lässt
stehen, was ein Lauf braucht), `--herunterfahren [--neustart]` bzw. `sd`. Läuft uuo schon,
endet ein zweiter Aufruf mit rc 75.

Tests: lokal `bash tests/betroffen.sh` (nur was die Änderung berührt; Gegenproben nur für neue oder geänderte Tests). Die ganze Suite `bash tests/alle.sh` läuft in der GitHub-CI.

## Dokumente

- [docs/DESIGN.md](docs/DESIGN.md): Entscheidungen und Regeln
- [docs/ROADMAP.md](docs/ROADMAP.md): was noch fehlt
- [CHANGELOG.md](CHANGELOG.md): was sich geändert hat
