#!/bin/bash
# gegenprobe_beispiel_caddy.sh -- belegt, dass test_beispiel_caddy.sh das
# Beispiel templates/beispiele/caddy.conf.example wirklich prueft. Je Mutation EINE
# Stelle im Beispiel verfaelscht; der genannte Test muss rot werden.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd -- "$HIER/.." && pwd)"
ORIG="$REPO/templates/beispiele/caddy.conf.example"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-gbc.XXXXXX")" || exit 2
[ -n "$W" ] && [ -d "$W" ] || exit 2
trap 'rm -rf "$W"' EXIT

belegt=0; unbelegt=0
mut() {
    local k="$1" t="$2" m="$W/caddy-$1.conf"
    python3 - "$ORIG" "$m" "$3" "$4" <<'X'
import sys
s = open(sys.argv[1]).read()
open(sys.argv[2], "w").write(s.replace(sys.argv[3], sys.argv[4], 1))
X
    if cmp -s "$ORIG" "$m"; then echo "UNBELEGT $k -- Mutation griff nicht"; unbelegt=$((unbelegt+1)); return; fi
    if bash "$HIER/test_beispiel_caddy.sh" "$REPO/templates/modul.sh.template" "$m" 2>&1 | grep -q "^ROT   $t"; then
        echo "belegt   $k -> $t rot"; belegt=$((belegt+1))
    else
        echo "UNBELEGT $k -- $t blieb gruen"; unbelegt=$((unbelegt+1))
    fi
}

mut b0  "B0 Beispiel ohne"    'caddy-dns%2F<dns-provider>'           'caddy-dns%2Fduckdns'
mut s1a "S1 ... geladen"      '&version=v{version}'                  ''
mut s1b "S1 ... Paket"        'PAKET_HALTEN="caddy"'                 'PAKET_HALTEN=""'
mut s1c "S1 ... validate"     'PRUEF_ARGS=(validate --config /etc/caddy/Caddyfile --adapter caddyfile)'  'PRUEF_ARGS=()'
mut s2  "S2 DNS-Modul"        'zusatz_pruefung() { "$1" list-modules 2>/dev/null | grep -qx "$PFLICHT_MODUL"; }'  'zusatz_pruefung() { :; }'
mut s1d "S1 Erfolg"           'VERSION_ARGS=(version)'               'VERSION_ARGS=(--version)'

echo "--- $belegt belegt, $unbelegt unbelegt"
[ "$unbelegt" = 0 ]
