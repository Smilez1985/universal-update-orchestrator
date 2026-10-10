#!/usr/bin/env bash
# uuo-modul:   pishrink
# uuo-fassung: 0.0.3
# uuo-projekt: uuo
# ---------------------------------------------------------------------------
# Modul: pishrink -- haelt das Verkleinerungswerkzeug aktuell
#
# Laeuft NACH fullbackup, und das mit Absicht: erst wird mit der erprobten
# Fassung gesichert, danach aktualisiert. Faellt das Update aus, ist die
# Sicherung der Woche bereits geschrieben. Andersherum waere ein kaputtes
# pishrink genau in dem Lauf aufgefallen, in dem man es braucht.
#
# pishrink kommt nicht aus einem Paket, sondern als einzelnes Skript aus
# GitHub. Es gibt also kein apt, das die Integritaet prueft -- deshalb hier:
# herunterladen, Version vergleichen, Syntax pruefen, Selbsttest, und erst
# dann tauschen. Schlaegt der Selbsttest fehl, kommt die alte Fassung zurueck.
# ---------------------------------------------------------------------------

set -uo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
LOG_TAG="PISHRINK"
# shellcheck source=lib_common.sh
source "${SCRIPT_DIR}/lib_common.sh"

# --------------------------- Konfiguration ---------------------------------
PISHRINK="${PISHRINK:-/usr/local/sbin/pishrink.sh}"
PISHRINK_URL="${PISHRINK_URL:-https://raw.githubusercontent.com/Drewsif/PiShrink/master/pishrink.sh}"
TMPFILE=""

cleanup() {
    local rc=$?
    [ -n "$TMPFILE" ] && rm -f "$TMPFILE" 2>/dev/null
    return $rc
}
trap cleanup EXIT INT TERM

# --- Version aus einer pishrink-Datei lesen --------------------------------
# Die Datei traegt sie als  version="v24.10.23"  im Kopf.
version_von() {
    local f="$1"
    sudo grep -m1 -oE '^version="[^"]+"' "$f" 2>/dev/null | cut -d'"' -f2
}

# --- Selbsttest ------------------------------------------------------------
# Ohne Argumente gibt pishrink Version und Aufrufhilfe aus. Wenn dort die
# erwartete Version steht, laeuft das Skript wenigstens an -- mehr laesst sich
# ohne ein Image nicht pruefen, und ein Image anzulegen waere hier zu viel.
selbsttest() {
    local f="$1" erwartet="$2" ausgabe
    ausgabe="$(sudo bash "$f" 2>&1 | head -5)"
    case "$ausgabe" in
        *"$erwartet"*) return 0 ;;
        *) log_err "Selbsttest: erwartete Version ${erwartet} nicht in der Ausgabe"
           log "        Ausgabe war: $(echo "$ausgabe" | head -2 | tr '\n' ' ')"
           return 1 ;;
    esac
}

# --- Fuer das PC-Teil ablegen (DESIGN U16/U17) -----------------------------
# Das PC-Teil laedt pishrink nicht selbst, es nimmt die Fassung von hier.
# Abgelegt wird ueber das Sicherungsmodul (--ablegen): Ziel, Zugangsdaten und
# Einhaengen gibt es nur dort. rc 3 dort = Ziel ist keine Freigabe, kein Fehler.
fuer_pc_ablegen() {
    local f m="" n=0 rc
    for f in "${SCRIPT_DIR}"/[0-9][0-9]-*.sh; do
        [ -f "$f" ] || continue
        if head -n 20 -- "$f" | grep -Eq '^#[[:space:]]*uuo-rolle:[[:space:]]*sicherung'; then
            m="$f"; n=$((n + 1))
        fi
    done
    if [ "$n" != "1" ]; then
        log_err "Ablage fuers PC-Teil: ${n} Sicherungsmodule gefunden, erwartet genau 1"
        return 1
    fi
    bash "$m" --ablegen "$PISHRINK" pishrink; rc=$?
    case "$rc" in
        0) return 0 ;;
        3) log "        Ablage fuers PC-Teil entfaellt (Ziel ist keine Freigabe)"; return 0 ;;
        *) log_err "Ablage fuers PC-Teil gescheitert (rc ${rc}) -- der PC behaelt seine alte Fassung"; return 1 ;;
    esac
}

# ============================== Hauptlauf ==================================
log "Pruefe pishrink"

if [ ! -f "$PISHRINK" ]; then
    log_err "pishrink nicht installiert unter ${PISHRINK} -- nichts zu aktualisieren"
    log "        Ersteinrichtung: das Modul fullbackup braucht es, siehe dessen Kopf"
    exit 1
fi

ALT="$(version_von "$PISHRINK")"
if [ -z "$ALT" ]; then
    log_warn "Version der installierten Fassung nicht lesbar -- Update wird uebersprungen"
    exit 0
fi
log "        installiert: ${ALT}"

# --- Herunterladen ---------------------------------------------------------
TMPFILE="$(mktemp "${UUO_TMP:-/var/tmp}/pishrink-neu.XXXXXX")" && [ -n "$TMPFILE" ] || { log_err "kein Temporaerverzeichnis in ${UUO_TMP:-/var/tmp}"; exit 1; }

if [ "$DRY_RUN" = "1" ]; then
    if ! curl -fsSL --max-time 30 -o "$TMPFILE" "$PISHRINK_URL" 2>/dev/null; then
        log_err "TROCKEN: Quelle nicht erreichbar (${PISHRINK_URL})"
        exit 1
    fi
    NEU="$(version_von "$TMPFILE")"
    if [ "$NEU" = "$ALT" ]; then
        log_ok "TROCKEN: bereits aktuell (${ALT})"
    else
        log "TROCKEN wuerde aktualisieren: ${ALT} -> ${NEU:-unbekannt}"
    fi
    exit 0
fi

if ! curl -fsSL --max-time 30 -o "$TMPFILE" "$PISHRINK_URL"; then
    log_err "Download fehlgeschlagen: ${PISHRINK_URL}"
    exit 1
fi

NEU="$(version_von "$TMPFILE")"
if [ -z "$NEU" ]; then
    log_err "Heruntergeladene Datei traegt keine Versionszeile -- vermutlich kein pishrink"
    log "        Erste Zeile war: $(head -1 "$TMPFILE")"
    exit 1
fi

if [ "$NEU" = "$ALT" ]; then
    log_ok "pishrink ist aktuell (${ALT})"
    fuer_pc_ablegen; exit $?
fi

log "        verfuegbar:  ${NEU}"

# --- Syntaxpruefung vor dem Tausch -----------------------------------------
if ! bash -n "$TMPFILE" 2>/dev/null; then
    log_err "Heruntergeladene Fassung ist syntaktisch fehlerhaft -- kein Tausch"
    exit 1
fi

# --- Sicherung der alten Fassung -------------------------------------------
BAK="$(backup_file "$PISHRINK" "pishrink.sh")"
if [ -z "$BAK" ]; then
    log_err "Ohne Sicherung kein Tausch"
    exit 1
fi

# --- Tauschen --------------------------------------------------------------
if ! run "Neue Fassung einspielen" sudo install -o root -g root -m 0755 "$TMPFILE" "$PISHRINK"; then
    log_err "Einspielen fehlgeschlagen"
    restore_file "$BAK" "$PISHRINK"
    exit 1
fi

# --- Selbsttest, sonst zurueck ---------------------------------------------
if ! selbsttest "$PISHRINK" "$NEU"; then
    log_err "Neue Fassung besteht den Selbsttest nicht -- Rueckbau auf ${ALT}"
    if restore_file "$BAK" "$PISHRINK"; then
        log_ok "Alte Fassung ${ALT} wiederhergestellt"
    else
        log_err "RUECKBAU FEHLGESCHLAGEN -- manuell: sudo cp ${BAK} ${PISHRINK}"
    fi
    exit 1
fi

log_ok "pishrink aktualisiert: ${ALT} -> ${NEU}  (Sicherung: ${BAK})"
fuer_pc_ablegen; exit $?
