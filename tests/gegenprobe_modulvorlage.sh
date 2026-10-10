#!/bin/bash
# gegenprobe_modulvorlage.sh -- belegt, dass test_modulvorlage.sh die Vorlage
# wirklich prueft. Je Mutation wird die Vorlage an EINER Stelle verfaelscht;
# der genannte Test muss rot werden. Greift die Mutation nicht, gilt sie als
# unbelegt.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ORIG="${HIER}/../templates/modul.sh.template"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-gpm.XXXXXX")" || exit 2
[ -n "$W" ] && [ -d "$W" ] || exit 2
trap 'rm -rf "$W"' EXIT

belegt=0; unbelegt=0
mut() {  # mut <kennung> <erwarteter roter Test> <alt> <neu>
    local k="$1" t="$2" m="$W/vorlage-$1"
    python3 - "$ORIG" "$m" "$3" "$4" <<'X'
import sys
s = open(sys.argv[1]).read()
open(sys.argv[2], "w").write(s.replace(sys.argv[3], sys.argv[4], 1))
X
    if cmp -s "$ORIG" "$m"; then
        echo "UNBELEGT $k -- Mutation griff nicht"; unbelegt=$((unbelegt+1)); return
    fi
    if bash "$HIER/test_modulvorlage.sh" "$m" 2>&1 | grep -q "^ROT   $t"; then
        echo "belegt   $k -> $t rot"; belegt=$((belegt+1))
    else
        echo "UNBELEGT $k -- $t blieb gruen"; unbelegt=$((unbelegt+1))
    fi
}

mut v1  "V1 Backup"            'BAK="$(backup_file "$ZIEL" "$NAME")" ||'   'BAK="" ; true ||'
mut v2  "V2 keine neue Fassung" '[ "$CUR" = "$NEU" ]; then'                 'false; then'
mut v3  "V3 Pruefung lehnt ab"  'if ausgabe="$(sudo -u "$ben" "${cmd[@]}" 2>&1)"; then'  'if true; then'
mut v4  "V4 Pruefung mit {neu}" 'pa=("${PRUEF_ARGS[@]//\{neu\}/${PRUEF_DIR}/neu}")'      'pa=("${PRUEF_ARGS[@]}")'
mut v5  "V5 Dienst tot"         'if [ -n "$DIENST" ] && ! service_healthy "$DIENST" 10; then'  'if false; then'
# Rot wird der Teil "kein stop": nach dem Tausch faengt die Fassungspruefung den Fehler sonst noch ab.
mut v6  "V6 gesichert vor dem Laden"    'if [ "$ver" != "$NEU" ]; then'             'if false; then'
mut v7  "V7 kein ELF"           'ist_elf "$NEW" || {'                       'true || {'
mut v8  "V8 Trockenlauf"        '[ "$DRY_RUN" = "1" ] && { log_ok "TROCKENLAUF'  'false && { log_ok "TROCKENLAUF'
mut v9  "V9 Quelle weg"         'log_warn "Release-API nicht lesbar (${GH_REPO}) -- Update verschoben, Bestand unveraendert"; exit 0;'  'log_err "Release-API nicht lesbar"; exit 1;'
mut v10 "V10 Konfig fehlt"      'if [ ! -r "$KONF" ]; then'                 'if false; then'
mut v11 "V11 zusatz_pruefung"   'if ! zusatz_pruefung "$NEW"; then'          'if false; then'
mut v12 "V12 nach_tausch"       'nach_tausch || rueckweg'                    'nach_tausch || true'
mut v13 "V13 skript mit Syntaxfehler" 'ausgabe="$(bash -n "$NEW" 2>&1)" ||' 'ausgabe="" ||'
mut v14 "V14 eigener-updater"   'elif [ -n "$BAK_TREE" ] && restore_tree "$BAK_TREE"; then'  'elif false; then'
mut v15 "V15 sichern vor laden" 'vor_sicherung || { log_err "vor_sicherung gescheitert' 'log "Lade (Mutation: geladen vor dem Sichern)"; vor_sicherung || { log_err "vor_sicherung gescheitert'
mut v16 "V16 Download weg"      'BAK="$(backup_file "$ZIEL" "$NAME")" ||'   'BAK="" ; true ||'
mut v17 "V17 Pruefkopie mit Rechten" 'sudo chmod "$(stat -c %a "$ZIEL")" "${PRUEF_DIR}/neu" 2>/dev/null'  ':'
mut v17b "V17 nicht ausfuehrbar" 'if ! sudo -u "$ben" test -x "${PRUEF_DIR}/neu"; then'  'if false; then'
mut v18 "V18 FORCE_PROBE"       '[ "${!ALT_FORCE:-0}" = "1" ] && FORCE_UPDATE=1'  ':'
mut v19 "V19 --staende"         'if [ -z "$liste" ]; then echo "${NAME}: keine Staende'  'liste=""; if [ -z "$liste" ]; then echo "${NAME}: keine Staende'
mut v19b "V19 --rollback <stand>" 'restore_file "$BAK" "$ZIEL" "$DIENST" || exit 1 ;;'  ': ;;'
mut v19c "V19 ... und sichert vorher" 'backup_file "$ZIEL" "${NAME}-vor-rollback" >/dev/null'  'true'
mut v19d "V19 unbekannter Stand" '[ "$(stand_name "$f")" = "$STAND" ] && { echo "$f"; break; }'  'echo "$f"; break'
mut v20 "V20 pruef_vorbereiten + {pruefdir}" 'pa=("${pa[@]//\{pruefdir\}/${PRUEF_DIR}}")'  ':'
mut v20b "V20 pruef_vorbereiten + {pruefdir}" 'pruef_vorbereiten "$PRUEF_DIR" "$ben" \'  'true "$PRUEF_DIR" "$ben" \'
mut v21 "V21 pruef_vorbereiten scheitert" '|| { log_err "pruef_vorbereiten gescheitert -- Tausch abgelehnt, Bestand unveraendert"; exit 1; }'  '|| true'

echo "--- $belegt belegt, $unbelegt unbelegt"
[ "$unbelegt" = 0 ]
