#!/bin/bash
# uuo-herunterfahren.sh -- Dienste geordnet stoppen, dann ausschalten
# (DESIGN U20). Aus safe-shutdown.sh des Bestands, variablisiert.
# Aufruf: `sd` (Kurzbefehl, U19) bzw. `uuo --herunterfahren [--neustart] [--trocken]`.
#
# Welche Dienste in welcher Reihenfolge, steht in /etc/uuo/uuo.conf:
#   UUO_HERUNTERFAHREN_DIENSTE="vaultwarden wg-quick@wg0 caddy pihole-FTL unbound"
# Leer (Vorgabe) = uuo ermittelt sie: alle laufenden Dienste aus
# UUO_HERUNTERFAHREN_KANDIDATEN, in dieser Reihenfolge. Nicht vorhandene oder
# nicht laufende werden uebersprungen, nie als Fehler gewertet.
#
# Laeuft gerade ein uuo-Lauf (Sperre belegt), faehrt es NICHT herunter: ein
# Update, das mitten im Tausch abbricht, hinterlaesst einen halben Stand.
# Erzwingen nur mit --trotzdem.
set -uo pipefail

AKTION="poweroff"; TROCKEN="${UUO_DRY_RUN:-0}"; TROTZDEM=0
for a in "$@"; do
    case "$a" in
        --neustart) AKTION="reboot" ;;
        --trocken)  TROCKEN=1 ;;
        --trotzdem) TROTZDEM=1 ;;
        *) echo "uuo-herunterfahren: unbekannt: $a (--neustart, --trocken, --trotzdem)" >&2; exit 2 ;;
    esac
done

UUO_LOCK="${UUO_LOCK:-/tmp/updateroutine.lock}"
DIENSTE="${UUO_HERUNTERFAHREN_DIENSTE:-}"
KANDIDATEN="${UUO_HERUNTERFAHREN_KANDIDATEN:-vaultwarden headscale tailscaled wg-quick@wg0 caddy briefkasten pihole-FTL unbound}"
SU=""; [ "$(id -u)" = 0 ] || SU="sudo"
sag() { echo "$(date '+%Y-%m-%d %H:%M:%S') - [HERUNTERFAHREN] $*"; }

if [ "$TROTZDEM" = 0 ] && [ "${UUO_AUFRAEUMEN_UNTER_SPERRE:-0}" != 1 ] && [ -e "$UUO_LOCK" ] && ! flock -n "$UUO_LOCK" true 2>/dev/null; then
    sag "uuo laeuft gerade (Sperre ${UUO_LOCK}) -- NICHT heruntergefahren. Warten oder --trotzdem"
    exit 75
fi

if [ -z "$DIENSTE" ]; then
    for d in $KANDIDATEN; do
        systemctl is-active --quiet "$d" 2>/dev/null && DIENSTE="${DIENSTE:+$DIENSTE }$d"
    done
    sag "Dienste ermittelt: ${DIENSTE:-keine}"
fi

for d in $DIENSTE; do
    if ! systemctl is-active --quiet "$d" 2>/dev/null; then
        sag "${d}: laeuft nicht -- uebersprungen"; continue
    fi
    if [ "$TROCKEN" = 1 ]; then sag "TROCKEN wuerde stoppen: $d"; continue; fi
    if $SU systemctl stop "$d"; then sag "${d}: gestoppt"
    else sag "${d}: stop meldete Fehler -- weiter"; fi
done

sync
if [ "$TROCKEN" = 1 ]; then sag "TROCKEN wuerde: systemctl ${AKTION}"; exit 0; fi
sag "Alle Dienste gestoppt -- ${AKTION}"
sleep 2
exec $SU systemctl "$AKTION"
