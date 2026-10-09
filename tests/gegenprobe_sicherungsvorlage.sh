#!/bin/bash
# gegenprobe_sicherungsvorlage.sh -- belegt, dass test_sicherungsvorlage.sh
# die Vorlage wirklich prueft. Je Mutation EINE Stelle verfaelscht; der
# genannte Test muss rot werden, sonst gilt sie als unbelegt.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ORIG="${HIER}/../templates/sicherung.sh.template"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-gps.XXXXXX")" || exit 2
[ -n "$W" ] && [ -d "$W" ] || exit 2
trap 'rm -rf "$W"' EXIT

belegt=0; unbelegt=0
mut() {
    local k="$1" t="$2" m="$W/vorlage-$1"
    python3 - "$ORIG" "$m" "$3" "$4" <<'X'
import sys
s = open(sys.argv[1]).read()
open(sys.argv[2], "w").write(s.replace(sys.argv[3], sys.argv[4], 1))
X
    if cmp -s "$ORIG" "$m"; then echo "UNBELEGT $k -- Mutation griff nicht"; unbelegt=$((unbelegt+1)); return; fi
    if bash "$HIER/test_sicherungsvorlage.sh" "$m" 2>&1 | grep -q "^ROT   $t"; then
        echo "belegt   $k -> $t rot"; belegt=$((belegt+1))
    else
        echo "UNBELEGT $k -- $t blieb gruen"; unbelegt=$((unbelegt+1))
    fi
}

mut s2  "S2 Datenstand scheitert"   'log_err "Datenstand nicht geschrieben -- kein Rollback-Anker"; exit 10'  'log_err "x"; exit 1'
mut s3  "S3 Vollstand scheitert"    'Teilsicherung"; exit 11'               'Teilsicherung"; exit 0'
mut s4  "S4 Vollstand faellig"      'if ! vollstand_noetig; then'           'if true; then'
mut s5  "S5 Vollstand nicht noetig" 'if ! vollstand_noetig; then'           'if false; then'
mut s6  "S6 Ziel nicht nutzbar"     'if ! ziel_pruefen; then'               'if false; then'
mut s7  "S7 --reparieren stellt"    'if ziel_reparieren && ziel_pruefen; then'  'if ziel_pruefen; then'
mut s8  "S8 Pflichtfunktion fehlt"  'for f in ziel_pruefen ziel_reparieren datenstand_schreiben; do'  'for f in ziel_pruefen ziel_reparieren; do'
mut s9  "S9 Vollstand nur halb"     'log_err "vollstand_noetig und vollstand_schreiben nur zusammen -- ${KONF}"
    exit 10'  'log_warn "halb"'
mut s10 "S10 Konfig fehlt"          'kein Anker"
    exit 10'  'kein Anker"
    exit 0'
mut s11 "S11 Trockenlauf"           'if [ "$DRY_RUN" = "1" ]; then'         'if false; then'
mut s12 "S12 aufraeumen"            'trap aufraeumen EXIT'                  ':'
mut u1  "U1 uuo erkennt"            '# uuo-rolle:   sicherung'              '# uuo-rolle:'

echo "--- $belegt belegt, $unbelegt unbelegt"
[ "$unbelegt" = 0 ]
