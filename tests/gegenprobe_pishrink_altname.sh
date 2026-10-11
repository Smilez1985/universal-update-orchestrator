#!/bin/bash
# gegenprobe_pishrink_altname.sh -- belegt, dass test_pishrink_altname.sh
# den Rueckfall auf die alten Dateinamen (U17) wirklich prueft. Je Mutation
# EINE Stelle verfaelscht; der genannte Test muss rot werden.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ORIG="${HIER}/../pc/pi-shrink.sh"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-gpan.XXXXXX")" || exit 2
[ -n "$W" ] && [ -d "$W" ] || exit 2
trap 'rm -rf "$W"' EXIT

belegt=0; unbelegt=0
mut() {
    local k="$1" t="$2" m="$W/pc-$1.sh"
    python3 - "$ORIG" "$m" "$3" "$4" <<'X'
import sys
s = open(sys.argv[1]).read()
open(sys.argv[2], "w").write(s.replace(sys.argv[3], sys.argv[4], 1))
X
    if cmp -s "$ORIG" "$m"; then echo "UNBELEGT $k -- Mutation griff nicht"; unbelegt=$((unbelegt+1)); return; fi
    if bash "$HIER/test_pishrink_altname.sh" "$m" 2>&1 | grep -q "^ROT   $t"; then
        echo "belegt   $k -> $t rot"; belegt=$((belegt+1))
    else
        echo "UNBELEGT $k -- $t blieb gruen"; unbelegt=$((unbelegt+1))
    fi
}

mut a1 "A1 frischer PC"              'CONF="${CONF:-$ETC/pi-shrink.conf}"'  'CONF="${CONF:-$ETC/pihole-shrink.conf}"'
mut a2 "A2 eingerichteter PC"        '    CONF="$ETC/pihole-shrink.conf"'  '    :'
mut a2b "A2 eingerichteter PC"       '[ ! -e "$ETC/pi-shrink.cred" ] && [ -e "$ETC/pihole-shrink.cred" ]; then'  'false; then'
mut a3 "A3 neue Dateien da"          '[ ! -e "$ETC/pi-shrink.conf" ] && [ -e "$ETC/pihole-shrink.conf" ]; then'  '[ -e "$ETC/pihole-shrink.conf" ]; then'
mut a4 "A4 neue Konfig, nur alte"    'NAS_CRED="${NAS_CRED:-$ETC/pi-shrink.cred}"'  'NAS_CRED="$ETC/pi-shrink.cred"'
mut a5 "A5 Hinweis"                  '[ -n "$ALT_NAME_HINWEIS" ] && log "HINWEIS $ALT_NAME_HINWEIS"'  ':'

echo "--- $belegt belegt, $unbelegt unbelegt"
[ "$unbelegt" -eq 0 ]
