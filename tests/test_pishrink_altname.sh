#!/bin/bash
# test_pishrink_altname.sh -- PC-Teil pi-shrink liest die Dateien von vor
# der Umbenennung (pihole-shrink.*), solange es die neuen nicht gibt
# (DESIGN U17). Der Konfigurationsblock wird aus der Datei gelesen und
# unveraendert ausgefuehrt, mit einem eigenen /etc (PI_SHRINK_ETC).
#
# Aufruf: bash tests/test_pishrink_altname.sh [pc-skript]

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PC="${1:-${HIER}/../pc/pi-shrink.sh}"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-pan.XXXXXX")" || exit 2
[ -n "$W" ] && [ -d "$W" ] || exit 2
trap 'rm -rf "$W"' EXIT

ok=0; rot=0
pruef() { if [ "$2" = "0" ]; then ok=$((ok+1)); echo "ok    $1"; else rot=$((rot+1)); echo "ROT   $1${3:+ -- $3}"; fi; }

# vom Kommentar "Konfiguration" bis vor NAS_MNT: Pfade von Konfig und Zugang
sed -n '/^# -* Konfiguration -*$/,/^NAS_MNT=/p' "$PC" | sed '$d' >"$W/block.sh"
pruef "A0 Konfigurationsblock gefunden" "$(grep -q 'NAS_CRED=' "$W/block.sh" && grep -q 'source "\$CONF"' "$W/block.sh"; echo $?)"

lauf() {  # lauf -> "$CONF|$NAS_CRED|$ALT_NAME_HINWEIS|$NAS_HOST"
    ( unset CONF NAS_CRED NAS_HOST; PI_SHRINK_ETC="$W/etc"; set -u
      . "$W/block.sh"; printf '%s|%s|%s|%s' "$CONF" "$NAS_CRED" "${ALT_NAME_HINWEIS:-}" "${NAS_HOST:-}" )
}
E="$W/etc"

mkdir -p "$E"
r="$(lauf)"
pruef "A1 frischer PC: neue Namen" "$([ "$r" = "$E/pi-shrink.conf|$E/pi-shrink.cred||" ]; echo $?)" "$r"

echo 'NAS_HOST=alt.example' >"$E/pihole-shrink.conf"; : >"$E/pihole-shrink.cred"
r="$(lauf)"
pruef "A2 eingerichteter PC (nur alte Dateien): alte gelten" "$(case "$r" in "$E/pihole-shrink.conf|$E/pihole-shrink.cred|"*"altem Namen"*"|alt.example") echo 0 ;; *) echo 1 ;; esac)" "$r"

echo 'NAS_HOST=neu.example' >"$E/pi-shrink.conf"; : >"$E/pi-shrink.cred"
r="$(lauf)"
pruef "A3 neue Dateien da: neue gehen vor, kein Hinweis" "$([ "$r" = "$E/pi-shrink.conf|$E/pi-shrink.cred||neu.example" ]; echo $?)" "$r"

rm -f "$E/pi-shrink.cred"
r="$(lauf)"
pruef "A4 neue Konfig, nur alte Zugangsdatei: die alte gilt" "$([ "$r" = "$E/pi-shrink.conf|$E/pihole-shrink.cred||neu.example" ]; echo $?)" "$r"

pruef "A5 Hinweis kommt ins Protokoll" "$(grep -q 'ALT_NAME_HINWEIS" \] && log "HINWEIS' "$PC"; echo $?)"

echo "---"
echo "$ok ok, $rot rot"
[ "$rot" -eq 0 ]
