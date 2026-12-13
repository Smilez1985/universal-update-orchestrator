#!/bin/bash
# uuo-modul:   system
# uuo-fassung: 0.0.2
# uuo-projekt: uuo
# update_system.sh -- apt update + dietpi-update + apt upgrade + autoremove.
#
# Gehaltene Pakete (caddy, vaultwarden) bleiben unangetastet -- sie haben
# eigene Module. Kein `exit 1` bei Teilfehlern; der Orchestrator entscheidet.
#
# Hintergrund: BEFUNDE-Updateroutine.md

set -uo pipefail

LOG_TAG="SYSTEM"
# shellcheck source=lib_common.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib_common.sh"

rc_total=0

log "Aktualisiere Paketlisten"
if ! run "apt update" sudo apt-get update -y; then
    log_err "apt update fehlgeschlagen -- alles Folgende arbeitet auf einer alten Liste"
    rc_total=$((rc_total + 1))
fi

DIETPI_UPDATE="$(find_dietpi_update || true)"
if [ -n "$DIETPI_UPDATE" ]; then
    log "DietPi-Update (${DIETPI_UPDATE})"
    if ! run "dietpi-update" sudo "$DIETPI_UPDATE" 1; then
        log_warn "dietpi-update meldete einen Fehler -- weiter mit APT"
        rc_total=$((rc_total + 1))
    fi
else
    log_warn "dietpi-update weder im PATH noch unter /boot/dietpi gefunden -- uebersprungen"
fi

# Bewusst OHNE --ignore-hold, aber MIT --with-new-pkgs.
#
# --with-new-pkgs (Befund 12.12.2026): `apt-get upgrade` installiert
# grundsaetzlich keine NEUEN Pakete. Ein Kernel-Update braucht genau das:
# linux-image-<ver> haengt an linux-base-<ver>, und beide sind neu. Ohne den
# Schalter meldet apt "Die folgenden Pakete sind zurueckgehalten worden",
# endet mit rc=0, und das Modul schreibt "OK System-Updates abgeschlossen" --
# ein stiller Teilerfolg. Gemessen auf einem DietPi (Debian 13): zwei Laeufe
# (04.12. und 11.12.2026) mit "2 nicht aktualisiert" bei rc=0, der Kernel blieb
# liegen, /run/reboot-required stand unbemerkt, und der Betreiber hat die
# Updates von Hand nachgezogen.
# `apt upgrade` (ohne -get) zieht seit apt 1.1 ebenfalls neue Pakete mit;
# --with-new-pkgs ist die ausdrueckliche, bedeutungsgleiche Form und entfernt
# nichts -- anders als full-upgrade/dist-upgrade.
#
# Gehaltene Pakete (apt-mark hold) bleiben unangetastet.
log "APT-Upgrades (gehaltene Pakete bleiben unangetastet, neue Pakete erlaubt)"
if ! run "apt upgrade" sudo apt-get upgrade -y --with-new-pkgs; then
    log_err "apt upgrade fehlgeschlagen"
    rc_total=$((rc_total + 1))
fi

# NACHSEHEN, NICHT ANNEHMEN (Befund 12.12.2026): rc=0 heisst nicht "alles
# aktuell". Was danach offen blieb, wird gemessen und benannt. Die Auswertung
# laeuft mit LC_ALL=C, damit sie nicht an der Locale haengt; simuliert wird MIT
# --with-new-pkgs, sonst zaehlt die Pruefung Pakete mit, die das echte Upgrade
# gerade mitgenommen hat.
#
# ZWEI LAEUFE, NICHT EINER (Einwand s20fe, 13.12.2026): Phasen-Updates halten
# auf Debian ein Paket tagelang zurueck, ohne dass etwas defekt ist. Wer schon
# das erste Sehen als Fehler zaehlt, erzeugt taegliche Post -- und weil
# Meldungen nur bei rc != 0 rausgehen, waere das eine Meldung pro Lauf.
# Deshalb: beim ersten Mal eine Warnzeile, rc erst, wenn dasselbe Paket beim
# NAECHSTEN Lauf immer noch offen ist.
UUO_OFFEN_DATEI="${UUO_OFFEN_DATEI:-${UUO_STATE:-/var/lib/uuo}/offen.txt}"
if ! _sim="$(LC_ALL=C apt-get -s upgrade -y --with-new-pkgs 2>&1)"; then
    # NICHT MESSBAR IST NICHT "NICHTS OFFEN" (Einwand s20fe, 13.12.2026):
    # scheitert die Simulation (apt-Sperre, rc 100, Fehlertext), dann ist die
    # Liste leer -- und ohne diese Pruefung saehe das aus wie ein sauberes
    # System, der Befund fiele aus und der gemerkte Stand wuerde geleert.
    log_err "Simulation der offenen Pakete fehlgeschlagen -- nicht messbar, NICHT 'nichts offen': $(printf '%s' "$_sim" | tail -2 | tr '\n' ' ')"
    rc_total=$((rc_total + 1))
else
    offen="$(printf '%s\n' "$_sim" | sed -n 's/^Inst \([^ ]*\) .*/\1/p' | sort | tr '\n' ' ')"
    vorher="$(sudo -n cat "$UUO_OFFEN_DATEI" 2>/dev/null | tr '\n' ' ')"
    bleibt=""
    for _p in $offen; do
        case " $vorher " in *" $_p "*) bleibt="$bleibt $_p" ;; esac
    done
    if [ -n "${offen// /}" ]; then
        # Gehaltene von offenen trennen: dann sieht der Leser sofort, ob es gewollt ist.
        gehalten="$(apt-mark showhold 2>/dev/null | tr '\n' ' ')"
        log_warn "offen nach dem Upgrade: ${offen} (gehalten und gewollt: ${gehalten:-keine})"
        if [ -n "${bleibt// /}" ]; then
            log_err "seit dem letzten Lauf unveraendert offen:${bleibt}"
            rc_total=$((rc_total + 1))
        fi
    fi
    # Stand fortschreiben -- nur nach einer gelungenen Messung, und auch dann,
    # wenn er leer ist (sonst gilt ein altes Ergebnis ewig). Eine leere Liste
    # schreibt eine leere Datei, keine Zeile mit Umbruch.
    { for _p in $offen; do printf '%s\n' "$_p"; done; } \
        | sudo -n tee "$UUO_OFFEN_DATEI" >/dev/null 2>&1 \
        || log_warn "Stand der offenen Pakete nicht schreibbar: $UUO_OFFEN_DATEI"
fi

# Ein Neustart, den niemand ausspricht, ist ein unfertiger Zustand: der neue
# Kernel ist installiert, laeuft aber nicht. Das gehoert in den Befund, nicht
# nur in eine Zeile, die niemand liest.
if [ -f /run/reboot-required ]; then
    pkgs="$(tr '\n' ' ' < /run/reboot-required.pkgs 2>/dev/null)"
    log_warn "Neustart erforderlich (${pkgs:-Grund unbekannt}): laeuft $([ -r /proc/sys/kernel/osrelease ] && cat /proc/sys/kernel/osrelease), installiert ist das neuere Paket"
    rc_total=$((rc_total + 1))
fi

log "Aufraeumen"
if ! run "apt autoremove" sudo apt-get autoremove -y; then
    log_warn "apt autoremove fehlgeschlagen -- kosmetisch, kein Abbruchgrund"
fi

held="$(apt-mark showhold 2>/dev/null | tr '\n' ' ')"
[ -n "$held" ] && log "Gehalten (Module zustaendig): ${held}"

if [ "$rc_total" -eq 0 ]; then
    log_ok "System-Updates abgeschlossen"
else
    log_err "System-Updates mit ${rc_total} Fehler(n) abgeschlossen"
fi
exit "$rc_total"
