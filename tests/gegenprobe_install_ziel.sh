#!/bin/bash
# gegenprobe_install_ziel.sh -- belegt, dass test_install_ziel.sh die
# Zielwahl des Installers (U17) wirklich prueft. Je Mutation EINE Stelle
# verfaelscht; der genannte Test muss rot werden, sonst gilt sie als unbelegt.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ORIG="${HIER}/../install.sh"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-giz.XXXXXX")" || exit 2
[ -n "$W" ] && [ -d "$W" ] || exit 2
trap 'rm -rf "$W"' EXIT

belegt=0; unbelegt=0
mut() {
    local k="$1" t="$2" m="$W/install-$1.sh"
    python3 - "$ORIG" "$m" "$3" "$4" <<'X'
import sys
s = open(sys.argv[1]).read()
open(sys.argv[2], "w").write(s.replace(sys.argv[3], sys.argv[4], 1))
X
    if cmp -s "$ORIG" "$m"; then echo "UNBELEGT $k -- Mutation griff nicht"; unbelegt=$((unbelegt+1)); return; fi
    if bash "$HIER/test_install_ziel.sh" "$m" 2>&1 | grep -q "^ROT   $t"; then
        echo "belegt   $k -> $t rot"; belegt=$((belegt+1))
    else
        echo "UNBELEGT $k -- $t blieb gruen"; unbelegt=$((unbelegt+1))
    fi
}

mut j1  "J1 ohne Ziel"       'Z_ART="$ARG_ZIEL"; Z_HOST='  'Z_ART="${ARG_ZIEL:-usb}"; Z_UUID="${UUO_ZIEL_UUID:-geraten}"; Z_HOST='
mut j2  "J2 --ziel unbekannt"  'case "$ARG_ZIEL" in ""|smb|usb|lokal) ;; *)'  'case "$ARG_ZIEL" in *) ;; x)'
mut j3  "J3 ... Modus 0640"   'lege "$fbk" "$t" 0640'                 'lege "$fbk" "$t" 0644'
mut j3b "J3 ... Ziel vorher"   '    while IFS= read -r z; do p "    | ${z#*\] }"; done <"$tl"'  '    :'
mut j4  "J4 zweiter Lauf"      'if [ -e "$fbk" ] && [ "$ZIEL_NEU" = 0 ]; then'  'if false; then'
mut j5  "J5 --ziel-neu"        'cp -p -- "$fbk" "${fbk}.vor-${STEMPEL}"'  'true'
mut j6  "J6 lokal Verzeichnis fehlt"  'if [ "$rc" != 0 ]; then
        rm -f "$t"'  'if false; then
        rm -f "$t"'
mut j7  "J7 lokal ohne"        'lokal) [ -n "$Z_VERZ" ] || { fehl'     'lokal) true || { fehl'
mut j8  "J8 Ordner"            '*/*|.*|"") fehl "UUO_ZIEL_ORDNER'      '"") fehl "UUO_ZIEL_ORDNER'
mut j9  "J9 Trockenlauf"       'if [ "$DRY" = 1 ]; then
        p "    WUERDE anlegen'  'if false; then
        p "    WUERDE anlegen'
mut j10 "J10 usb angeschlossen"  '"ZIEL_UUID=\"$Z_UUID\""'            '"ZIEL_UUID=\"\""'
mut j10b "J10 ... PC-Teil"     '[ "$Z_ART" != smb ] && ist_mitgeliefert pishrink'  'false'
mut j12 "J12 smb erreichbar"   '"NAS_SHARE=\"$Z_FREIGABE\""'          '"NAS_SHARE=\"\""'
mut j14 "J14 smb unvollstaendig"  '[ -n "$Z_HOST" ] && [ -n "$Z_FREIGABE" ] && [ -n "$Z_CRED" ]'  '[ -n "$Z_HOST" ]'
mut j15 "J15 ... Zugangsdatei"  'chmod 0600 "$tl.uuo-neu"'            'chmod 0644 "$tl.uuo-neu"'
mut j16 "J16 Passwort"         'IFS= read -rs pw || pw=""; echo >&2'  'IFS= read -rs pw || pw=""; echo "pw=$pw" >&2'

echo "--- $belegt belegt, $unbelegt unbelegt"
[ "$unbelegt" = 0 ]
