#!/bin/bash
# test_uuo.sh -- Verhalten des Orchestrators gegen Attrappen-Module.
#
# Aufruf:  bash tests/test_uuo.sh [pfad-zum-orchestrator]
# Ohne Argument wird ./uuo neben tests/ geprueft. Mit Argument laesst sich
# eine andere Fassung pruefen (Gegenprobe gegen den Altstand).
#
# Jede Attrappe schreibt ihren Namen in eine Spur-Datei; geprueft wird die
# Spur (was lief, in welcher Reihenfolge) und das Protokoll -- nicht der
# Exitcode allein.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PRUEFLING="${1:-${HIER}/../uuo}"
PRUEFLING="$(cd -- "$(dirname -- "$PRUEFLING")" && pwd)/$(basename -- "$PRUEFLING")"
LIB="${HIER}/../modules/lib_common.sh"

[ -r "$PRUEFLING" ] || { echo "Pruefling fehlt: $PRUEFLING" >&2; exit 2; }
[ -r "$LIB" ]       || { echo "Bibliothek fehlt: $LIB" >&2; exit 2; }

# TMPDIR nur, wenn es das Verzeichnis gibt (in manchen Sandboxen zeigt es ins Leere).
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-test.XXXXXX")" || { echo "mktemp gescheitert" >&2; exit 2; }
[ -n "$W" ] && [ -d "$W" ] || { echo "mktemp lieferte keinen Ordner" >&2; exit 2; }
trap 'rm -rf "$W"' EXIT

ok=0; rot=0
pruef() {  # pruef <name> <bedingung als Exitcode 0/1>
    if [ "$2" = "0" ]; then ok=$((ok+1)); echo "ok    $1"
    else rot=$((rot+1)); echo "ROT   $1${3:+ -- $3}"; fi
}

# frisches Modulverzeichnis mit Attrappen; Ergebnis: $M, $SPUR, $LOG
aufbau() {
    M="$W/$1/modules"; SPUR="$W/$1/spur"; LOG="$W/$1/uuo.log"
    mkdir -p "$M"; : >"$SPUR"; : >"$LOG"
    cp "$LIB" "$M/lib_common.sh"
}
attrappe() {  # attrappe <datei> <name> <rc> [rolle]
    {
        echo '#!/bin/bash'
        echo "# uuo-modul:   $2"
        echo "# uuo-fassung: 1.0.0"
        echo "# uuo-projekt: test"
        [ -n "${4:-}" ] && echo "# uuo-rolle:   $4"
        echo "echo $2 >> \"$SPUR\""
        echo "exit $3"
    } >"$M/$1"
    chmod 755 "$M/$1"
}
lauf() {  # lauf [argumente...] -> $RC
    UUO_CONF=/nonexistent UUO_HOME="$W" UUO_MODULE_DIR="$M" MODULE_DIR="$M" \
    UUO_LOG_FILE="$LOG" LOG_FILE="$LOG" UUO_LOCK="$W/lock" UUO_BACKUP_DIR="$W/bak" \
    BACKUP_DIR="$W/bak" UUO_STATE="$(dirname "$M")/state" \
    UUO_SICHERUNG_WARTEN_S=0 UUO_SICHERUNG_VERSUCHE=3 \
    bash "$PRUEFLING" "$@" </dev/null >/dev/null 2>&1
    RC=$?
}
spur() { tr '\n' ' ' <"$SPUR" | sed 's/ $//'; }

# T1 Erkennung und Reihenfolge ueber den Dateinamen, ohne Liste
aufbau t1
attrappe 30-update_c.sh c 0
attrappe 10-update_a.sh a 0 sicherung
attrappe 20-update_b.sh b 0
attrappe 90-update_x.sh x 0
lauf
[ "$(spur)" = "a b c x" ]; pruef "T1 Reihenfolge aus dem Dateinamen" $? "spur='$(spur)'"
[ "$RC" = "0" ]; pruef "T1 rc 0 bei Erfolg" $? "rc=$RC"

# T2 Nicht-Module laufen nicht, werden aber im Protokoll genannt
aufbau t2
attrappe 10-update_a.sh a 0
attrappe update_alt.sh alt 0
attrappe 20-update_b.sh.vor-fix-1 bvor 0
echo 'x' >"$M/fullbackup.conf.example"
attrappe 30-update_c.sh c 0; chmod 644 "$M/30-update_c.sh"
lauf
[ "$(spur)" = "a" ]; pruef "T2 nur echte Module laufen" $? "spur='$(spur)'"
grep -q 'Nicht als Modul erkannt:.*update_alt.sh' "$LOG"; pruef "T2 nicht erkannte Datei im Protokoll" $?
grep -q '30-update_c.sh folgt dem Namensschema, ist aber nicht ausfuehrbar' "$LOG"; pruef "T2 nicht ausfuehrbares Modul gewarnt" $?

# T3 Fehler haelt die Kette nicht an; rc = Zahl der Fehler
aufbau t3
attrappe 10-update_a.sh a 0
attrappe 20-update_b.sh b 1
attrappe 30-update_c.sh c 3
attrappe 40-update_d.sh d 0
lauf
[ "$(spur)" = "a b c d" ]; pruef "T3 Kette laeuft nach Fehler weiter" $? "spur='$(spur)'"
[ "$RC" = "2" ]; pruef "T3 rc = Zahl der Fehler" $? "rc=$RC"
grep -q 'c: FEHLER rc=3' "$LOG"; pruef "T3 Bilanz nennt Modul und rc" $?

# T4 --nur waehlt aus, die Sicherung laeuft trotzdem
aufbau t4
attrappe 10-update_fullbackup.sh fullbackup 0 sicherung
attrappe 20-update_system.sh system 0
attrappe 50-update_caddy.sh caddy 0
lauf --nur caddy
[ "$(spur)" = "fullbackup caddy" ]; pruef "T4 --nur mit Sicherung davor" $? "spur='$(spur)'"

# T5 MODULES= aus dem Bestand bedeutet dasselbe
: >"$SPUR"; MODULES="system" lauf
[ "$(spur)" = "fullbackup system" ]; pruef "T5 MODULES= wie --nur" $? "spur='$(spur)'"

# T6 Abschalten der Sicherung nur ausdruecklich, mit WARNUNG
: >"$SPUR"; : >"$LOG"; lauf --nur caddy --ohne-sicherung
[ "$(spur)" = "caddy" ]; pruef "T6 --ohne-sicherung laesst sie weg" $? "spur='$(spur)'"
grep -q 'WARNUNG Sicherung fullbackup ausdruecklich abgeschaltet' "$LOG"; pruef "T6 WARNUNG im Protokoll" $?

# T7 beide Schreibweisen: Dateiname und Modulname
: >"$SPUR"; lauf --nur 50-update_caddy
[ "$(spur)" = "fullbackup caddy" ]; pruef "T7 Auswahl ueber Dateinamen" $? "spur='$(spur)'"

# T8 unbekanntes Modul ist ein Fehler, kein stilles Nichts
: >"$SPUR"; : >"$LOG"; lauf --nur gibtsnicht
[ "$RC" = "1" ]; pruef "T8 unbekanntes Modul zaehlt als Fehler" $? "rc=$RC"
grep -q 'gibtsnicht: nicht gefunden' "$LOG"; pruef "T8 im Protokoll benannt" $?

# T9 Sperre im Skript: zweiter Lauf endet mit 75
aufbau t9
attrappe 10-update_a.sh a 0
exec 8>>"$W/lock"; flock -n 8
lauf
[ "$RC" = "75" ] && [ "$(spur)" = "" ]; pruef "T9 Sperre belegt -> rc 75, nichts laeuft" $? "rc=$RC spur='$(spur)'"
flock -u 8; exec 8>&-

# T10 Kopf und Laufzeit im Protokoll
aufbau t10
attrappe 10-update_a.sh a 0
lauf
grep -q 'Rechner:' "$LOG" && grep -q 'Laufzeit gesamt:' "$LOG" && grep -q 'a: OK (' "$LOG"
pruef "T10 Kopf, Laufzeit je Modul und gesamt" $?

# Sicherungs-Attrappe mit Ablauf: liefert nacheinander die rc aus $FOLGE
# (eine Zahl je Aufruf ohne Argument), --reparieren schreibt "rep" in die Spur.
sich_attrappe() {  # sich_attrappe "<rc1> <rc2> ..."
    echo "$1" | tr ' ' '\n' >"$(dirname "$M")/folge"
    cat >"$M/10-update_fullbackup.sh" <<EOF
#!/bin/bash
# uuo-modul:   fullbackup
# uuo-fassung: 1.0.0
# uuo-projekt: test
# uuo-rolle:   sicherung
F="$(dirname "$M")/folge"
if [ "\${1:-}" = "--reparieren" ]; then echo rep >> "$SPUR"; exit 0; fi
rc=\$(head -n1 "\$F"); sed -i '1d' "\$F"
echo "sich\$rc" >> "$SPUR"
exit "\${rc:-0}"
EOF
    chmod 755 "$M/10-update_fullbackup.sh"
}

# T11 Sicherung rc 10, beim zweiten Versuch gut: reparieren, dann weiter
aufbau t11
sich_attrappe "10 0"
attrappe 20-update_b.sh b 0
lauf
[ "$(spur)" = "sich10 rep sich0 b" ]; pruef "T11 warten/reparieren/erneut, dann weiter" $? "spur='$(spur)'"
[ "$RC" = "0" ] && [ ! -e "$W/t11/state/pausiert" ]; pruef "T11 keine Pause nach gelungenem Versuch" $? "rc=$RC"

# T12 Sicherung bleibt rc 10: pausieren, kein weiteres Modul, rc 10, Marke
aufbau t12
sich_attrappe "10 10 10"
attrappe 20-update_b.sh b 0
lauf
[ "$(spur)" = "sich10 rep sich10 rep sich10" ]; pruef "T12 genau UUO_SICHERUNG_VERSUCHE Versuche, kein Update" $? "spur='$(spur)'"
[ "$RC" = "10" ]; pruef "T12 rc 10" $? "rc=$RC"
[ -s "$W/t12/state/pausiert" ]; pruef "T12 Pause-Marke geschrieben" $?
grep -q 'PAUSIERT' "$LOG"; pruef "T12 laut im Protokoll" $?

# T13 Pause gilt bis zur Freigabe: naechster Lauf tut nichts
: >"$SPUR"; echo "0" >"$W/t12/folge"; lauf
[ "$(spur)" = "" ] && [ "$RC" = "10" ]; pruef "T13 pausiert: naechster Lauf startet nichts" $? "rc=$RC spur='$(spur)'"

# T14 --freigeben hebt auf, danach laeuft wieder alles
lauf --freigeben
[ "$RC" = "0" ] && [ ! -e "$W/t12/state/pausiert" ]; pruef "T14 --freigeben entfernt die Marke" $? "rc=$RC"
: >"$SPUR"; echo "0" >"$W/t12/folge"; lauf
[ "$(spur)" = "sich0 b" ] && [ "$RC" = "0" ]; pruef "T14 nach Freigabe normaler Lauf" $? "rc=$RC spur='$(spur)'"

# T15 Teilsicherung rc 11: Warnung, Kette laeuft, zaehlt nicht als Fehler
aufbau t15
sich_attrappe "11"
attrappe 20-update_b.sh b 0
lauf
[ "$(spur)" = "sich11 b" ] && [ "$RC" = "0" ]; pruef "T15 Teilsicherung: weiter, rc 0" $? "rc=$RC spur='$(spur)'"
grep -q 'TEILSICHERUNG rc=11' "$LOG"; pruef "T15 Teilsicherung in der Bilanz" $?

# T16 rc 10 eines NICHT-Sicherungsmoduls ist ein gewoehnlicher Fehler
aufbau t16
attrappe 10-update_a.sh a 0 sicherung
attrappe 20-update_b.sh b 10
attrappe 30-update_c.sh c 0
lauf
[ "$(spur)" = "a b c" ] && [ "$RC" = "1" ]; pruef "T16 rc 10 ausserhalb der Sicherung pausiert nicht" $? "rc=$RC spur='$(spur)'"

# --- Meldung (DESIGN U7) ---------------------------------------------------
melder() {  # melder <datei> <rc>: schreibt Betreff in die Spur
    mkdir -p "$(dirname "$M")/melder"
    printf '#!/bin/bash\necho "melder:$1" >> "%s"\nexit %s\n' "$SPUR" "$2" >"$(dirname "$M")/melder/$1"
    chmod 755 "$(dirname "$M")/melder/$1"
}
mlauf() { UUO_MELDER_DIR="$(dirname "$M")/melder" lauf "$@"; }
MELD() { echo "$(dirname "$M")/state/meldung"; }

# T17 Erfolg: keine Meldung
aufbau t17
attrappe 10-update_a.sh a 0
melder 50-test.sh 0
mlauf
[ ! -e "$(MELD)" ] && ! grep -q 'melder:' "$SPUR"; pruef "T17 Erfolg meldet nichts" $?

# T18 Fehler: Shell-Meldung + Melder
aufbau t18
attrappe 10-update_a.sh a 0
attrappe 20-update_b.sh b 4
melder 50-test.sh 0
mlauf
grep -q 'b: FEHLER rc=4' "$(MELD)" 2>/dev/null; pruef "T18 Shell-Meldung nennt Modul und rc" $?
grep -q 'melder:uuo: 1 Modul(e) mit Fehler' "$SPUR"; pruef "T18 Melder mit Betreff aufgerufen" $?

# T19 gescheiterter Melder: im Protokoll, Shell-Meldung bleibt
aufbau t19
attrappe 10-update_a.sh a 3
melder 50-kaputt.sh 1
mlauf
grep -q 'FEHLER  Melder 50-kaputt.sh scheitert (rc=1)' "$LOG" && [ -s "$(MELD)" ]; pruef "T19 Melderfehler im Protokoll, Meldung bleibt" $?

# T20 gleicher Fehler zweimal in Folge wird benannt
aufbau t20
attrappe 10-update_a.sh a 5
mlauf
: >"$LOG"; mlauf
grep -q 'Modul a scheitert zum zweiten Mal in Folge mit rc=5' "$LOG"; pruef "T20 Wiederholung im Protokoll" $?
grep -q 'ZUM ZWEITEN MAL IN FOLGE: a rc=5' "$(MELD)"; pruef "T20 Wiederholung in der Meldung" $?

# T21 anderer rc ist keine Wiederholung
attrappe 10-update_a.sh a 6
: >"$LOG"; mlauf
! grep -q 'zum zweiten Mal' "$LOG"; pruef "T21 anderer rc ist keine Wiederholung" $?

# T22 --quittieren entfernt die Meldung
mlauf --quittieren
[ "$RC" = "0" ] && [ ! -e "$(MELD)" ]; pruef "T22 --quittieren" $? "rc=$RC"

# T23 Pause wird gemeldet
aufbau t23
sich_attrappe "10 10 10"
mlauf
grep -q 'PAUSIERT -- Sicherung gescheitert' "$(MELD)" 2>/dev/null; pruef "T23 Pause in der Meldung" $?

# T24 Anmelde-Skript zeigt die Meldung, und ohne Meldung nichts
out="$(UUO_STATE="$W/t23/state" bash -c ". '${HIER}/../templates/uuo-meldung.sh'")"
echo "$out" | grep -q 'PAUSIERT'; pruef "T24 Anmelde-Skript zeigt die Meldung" $?
out="$(UUO_STATE="$W/leer" bash -c ". '${HIER}/../templates/uuo-meldung.sh'")"
[ -z "$out" ]; pruef "T24 ohne Meldung keine Ausgabe" $?

# T25-T28 Befehle an ein Modul (--erzwingen, --staende, --rollback)
aufbau t25
attrappe 10-update_fullbackup.sh fullbackup 0 sicherung
{ echo '#!/bin/bash'; echo '# uuo-modul:   caddy'; echo '# uuo-fassung: 1.0.0'; echo '# uuo-projekt: test'
  echo "echo \"caddy args=[\$*] force=\${FORCE_UPDATE:-}\" >> \"$SPUR\""
  echo '[ "${1:-}" = --kaputt ] && exit 2'; echo 'exit 0'; } >"$M/50-update_caddy.sh"; chmod 755 "$M/50-update_caddy.sh"
attrappe 60-update_other.sh other 0
lauf --erzwingen caddy
[ "$(spur)" = "fullbackup caddy args=[] force=1" ]; pruef "T25 --erzwingen: Sicherung, dann nur das Modul mit FORCE_UPDATE=1" $? "spur='$(spur)'"
: >"$SPUR"; lauf --staende caddy
[ "$RC" = 0 ] && [ "$(spur)" = "caddy args=[--staende] force=" ]; pruef "T26 --staende fragt nur das Modul" $? "rc=$RC spur='$(spur)'"
: >"$SPUR"; lauf --rollback caddy 20261010-120000
[ "$RC" = 0 ] && [ "$(spur)" = "caddy args=[--rollback 20261010-120000] force=" ]; pruef "T27 --rollback <stand> an das Modul" $? "rc=$RC spur='$(spur)'"
: >"$SPUR"; ( exec 9>>"$W/lock"; flock -n 9; lauf --rollback caddy; echo "$RC" >"$W/t27rc" )
[ "$(cat "$W/t27rc")" = 75 ] && [ -z "$(spur)" ]; pruef "T27 --rollback waehrend eines Laufs: rc 75, nichts ausgefuehrt" $? "rc=$(cat "$W/t27rc")"
: >"$SPUR"; lauf --staende gibtsnicht
[ "$RC" = 2 ] && [ -z "$(spur)" ]; pruef "T28 unbekanntes Modul: rc 2" $? "rc=$RC"
lauf --rollback
[ "$RC" = 2 ]; pruef "T28 --rollback ohne Modul: rc 2" $? "rc=$RC"
# T28b Bestandsmodul ohne --staende (pihole): uuo fragt mit --list-backups nach
{ echo '#!/bin/bash'; echo '# uuo-modul:   alt'; echo '# uuo-fassung: 0.0.0'; echo '# uuo-projekt: lokal'
  echo "echo \"alt args=[\$*]\" >> \"$SPUR\""
  echo 'case "${1:-}" in --list-backups) echo "Backup-Staende"; exit 0 ;; esac'; echo 'exit 2'; } >"$M/30-update_alt.sh"; chmod 755 "$M/30-update_alt.sh"
: >"$SPUR"; lauf --staende alt
[ "$RC" = 0 ] && [ "$(spur)" = "alt args=[--staende] alt args=[--list-backups]" ]; pruef "T28b Bestandsmodul: --staende faellt auf --list-backups zurueck" $? "rc=$RC spur='$(spur)'"
# T28c Ausgaben bei --staende: das "Unbekannte Option" eines Bestandsmoduls
# steht nicht vor dem Rueckfall; stdout laeuft durch; ein Modul, das --staende
# kennt (rc != 2), behaelt seine Fehlermeldung.
lauf_aus() {  # wie lauf, aber stdout -> $W/aus, stderr -> $W/err
    UUO_CONF=/nonexistent UUO_HOME="$W" UUO_MODULE_DIR="$M" MODULE_DIR="$M" \
    UUO_LOG_FILE="$LOG" LOG_FILE="$LOG" UUO_LOCK="$W/lock" UUO_BACKUP_DIR="$W/bak" \
    BACKUP_DIR="$W/bak" UUO_STATE="$(dirname "$M")/state" \
    bash "$PRUEFLING" "$@" </dev/null >"$W/aus" 2>"$W/err"
    RC=$?
}
{ echo '#!/bin/bash'; echo '# uuo-modul:   alt2'; echo '# uuo-fassung: 0.0.0'; echo '# uuo-projekt: lokal'
  echo 'case "${1:-}" in --list-backups) echo "Backup-Staende"; exit 0 ;; esac'
  echo 'echo "Unbekannte Option: $1" >&2; exit 2'; } >"$M/31-update_alt2.sh"; chmod 755 "$M/31-update_alt2.sh"
lauf_aus --staende alt2
[ "$RC" = 0 ] && ! grep -q 'Unbekannte Option' "$W/err"; pruef "T28c Bestandsmodul: kein 'Unbekannte Option' vor dem Rueckfall" $? "rc=$RC err='$(cat "$W/err")'"
grep -qx 'Backup-Staende' "$W/aus"; pruef "T28c Rueckfall: Ausgabe auf stdout" $? "aus='$(cat "$W/aus")'"
{ echo '#!/bin/bash'; echo '# uuo-modul:   neu'; echo '# uuo-fassung: 1.0.0'; echo '# uuo-projekt: test'
  echo 'echo "stand-a"; echo "kein Sicherungsordner" >&2; exit 1'; } >"$M/32-update_neu.sh"; chmod 755 "$M/32-update_neu.sh"
lauf_aus --staende neu
[ "$RC" = 1 ] && grep -qx 'kein Sicherungsordner' "$W/err" && grep -qx 'stand-a' "$W/aus"; pruef "T28c Vorlagemodul: Fehlermeldung und Ausgabe bleiben" $? "rc=$RC err='$(cat "$W/err")' aus='$(cat "$W/aus")'"

# T31 Bilanz: Rollback ja/nein je Modul (U6). Die Attrappen rufen die echte
# Bibliothek: restore_file mit brauchbarer bzw. fehlender Sicherung.
aufbau t31
attrappe 10-update_fb.sh fb 0 sicherung
mkdir -p "$W/t31/bak"; printf 'alt\n' >"$W/t31/bak/x.1"; printf 'neu\n' >"$W/t31/ziel"
rbmodul() {  # rbmodul <datei> <name> <backup> <rc>
    { echo '#!/bin/bash'; echo "# uuo-modul:   $2"; echo '# uuo-fassung: 1.0.0'; echo '# uuo-projekt: test'
      echo 'export UPDATEROUTINE_LOG_WIRED=1; export PATH="'"$W"'/t31/bin:$PATH"'
      echo 'source "$(dirname "$0")/lib_common.sh"'
      echo "restore_file '$3' '$W/t31/ziel'"; echo "exit $4"; } >"$M/$1"; chmod 755 "$M/$1"
}
mkdir -p "$W/t31/bin"; printf '#!/bin/sh\nexec "$@"\n' >"$W/t31/bin/sudo"; chmod +x "$W/t31/bin/sudo"
rbmodul 20-update_rbok.sh rbok "$W/t31/bak/x.1" 1
rbmodul 30-update_rbweg.sh rbweg "$W/t31/bak/fehlt" 1
attrappe 40-update_ohne.sh ohne 0
lauf
grep -q 'rbok: FEHLER rc=1 ([0-9]* s, Rollback gelungen)' "$LOG"; pruef "T31 Bilanz: Rollback gelungen" $? "$(grep 'rbok:' "$LOG" | tail -n1)"
grep -q 'rbweg: FEHLER rc=1 ([0-9]* s, Rollback MISSLUNGEN)' "$LOG"; pruef "T31 Bilanz: Rollback misslungen" $? "$(grep 'rbweg:' "$LOG" | tail -n1)"
grep -q 'ohne: OK ([0-9]* s)$' "$LOG"; pruef "T31 Bilanz: ohne Rollback keine Angabe (Marke je Modul geleert)" $? "$(grep 'ohne:' "$LOG" | tail -n1)"

# T29 --aufraeumen / --herunterfahren rufen das Werkzeug unter der Sperre
aufbau t29
mkdir -p "$W/templates"
printf '#!/bin/bash\necho "auf args=[$*] unter=${UUO_AUFRAEUMEN_UNTER_SPERRE:-}" >>"%s"\n' "$SPUR" >"$W/templates/uuo-aufraeumen.sh"
printf '#!/bin/bash\necho "her args=[$*]" >>"%s"\n' "$SPUR" >"$W/templates/uuo-herunterfahren.sh"
# Schutz: alles, was ein echtes Werkzeug anfassen koennte, zeigt ins Leere
mkdir -p "$W/leer"; export UUO_AUFRAEUMEN_TEMP="$W/leer" UUO_AUFRAEUMEN_CACHE="" UUO_AUFRAEUMEN_LOGS=0 \
    UUO_AUFRAEUMEN_APT=0 UUO_AUFRAEUMEN_JOURNAL="" UUO_HERUNTERFAHREN_DIENSTE="nichts" UUO_HERUNTERFAHREN_KANDIDATEN="nichts"
lauf --aufraeumen
[ "$RC" = 0 ] && [ "$(spur)" = "auf args=[] unter=1" ]; pruef "T29 --aufraeumen ruft das Werkzeug" $? "rc=$RC spur='$(spur)'"
: >"$SPUR"; lauf --herunterfahren --neustart --trocken
[ "$(spur)" = "her args=[--neustart --trocken]" ]; pruef "T29 --herunterfahren --neustart --trocken" $? "spur='$(spur)'"
: >"$SPUR"; ( exec 9>>"$W/lock"; flock -n 9; lauf --aufraeumen; echo "$RC" >"$W/t29rc" )
[ "$(cat "$W/t29rc")" = 75 ] && [ -z "$(spur)" ]; pruef "T30 waehrend eines Laufs: rc 75, kein Aufraeumen" $? "rc=$(cat "$W/t29rc")"
rm -f "$W/templates/uuo-aufraeumen.sh"; lauf --aufraeumen
[ "$RC" = 2 ]; pruef "T30 Werkzeug fehlt: rc 2, kein Rueckfall auf ein anderes" $? "rc=$RC"
unset UUO_AUFRAEUMEN_TEMP UUO_AUFRAEUMEN_CACHE UUO_AUFRAEUMEN_LOGS UUO_AUFRAEUMEN_APT UUO_AUFRAEUMEN_JOURNAL \
    UUO_HERUNTERFAHREN_DIENSTE UUO_HERUNTERFAHREN_KANDIDATEN

echo "---"
echo "$ok ok, $rot rot"
[ "$rot" -eq 0 ]
