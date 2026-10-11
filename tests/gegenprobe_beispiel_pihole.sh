#!/bin/bash
# gegenprobe_beispiel_pihole.sh -- belegt, dass test_beispiel_pihole.sh
# Beispiel und Vorlage (eigener-updater) wirklich prueft.
# Je Mutation EINE Stelle verfaelscht; der genannte Test muss rot werden.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd -- "$HIER/.." && pwd)"
BSP="$REPO/templates/beispiele/pihole.conf.example"
VOR="$REPO/templates/modul.sh.template"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-gbp.XXXXXX")" || exit 2
[ -n "$W" ] && [ -d "$W" ] || exit 2
trap 'rm -rf "$W"' EXIT

belegt=0; unbelegt=0
mut() {  # mut <bsp|vor> <kennung> <erwarteter roter Test> <alt> <neu>
    local wo="$1" k="$2" t="$3" orig m="$W/$2"
    case "$wo" in bsp) orig="$BSP" ;; vor) orig="$VOR" ;; esac
    python3 - "$orig" "$m" "$4" "$5" <<'X'
import sys
s = open(sys.argv[1]).read()
open(sys.argv[2], "w").write(s.replace(sys.argv[3], sys.argv[4], 1))
X
    if cmp -s "$orig" "$m"; then echo "UNBELEGT $k -- Mutation griff nicht"; unbelegt=$((unbelegt+1)); return; fi
    local v="$VOR" b="$BSP"
    case "$wo" in bsp) b="$m" ;; vor) v="$m" ;; esac
    if bash "$HIER/test_beispiel_pihole.sh" "$v" "$b" "" 2>&1 | grep -q "^ROT   $t"; then
        echo "belegt   $k -> $t rot"; belegt=$((belegt+1))
    else
        echo "UNBELEGT $k -- $t blieb gruen"; unbelegt=$((unbelegt+1))
    fi
}

# Beispiel
mut bsp b1  "S1 ... Dienst nicht gestoppt"  'DIENST_STOPPEN=0'  'DIENST_STOPPEN=1'
mut bsp b2  "S1 ... Ausschluesse"           '    --exclude=etc/pihole/pihole-FTL.db
'  ''
mut bsp b3  "S1 ... Paar mit einem Stempel"  'PROGRAMM_NAME="pihole-ftl"'  'PROGRAMM_NAME="pihole-FTL-neu"'
mut bsp b4  "S8 --staende: neues Paar zuerst, alter Bestand" 'PROGRAMM_NAME_ALT="pihole-FTL"'  'PROGRAMM_NAME_ALT=""'
mut bsp b5  "T1 unbekanntes Format"                   '[ "$n" -gt 0 ] || { log_warn'  'true || { log_warn'
mut bsp b6  "S1 ... Stand nach dem Lauf"    '    log "Stand nach dem Lauf:"'  '    :'
mut bsp b7  "S1 ... pihole-meta gehalten"   'PAKET_HALTEN="pihole-meta"'  'PAKET_HALTEN=""'
# Vorlage
mut vor v1  "S2 aktuell"                    '1) log_ok "Kein Update verfuegbar (update_noetig) -- nichts zu tun"; exit 0 ;;'  '1) ;;'
mut vor v2  "S3 nicht feststellbar"         '*) log_err "Versionsstand nicht feststellbar (update_noetig rc ${gate}) -- es wird NICHT blind aktualisiert"; exit 1 ;;'  '*) ;;'
mut vor v3  "S2 aktuell + FORCE_PIHOLE=1"   'if [ "${FORCE_UPDATE:-0}" = "1" ]; then
                log_warn "FORCE_UPDATE=1 -- update_noetig uebergangen"'  'if false; then
                :'
mut vor v4  "S1 ... Paar mit einem Stempel"  '        BAK="$(backup_file "$ZIEL" "$PROG")" ||'  '        true ||'
mut vor v5  "S4 FTL tot: Stufe 1"           'if [ "$voll" = 0 ] && [ -n "$DIENST" ]; then log_ok "Stufe 1 genuegt'  'if false; then log_ok "Stufe 1 genuegt'
mut vor v6  "S5 Konfig kaputt: Stufe 2"     '    restore_tree "$ar" || return 1'  '    return 1'
mut vor v7  "S6 Dienst bleibt tot"          '    log_err "    sudo systemctl status ${DIENST}; sudo journalctl -u ${DIENST} -n 50"'  '    :'
mut vor v8  "S1 ... Dienst nicht gestoppt"  '[ "$DIENST_STOPPEN" = 1 ] && dienst_stop'  'dienst_stop'
mut vor v9  "S7 Updater-Fehler"             'run "Updater" sudo sh -c "$UPDATE_BEFEHL" || rueckweg "Updater meldet Fehler"'  'run "Updater" sudo sh -c "$UPDATE_BEFEHL" || true'
mut vor v10 "S9 --rollback <stand des Bestands>" '    rueck_gestuft "$pr" "$ar" voll || exit 1'  '    rueck_gestuft "$pr" "$ar" 0 || exit 1'
mut vor v11 "S9 ... vorher gesichert"       'backup_file "$ZIEL" "${PROG}-vor-rollback" >/dev/null \'  'true \'
mut vor v12 "S8 --staende: neues Paar zuerst, alter Bestand" '[ -n "$SICHERUNG_NAME_ALT" ] && muster+='  'false && muster+='

echo "--- $belegt belegt, $unbelegt unbelegt"
[ "$unbelegt" = 0 ]
