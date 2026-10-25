#!/bin/bash
# gegenprobe_uuo.sh -- belegt, dass test_uuo.sh die Regeln wirklich prueft.
# Je Mutation wird ./uuo an EINER Stelle verfaelscht; der genannte Test muss
# rot werden. Greift die Mutation nicht (Datei unveraendert), gilt sie als
# unbelegt -- sonst saehe eine wirkungslose Mutation wie bestanden aus.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ORIG="${HIER}/../uuo"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-gp.XXXXXX")" || exit 2
[ -n "$W" ] && [ -d "$W" ] || exit 2
trap 'rm -rf "$W"' EXIT

belegt=0; unbelegt=0
# mut <kennung> <erwarteter roter Test> <python-ersetzung: alt> <neu>
mut() {
    local k="$1" t="$2" alt="$3" neu="$4" m="$W/uuo-$1"
    python3 - "$ORIG" "$m" "$alt" "$neu" <<'X'
import sys
s = open(sys.argv[1]).read()
open(sys.argv[2], "w").write(s.replace(sys.argv[3], sys.argv[4], 1))
X
    if cmp -s "$ORIG" "$m"; then
        echo "UNBELEGT $k -- Mutation griff nicht"; unbelegt=$((unbelegt+1)); return
    fi
    mkdir -p "$W/$k/tests" "$W/$k/modules"
    cp "$HIER/test_uuo.sh" "$W/$k/tests/"; cp "$HIER/../modules/lib_common.sh" "$W/$k/modules/"
    if bash "$W/$k/tests/test_uuo.sh" "$m" 2>&1 | grep -q "^ROT   $t"; then
        echo "belegt   $k -> $t rot"; belegt=$((belegt+1))
    else
        echo "UNBELEGT $k -- $t blieb gruen"; unbelegt=$((unbelegt+1))
    fi
}

mut m1 "T1 Reihenfolge"            '| LC_ALL=C sort)'                          '| LC_ALL=C sort -r)'
mut m2 "T2 nur echte Module"       '[ -f "$f" ] && [ -x "$f" ]'              '[ -f "$f" ]'
mut m3 "T2 nicht ausfuehrbares"    'folgt dem Namensschema, ist aber nicht'   'folgt dem Schema, ist aber nicht'
mut m4 "T3 rc = Zahl"              'failed=$((failed + 1))
    fi
done

log "=== Zusammenfassung ==="'  'failed=1
    fi
done

log "=== Zusammenfassung ==="'
mut m5 "T4 --nur mit Sicherung"    'WAHL+=("$i")
        fi
    fi'                       ':
        fi
    fi'
mut m6 "T5 MODULES="               'NUR="$MODULES"'                           'NUR=""'
mut m7 "T8 unbekanntes Modul"      'results+=("${e}: FEHLT")
            failed=$((failed + 1))' 'results+=("${e}: FEHLT")'
mut m8 "T9 Sperre"                 'if ! flock -n 9; then
    echo "$(date'  'if false; then
    echo "$(date'
mut m9 "T7 Auswahl ueber Dateinamen" '|| [ "$e" = "${b%.sh}" ]'              ''
mut m10 "T11 warten/reparieren"    'bash "$datei" --reparieren;'              ': ;'
mut m11 "T12 genau UUO_SICHERUNG_VERSUCHE" '[ "$versuch" -lt "$UUO_SICHERUNG_VERSUCHE" ]' '[ "$versuch" -le "$UUO_SICHERUNG_VERSUCHE" ]'
mut m12 "T12 Pause-Marke"          'mv -f "${PAUSE_MARKE}.neu" "$PAUSE_MARKE" 2>/dev/null;' 'mv -f "${PAUSE_MARKE}.neu" "${PAUSE_MARKE}.x" 2>/dev/null;'
mut m13 "T13 pausiert"             'if [ -e "$PAUSE_MARKE" ]; then
    log_err "uuo ist PAUSIERT' 'if false; then
    log_err "uuo ist PAUSIERT'
mut m14 "T14 --freigeben entfernt" 'if rm -f -- "$PAUSE_MARKE" 2>/dev/null ||' 'if true ||'
mut m15 "T15 Teilsicherung: weiter" 'teilsicherung=1
        continue'                  'teilsicherung=1'
mut m16 "T16 rc 10 ausserhalb"     'if [ "${M_ROLLE[$i]}" = "sicherung" ] && [ "$rc" -eq 10 ]; then' 'if [ "$rc" -eq 10 ]; then'

mut m17 "T18 Shell-Meldung"        'if zustand_schreiben "$MELDUNG" "$neu"; then' 'if true; then'
mut m18 "T18 Melder mit Betreff"   'bash "$m" "$betreff" "$text"; rc=$?'   'rc=0'
mut m19 "T19 Melderfehler"         'log_err "Melder ${b} scheitert'        'log "Melder ${b} scheitert'
mut m20 "T20 Wiederholung im Protokoll" 'grep -qxF -- "$f" "$FEHLERSTAND"'  'false'
mut m21 "T21 anderer rc"           'grep -qxF -- "$f" "$FEHLERSTAND"'      'grep -q -- "${f% *}" "$FEHLERSTAND"'
mut m22 "T22 --quittieren"         'if rm -f -- "$MELDUNG" 2>/dev/null ||' 'if true ||'
mut m23 "T23 Pause in der Meldung" 'melden "uuo: PAUSIERT -- Sicherung gescheitert" "$t";' ':;'
mut m24 "T17 Erfolg meldet nichts" 'if [ "$failed" -gt 0 ] || [ "$teilsicherung" = "1" ]; then' 'if true; then'
mut m25 "T25 --erzwingen"          '[ "$ERZWINGEN" = 1 ] && export FORCE_UPDATE=1'  ':'
mut m26 "T26 --staende"            'bash "${M_DATEI[$treffer]}" --staende 2>&1 1>&3'  'bash "${M_DATEI[$treffer]}" 2>&1 1>&3'
mut m27 "T27 --rollback <stand>"   '--rollback ${MODUL_STAND:+"$MODUL_STAND"}; rc=$?'  '--rollback; rc=$?'
mut m28b "T28b Bestandsmodul"       'if [ "$rc" = 2 ]; then bash "${M_DATEI[$treffer]}" --list-backups; rc=$?'  'if false; then :'
mut m28c "T28c Bestandsmodul: kein"  '{ fehler="$(bash "${M_DATEI[$treffer]}" --staende 2>&1 1>&3 3>&-)"; rc=$?; } 3>&1'  'bash "${M_DATEI[$treffer]}" --staende; rc=$?'
mut m28d "T28c Vorlagemodul"        'elif [ -n "$fehler" ]; then printf '"'"'%s\n'"'"' "$fehler" >&2; fi'  'fi'
mut m28e "T28c Vorlagemodul"         '2>&1 1>&3 3>&-)"'  '2>&1 1>/dev/null 3>&-)"'
mut m31 "T31 Bilanz: Rollback gelungen"  'UUO_ROLLBACK_MARKE="$RB_MARKE" bash "${M_DATEI[$i]}"; rc=$?'  'bash "${M_DATEI[$i]}"; rc=$?'
mut m31b "T31 Bilanz: Rollback misslungen" '*) printf '"'"', Rollback MISSLUNGEN'"'"' ;;'  '*) ;;'
mut m31c "T31 Bilanz: ohne Rollback"     '[ -n "$RB_MARKE" ] && : >"$RB_MARKE"'  ':'
mut m27b "T27 --rollback waehrend" 'flock -n 9 || { echo "uuo: laeuft bereits (Sperre ${UUO_LOCK}) -- kein Rollback'  'true || { echo "uuo: laeuft bereits (Sperre ${UUO_LOCK}) -- kein Rollback'
mut m28 "T28 unbekanntes Modul"    '[ -n "$treffer" ] || { echo "uuo: Modul ${MODUL_ZIEL} nicht gefunden'  'treffer=0; [ -n "$treffer" ] || { echo "uuo: Modul ${MODUL_ZIEL} nicht gefunden'
mut m29 "T29 --aufraeumen"         'bash "$wz" "${WERKZEUG_ARGS[@]}"; exit $?'  'exit 0'
mut m29b "T29 --herunterfahren"    '--neustart|--trotzdem) WERKZEUG_ARGS+=("$1") ;;'  '--neustart|--trotzdem) ;;'
mut m30 "T30 waehrend eines Laufs" 'echo "uuo: ein Lauf ist aktiv (Sperre ${UUO_LOCK}) -- ${WERKZEUG%.sh} spaeter erneut" >&2
        exit 75'  ':'
mut m30b "T30 Werkzeug fehlt"      '[ -r "$wz" ] || wz=""'  ':'

echo "---"
echo "$belegt belegt, $unbelegt unbelegt"
[ "$unbelegt" -eq 0 ]
