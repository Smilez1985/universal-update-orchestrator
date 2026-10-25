# universal-update-orchestrator (uuo) — Design

Stand: 09.10.2026, Blaupause vor dem ersten Code. Grundlage ist die
Faktenaufnahme vom selben Tag (Bestand auf dem Host-Gerät, Fix-Paket
20261003, Läufe 12.09.–09.10.) und die Entscheidungen des Projektinhabers.
Was hier **Vorschlag** heißt, ist nicht entschieden.

Wer etwas ändert, das hier beschrieben ist, ändert **zuerst dieses
Dokument**.

---

## 1. Was uuo ist

uuo führt auf einem Linux-Rechner der Reihe nach **Module** aus. Jedes
Modul aktualisiert eine Software (System, Pi-hole, Vaultwarden, …)
oder sichert das System. uuo selbst weiß nichts über diese Software.
Es findet die Module, sorgt für die Reihenfolge, für Sicherung vor
Tausch, für Sperre, Protokoll und Meldung.

Herkunft: die Updateroutine, die seit 12.09.2026 auf dem Host-Gerät
läuft (`update_orchestrator.sh` + `modules/` + `lib_common.sh`). uuo
erfindet nichts neu. Es macht aus dieser Routine ein eigenes Repo,
ersetzt feste Werte durch Variablen und ersetzt die feste Modulliste
durch Erkennung.

**Nicht Aufgabe von uuo:** Pakete eines bestimmten Projekts kennen.
Ein Projekt (z. B. woa-l) liefert sein Modul selbst und legt es ab.

---

## 2. Tragende Entscheidungen

| Nr | Entscheidung | Quelle |
|---|---|---|
| E1 | Eigenes Repo, Name `universal-update-orchestrator` | Entscheidung 02.10., 04.10., 09.10. |
| E2 | Eigener Installer **und** Uninstaller | Entscheidung 03.10. (Installer), 09.10. (Uninstaller) |
| E3 | Ein Projekt legt nur sein Modul in den Modulordner, uuo erkennt es | Entscheidung 09.10.; woa-l A10b/A16a |
| E4 | Reihenfolge = vorangestellte Zahl im Dateinamen (`10-…`, `20-…`) | Entscheidung 09.10. |
| E5 | Bestandsmodule behalten ihren Namen und bekommen die Zahl vorangestellt | Entscheidung 09.10. |
| E6 | Scheitert die Sicherung: warten, reparieren, erneut versuchen; erst dann Updates pausieren und laut melden | Entscheidung 09.10. |
| E7 | Protokolliert wird **immer alles**. Meldung über woa-l, wenn vorhanden; sonst in der Shell beim nächsten Anmelden | Entscheidung 09.10. |
| E8 | Der Installer eines Projekts ruft den uuo-Installer auf und füllt dessen Variablen | Entscheidung 03.10. |
| E9 | uuo bringt nur die **nötigen** Module mit (Systemupdate, Sicherung, pishrink). Module für eine bestimmte Software (caddy, vaultwarden, …) stehen im Repo **nur als Vorlage**; wer uuo nutzt, baut sein Modul daraus, indem er die Variablen ausfüllt, und liefert es mit seiner Software aus | Entscheidung 03.10., präzisiert 09.10. |
| E10 | Was heute auf dem Host-Gerät läuft, ist die Quelle: Orchestrator, Bibliothek und die nötigen Module werden variablisiert übernommen, die Softwaremodule werden zu Vorlagen | Entscheidung 09.10. |

**Verworfen:** `module.d/` mit einer Reihenfolge-Datei, die Installer
bearbeiten, und „Modul hinzufügen/entfernen mit Besitzer-Manifest“
(Entwurf vom 03.10.). Das war nie freigegeben und widerspricht E3/E4:
Eine gemeinsam beschriebene Liste ist genau die Stelle, an der sich
zwei Installer gegenseitig die Einträge überschreiben.

---

## 3. Modulerkennung (E3, E4, E5)

### Regel U1 — Ein Modul ist eine Datei, kein Eintrag

uuo liest beim Start das Modulverzeichnis `$UUO_HOME/modules/`. Modul
ist jede **reguläre, ausführbare** Datei, deren Name dem Muster folgt:

```
NN-<name>.sh        NN = zwei Ziffern, <name> = [a-z0-9_-]+
```

Sortiert wird mit `LC_ALL=C sort` über den ganzen Dateinamen. Was dem
Muster nicht folgt (`lib_common.sh`, `*.conf.example`, `*.vor-*`,
`*.vorlage-fuer-pc`, Sicherungen), ist kein Modul und wird ignoriert —
aber **im Protokoll aufgezählt** („nicht als Modul erkannt: …“), damit
ein falsch benanntes Modul nicht still fehlt.

Grund, gemessen: Im Bestand stand die Liste fest im Code
(`update_orchestrator.sh:31`), fünfmal von Hand geändert (Sicherungen
22.09.–30.09.). Jede neue Software hieß: fremde Zeile bearbeiten.

### Regel U2 — Bereiche der Ordnungszahl

| Bereich | Zweck | Bestand |
|---|---|---|
| `10` | Sicherung (Rollback-Anker), muss zuerst | `10-update_fullbackup.sh` |
| `20` | Betriebssystem | `20-update_system.sh` |
| `30–79` | Dienste mit eigenem Binärtausch | `30-update_pihole.sh`, `40-update_vaultwarden.sh`, `50-update_caddy.sh`, `60-update_headscale.sh` |
| `80–89` | frei | — |
| `90–98` | Module fremder Projekte | `90-update_briefkasten.sh` (woa-l) |
| `99` | reserviert für uuo (Zustand melden, siehe U9) | — |

Gleiche Zahl bei zwei Modulen ist erlaubt; dann entscheidet der Name.
Die Zuordnung der Bestandsmodule ist die heutige Reihenfolge
(`fullbackup system pihole vaultwarden caddy headscale briefkasten`).

### Regel U3 — Der Modulkopf sagt, wer es ist

Jedes Modul trägt in den ersten 20 Zeilen:

```
# uuo-modul:   <name>
# uuo-fassung: <x.y.z>
# uuo-projekt: <projekt, das es liefert>     (z. B. uuo, woa-l)
# uuo-rolle:   sicherung                     (nur beim Sicherungsmodul)
```

Fassung: Ein Installer ersetzt **nur ein Modul seines Projekts** und
nur, wenn die vorgefundene Fassung älter ist (woa-l A10c). Vergleich
mit `sort -V`. Fehlt der Kopf, behandelt uuo das Modul wie bisher
(läuft), meldet aber „ohne Kopf“ im Protokoll. Gemessen: 0 von 7
Bestandsmodulen tragen heute eine Fassung.

`uuo-projekt` ist kein Besitzer-Manifest an zentraler Stelle, sondern
steht in der Datei selbst. Der Uninstaller eines Projekts entfernt
damit nur, was in seinem Kopf seinen Namen trägt.

### Regel U4 — Auswahl einzelner Module umgeht nie die Sicherung

Heute entfällt mit `MODULES="system caddy"` auch die Sicherung —
wortlos (woa-l ROADMAP). In uuo:

- `uuo --nur caddy,system` wählt Module über `uuo-modul`; der
  nummerierte Dateiname (`50-update_caddy`) gilt ebenso (woa-l A16b:
  beide Schreibweisen).
- Das Modul mit `uuo-rolle: sicherung` läuft **trotzdem** zuerst.
- Abschalten nur ausdrücklich: `--ohne-sicherung`. Das steht als
  WARNUNG im Protokoll und in der Meldung.
- `MODULES=` aus dem Bestand bleibt als Umgebungsvariable lesbar und
  bedeutet dasselbe wie `--nur`, damit vorhandene Aufrufe nicht brechen.

---

## 4. Schnittstelle Modul ↔ uuo

Übernommen aus dem Bestand, weil sie trägt:

| Aspekt | Regel |
|---|---|
| Aufruf | eigener Prozess `bash <modul>`, ohne Argumente im Normallauf |
| Übergabe | Umgebung: `UUO_LOG_FILE`, `UUO_BACKUP_DIR`, `UUO_DRY_RUN`, `UUO_TMP`; dazu die alten Namen `LOG_FILE`, `BACKUP_DIR`, `DRY_RUN`, damit Bestandsmodule unverändert laufen |
| Bibliothek | `lib_common.sh` liegt im Modulverzeichnis; jedes Modul bindet sie relativ zu sich selbst ein (wie heute) |
| Ergebnis | Exitcode, siehe unten |
| Shell | bash, Voraussetzung (Bestand nutzt durchgehend Arrays, `<<<`, `>(…)`; E10) |

Exitcodes:

| rc | Bedeutung |
|---|---|
| 0 | OK oder nichts zu tun |
| 1–9 | Fehler; Rollback gelaufen oder nicht nötig. Kette läuft weiter |
| 10 | nur Sicherungsmodul: **kein Rollback-Anker** — Sicherung ganz gescheitert (U5) |
| 11 | nur Sicherungsmodul: Teilsicherung steht (z. B. Datenstand ja, Vollimage nein). Kette läuft weiter, WARNUNG |

Exitcodes des Orchestrators: 0 alles sauber, N = Zahl gescheiterter
Module, 2 Aufruffehler, 75 läuft bereits (Sperre belegt).

Optional: Ein Modul versteht `--reparieren` (U5) und `--zustand` (U9);
Module aus der Vorlage zusätzlich `--staende` und `--rollback [stand]`
(U16). rc 2 heißt dort „Aufruffehler bzw. Befehl unbekannt“.
Versteht es sie nicht, endet es mit rc ≠ 0 bzw. ohne Ausgabe — uuo
wertet das als „kann ich nicht“, nicht als Fehler.

Im Bestand kannte fullbackup nur 0/1 und unterschied „ganz gescheitert“
nicht von „Teilsicherung“. In uuo gilt: Alles, was vor dem geschriebenen
Datenstand scheitert (Vorprüfung, NAS, Snapshots, Archiv), ist rc 10;
alles danach (Vollimage) ist rc 11. Die Grenze ist der Datenstand, weil
er der Rückfallpunkt für die folgenden Module ist.

---

## 5. Sicherung als Sperre (E6)

### Regel U5 — Erst reparieren, dann pausieren, dann laut

Ablauf, wenn das Sicherungsmodul rc 10 liefert:

1. **Warten** `UUO_SICHERUNG_WARTEN_S` (Vorgabe 300 s). Ein NAS, das
   gerade aufwacht, ist der häufigste Fall.
2. **Reparieren:** Sicherungsmodul mit `--reparieren` aufrufen. Das
   Modul prüft sein Ziel und stellt es wieder her, soweit es kann
   (fullbackup: Port 445 erreichbar? Freigabe neu einhängen,
   Zugangsdatei lesbar?). Was es tat, protokolliert es.
3. **Erneut sichern.** Schritte 1–3 bis `UUO_SICHERUNG_VERSUCHE`
   (Vorgabe 3).
4. Bleibt es bei rc 10: **Updates pausieren.** Kein weiteres Modul
   läuft. uuo schreibt `$UUO_STATE/pausiert` (Zeit, Grund, letzte
   Meldung des Moduls) und meldet laut (U7). Exitcode des Laufs: 10.

Das ist eine bewusste Abweichung von woa-l A16b („Fehlerverhalten
bleibt“): Für jedes andere Modul gilt weiter, dass die Kette
weiterläuft. Nur das Sicherungsmodul hält sie an (E6).

Der pausierte Zustand gilt **bis zur Freigabe**: Solange
`$UUO_STATE/pausiert` besteht, startet kein geplanter Lauf ein
Update-Modul; er protokolliert nur „pausiert seit …“ und meldet erneut.
Freigegeben wird mit `uuo --freigeben` (entfernt die Marke, vermerkt es
im Protokoll). Grund: Entscheidung 09.10. „als letzter Schutz komplett
pausiert“. Ein Lauf, der es eine Woche später blind noch einmal
versucht, wäre kein letzter Schutz.

Grund, gemessen: Am 22.09. 20:17 scheiterte fullbackup ganz („Ohne
NAS kein Backup“); wären weitere Module ausgewählt gewesen, hätten sie
ohne Anker getauscht. Am 02.10. lief die Kette nach gescheiterter
Sicherung weiter und tauschte system, pihole, vaultwarden.

Das Fix-Paket 20261003 hat innerhalb von fullbackup schon
Wiederholungen für die Übertragung (`UEB_VERSUCHE`, `UEB_WARTEN_S`).
U5 ersetzt sie nicht; U5 ist die Stufe darüber.

### Regel U17 — Das Sicherungsziel wählt der Nutzer, nicht das Repo

Nicht jeder hat ein NAS. Das Ziel der Sicherung ist eine **Art** plus
Angaben, beides in der Konfiguration, nie im Code (Entscheidung 10.10.):

| `ZIEL_ART` | Angaben | Einhängen | Prüfen (`ziel_pruefen`) | Reparieren |
|---|---|---|---|---|
| `smb` | `NAS_HOST`, `NAS_SHARE`, `NAS_VERS`, `NAS_CRED` (Datei 0600) | je Lauf, danach aushängen | Port 445, Freigabe eingehängt, Probedatei geschrieben **und** gelesen | neu einhängen |
| `usb` | `ZIEL_UUID` (Dateisystem-UUID, nie `/dev/sdX`), `ZIEL_MNT` | je Lauf, danach aushängen | Gerät mit dieser UUID vorhanden, eingehängt, Probedatei | neu einhängen |
| `lokal` | `ZIEL_VERZ` (vorhandenes Verzeichnis) | — | beschreibbar, Probedatei, liegt **nicht** im gesicherten Bereich | — |

- **`lokal` auf demselben Datenträger** wie das System (SD-Karte, eMMC)
  ist erlaubt, aber keine Sicherung gegen den Ausfall dieses Datenträgers.
  Installer und jeder Lauf sagen das als WARNUNG, gemessen über das
  Gerät hinter `/` und hinter `ZIEL_VERZ` (`findmnt`), nicht über den Pfad.
- `usb` hängt über die UUID ein, weil sich die Gerätenamen beim
  Umstecken ändern. Ein USB-Ziel, das beim Lauf fehlt, ist rc 10 wie ein
  NAS, das nicht antwortet (U5: warten, reparieren, pausieren).
- Das Ziel wird je Lauf eingehängt und danach wieder ausgehängt (`smb`,
  `usb`). Ein Ziel, das der gesicherte Rechner dauerhaft beschreiben kann,
  ist keine Sicherung.

**Keine Daten des Entwicklers im Repo** (U10, U15): Adressen, Freigaben,
Ordnernamen, UUIDs, Benutzer stehen nur in `*.example` als Platzhalter
(`192.0.2.10` = Dokumentationsnetz, `<freigabe>`). Echte Werte entstehen
erst auf dem Gerät, durch den Installer.

**Der Installer fragt das Ziel ab** (U11):

- Am Terminal: Art wählen, Angaben abfragen, für `usb` die vorhandenen
  Datenträger zur Auswahl zeigen (`lsblk -o NAME,SIZE,FSTYPE,UUID,LABEL`,
  ohne den Systemdatenträger). Für `smb` Benutzer und Passwort abfragen
  (Passwort ohne Echo) und als Zugangsdatei 0600 root:root schreiben. Das
  Passwort erscheint weder im Protokoll noch in der Konfiguration. Über
  die Umgebung kommt nie ein Passwort, nur der Pfad einer vorhandenen
  Zugangsdatei (`UUO_ZIEL_CRED`).
- Die Konfiguration bekommt 0640 root:<Gruppe des uuo-Benutzers>, wie im
  Bestand (die Routine läuft nicht als root und muss sie lesen).
- Ohne Terminal (Projekt-Installer, E8): dieselben Angaben als Optionen
  bzw. Umgebung (`--ziel smb|usb|lokal`, `UUO_ZIEL_*`). Die
  Einhängestelle für `smb`/`usb` ist `/mnt/uuo-ziel`, änderbar mit
  `UUO_ZIEL_MNT` (die Tests legen sie in ihren Wegwerf-Ordner: als
  Nicht-root ist `/mnt` nicht beschreibbar, als root bliebe sie liegen —
  gemessen in der GitHub-CI am 25.10.). Fehlt eine
  Pflichtangabe, bricht der Installer mit Namen ab. **Es gibt keine
  Vorgabe für das Ziel**: Ein geratenes Ziel wäre eine Sicherung, die
  woanders landet als gedacht.
- Vor dem Schreiben der Konfiguration prüft der Installer das Ziel mit dem
  Sicherungsmodul selbst (`--reparieren` gegen eine vorläufige
  Konfiguration: erreichbar, eingehängt, Probedatei geschrieben und
  gelesen), nicht mit einem Nachbau. Als geprüft gilt nur rc 0 **mit**
  der Probedatei-Meldung. Scheitert das, schreibt er nichts und nennt den
  Grund.
- Eine vorhandene Konfiguration bleibt unverändert. Ändern mit
  `install.sh --ziel-neu`: Die alte Konfiguration wird vorher gesichert.
- Eine vorhandene `/etc/backup/fullbackup.conf` ohne `ZIEL_ART`, aber mit
  `NAS_HOST`, stammt von vor U17 und gilt als `smb` (das Modul sagt das im
  Protokoll). Sie wird nicht umgeschrieben, gefragt wird nicht. Ein
  Versionssprung bricht keine laufende Installation.

**Das PC-Teil (`pc/`) braucht ein Ziel, das der PC erreicht.** Mit `smb`
liest es die Vollimages von der Freigabe. Mit `usb` oder `lokal` gibt es
diesen Weg nicht; der Installer sagt das, und das PC-Teil bleibt
ungenutzt, bis ein Weg beschrieben ist.

**Namen der Sicherungen kommen vom Host-Gerät, nicht aus dem Repo**
(Entscheidung 11.10.). Was das ganze Gerät sichert, trägt den Namen des
Geräts: `HOST_NAME`, Vorgabe `hostname -s`, auf `[A-Za-z0-9._-]`
bereinigt; bleibt nichts übrig, bricht die Sicherung mit rc 10 ab statt
einen Namen zu raten.

| Was | Name |
|---|---|
| Arbeits-Image (lokal, `WORK_DIR`) | `IMG_NAME`, Vorgabe `<HOST_NAME>.img` |
| Datenstand | `<HOST_NAME>-data-<stempel>.tgz` |
| Vollimage | `<HOST_NAME>-<stempel>.img` |

- Die Historie räumt nur Dateien mit **genau diesem Muster** weg
  (`<HOST_NAME>-` + Stempel `JJJJMMTT-HHMMSS`), nicht `<HOST_NAME>-*`.
  Sonst löschte die Sicherung von `a` auf einem gemeinsamen Ziel die von
  `a-2`. Solange der Name fest war, konnte das nicht vorkommen; mit dem
  Gerätenamen kann es.
- Pfade unter `/etc/pihole` u. Ä. in den Datenpfaden meinen die Software
  Pi-hole, nicht das Gerät, und bleiben.
- Bestand: Eine Konfiguration mit `IMG_NAME` behält ihren Wert, nichts
  wird umbenannt. Ändert sich der Gerätename, beginnt eine neue Historie
  unter dem neuen Namen; die alte bleibt liegen und wird nicht gelöscht
  (eine Sicherung löscht nichts, was sie nicht sicher als ihre erkennt).
- Das PC-Teil heißt `pi-shrink` (es schrumpft die Abbilder, mit Pi-hole
  hat es nichts zu tun). Es liest `/etc/pi-shrink.conf`; fehlt die, nimmt
  es `/etc/pihole-shrink.conf` von vor dem 11.10. und sagt das im
  Protokoll. Gleiches für die Zugangsdatei. Ein eingerichteter PC läuft
  so ohne Handgriff weiter.

---

## 6. Protokoll und Meldung (E7)

### Regel U6 — Jeder Lauf schreibt alles, auch Erfolg

Ein Lauf schreibt in `$UUO_LOG_FILE` (Vorgabe im Bestand:
`/mnt/dietpi_userdata/logs/dietpi_safe_sync.log`, **nicht** in einem
tmpfs — `/var/log` wird von DietPi-RAMlog stündlich geleert):

- Kopf: Zeitstempel mit Zeitzone, uuo-Fassung, Rechner, Distribution,
  Benutzer, Aufrufart (cron/Hand), gewählte Optionen
- erkannte Module mit Fassung und Projekt; nicht erkannte Dateien
- je Modul: Start, Ende, **Laufzeit**, rc, Rollback ja/nein
- Bilanz: Tabelle wie heute (`name: OK|FEHLER rc=N`), dazu Laufzeit
  gesamt und ob pausiert

Format der Zeile bleibt wie im Bestand
(`YYYY-MM-DD HH:MM:SS - [TAG] [OK|WARNUNG|FEHLER] text`), damit alte
und neue Läufe in einer Datei lesbar bleiben. Zeitzone steht einmal im
Kopf (gemessen: native Logs schreiben UTC, Dateizeiten Ortszeit — wer
nach Zeit auswertet, muss sie kennen).

Logrotation bringt uuo mit (`templates/uuo.logrotate.template`, von
`install.sh` nach `/etc/logrotate.d/uuo`: monatlich, 12 behalten,
`copytruncate`, weil Cron und uuo mit `>>` anhängen).

Rollback ja/nein: uuo gibt jedem Modul eine leere Markendatei
(`UUO_ROLLBACK_MARKE`) mit. `restore_file`, `restore_tree` und der
gestufte Rollback der Vorlage tragen dort `gelungen` bzw. `misslungen`
ein; die letzte Zeile gilt (Stufe 1 kann scheitern, Stufe 2 gelingen).
Die Bilanz hängt „Rollback gelungen“ bzw. „Rollback MISSLUNGEN“ an die
Zeile des Moduls; ohne Eintrag steht nichts. Bestandsmodule bekommen
die Angabe, sobald sie die Bibliothek benutzen — eigene Rückwege ohne
die Bibliothek bleiben unsichtbar.

### Regel U7 — Meldung: über woa-l, sonst beim nächsten Anmelden

Gemeldet wird bei: Lauf mit Fehler, pausiert (U5), **gleicher Fehler
desselben Moduls im zweiten Lauf in Folge** (headscale scheiterte am
25.09. und 02.10. mit derselben Meldung, niemand merkte es).

Meldewege sind — wie Module — **Dateien in einem Verzeichnis**:
`$UUO_HOME/melder/NN-<name>.sh`. uuo ruft jeden Melder mit Betreff und
Textdatei auf. Ein Projekt, das melden kann, legt seinen Melder ab:
woa-l legt `50-woa-l.sh` (Post über den Briefkasten). Damit kennt uuo
woa-l nicht, und woa-l bearbeitet keine Liste.

**Immer vorhanden, unabhängig von Meldern:** Die Meldung wird nach
`$UUO_STATE/meldung` geschrieben. Eine offene Meldung wird nicht
überschrieben, die neue kommt dazu. `uuo-meldung.sh` zeigt sie bei
jeder Anmeldung in der Shell, bis sie quittiert ist
(`uuo --quittieren`). So erscheint sie auch nach einem Neustart beim
ersten Anmelden in der DietPi-Shell.

Ort des Anmelde-Skripts: Auf DietPi `/etc/bashrc.d/` (gemessen: DietPi
liest es aus `/etc/bash.bashrc` bei jeder interaktiven bash, auch ohne
Login-Shell), sonst `/etc/profile.d/`.

Wiederholung: uuo hält die Fehler des Laufs als `<modul> <rc>` in
`$UUO_STATE/letzte-fehler`. Gleiches Modul mit gleichem rc im nächsten
Lauf wird als „zum zweiten Mal in Folge“ gemeldet. Ein anderer rc ist
eine neue Ursache, keine Wiederholung.

Scheitert ein Melder, steht das im Protokoll, und die Shell-Meldung
bleibt. Eine Meldung, die nirgends ankam, gilt nicht als gemeldet.

Der DietPi-Banner (`dietpi-banner`) hat nur feste Bausteine und eigene
Befehle über ein Menü; `/etc/bashrc.d/` ist der vorgesehene Ort für
eigene Skripte.

---

## 7. Ablauf eines Laufs

1. Sperre: `flock -n $UUO_LOCK` **im Skript selbst**. Heute sperrt nur
   der Cron-Eintrag; ein Handlauf umgeht sie.
2. Protokollkopf (U6).
3. Module erkennen (U1), Auswahl anwenden (U4).
4. Sicherungsmodul, ggf. U5.
5. Übrige Module der Reihe nach. Ein Fehler hält die Kette nicht an
   (Bestand, bewährt).
6. Zustand (U9).
7. Bilanz, Meldung (U7). Exitcode = Zahl der Module mit Fehler, oder
   10 bei Pause.

---

## 8. Betrieb und Sicherheit

### Regel U8 — Kein Tausch eines laufenden Skripts an Ort und Stelle

Installer und Module ersetzen Dateien über eine Nebendatei im selben
Verzeichnis und `mv` (atomar). Grund, gemessen zweifach: eine laufende
bash liest ihr Skript stückweise und läuft sonst halb alt, halb neu
(gemessen); ein laufendes Binary lässt sich nicht überschreiben (ETXTBSY,
erster Rollback-Test 22.09.). Reihenfolge bei Diensten:
**stoppen → sichern → tauschen → starten → prüfen**.

### Regel U9 — Am Ende steht der Zustand, nicht der Exitcode

Nach den Modulen ruft uuo jedes Modul mit `--zustand` auf (Software,
Fassung, Dienst läuft ja/nein) und schreibt die Antworten in die
Bilanz. Grund: Ein Exitcode 0 belegt nicht, dass der Dienst danach
läuft — ein Neustart reißt Dienste ab, die keinen Autostart haben
(gemessen). Wer `--zustand` nicht kann, erscheint als „kein
Zustand“.

### Regel U10 — Keine Geheimnisse in uuo

Zugangsdaten bleiben, wo sie heute liegen (`/etc/backup/nas.cred`
0600, Drop-ins der Dienste). uuo und seine Module lesen sie, schreiben
sie nie ins Protokoll. Im Repo stehen nur `*.example` mit
Platzhaltern. Vor jedem Push: Scan (repo-hygiene).

Geheimnisse gehören nicht in `Environment=` einer systemd-Unit: Dort
sind sie per `systemctl show` für jeden Benutzer lesbar. Die Vorlage
liest sie aus einer Datei mit 0600.

### Regel U14 — Leitlinien für Module (stehen in der Vorlage)

Aus der Auswertung des Laufs vom 02.10. (3 von 7 rot) und den Fixen
vom 03.10. Die Vorlage setzt sie um; wer ein Modul daraus baut, erbt sie:

1. **Gate → sichern → laden → gegen die echte Konfiguration prüfen →
   tauschen.** Gesichert wird, sobald feststeht, dass es etwas zu tun
   gibt — vor dem Laden, nicht erst nach der Prüfung. Bricht ein Lauf
   zwischen Prüfung und Sicherung ab, gäbe es sonst nur die Sicherung
   der Vorwoche. Scheitert Laden oder Prüfen, bleibt die frische
   Sicherung liegen (`BACKUP_KEEP` räumt); der Bestand bleibt
   unverändert (caddy und headscale am 02.10.). Entscheidung 10.10.;
   die frühere Reihenfolge „laden → prüfen → sichern“ ist ersetzt.
   **„Neuester“ heißt: jüngster Stempel im Namen**, nicht jüngstes
   Dateidatum. Das gilt für `--staende`, die Vorgabe von `--rollback`
   und das Aufräumen (`BACKUP_KEEP`, `TREE_BACKUP_KEEP`, Datenbank-Dumps;
   `nach_stempel`/`behalte` in der Bibliothek). Grund, gemessen auf dem
   Host-Gerät am 16.10.: `cp -a` erhält das Datum des gesicherten
   Programms, headscale-Pakete tragen 1980. Nach Dateidatum stand eine
   frische Sicherung hinten — das Aufräumen hätte genau sie gelöscht,
   und ein Rollback ohne Stand hätte einen alten Stand genommen.
2. **Prüfen als Dienstbenutzer**, auf einer Kopie in `$UUO_TMP`.
   Gemessen: `caddy validate` als `dietpi` scheiterte an den
   Leserechten und wurde als „Konfiguration abgelehnt“ gemeldet.
   Die Kopie bekommt Eigentümer und Rechte des Originals, ihr Ordner
   die des Ordners, in dem das Original liegt: Was der Dienstbenutzer
   dort ausführen darf, darf er hier — nicht mehr, nicht weniger. Vor
   der Prüfung wird gemessen, ob er die Kopie ausführen kann; wenn
   nicht, nennt die Meldung die Rechte und nicht „Konfiguration
   abgelehnt“ (gemessen 10.10.: ein Ordner mit 0700 auf dem Weg, und
   der Fehler lautete auf die Konfiguration).
3. **Feste Pfade statt `find | head -1`**, dazu prüfen, ob die Datei
   wirklich ein ELF ist. Gemessen: Der Treffer war eine Textdatei
   (rc 127), gemeldet als „falsche Architektur?“.
4. **Keine Vermutung in eine Fehlermeldung.** Ins Protokoll gehört die
   Ausgabe des gescheiterten Befehls und sein rc.
5. **Große Übertragungen in Abschnitten**, je Abschnitt wiederholbar,
   in eine `.part`-Datei; umbenannt wird erst nach der Größenprüfung.
   Gemessen: `cp` über CIFS brach nach 30 min ab (EAGAIN).
6. **Zustandsmarken zuletzt schreiben**, nach dem letzten Schritt, der
   scheitern kann (`.systemstand` in fullbackup).
7. **Kann ein Modul die eigene Fassung nicht ermitteln, ist das ein
   Befund** und kein OK (`installiert: unbekannt` beim Briefkasten).

### Regel U18 — Rechte setzt der Installer, nicht das Modul im Lauf

Leitbild: **Der Orchestrator ist der Installer, die Module füttern ihn.**
Ein Modul sagt, was es braucht (Ziel, Dienst, Dienstbenutzer, Prüfung);
Verzeichnisse, Eigentümer und Rechte, die über einen Lauf hinaus
bestehen, legt `install.sh` an und stellt sie bei jedem Lauf wieder
her. Ein Modul, das sich seine Rechte im Lauf selbst zurechtbiegt,
verdeckt den Fehler, bis er im ungünstigsten Moment auftaucht.

- Arbeitsverzeichnis `UUO_TMP` (Vorgabe `$UUO_STATE/tmp`): angelegt vom
  Installer, Eigentümer `UUO_BENUTZER`, Rechte **0711** — ein
  Dienstbenutzer kommt bis zu seiner Prüfkopie durch, auflisten kann er
  den Ordner nicht. Jeder Ordner darüber muss durchlaufbar sein; der
  Installer prüft das und warnt.
- Rechte setzt der Installer nur auf einen Ordner unter `UUO_STATE`.
  Zeigt `UUO_TMP` woandershin (alte Konfiguration mit `/var/tmp`, ein
  Ordner des Nutzers), bleibt er unverändert: `chmod 0711` auf
  `/var/tmp` nähme allen anderen Programmen ihr Temp-Verzeichnis. Eine
  bestehende Installation mit `/var/tmp` läuft weiter (1777 ist
  durchlaufbar).

### Regel U19 — Kurzbefehle, die in alle Repos gehören

Befehle, die sich auf den Geräten bewährt haben und nicht an ein Repo
gebunden sind, liefert jedes unserer Repos mit, das eine Shell
einrichtet — **nur, wenn es sie auf dem System noch nicht gibt**.
Ein Alias, eine Funktion oder ein Programm gleichen Namens bleibt
unberührt.

| Befehl | Wirkung |
|---|---|
| `cls` | `clear` |

uuo legt sie über `templates/kurzbefehle.sh` nach `/etc/bashrc.d/`
bzw. `/etc/profile.d/`; der Uninstaller entfernt die Datei.

| `sd` | `uuo --herunterfahren` (U20) |

Aus der Bestandsaufnahme des Host-Geräts (10.10.) übernommen, mit Variablen
statt fester Werte: `pi-cleanup` → `uuo --aufraeumen`,
`safe-shutdown.sh` (`sd`) → `uuo --herunterfahren` (beide U20);
`pihole-rollback` → `uuo --rollback <modul>` (U16). Nicht übernommen:
`pruefe_archiv.sh` (einmalig, feste NAS-Adresse).

### Regel U20 — Aufräumen und Herunterfahren: was fest war, wird Variable

**Aufräumen weiß, was ein Lauf gerade braucht.** `/var/tmp` ist der
richtige Ort für die Datenbank-Snapshots der Sicherung: Platte statt
tmpfs, und nach der Übertragung aufs Ziel werden sie entfernt
(`SNAP_BASIS`, Vorgabe `/var/tmp`). Dass `pi-cleanup` `/var/tmp`
vollständig leerte, war deshalb fallabhängig: ohne Lauf richtig, mit
Lauf zerstörerisch. `uuo --aufraeumen` entscheidet je Eintrag:

- bleibt **immer**: das Arbeitsverzeichnis `UUO_TMP` (auch wenn es
  in einem Temp-Ordner liegt), `systemd-private-*` (PrivateTmp der
  Dienste; gemessen: caddy, vaultwarden, headscale, briefkasten haben
  es), Sockets, Sperren, alles, worin ein Prozess eine Datei offen hat
  oder steht, alles, dessen jüngster Inhalt jünger ist als
  `UUO_AUFRAEUMEN_ALTER_MIN` (Vorgabe 60)
- bleibt **während eines uuo-Laufs** (Sperre belegt): `uuo-*`, `uuo.*`,
  `fullbackup-snap.*`. Ohne Lauf sind es Reste eines abgebrochenen
  Laufs und gehen mit.
- „Offen“ wird über `/proc/*/fd` und `cwd` ermittelt, zusätzlich über
  Gerät:Inode. Gemessen: Unter PRoot kürzt der Link lange Pfade ab,
  die Inode bleibt richtig. `fuser` stapelweise über `xargs` taugt
  nicht — `xargs` meldet 123, sobald ein Teilaufruf nichts findet.
- `uuo --aufraeumen` nimmt selbst die uuo-Sperre; läuft ein Update,
  endet es mit rc 75 und tut nichts.
- Was es tut, steht in `uuo.conf` (`UUO_AUFRAEUMEN_*`): Temp-Ordner,
  Alter, Journal (`7d`, leer = aus), apt, rotierte Logs, Cache-Ordner.
  **Shell-Verläufe löschen ist opt-in** (`UUO_AUFRAEUMEN_HISTORY=1`):
  Der Verlauf ist oft das einzige Protokoll einer Handarbeit.

**Herunterfahren nennt keine Dienste fest.** `uuo --herunterfahren
[--neustart]` stoppt die Dienste aus `UUO_HERUNTERFAHREN_DIENSTE` in
dieser Reihenfolge; leer = die laufenden aus
`UUO_HERUNTERFAHREN_KANDIDATEN`. Nicht vorhandene oder gestoppte
werden übersprungen. Während eines uuo-Laufs fährt es nicht herunter
(rc 75) — ein Update, das mitten im Tausch abbricht, hinterlässt
einen halben Stand; erzwingen nur mit `--trotzdem`.

### Regel U15 — Was ins Repo darf

Im Repo stehen Orchestrator, Bibliothek, Installer und Vorlagen —
**neutral**, mit Variablen und Platzhaltern. Gerätenamen, Adressen,
DuckDNS-Namen, Freigaben und Messwerte eines bestimmten Rechners
gehören nicht hinein (woa-l A15; der Bestand nennt einige davon in
den Befunden und Kommentaren).

**Fertige Module im Repo nur für das Nötige** (E9):

| Modul | Rolle |
|---|---|
| `10-update_fullbackup.sh` | Sicherung, Rollback-Anker (U5) |
| `20-update_system.sh` | Betriebssystem (DietPi/apt) |
| `25-update_pishrink.sh` + PC-Teil `pc/pi-shrink.*` | Verkleinerungswerkzeug der Sicherung. Im Bestand lag es als `.vorlage-fuer-pc` außerhalb der Liste; in uuo läuft es auf dem Gerät und hält dort pishrink aktuell, das PC-Teil bezieht es von dort |

Die übrigen Module des Host-Geräts (pihole, vaultwarden, caddy, headscale)
sind die Quelle der Vorlagen und bleiben Module ihres Betreibers. Eine Software,
die uuo nutzt, bringt ihr Modul selbst mit (woa-l:
`90-update_briefkasten.sh`, A16; rag4ll: `bg-pull-models`).

### Regel U16 — Vorlagen: ausfüllen, nicht programmieren

Abgeleitet aus den Lieferformen, die live laufen:

| Vorlage | Lieferform | Quelle im Bestand |
|---|---|---|
| `templates/modul.sh.template` + `modul.conf.template` | Variable `QUELLE_ART`: `github-release` (Binärdatei aus einem Release), `apt` (Paketquelle), `skript` (einzelne Datei aus einem Repo), `eigener-updater` (Software bringt ihren Updater mit) | caddy, headscale, vaultwarden · system · pishrink · pihole |
| `templates/sicherung.sh.template` + `.conf.template` | Modul mit `uuo-rolle: sicherung`, rc 10/11, `--reparieren` (U5) | fullbackup |

Ein Modul entsteht so: Vorlage kopieren nach `NN-update_<name>.sh`,
Konfig ausfüllen (Name, Fassung, Projekt, Quelle, Dienst, Dienstbenutzer,
Prüfbefehl, Pfade), fertig. Der Ablauf (U14: laden → prüfen → sichern →
tauschen → prüfen → ggf. Rollback), der Modulkopf (U3) und die Exitcodes
(§4) stehen in der Vorlage und werden nicht neu geschrieben.

Was eine Software zusätzlich braucht und die Vorlage nicht kann, gehört
in eine benannte Einhängestelle der Vorlage (z. B. `vor_tausch`,
`nach_tausch`), nicht in eine Kopie des Ablaufs. Sonst gibt es den Ablauf
in jedem Modul anders (Doppelimplementierung).

Für die mitgelieferten Module gilt: `pi-shrink` bezieht pishrink
aus dem pishrink-Modul und lädt es nicht selbst. Dazu legt das
pishrink-Modul nach jedem Lauf, in dem das Ziel erreichbar ist,
`pishrink.sh` und `pishrink.sh.sha256` in `<Sicherungsziel>/pishrink/`.
Es hängt das Ziel nicht selbst ein, sondern ruft das Sicherungsmodul
mit `--ablegen <datei> <unterordner>` auf (gefunden über
`uuo-rolle: sicherung`). Ziel, Zugangsdaten und Einhängen gibt es so
nur an einer Stelle (U17); `--ablegen` schreibt über eine `.part`-Datei,
prüft die sha256 und benennt erst dann um. rc 3 heißt „dieses Ziel
taugt dafür nicht“ (`usb`, `lokal`) und ist kein Fehler. Das PC-Teil nimmt nur eine Datei, deren sha256 zur
Prüfsummendatei passt; fehlt sie oder passt sie nicht, arbeitet es mit
der vorhandenen lokalen Fassung weiter und meldet das, und ohne
lokale Fassung bricht es ab. Bei `ZIEL_ART` `usb` oder `lokal` legt das
Modul nichts ab (U17, PC-Teil).

Ausgefüllte Konfigurationen für die Software des Bestands liegen als
Beispiele unter `templates/beispiele/<name>.conf.example`, je mit einem Test,
der sie mit der Modulvorlage im Trockenlauf gegen das Verhalten des
Originalmoduls prüft. Der Installer legt sie nicht ab (er nimmt nur
Dateien direkt unter `templates/`); sie werden bei Bedarf aus dem
Repo kopiert. Platzhalter wie `<dns-provider>` füllt der Nutzer.

**Schnittstelle der Modulvorlage** (Stand 10.10.):

- Die Kopie ändert nur ihren Kopf (U3). Den Namen liest das Modul aus
  dem eigenen Kopf, die Konfiguration aus
  `${UUO_MODUL_KONF_DIR:-/etc/uuo/module}/<name>.conf` (Shell, wird
  eingelesen). Fehlt sie, endet das Modul mit rc 1 und nennt den Pfad.
- Allen Lieferformen gemeinsam: `ZIEL` (Binärdatei bzw. Datei, die
  getauscht wird), `DIENST` (leer = kein Dienst), `PRUEF_ARGS`
  (Prüfbefehl des neuen Builds gegen die echte Konfiguration, läuft als
  Dienstbenutzer auf einer Kopie in `$UUO_TMP`, U14.2), `HEALTH_URL`
  (optional, muss 200 liefern), `VERSION_ARGS` (Aufruf, der die Fassung
  ausgibt; gelesen wird die erste Zahl der Form `x.y[.z]`).
- `github-release`: `GH_REPO`, `ASSET_MUSTER` (Name des Release-Assets
  mit `{arch}` und `{version}`), `FORMAT` `binaer|deb|tar.gz`,
  `PFAD_IM_PAKET` (fester Pfad, U14.3), wahlweise `DOWNLOAD_URL` mit
  `{version}`/`{arch}`, wenn die Software nicht aus dem Release-Asset
  kommt (caddy). Gate: neuestes Release gegen die laufende Fassung.
  Der neue Build muss die angeforderte Fassung melden.
- `apt`: `PAKET`. Gate über `apt-cache policy` (lib_common), Tausch mit
  `apt-get install --only-upgrade`. Gesichert wird `ZIEL` vor dem Tausch.
  Scheitert apt, läuft der Rollback und das Modul endet mit rc 1; die
  Kette läuft weiter (§4). Der Bestand (vaultwarden) machte nach einem
  gescheiterten apt-Upgrade mit dem Binärtausch weiter (Entscheidung
  11.10.: nicht übernommen).
- `apt` mit `BINAER_QUELLE="container"`: Das Paket bringt Unit,
  Benutzer und Dateien, das Programm selbst kommt aus dem offiziellen
  Container-Image (`IMAGE`, `PFAD_IM_IMAGE` als fester Pfad, U14.3), ohne
  Docker über die Registry-API. Fall vaultwarden: Das Distro-Binary kann
  nur SQLite. Dann gilt:
  - **Gate über die Fassung des Binarys** (`ZIEL VERSION_ARGS`), nicht
    des Pakets, gegen den apt-Kandidaten ohne Epoche und Revision.
    Nach einem Rollback ist das Paket neu, das Binary alt; ein Gate
    über apt meldete dann „nichts zu tun“, und das Update käme nie
    wieder.
  - Der Image-Tag ist diese Fassung. Die Architektur wird ermittelt;
    abgebildet sind `arm64` und `amd64` (gemessen nur `arm64`), jede
    andere bricht mit Meldung ab.
  - Das geladene Binary durchläuft dieselbe Prüfung wie bei
    `github-release` (ELF, meldet die erwartete Fassung, `PRUEF_ARGS`,
    `zusatz_pruefung`).
  - Tausch: stoppen → apt → Binary per Nebendatei und `mv` überlagern →
    **stoppen** → starten. Das zweite Stoppen ist nötig, weil der
    Postinst des Pakets den Dienst selbst neu starten kann (vaultwarden:
    `systemctl restart`, gelesen 11.10.) — ein bloßes `start` liefe
    dann ins Leere, und es liefe das Distro-Binary.
- Datenbanken sichert eine Bibliotheksfunktion, nicht die
  Konfiguration: `db_sichern_mariadb <name> <env-datei> [behalten]`
  (lib_common) liest `DATABASE_URL` aus der Env-Datei, sichert
  MySQL/MariaDB nach `<BACKUP_DIR>/<name>-db.<stempel>.sql.gz`, prüft
  das Archiv mit `gzip -t` und behält die neuesten (Vorgabe 2). Der
  Zugang geht über eine Optionsdatei mit 0600, nie als Argument
  (Kommandozeilen sind für jeden Prozess lesbar). Ohne `DATABASE_URL`
  oder bei einer anderen Datenbank: nichts zu tun, rc 0. Aufgerufen
  aus `vor_sicherung`. `BACKUP_STAMP` steht vor `vor_sicherung` fest,
  damit Binary und Datenbank denselben Stempel tragen.
- `skript`: `SKRIPT_URL`. Die Fassung steht in der Datei selbst
  (`VERSION_MUSTER`, Vorgabe `version="…"`). Prüfung: `bash -n`, danach
  `PRUEF_ARGS` falls gesetzt.
- `eigener-updater`: `UPDATE_BEFEHL`, `SICHERUNG_PFADE` (Verzeichnisse,
  die vor dem Update als Archiv gesichert werden). Verglichen wird die
  Fassung vorher/nachher. Fall pihole (`pihole -up`):
  - **Gate über die Einhängestelle `update_noetig`**: rc 0 = es gibt
    etwas zu tun, rc 1 = aktuell (Modul endet mit rc 0), rc 2 = nicht
    feststellbar (rc 1, es wird **nicht** blind aktualisiert).
    `FORCE_UPDATE=1` übergeht sie. Ist sie nicht definiert, läuft der
    Updater wie bisher bei jedem Lauf. „Ich konnte nicht nachsehen“ ist
    nicht „nichts zu tun“ — deshalb drei Werte, nicht zwei.
  - Ist `ZIEL` gesetzt, wird es zusätzlich gesichert, mit **demselben
    Stempel** wie das Archiv. Beide bilden ein Paar.
  - Namen der Sicherungen (Entscheidung 11.10.):
    `<name>-konfig.<stempel>.tgz` für das Archiv,
    `<programm>.<stempel>` für das Programm (pihole:
    `pihole-konfig.<stempel>.tgz`, `pihole-ftl.<stempel>`).
    `<programm>` ist `PROGRAMM_NAME`, sonst der Dateiname von `ZIEL` in
    Kleinbuchstaben; heißt das Programm wie das Modul, wird es
    `<name>-programm`.
    Sicherungen unter den Namen des Bestands (`SICHERUNG_NAME_ALT`,
    `PROGRAMM_NAME_ALT`) bleiben auswählbar: Ein Versionssprung nimmt
    keinen Rückweg weg. Die übrigen Lieferformen behalten
    `<name>.<stempel>`; dort gibt es kein Paar.
  - **Gestufter Rollback**: Stufe 1 holt nur das Programm zurück. Läuft
    `DIENST` danach gesund, ist es fertig — das Archiv bleibt
    unberührt, denn ein Update kann das Schema der Datenbank migriert
    haben, und alte Konfiguration unter neuem Programm ist ein Zustand,
    den es nie gab. Sonst Stufe 2: Archiv zurück, Dienst neu starten,
    gesund prüfen. Sonst laut, mit den Befehlen für die Handarbeit.
    Ohne `ZIEL` oder ohne `DIENST` gleich Stufe 2.
  - Meldet der Updater einen Fehler, läuft der Rollback **sofort**, nur
    für dieses Modul; die Kette läuft weiter (Entscheidung 11.10., wie
    vaultwarden). Der Bestand prüfte erst den Dienst und rollte nur bei
    totem Dienst zurück.
  - `DIENST_STOPPEN=0`: Der Dienst läuft während des Updaters weiter
    (Pi-hole: sonst ist das DNS des Hauses für die Dauer weg). Die
    Prüfung danach bleibt. Ob `pihole -up` FTL selbst neu startet, ist
    ungeprüft; die Prüfung nach dem Tausch fängt einen toten Dienst.
- Befehle jedes Moduls aus der Vorlage (über `uuo --staende <modul>`
  bzw. `uuo --rollback <modul> [stand]` erreichbar, wie früher
  `pihole-rollback`): `--staende` listet die Sicherungen, neuester
  zuerst; `--rollback [stand]` holt einen Stand zurück (Vorgabe: den
  neuesten) und sichert vorher den aktuellen als
  `<name>-vor-rollback.<stempel>`. Unbekannter Stand: rc 1, nichts
  geändert. Ein Rollback während eines Laufs endet mit rc 75 (Sperre).
  Bei einem Paar (eigener-updater mit `ZIEL`) zeigt `--staende` je
  Stand Archiv und Programm; `--rollback` spielt beide zurück (beide
  Stufen, wie früher `pihole-rollback`) und sichert vorher beide als
  `…-vor-rollback.<stempel>`. Kennt ein Bestandsmodul `--staende` nicht
  (rc 2), fragt uuo es mit `--list-backups` (Name im Bestand pihole).
  Die Fehlerausgabe des ersten Versuchs hält uuo dabei zurück: Bei rc 2
  verwirft es sie (das „Unbekannte Option“ ist dann erwartet), sonst
  gibt es sie unverändert weiter. Die Standardausgabe läuft direkt durch.
- Neubezug erzwingen: `FORCE_UPDATE=1` bzw. `uuo --erzwingen <modul>`.
  Der alte Schaltername des Bestands `FORCE_<NAME>=1` (z. B.
  `FORCE_CADDY`) wirkt ebenso — ein Versionssprung bricht keinen
  gewohnten Aufruf.
- Einhängestellen, in der Konfiguration als Funktion definierbar:
  `vor_sicherung`, `pruef_vorbereiten <pruefdir> <benutzer>`,
  `vor_tausch`, `nach_tausch`, `zusatz_pruefung <neu>`,
  `nach_rueckweg`.
  Ein rc ≠ 0 aus `vor_*`, `pruef_vorbereiten` oder `zusatz_pruefung`
  bricht ab, Bestand unverändert; aus `nach_tausch` löst er den
  Rollback aus. `nach_rueckweg` läuft nach jedem Rollback, ihr rc
  ändert nichts; sie nennt, was der Rollback nicht zurückholt (z. B.
  eine schon migrierte Datenbank und den Dump dazu). Eine Datenbank
  spielt uuo nie selbst zurück.
- `pruef_vorbereiten` läuft nur, wenn `PRUEF_ARGS` gesetzt ist, nach
  dem Anlegen der Prüfkopie und vor `PRUEF_ARGS`. Sie legt in das
  Prüfverzeichnis, was die Prüfung außer dem Binary braucht — etwa eine
  **Kopie** der Datenbank und eine Konfiguration, die auf diese Kopie
  zeigt (headscale: `configtest` öffnet die Datenbank, ein neuerer
  Build könnte sie migrieren; vor dem Tausch darf die echte nicht
  angefasst werden). In `PRUEF_ARGS` steht `{pruefdir}` für das
  Prüfverzeichnis. Aufgeräumt wird es von der Vorlage, auch bei
  Abbruch — die Einhängestelle legt nichts außerhalb an.
- Architektur: `dpkg --print-architecture`, sonst aus `uname -m`
  abgeleitet. Nie fest.
- Exitcodes wie §4: 0 OK oder nichts zu tun, 1 Fehler (Rollback
  gelaufen oder nicht nötig), 0 mit WARNUNG, wenn die Quelle nicht
  antwortet (Update verschoben, wie im Bestand).

**Schnittstelle der Sicherungsvorlage:** Ablauf, Kopf mit
`uuo-rolle: sicherung`, `--reparieren` und die Grenze rc 10 / rc 11
stehen in der Vorlage. Was gesichert wird und wohin, ist je Gerät
verschieden und steht als Funktionen in der Konfiguration:
`ziel_pruefen`, `ziel_reparieren`, `datenstand_schreiben` (rc ≠ 0 →
rc 10), `vollstand_noetig` und `vollstand_schreiben` (rc ≠ 0 →
rc 11). Fehlt eine Pflichtfunktion, ist das rc 10 — eine Sicherung,
die nichts sichert, ist kein Anker.

---

## 9. Installer und Uninstaller

### Regel U11 — Installer: idempotent, ein Lauf genügt immer

`install.sh [--dry-run] [--home DIR] [--conf DATEI]`

- Fehlt uuo: installieren (Programm, `lib_common.sh`, die nötigen
  Module, Vorlagen nach `$UUO_HOME/templates/`, Cron, profile.d,
  logrotate). Ein vorhandenes Modul gleichen Namens ersetzt er nur bei
  älterer Fassung (U3).
- uuo da: auf die neue Fassung bringen; **Module fremder Projekte
  bleiben unberührt**.
- Bestand vor uuo (`/home/dietpi/scripts/update_orchestrator.sh`
  ohne uuo-Kopf): `migrate_from pre-uuo` (U12).
- `VERSION` aus dem Repo wird ins System gestempelt; `uuo --version`
  antwortet ohne Repo.
- Jeder Lauf schreibt ein Protokoll nach `logs/`.

Ein Projekt-Installer (woa-l) ruft `install.sh` auf, übergibt seine
Werte über `--conf` bzw. Umgebung (E8) und legt danach **nur seine
Datei** in `modules/` (und ggf. `melder/`) ab (woa-l A16a).

Was der Installer anlegt:

| Ort | Inhalt |
|---|---|
| `$UUO_HOME/uuo`, `VERSION`, `templates/` | Programm, Fassung, Vorlagen |
| `$UUO_HOME/modules/` | `lib_common.sh`, die mitgelieferten Module aus `UUO_MITGELIEFERT`, `fullbackup.conf.example` |
| `/usr/local/bin/uuo` | kleiner Aufrufer (`exec bash $UUO_HOME/uuo`), damit `uuo` ohne Pfad geht. Kein Symlink: uuo leitet `UUO_HOME` aus seinem eigenen Ort ab |
| `/etc/uuo/uuo.conf` | nur wenn sie fehlt; eine vorhandene bleibt unverändert |
| `/etc/cron.d/uuo` | aus `templates/uuo.cron.template` |
| `/etc/bashrc.d/uuo-meldung.sh` bzw. `/etc/profile.d/` | Anzeige der Meldung (U7), mit dem tatsächlichen `UUO_STATE` |
| `/etc/logrotate.d/uuo` | monatlich, 12 behalten (U6) |
| `$UUO_TMP` | Arbeitsverzeichnis der Module, 0711 (U18) |
| `/etc/bashrc.d/uuo-kurzbefehle.sh` bzw. `/etc/profile.d/` | Kurzbefehle, nur wo es sie nicht gibt (U19) |
| `$UUO_HOME/templates/uuo-aufraeumen.sh`, `uuo-herunterfahren.sh` | Werkzeuge hinter `uuo --aufraeumen` / `--herunterfahren` (U20) |
| `$UUO_STATE/` | gehört `UUO_BENUTZER`; darin `manifest` (was der Installer angelegt hat) und `logs/install-<stempel>.log` |

- Eine Datei wird nur geschrieben, wenn sich ihr Inhalt ändert —
  über Nebendatei und `mv` (U8). Ein zweiter Lauf ändert nichts.
- **Der Cron-Eintrag sperrt nicht selbst.** uuo sperrt `UUO_LOCK`
  (§7). Ein `flock -n` auf dieselbe Datei im Cron-Eintrag hält die
  Sperre, wenn uuo sie nehmen will — uuo endete so in jedem Cron-Lauf
  mit rc 75 (gemessen 10.10. an der ersten Vorlage).
- Mitgelieferte Module: welche, steht in `UUO_MITGELIEFERT`
  (Vorgabe `fullbackup system pishrink`). Ein Modul gleichen Namens aus
  einem anderen Projekt bleibt und wird gemeldet. Für Module mit
  `uuo-projekt: uuo` entscheidet **der Inhalt (sha256), nicht nur die
  Fassung**: Die Fassung sagt, was der Autor behauptet, der Hash, was
  da liegt. Der Installer merkt sich in `$UUO_STATE/pruefsummen` die
  Summe jeder Datei, die er schreibt; daran erkennt der nächste Lauf
  eine Änderung vor Ort.

  | vor Ort | Ergebnis |
  |---|---|
  | gleicher Inhalt wie im Repo | unverändert |
  | neuere Fassung (`sort -V`) | bleibt |
  | seit dem letzten Lauf verändert, gleiche Fassung | bleibt, WARNUNG (gewollte Handarbeit) |
  | Repo-Inhalt anders bei gleicher Fassung | ersetzt, WARNUNG „ohne neue Fassung“ |
  | ältere Fassung | ersetzt |

  Wird eine Datei ersetzt, die vor Ort verändert war oder deren Summe
  unbekannt ist (erster Lauf, Bestand), wird sie vorher nach
  `$UUO_STATE/ersetzt/<stempel>/` gesichert — es geht nichts verloren.
  Alle übrigen Dateien (Programm, Bibliothek, Vorlagen) vergleicht der
  Installer ohnehin nach Inhalt (`cmp`) und prüft sie nach dem
  Schreiben.
- Pakete installiert der Installer nicht nach. Er prüft die Werkzeuge,
  die uuo braucht (bash, flock, find, sort, sed, runuser oder su), und
  bricht ab, wenn eines fehlt. Die Modulwerkzeuge prüft jedes Modul
  selbst (fullbackup: `pruefe_werkzeuge`).
- Fehlt `/etc/backup/fullbackup.conf`, sagt der Installer das laut:
  Ohne sie hat die Sicherung kein Ziel, und uuo pausiert (U5).
- Root ist nötig, außer bei `--dry-run`. Für Tests verlegt
  `--wurzel DIR` alle Systempfade unter `DIR`.

### Regel U12 — Übernahme des Bestands

Reihenfolge (woa-l A10d), ein Lauf, umkehrbar:

1. Sicherungsmodul **einzeln** auslösen, Ergebnis prüfen. Ohne
   gelungene Sicherung bricht die Übernahme ab.
2. Alles Bestehende sichern: Orchestrator, `modules/`, Cron-Eintrag
   nach `$UUO_STATE/vor-uuo-<stempel>/`.
3. Bestandsmodule umbenennen (E5, Tabelle U2). Den Modulkopf (U3)
   ergänzen, Inhalt sonst unverändert.
4. Orchestrator durch uuo ersetzen (U8), Cron-Eintrag ersetzen.
5. Trockenlauf: Es müssen genau die Module erkannt werden, die vorher
   in der Liste standen. Sonst Rückweg aus Schritt 2.

Bestehende Pfade (Installationsort, Protokoll, Sicherungsverzeichnis)
werden **übernommen**, nicht auf neue Vorgaben umgezogen.

Einzelheiten:

- Bestand heißt: `$UUO_HOME/update_orchestrator.sh` liegt da und ist
  nicht der Weiterleiter (unten). Die Modulliste wird aus seiner
  Zeile `MODULES="${MODULES:-…}"` gelesen. Fehlt sie, bricht die
  Übernahme ab, bevor etwas geändert ist.
- Schritt 1 läuft als `UUO_BENUTZER` (wie im Cron), damit Dateien des
  Moduls nicht plötzlich root gehören. Beim `--dry-run` läuft das
  Sicherungsmodul mit `DRY_RUN=1` (prüft nur das Ziel).
- Zahlen nach U2; ein Name, der dort nicht steht, bekommt in
  Listenreihenfolge 80, 81, … Module, die **nicht** in der Liste
  standen, bleiben unter ihrem alten Namen liegen — sie liefen nie,
  und umbenannt liefen sie plötzlich. uuo nennt sie „kein Modul“.
- Umbenannte Module werden ausführbar gemacht (U1 verlangt es; der
  Bestand rief `bash <datei>` und brauchte es nicht).
- Kopf: `uuo-fassung: 0.0.0`, `uuo-projekt: lokal`, für briefkasten
  `woa-l` — damit der woa-l-Installer seine Fassung darüber legen
  darf. Ein Modul, das schon einen Kopf trägt, behält ihn.
- `fullbackup` und `system` gehören uuo: Sie werden nicht nur
  umbenannt, sondern durch die mitgelieferte Fassung ersetzt (ohne
  Kopf gilt eine Fassung als älter). Nur so gibt es rc 10/11 und
  `--reparieren` (U5). Das Original liegt in `vor-uuo-<stempel>/`.
- `UUO_MITGELIEFERT` wird bei der Übernahme auf die mitgelieferten
  Module gesetzt, die in der Liste standen. Ein Modul, das der Bestand
  nicht hatte, kommt nicht dazu (Schritt 5: genau dieselben Module).
- `update_orchestrator.sh` wird ein Weiterleiter auf uuo (Kopf
  `# uuo-weiterleiter`). Wer den alten Pfad von Hand aufruft, landet
  in uuo; `DRY_RUN=1` und `MODULES=` wirken dort wie bisher.
- Der alte Cron-Eintrag (`/etc/cron.d/dietpi-updateroutine`) wird
  gesichert und entfernt, `/etc/cron.d/uuo` tritt an seine Stelle.
- **Rollback-Befehle des Bestands** (pihole: `/usr/local/bin/pihole-rollback`)
  werden Weiterleiter auf uuo (Kopf `# uuo-weiterleiter`): `<befehl>
  [stand]` → `uuo --rollback <modul> [stand]`, `<befehl> --list` →
  `uuo --staende <modul>`. Erkannt wird ein Befehl am Inhalt, nicht am
  Namen: kleine Datei in `/usr/local/bin`, enthält `--rollback` und
  `modules/update_<modul>.sh` eines Moduls aus der Liste. Das Original
  liegt in `vor-uuo-<stempel>/befehle/`. Ein gewohnter Aufruf bleibt
  gültig, der Name bleibt der des Geräts.
  Die Vorlage, aus der das Bestandsmodul den Befehl bei jedem Lauf neu
  schreibt (pihole: `modules/pihole-rollback.tpl`, erkannt als Datei in
  `modules/` mit demselben Inhalt wie der Befehl), bekommt denselben
  Weiterleiter. Sonst stellte das Bestandsmodul den alten Befehl beim
  nächsten Lauf wieder her.
- Rückweg (Schritt 5 oder `--uninstall --bestand-zurueck`): Inhalt
  von `vor-uuo-<stempel>/` zurück (auch `befehle/`), uuo-Dateien und
  `/etc/cron.d/uuo` weg.

Abweichung von woa-l A10d Punkt 3 („übergangsweise beide
Namensformen“): Die alten Namen bekommen einfach die Zahl vorangestellt
(E5, Entscheidung 09.10.). Umbenennen und Austausch geschehen in
**einem** Installerlauf, der Rückweg liegt in Schritt 2. Die alte Form
wird nicht erkannt.

### Regel U13 — Uninstaller entfernt nur, was uuo gehört

`install.sh --uninstall [--dry-run]`

- entfernt: uuo-Programm, Cron/Timer, profile.d (Meldung und
  Kurzbefehle), logrotate-Regel,
  Module mit `uuo-projekt: uuo`, Weiterleiter in `/usr/local/bin`
  (ohne uuo zeigten sie ins Leere). Die Vorlage des Bestandsmoduls
  behält den Weiterleiter; zurück zum Original mit `--bestand-zurueck`
- entfernt außerdem: Pakete, die der Installer selbst nachinstalliert
  hat (laut Manifest; Entscheidung 02.10., gilt wie in woa-l)
- lässt stehen: Module anderer Projekte (meldet sie), Protokolle,
  Sicherungen, Konfiguration. Protokolle und Sicherungen sind der
  Beleg und der Rückweg; sie wegzuwerfen nimmt beides.
- Wurde ein Bestand übernommen: bietet an, ihn aus
  `vor-uuo-<stempel>/` zurückzuholen (`--bestand-zurueck`)
- `lib_common.sh` bleibt, solange Module anderer Projekte im
  Verzeichnis liegen — sie binden sie ein

---

## 9a. Tests lokal und in der CI

Lokal läuft `tests/betroffen.sh`: die Testdateien, die die Änderung
berührt, und deren Gegenprobe nur, wenn Test oder Gegenprobe selbst neu
oder geändert sind. Die ganze Suite (`tests/alle.sh`, alle Gegenproben)
läuft in der GitHub-CI auf `entwicklung`. Grund, gemessen 10.10.: Eine
Gegenprobe startet je Mutation die ganze Testdatei neu; lokal kostete die
Suite rund 12 Minuten, davon fast alles Gegenproben. Ganze Suite lokal
nur bei Arbeit an der CI oder einer unerklärlich roten GitHub-CI (Regel
wie woa-l).

---

## 10. Variablen

Konfiguration in `/etc/uuo/uuo.conf`, nach dem Muster des Bestands
(`/etc/backup/fullbackup.conf`). Modul-Konfigurationen bleiben, wo sie
liegen. Vorgaben im Code mit `${VAR:-vorgabe}`; die Konfig überschreibt.
Zeitsteuerung bleibt **cron** wie live (`/etc/cron.d/…`, E10), Zeitplan
aus `UUO_ZEITPLAN`.

| Variable | Bestand (Vorgabe nach Übernahme) |
|---|---|
| `UUO_HOME` | `/home/dietpi/scripts` |
| `UUO_LOG_FILE` | `/mnt/dietpi_userdata/logs/dietpi_safe_sync.log` |
| `UUO_BACKUP_DIR` | `/var/backups/manual_bins` |
| `UUO_BACKUP_KEEP` | 5 |
| `UUO_TMP` | `$UUO_STATE/tmp`, vom Installer mit 0711 angelegt (U18); nicht `/tmp`: tmpfs, Ursache des headscale-Fehlers. Bestehende Konfigurationen mit `/var/tmp` bleiben gültig |
| `UUO_STATE` | `/var/lib/uuo` |
| `UUO_LOCK` | `/tmp/updateroutine.lock` |
| `UUO_ZEITPLAN` | `0 21 * * 5` (Fr 21:00) |
| `UUO_BENUTZER` | `dietpi` |
| `UUO_SICHERUNG_WARTEN_S` / `_VERSUCHE` | 300 / 3 |
| `UUO_MITGELIEFERT` | `fullbackup system` (Vorgabe sonst `fullbackup system pishrink`) |
| `HOST_NAME` (fullbackup) | `hostname -s`, bereinigt; Name von Arbeits-Image, Datenstand und Vollimage (U17) |

Modulspezifische Werte (NAS, Pfade der Dienste, Architektur) bleiben
im Modul bzw. seiner Konfig; die Liste der fest verdrahteten Werte je
Modul steht in der Faktenaufnahme (§5). Architektur wird ermittelt
(`dpkg --print-architecture`), nicht angenommen (heute `arm64` fest in
vaultwarden und caddy).

---

## 11. Offen

Beantwortet (09.10., aus Live-Stand und früheren Entscheidungen; Belege
in der Faktenaufnahme): Pause bis Freigabe (U5) · cron, Fr 21:00 ·
`/etc/uuo/` · bash · nur nötige Module, Software nur als Vorlage (U15, U16) ·
Bezugsweg: höchstes `vX.Y.Z`-Tag (`sort -V`) als Tarball mit sha256
(GLOBAL) · Uninstaller lässt Protokolle/Sicherungen stehen (U13) ·
A10d-Abweichung (U12, E5) · `bg-pull-models` bringt rag4ll als
eigenes Modul mit (Entscheidung 02.10., U15).

Ebenfalls beantwortet (09.10.): Die PC-Teile (`pi-shrink.*`, bis 11.10.
`pihole-shrink.*`)
kommen mit dem pishrink-Modul ins Repo. Das Werkzeug pishrink selbst bezieht `pi-shrink.sh`
aus dem bestehenden pishrink-Modul (`update_pishrink.sh`) und lädt es
**nicht** selbst nach (U16). Der frühere eigene Download
(`pishrink_aktualisieren`) war eine Doppelimplementierung und ist entfernt.

Quelle fürs Repo ist der laufende Bestand (`/home/dietpi/scripts`,
Cron-Eintrag). Die übernommenen Dateien sind beim Import je Datei per
sha256 gegen den Bestand geprüft; danach wurden nur feste Werte durch
Variablen und Platzhalter ersetzt.
