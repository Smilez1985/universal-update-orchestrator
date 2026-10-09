#!/bin/bash
# uuo-modul:   system
# uuo-fassung: 0.0.1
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

# Bewusst OHNE --ignore-hold.
log "APT-Upgrades (gehaltene Pakete bleiben unangetastet)"
if ! run "apt upgrade" sudo apt-get upgrade -y; then
    log_err "apt upgrade fehlgeschlagen"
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
