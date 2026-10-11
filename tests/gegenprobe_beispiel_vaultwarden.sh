#!/bin/bash
# gegenprobe_beispiel_vaultwarden.sh -- belegt, dass test_beispiel_vaultwarden.sh
# Beispiel, Vorlage (apt + container) und db_sichern_mariadb wirklich prueft.
# Je Mutation EINE Stelle verfaelscht; der genannte Test muss rot werden.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd -- "$HIER/.." && pwd)"
BSP="$REPO/templates/beispiele/vaultwarden.conf.example"
VOR="$REPO/templates/modul.sh.template"
LIB="$REPO/modules/lib_common.sh"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-gbv.XXXXXX")" || exit 2
[ -n "$W" ] && [ -d "$W" ] || exit 2
trap 'rm -rf "$W"' EXIT

belegt=0; unbelegt=0
mut() {  # mut <bsp|vor|lib> <kennung> <erwarteter roter Test> <alt> <neu>
    local wo="$1" k="$2" t="$3" orig m="$W/$2"
    case "$wo" in bsp) orig="$BSP" ;; vor) orig="$VOR" ;; lib) orig="$LIB" ;; esac
    python3 - "$orig" "$m" "$4" "$5" <<'X'
import sys
s = open(sys.argv[1]).read()
open(sys.argv[2], "w").write(s.replace(sys.argv[3], sys.argv[4], 1))
X
    if cmp -s "$orig" "$m"; then echo "UNBELEGT $k -- Mutation griff nicht"; unbelegt=$((unbelegt+1)); return; fi
    local v="$VOR" b="$BSP" l="$LIB"
    case "$wo" in bsp) b="$m" ;; vor) v="$m" ;; lib) l="$m" ;; esac
    if UUO_TEST_LIB="$l" bash "$HIER/test_beispiel_vaultwarden.sh" "$v" "$b" 2>&1 | grep -q "^ROT   $t"; then
        echo "belegt   $k -> $t rot"; belegt=$((belegt+1))
    else
        echo "UNBELEGT $k -- $t blieb gruen"; unbelegt=$((unbelegt+1))
    fi
}

# Beispiel
mut bsp b0  "B0 Beispiel ohne"        'HEALTH_URL="http://127.0.0.1:8000/alive"'  'HEALTH_URL="http://192.168.1.2:8000/alive"'
mut bsp s1a "S1 Erfolg"               'BINAER_QUELLE="container"'  'BINAER_QUELLE=""'
mut bsp s1b "S1 ... Datenbank"        '    DB_DUMP="$(db_sichern_mariadb vaultwarden "$VW_ENV" "$DB_BEHALTEN")"'  '    :'
mut bsp s3  "S3 Build ohne MariaDB"   'ldd "$1" 2>/dev/null | grep -q libmariadb \'  'true \'
mut bsp s5  "S5 ... Hinweis"          'log_warn "    zcat ${DB_DUMP}'  'log_warn "    gunzip ${DB_DUMP}'
mut bsp s4  "S4 Dump scheitert"       'DB_DUMP="$(db_sichern_mariadb vaultwarden "$VW_ENV" "$DB_BEHALTEN")"'  'DB_DUMP="$(db_sichern_mariadb vaultwarden "$VW_ENV" "$DB_BEHALTEN")"; true'
# Vorlage
mut vor v1  "S1 ... arm64"            "m.get('platform',{}).get('architecture')=='\${oci}'"  "True"
mut vor v2  "S1 ... Tag"              'NEU="${NEU#*:}"; NEU="${NEU%%-*}"'  'NEU="${NEU%%-*}"'
mut vor v3  "S1 ... stop, apt, stop"  '            dienst_stop
        fi ;;'  '        fi ;;'
mut vor v4  "S2 Paket neu"            'if [ -n "$BINAER_QUELLE" ]; then [ -x "$ZIEL" ] && fassung_bin "$ZIEL"'  'if false; then :'
# alte Reihenfolge: Stempel erst nach vor_sicherung
mut vor v5  "S1 ... Datenbank gesichert, gzip lesbar, Stempel" "BACKUP_STAMP=\"\${BACKUP_STAMP:-\$(date '+%Y%m%d-%H%M%S')}\"; export BACKUP_STAMP
vor_sicherung || { log_err \"vor_sicherung gescheitert -- Bestand unveraendert\"; exit 1; }"  "vor_sicherung || { log_err \"vor_sicherung gescheitert -- Bestand unveraendert\"; exit 1; }
BACKUP_STAMP=\"\${BACKUP_STAMP:-\$(date '+%Y%m%d-%H%M%S')}\"; export BACKUP_STAMP"
mut vor v6  "S5 ... Hinweis"          '    nach_rueckweg
    exit 1'  '    exit 1'
mut vor v7  "S5 apt scheitert"        '            || rueckweg "apt-Upgrade fehlgeschlagen"
        if'  '            || true
        if'
mut vor v8  "S7 Architektur"          'case "$ARCH" in arm64|amd64) oci="$ARCH" ;; *)'  'case "$ARCH" in *) oci=arm64 ;; ""|x)'
# Bibliothek
mut lib l1  "S1 ... Kennwort nur"     '    chmod 600 "$cfg"'  '    chmod 644 "$cfg"'
mut lib l2  "S1 ... Host, Port"       '[ "$port" = "$host" ] && port=3306'  'port=3306'
mut lib l3  "S1 ... Datenbank gesichert, gzip lesbar" 'mariadb-dump --defaults-extra-file="$cfg" --single-transaction --quick \
            --routines --events --databases "$db" 2>/dev/null | gzip -c |'  'mariadb-dump --defaults-extra-file="$cfg" --single-transaction --quick \
            --routines --events --databases "$db" 2>/dev/null |'
mut lib l4  "S4 Dump scheitert"       'if [ "$ok" != 1 ] || ! sudo test -s "$dest"; then'  'if false; then'

echo "--- $belegt belegt, $unbelegt unbelegt"
[ "$unbelegt" = 0 ]
