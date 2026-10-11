#!/bin/bash
# gegenprobe_install.sh -- belegt, dass test_install.sh install.sh wirklich prueft.
# Je Mutation wird install.sh an EINER Stelle verfaelscht; der genannte Test
# muss rot werden. Greift die Mutation nicht (Datei unveraendert), gilt sie
# als unbelegt.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ORIG="${HIER}/../install.sh"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-gpi.XXXXXX")" || exit 2
[ -n "$W" ] && [ -d "$W" ] || exit 2
trap 'rm -rf "$W"' EXIT

belegt=0; unbelegt=0
mut() {  # mut <kennung> <erwarteter roter Test> <alt> <neu>
    local k="$1" t="$2" m="$W/install-$1.sh"
    python3 - "$ORIG" "$m" "$3" "$4" <<'X'
import sys
s = open(sys.argv[1]).read()
open(sys.argv[2], "w").write(s.replace(sys.argv[3], sys.argv[4], 1))
X
    if cmp -s "$ORIG" "$m"; then
        echo "UNBELEGT $k -- Mutation griff nicht"; unbelegt=$((unbelegt+1)); return
    fi
    if bash "$HIER/test_install.sh" "$m" 2>&1 | grep -q "^ROT   $t"; then
        echo "belegt   $k -> $t rot"; belegt=$((belegt+1))
    else
        echo "UNBELEGT $k -- $t blieb gruen"; unbelegt=$((unbelegt+1))
    fi
}

mut g1 "I1 Trockenlauf aendert nichts"   'if [ "$DRY" = 1 ]; then
        p "    WUERDE $('  'if false; then
        p "    WUERDE $('
mut g2 "I2 Sicherung scharf"             'DRY_RUN="$DRY" bash "$sm"'   'DRY_RUN=1 bash "$sm"'
mut g3 "I2 umbenannt nach U2"            'pihole) echo 30 ;;'          'pihole) echo "" ;;'
mut g4 "I2 Kopf ergaenzt"                'tail -n +2 -- "$a"; } >"$n.uuo-neu"'  'tail -n +3 -- "$a"; } >"$n.uuo-neu"'
mut g5 "I2 alter Cron weg"               'loesche "$(R /etc/cron.d/dietpi-updateroutine)"'  ':'
mut g6 "I3 zweiter Lauf"                 'if [ -f "$ziel" ] && cmp -s -- "$quelle" "$ziel"; then'  'if false; then'
mut g7 "I4 vorhandene Konfig"            'if [ -f "$KONF" ]; then'     'if false; then'
mut g8 "I4 neueres Modul"                'if [ -n "$vf" ] && [ "$vf" != "$qf" ] && ! aelter "$vf" "$qf"; then'  'if false; then'
mut g9 "I5 uuo-Module weg, fremde bleiben" 'if [ "$(kopf_wert "$f" projekt)" = uuo ]; then loesche "$f"'  'if true; then loesche "$f"'
mut g10 "I7 Sicherung rc 10"             '[ "$rc" = 0 ] || { fehl "Sicherung rc=$rc'  'true || { fehl "Sicherung rc=$rc'
mut g11 "I8 falsch erkannt"              '[ "$rc" = 0 ] && [ "$soll" = "$ist" ] || zurueck'  'true || zurueck'
mut g12 "I10 Modul eines anderen Projekts" 'if [ "$vp" != uuo ]; then'  'if false; then'
# Ohne die Zeile kaeme pishrink dazu; Schritt 5 erkennt dann ein Modul zu viel
# und nimmt den Rueckweg -- rot wird deshalb die Uebernahme selbst.
mut g13 "I2 Uebernahme rc 0"             'UUO_MITGELIEFERT="$neu_mitg"; fi'  ':; fi'
mut g14 "I11 Arbeitsverzeichnis 0711"   'mkdir -p -- "$T" && chmod 0711 "$T"'  'mkdir -p -- "$T" && chmod 0700 "$T"'
mut g15 "I11 Konfig: UUO_TMP"           'UUO_TMP="${UUO_TMP:-${UUO_STATE_VORGABE%/}/tmp}"'  'UUO_TMP="${UUO_TMP:-/var/tmp}"'
mut g16 "I12 Kurzbefehle abgelegt"      'inhalt="$(cat -- "$REPO/templates/kurzbefehle.sh")" && lege_text "$kb"'  'false && lege_text "$kb"'
mut g17 "I12 Uninstall entfernt die Kurzbefehle" '"$(R /etc/bashrc.d/uuo-kurzbefehle.sh)" "$(R /etc/profile.d/uuo-kurzbefehle.sh)"; do'  '; do'
mut g18 "I11 fremder UUO_TMP"          '"${UUO_STATE%/}"/*) T_EIGEN=1 ;;'  '*) T_EIGEN=1 ;;'
mut g19 "I13 Pruefsummen gemerkt"     'NEU_SUMME["${ziel#"$WURZEL"}"]="$(summe "$ziel")"
    p "    geschrieben'  ':
    p "    geschrieben'
mut g20 "I13 Handarbeit bei gleicher Fassung" 'if [ "$lokal" = 1 ] && [ "$vf" = "$qf" ]; then'  'if false; then'
mut g21 "I13 Repo geaendert ohne neue Fassung" 'if [ "$vs" = "$qs" ] && [ "$v" = "$H/modules/${q##*/}" ]; then'  'if [ "$vf" = "$qf" ]; then'
mut g22 "I13 neue Fassung ersetzt, Handarbeit vorher gesichert" 'if [ "$lokal" = 1 ] || [ -z "$gs" ]; then'  'if [ -z "$gs" ]; then'
mut g23 "I13 ohne gemerkte Summe"      'if [ "$lokal" = 1 ] || [ -z "$gs" ]; then'  'if [ "$lokal" = 1 ]; then'
mut g24 "I14 Uebernahme rc 0, Befehl ist Weiterleiter"  'lege_text "$bf" 0755 - befehl "$text" ||'  'true ||'
mut g25 "I14 Original gesichert"       'cp -p -- "$bf" "$SICH/befehle/${bf##*/}" && cmp'  'true && cmp'
mut g26 "I14 Vorlage des Bestandsmoduls" '[ -f "$t" ] && [ "${t%.sh}" = "$t" ] && cmp -s -- "$t" "$SICH/befehle/${bf##*/}" || continue'  'continue'
mut g27 "I14 Koeder unberuehrt"         'grep -q -- '"'"'--rollback'"'"' "$f" 2>/dev/null || continue'  ':'
mut g28 "I14 Aufruf"                    '*) exec /bin/bash $UUO_HOME/uuo --rollback $2 \"\$@\" ;;'  '*) exec /bin/bash $UUO_HOME/uuo --rollback \"\$@\" ;;'
mut g29 "I14 Uninstall entfernt den Weiterleiter" '[ "$art" = befehl ] && [ -f "$(R "$pf")" ]'  'false && [ -f "$(R "$pf")" ]'
mut g30 "I14 --bestand-zurueck holt das Original" 'for bb in "$b"/befehle/*; do'  'for bb in; do'
mut g31 "I14 Rueckweg holt den Befehl"  'for bb in "$SICH"/befehle/*; do [ -f "$bb" ]'  'for bb in; do [ -f "$bb" ]'
mut g32 "I14 Trockenlauf nennt den Befehl" 'p "    WUERDE ${bf#"$WURZEL"} sichern'  'p "    ${bf#"$WURZEL"} sichern'

echo "--- $belegt belegt, $unbelegt unbelegt"
[ "$unbelegt" = 0 ]
