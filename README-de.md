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
