#!/bin/bash
# test_sicherungsvorlage.sh -- templates/sicherung.sh.template gegen
# Attrappen-Konfigurationen. Geprueft werden rc (10/11 sind die Schnittstelle
# zu uuo) und was geschrieben wurde.
#
# Aufruf:  bash tests/test_sicherungsvorlage.sh [pfad-zur-vorlage]
# Dazu ein Zusammenspiel mit ./uuo: ein aus der Vorlage gebautes
# Sicherungsmodul muss von uuo als Sicherung erkannt werden und uuo bei
# rc 10 pausieren lassen.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd -- "$HIER/.." && pwd)"
VORLAGE="${1:-$REPO/templates/sicherung.sh.template}"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-sv-test.XXXXXX")" || { echo "mktemp gescheitert" >&2; exit 2; }
[ -n "$W" ] && [ -d "$W" ] || { echo "mktemp lieferte keinen Ordner" >&2; exit 2; }
trap '[ -n "${BEHALTEN:-}" ] || rm -rf "$W"' EXIT

ok=0; rot=0
pruef() { if [ "$2" = "0" ]; then ok=$((ok+1)); echo "ok    $1"; else rot=$((rot+1)); echo "ROT   $1"; fi; }

anlegen() {  # anlegen <fall> <konfig-text>
    F="$W/$1"; mkdir -p "$F/modules" "$F/conf" "$F/ziel"
    cp "$REPO/modules/lib_common.sh" "$F/modules/"
    sed -e 's/^# uuo-modul:   <name>/# uuo-modul:   probesich/' -e 's/^# uuo-projekt: <projekt>/# uuo-projekt: test/' \
        "$VORLAGE" >"$F/modules/10-update_probesich.sh"
    chmod +x "$F/modules/10-update_probesich.sh"
    M="$F/modules/10-update_probesich.sh"
    printf 'Z="%s/ziel"\n%s\n' "$F" "$2" >"$F/conf/probesich.conf"
}
lauf() {  # lauf [arg]
    env UUO_MODUL_KONF_DIR="$F/conf" LOG_FILE="$F/log" BACKUP_DIR="$F/bak" UPDATEROUTINE_LOG_WIRED=1 \
        DRY_RUN="${DRY:-0}" bash "$M" "$@" >>"$F/log" 2>&1
}
GUT='ziel_pruefen() { [ -w "$Z" ]; }
ziel_reparieren() { mkdir -p "$Z"; }
datenstand_schreiben() { echo daten >"$Z/daten"; }'

anlegen s1 "$GUT"; lauf; rc=$?
pruef "S1 nur Datenstand: rc 0, geschrieben"    "$([ $rc = 0 ] && [ -f "$F/ziel/daten" ]; echo $?)"

anlegen s2 "$GUT
datenstand_schreiben() { return 1; }"; lauf; rc=$?
pruef "S2 Datenstand scheitert: rc 10"           "$([ $rc = 10 ]; echo $?)"

anlegen s3 "$GUT
vollstand_noetig() { return 0; }
vollstand_schreiben() { return 1; }"; lauf; rc=$?
pruef "S3 Vollstand scheitert: rc 11, Datenstand steht" "$([ $rc = 11 ] && [ -f "$F/ziel/daten" ]; echo $?)"

anlegen s4 "$GUT
vollstand_noetig() { return 0; }
vollstand_schreiben() { echo voll >\"\$Z/voll\"; }"; lauf; rc=$?
pruef "S4 Vollstand faellig: rc 0, beide geschrieben" "$([ $rc = 0 ] && [ -f "$F/ziel/daten" ] && [ -f "$F/ziel/voll" ]; echo $?)"

anlegen s5 "$GUT
vollstand_noetig() { return 1; }
vollstand_schreiben() { echo voll >\"\$Z/voll\"; }"; lauf; rc=$?
pruef "S5 Vollstand nicht noetig: rc 0, kein Vollstand" "$([ $rc = 0 ] && [ ! -f "$F/ziel/voll" ]; echo $?)"

anlegen s6 "$GUT"; rmdir "$F/ziel"; lauf; rc=$?
pruef "S6 Ziel nicht nutzbar: rc 10, nichts geschrieben" "$([ $rc = 10 ] && [ ! -e "$F/ziel" ] && grep -q 'Ziel nicht nutzbar' "$F/log"; echo $?)"

anlegen s7 "$GUT"; rmdir "$F/ziel"; lauf --reparieren; rc=$?
pruef "S7 --reparieren stellt Ziel her: rc 0"    "$([ $rc = 0 ] && [ -d "$F/ziel" ]; echo $?)"
anlegen s7b "$GUT
ziel_reparieren() { return 1; }"; rmdir "$F/ziel"; lauf --reparieren; rc=$?
pruef "S7 Reparatur scheitert: rc 1"             "$([ $rc = 1 ]; echo $?)"

anlegen s8 'ziel_pruefen() { :; }
ziel_reparieren() { :; }'; lauf; rc=$?
pruef "S8 Pflichtfunktion fehlt: rc 10, genannt" "$([ $rc = 10 ] && grep -q 'definiert nicht: datenstand_schreiben' "$F/log"; echo $?)"

anlegen s9 "$GUT
vollstand_noetig() { return 0; }"; lauf; rc=$?
pruef "S9 Vollstand nur halb definiert: rc 10"   "$([ $rc = 10 ]; echo $?)"

anlegen s10 "$GUT"; rm -f "$F/conf/probesich.conf"; lauf; rc=$?
pruef "S10 Konfig fehlt: rc 10"                  "$([ $rc = 10 ] && grep -q 'Konfiguration fehlt' "$F/log"; echo $?)"

anlegen s11 "$GUT"; DRY=1 lauf; rc=$?
pruef "S11 Trockenlauf: rc 0, nichts geschrieben" "$([ $rc = 0 ] && [ ! -f "$F/ziel/daten" ]; echo $?)"

anlegen s12 "$GUT
aufraeumen() { echo weg >\"\$Z/aufgeraeumt\"; }"; lauf; rc=$?
pruef "S12 aufraeumen laeuft am Ende"            "$([ -f "$F/ziel/aufgeraeumt" ]; echo $?)"

# --- Zusammenspiel mit uuo -------------------------------------------------
anlegen u1 "$GUT
datenstand_schreiben() { return 1; }"
out="$(env UUO_CONF=/dev/null UUO_MODULE_DIR="$F/modules" UUO_LOG_FILE="$F/uuo.log" UUO_LOCK="$F/lock" \
    UUO_STATE="$F/state" UUO_TMP="$F" UUO_MODUL_KONF_DIR="$F/conf" UUO_SICHERUNG_WARTEN_S=0 UUO_SICHERUNG_VERSUCHE=1 \
    bash "$REPO/uuo" --liste 2>&1)"
pruef "U1 uuo erkennt das Modul als Sicherung"   "$(printf '%s' "$out" | grep -q 'probesich.*rolle=sicherung'; echo $?)"
env UUO_CONF=/dev/null UUO_MODULE_DIR="$F/modules" UUO_LOG_FILE="$F/uuo.log" UUO_LOCK="$F/lock" \
    UUO_STATE="$F/state" UUO_TMP="$F" UUO_MODUL_KONF_DIR="$F/conf" UUO_SICHERUNG_WARTEN_S=0 UUO_SICHERUNG_VERSUCHE=1 \
    bash "$REPO/uuo" >/dev/null 2>&1; rc=$?
pruef "U1 rc 10 aus der Vorlage pausiert uuo"    "$([ $rc = 10 ] && [ -f "$F/state/pausiert" ]; echo $?)"

echo "--- $ok ok, $rot rot"
[ "$rot" = 0 ]
