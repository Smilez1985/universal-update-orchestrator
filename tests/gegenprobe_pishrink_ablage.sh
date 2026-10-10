#!/bin/bash
# gegenprobe_pishrink_ablage.sh -- belegt, dass test_pishrink_ablage.sh die
# drei Dateien wirklich prueft. Je Mutation EINE Stelle verfaelscht; der
# genannte Test muss rot werden, sonst gilt sie als unbelegt.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
FB="${HIER}/../modules/10-update_fullbackup.sh"
PS="${HIER}/../modules/25-update_pishrink.sh"
PC="${HIER}/../pc/pihole-shrink.sh"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-gpa.XXXXXX")" || exit 2
[ -n "$W" ] && [ -d "$W" ] || exit 2
trap 'rm -rf "$W"' EXIT

belegt=0; unbelegt=0
# mut <kennung> <welche: fb|ps|pc> <erwarteter-test> <alt> <neu>
mut() {
    local k="$1" welche="$2" t="$3" orig m f="$W/fb" p="$W/ps" c="$W/pc"
    case "$welche" in fb) orig="$FB" ;; ps) orig="$PS" ;; pc) orig="$PC" ;; esac
    cp "$FB" "$f"; cp "$PS" "$p"; cp "$PC" "$c"
    m="$W/$welche"
    python3 - "$orig" "$m" "$4" "$5" <<'X'
import sys
s = open(sys.argv[1]).read()
open(sys.argv[2], "w").write(s.replace(sys.argv[3], sys.argv[4], 1))
X
    if cmp -s "$orig" "$m"; then echo "UNBELEGT $k -- Mutation griff nicht"; unbelegt=$((unbelegt+1)); return; fi
    if bash "$HIER/test_pishrink_ablage.sh" "$f" "$p" "$c" 2>&1 | grep -q "^ROT   $t"; then
        echo "belegt   $k -> $t rot"; belegt=$((belegt+1))
    else
        echo "UNBELEGT $k -- $t blieb gruen"; unbelegt=$((unbelegt+1))
    fi
}

mut a1 fb "A1 Pruefsumme passt"   'printf '"'"'%s  %s\n'"'"' "$SHA" "$NAME"'  'printf '"'"'%s  %s\n'"'"' "0000" "$NAME"'
mut a2 fb "A2 Ziel usb"           'if [ "${ZIEL_ART:-smb}" != "smb" ]; then'  'if false; then'
mut a3 fb "A3 Unterordner"        '! [[ "$UNTER" =~ ^[a-z0-9_-]+$ ]]'        'false'
mut a5 fb "A5 ablegen sichert"    'log_ok "abgelegt: ${ZIEL}/${NAME} (sha256 ${SHA:0:12})"
    exit 0'  'log_ok "abgelegt"'
mut a6 fb "A6 Trockenlauf"        'if [ "$DRY_RUN" = "1" ]; then
        log "TROCKEN wuerde ablegen'  'if false; then
        log "TROCKEN wuerde ablegen'
mut p1 ps "P1 aktuell"            '    log_ok "pishrink ist aktuell (${ALT})"
    fuer_pc_ablegen; exit $?'  '    log_ok "pishrink ist aktuell (${ALT})"
    exit 0'
mut p2 ps "P2 aktualisiert"       '(Sicherung: ${BAK})"
fuer_pc_ablegen; exit $?'  '(Sicherung: ${BAK})"
exit 0'
mut p3 ps "P3 Ziel keine"         '3) log "        Ablage fuers PC-Teil entfaellt'  '9) log "        Ablage fuers PC-Teil entfaellt'
mut p4 ps "P4 Ablage scheitert"   '*) log_err "Ablage fuers PC-Teil gescheitert (rc ${rc}) -- der PC behaelt seine alte Fassung"; return 1'  '*) return 0'
mut p5 ps "P5 zwei"               'if [ "$n" != "1" ]; then'  'if [ "$n" = "0" ]; then'
mut c1 pc "C1 PC-Teil laedt"      'pishrink_bereitstellen  || {'  'curl -fsSL x; pishrink_bereitstellen  || {'
mut c3 pc "C3 Pruefsumme passt"   'mv -f "${PISHRINK_LOKAL}.neu" "$PISHRINK_LOKAL" || return 1'  'rm -f "${PISHRINK_LOKAL}.neu"'
mut c4 pc "C4 Pruefsumme passt nicht"  '[ -n "$soll" ] && [ "$soll" = "$ist" ] || grund='  'true || grund='
mut c5 pc "C5 Pruefsumme passt nicht, keine"  'log_err "pishrink auf dem Ziel unbrauchbar (${grund}) und keine lokale Fassung"
        return 1'  'return 0'
mut c6 pc "C6 Pruefsumme fehlt"   'grund="Pruefsumme fehlt: ${PISHRINK}.sha256"'  'soll=""; ist=""'

echo "--- $belegt belegt, $unbelegt unbelegt"
[ "$unbelegt" = 0 ]
