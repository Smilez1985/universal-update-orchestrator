#!/bin/bash
# gegenprobe_aufraeumen.sh -- belegt, dass test_aufraeumen.sh die beiden
# Werkzeuge wirklich prueft. Je Mutation EINE Stelle verfaelscht; der genannte
# Test muss rot werden.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
AUF="${HIER}/../templates/uuo-aufraeumen.sh"
HER="${HIER}/../templates/uuo-herunterfahren.sh"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-gpa.XXXXXX")" || exit 2
[ -n "$W" ] && [ -d "$W" ] || exit 2
trap 'rm -rf "$W"' EXIT

belegt=0; unbelegt=0
mut() {  # mut <kennung> <auf|her> <erwarteter roter Test> <alt> <neu>
    local k="$1" welche="$2" t="$3" orig m
    if [ "$welche" = auf ]; then orig="$AUF"; else orig="$HER"; fi
    m="$W/$k.sh"
    python3 - "$orig" "$m" "$4" "$5" <<'X'
import sys
s = open(sys.argv[1]).read()
open(sys.argv[2], "w").write(s.replace(sys.argv[3], sys.argv[4], 1))
X
    if cmp -s "$orig" "$m"; then
        echo "UNBELEGT $k -- Mutation griff nicht"; unbelegt=$((unbelegt+1)); return
    fi
    local a="$AUF" h="$HER"
    if [ "$welche" = auf ]; then a="$m"; else h="$m"; fi
    if timeout 300 bash "$HIER/test_aufraeumen.sh" "$a" "$h" 2>&1 | grep -q "^ROT   $t"; then
        echo "belegt   $k -> $t rot"; belegt=$((belegt+1))
    else
        echo "UNBELEGT $k -- $t blieb gruen"; unbelegt=$((unbelegt+1))
    fi
}

mut a1 auf "A1 altes Verzeichnis"     'tu rm -rf -- "$e" && weg=$((weg + 1))'  ':'
mut a2 auf "A1 frische Datei"         'echo "juenger als ${ALTER} min"; return 0; }'  ': ; }'
mut a3 auf "A1 PrivateTmp"            'systemd-private-*) echo "PrivateTmp eines Dienstes"; return 0 ;;'  'systemd-private-*) ;;'
mut a4 auf "A1 Ordner mit offener Datei" 'offen_in "$p" && { echo "in Benutzung'  'false && { echo "in Benutzung'
mut a5 auf "A1 Sperrdatei"            '.X*-unix|.ICE-unix|.font-unix|*.lock|*.pid) echo "Sperre/Socket"; return 0 ;;'  '.X*-unix) ;;'
mut a6 auf "A2 Lauf aktiv: Snapshot"  '[ "$LAUF" = 1 ] && { echo "gehoert dem laufenden uuo-Lauf"; return 0; }'  ':'
mut a7 auf "A3 Arbeitsverzeichnis tiefer"    'case "${UUO_TMP%/}/" in "${p%/}"/*) echo "enthaelt das Arbeitsverzeichnis uuo"; return 0 ;; esac'  ':'
mut a8 auf "A4 Trockenlauf"           'tu()  { if [ "$TROCKEN" = 1 ]; then'  'tu()  { if false; then'
mut a9 auf "A5 Journal leer"          'if [ -n "$JOURNAL" ] && command -v journalctl'  'if command -v journalctl'
mut a10 auf "A1 ohne Lauf: Snapshot-Rest" 'LAUF=0
if'  'LAUF=1
if'
mut h1 her "H1 rc 0, Reihenfolge"     'sag "${d}: laeuft nicht -- uebersprungen"; continue'  ':'
mut h2 her "H2 ermittelt"             'systemctl is-active --quiet "$d" 2>/dev/null && DIENSTE='  'DIENSTE='
mut h3 her "H3 Lauf aktiv"            'sag "uuo laeuft gerade (Sperre ${UUO_LOCK}) -- NICHT heruntergefahren. Warten oder --trotzdem"
    exit 75'  ':'
mut h4 her "H4 Trockenlauf"           'if [ "$TROCKEN" = 1 ]; then sag "TROCKEN wuerde stoppen: $d"; continue; fi'  ':'

echo "--- $belegt belegt, $unbelegt unbelegt"
[ "$unbelegt" = 0 ]
