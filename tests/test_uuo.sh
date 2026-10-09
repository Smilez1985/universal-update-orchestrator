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
    BACKUP_DIR="$W/bak" bash "$PRUEFLING" "$@" </dev/null >/dev/null 2>&1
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

echo "---"
echo "$ok ok, $rot rot"
[ "$rot" -eq 0 ]
