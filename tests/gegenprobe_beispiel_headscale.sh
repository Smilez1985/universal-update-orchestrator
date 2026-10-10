#!/bin/bash
# gegenprobe_beispiel_headscale.sh -- belegt, dass test_beispiel_headscale.sh
# das Beispiel templates/beispiele/headscale.conf.example wirklich prueft. Je
# Mutation EINE Stelle im Beispiel verfaelscht; der genannte Test muss rot werden.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd -- "$HIER/.." && pwd)"
ORIG="$REPO/templates/beispiele/headscale.conf.example"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-gbh.XXXXXX")" || exit 2
[ -n "$W" ] && [ -d "$W" ] || exit 2
trap 'rm -rf "$W"' EXIT

belegt=0; unbelegt=0
mut() {
    local k="$1" t="$2" m="$W/headscale-$1.conf"
    python3 - "$ORIG" "$m" "$3" "$4" <<'X'
import sys
s = open(sys.argv[1]).read()
open(sys.argv[2], "w").write(s.replace(sys.argv[3], sys.argv[4], 1))
X
    if cmp -s "$ORIG" "$m"; then echo "UNBELEGT $k -- Mutation griff nicht"; unbelegt=$((unbelegt+1)); return; fi
    if bash "$HIER/test_beispiel_headscale.sh" "$REPO/templates/modul.sh.template" "$m" 2>&1 | grep -q "^ROT   $t"; then
        echo "belegt   $k -> $t rot"; belegt=$((belegt+1))
    else
        echo "UNBELEGT $k -- $t blieb gruen"; unbelegt=$((unbelegt+1))
    fi
}

mut b0  "B0 Beispiel ohne"           'HEALTH_URL="http://127.0.0.1:8080/health"'  'HEALTH_URL="http://192.168.1.2:8080/health"'
mut s1a "S1 ... arm64-Paket"         'ASSET_MUSTER="headscale_{version}_linux_{arch}.deb"'  'ASSET_MUSTER="headscale_{version}_linux_amd64.deb"'
# Pruefung gegen die echte Konfiguration -> configtest migriert die echte Datenbank
mut s1b "S1 ... configtest gelaufen" 'PRUEF_ARGS=(configtest --config "{pruefdir}/config.yaml")'  'PRUEF_ARGS=(configtest --config "$HS_KONFIG")'
# Konfiguration zeigt weiter auf die echte Datenbank -> configtest migriert sie
mut s1c "S1 ... configtest gelaufen" 'sudo sed -e "s#${db}#${dir}/db.sqlite#" \'  'sudo sed -e "s#nichts#nichts#" \'
mut s2  "S2 configtest lehnt ab"     'PRUEF_ARGS=(configtest --config "{pruefdir}/config.yaml")'  'PRUEF_ARGS=()'
mut s3  "S3 kein SQLite-Pfad"        'if [ -z "$db" ] || ! sudo test -f "$db"; then'  'if false; then'
mut s4  "S4 Health 503"              'HEALTH_URL="http://127.0.0.1:8080/health"'  'HEALTH_URL=""'
mut s1d "S1 Erfolg"                  'PFAD_IM_PAKET="usr/bin/headscale"'  'PFAD_IM_PAKET="usr/share/lintian/overrides/headscale"'
mut s1e "S1 Erfolg"                  'VERSION_ARGS=(version)'  'VERSION_ARGS=(--version)'

echo "--- $belegt belegt, $unbelegt unbelegt"
[ "$unbelegt" = 0 ]
