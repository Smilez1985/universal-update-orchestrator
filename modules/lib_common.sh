#!/bin/bash
# lib_common.sh -- gemeinsame Bausteine: Logging, Backup, Rollback,
# Dienstpruefung, apt-Gates. Wird von jedem Modul per `source` eingebunden.
#
# Begruendungen zu den einzelnen Schutzmechanismen: BEFUNDE-Updateroutine.md

set -uo pipefail

# NICHT nach /var/log: das ist auf diesem Geraet ein 50-MB-tmpfs, das
# /etc/cron.hourly/dietpi stuendlich leert (DietPi-RAMlog).
LOG_FILE="${LOG_FILE:-/mnt/dietpi_userdata/logs/dietpi_safe_sync.log}"
BACKUP_DIR="${BACKUP_DIR:-/var/backups/manual_bins}"
DRY_RUN="${DRY_RUN:-0}"
LOG_TAG="${LOG_TAG:-ALLGEMEIN}"
BACKUP_KEEP="${BACKUP_KEEP:-5}"

# --- Logging ---------------------------------------------------------------
# Protokoll geht auf stderr, damit Rueckgabewerte ueber stdout sauber bleiben.
# Geschrieben wird nur nach stderr. Ins Protokoll kommt es EINMAL, weiter
# unten, durch eine einzige Umleitung fuer den ganzen Lauf -- nicht hier
# zusaetzlich per tee. Sonst steht jede Zeile doppelt, sobald der Aufrufer
# (Cronjob) ebenfalls in dieselbe Datei umleitet.
log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') - [${LOG_TAG}] $*" >&2
}

# Das Protokollverzeichnis wird hergestellt, nicht vorausgesetzt.
ensure_log_dir() {
    local d
    d="$(dirname -- "$LOG_FILE")"
    [ -d "$d" ] && return 0
    sudo mkdir -p "$d" 2>/dev/null || return 1
}
ensure_log_dir || true

# GENAU EINE Umleitung fuer den ganzen Lauf -- hier, nicht in jeder Zeile und
# nicht im Cronjob. Die Sperre ueber die Umgebungsvariable sorgt dafuer, dass
# sie auch dann nur einmal greift, wenn der Orchestrator Module als eigene
# bash-Prozesse startet, und dass ein einzeln aufgerufenes Modul sein
# Protokoll trotzdem schreibt.
#
# Am Terminal zusaetzlich mitlesen, im Cronjob nur in die Datei: `tee` wuerde
# sonst in die Umleitung des Aufrufers schreiben und alles verdoppeln.
if [ -z "${UPDATEROUTINE_LOG_WIRED:-}" ]; then
    export UPDATEROUTINE_LOG_WIRED=1
    if [ -t 1 ]; then
        exec > >(tee -a "$LOG_FILE") 2>&1
    else
        exec >>"$LOG_FILE" 2>&1
    fi
fi

log_ok()   { log "OK      $*"; }
log_warn() { log "WARNUNG $*"; }
log_err()  { log "FEHLER  $*"; }

# --- run <beschreibung> <befehl...> ----------------------------------------
# Fuehrt aus, protokolliert, respektiert DRY_RUN. Gibt den Exit-Code des
# Befehls zurueck; beendet nie selbst.
run() {
    local desc="$1"; shift
    if [ "$DRY_RUN" = "1" ]; then
        log "TROCKEN wuerde ausfuehren: $desc  ->  $*"
        return 0
    fi
    log "        $desc"
    "$@"
}

# --- ensure_backup_dir -----------------------------------------------------
ensure_backup_dir() {
    [ -d "$BACKUP_DIR" ] && return 0
    if [ "$DRY_RUN" = "1" ]; then
        log "TROCKEN wuerde anlegen: $BACKUP_DIR"
        return 0
    fi
    if sudo mkdir -p "$BACKUP_DIR" 2>/dev/null; then
        log_ok "Backup-Verzeichnis angelegt: $BACKUP_DIR"
        return 0
    fi
    log_err "Backup-Verzeichnis $BACKUP_DIR nicht anlegbar"
    return 1
}

# --- backup_file <quelle> <name>  ->  Pfad auf stdout ----------------------
# Rueckgabe 1, wenn kein verwendbares Backup entstand. Ohne Backup kein
# Eingriff -- der Aufrufer MUSS das auswerten.
backup_file() {
    local src="$1" name="$2" dest
    dest="${BACKUP_DIR}/${name}.${BACKUP_STAMP:-$(date '+%Y%m%d-%H%M%S')}"

    ensure_backup_dir || return 1

    if [ ! -f "$src" ]; then
        log_warn "Quelle fuer Backup fehlt: $src"
        return 1
    fi
    if [ "$DRY_RUN" = "1" ]; then
        log "TROCKEN wuerde sichern: $src -> $dest"
        echo "$dest"
        return 0
    fi
    if ! sudo cp -a "$src" "$dest" 2>/dev/null; then
        log_err "Backup fehlgeschlagen: $src -> $dest"
        return 1
    fi
    if ! sudo test -s "$dest"; then
        log_err "Backup ist leer oder fehlt nach dem Kopieren: $dest"
        return 1
    fi
    log_ok "Backup angelegt: $dest"
    sudo bash -c "ls -1t '${BACKUP_DIR}/${name}.'* 2>/dev/null | tail -n +$((BACKUP_KEEP + 1)) | xargs -r rm -f" 2>/dev/null || true
    echo "$dest"
}

# --- restore_file <backup> <ziel> [dienst] ---------------------------------
restore_file() {
    local bak="$1" dest="$2" svc="${3:-}"
    if [ -z "$bak" ] || ! sudo test -s "$bak"; then
        log_err "ROLLBACK NICHT MOEGLICH -- kein brauchbares Backup ($bak)"
        return 1
    fi
    log_warn "Rollback: $bak -> $dest"

    # Ein LAUFENDES Programm laesst sich nicht ueberschreiben (ETXTBSY, "Text
    # file busy"): `cp` auf das Binary eines aktiven Dienstes scheitert immer.
    # Gemessen 22.09.2026 beim ersten echten Rollback-Test -- genau daran ist er
    # gescheitert, mit "kann nicht angelegt werden: (busy)". Und weil JEDES
    # Modul dieser Routine diese Funktion benutzt (caddy, vaultwarden,
    # headscale, pihole), konnte kein einziger Rollback je greifen, solange sein
    # Dienst lief. Der Schutz war die ganze Zeit da und hat die ganze Zeit nicht
    # funktioniert -- aufgefallen ist es erst, als einer gebraucht wurde.
    #
    # Zwei Vorkehrungen: den Dienst vorher anhalten, wenn einer bekannt ist, und
    # das Ersetzen ueber eine Nachbardatei plus `mv`. Letzteres gelingt auch bei
    # laufendem Programm, weil der aktive Prozess seine alte Inode behaelt und
    # nur der Verzeichniseintrag getauscht wird -- der Neustart unten greift
    # dann das neue Binary.
    if [ -n "$svc" ]; then
        sudo systemctl stop "$svc" 2>/dev/null || true
    fi
    local tmp="${dest}.rollback-$$"
    if ! sudo cp -a "$bak" "$tmp" 2>/dev/null; then
        log_err "Rollback-Kopie fehlgeschlagen ($tmp)"
        [ -n "$svc" ] && sudo systemctl start "$svc" 2>/dev/null
        return 1
    fi
    if ! sudo mv -f "$tmp" "$dest" 2>/dev/null; then
        log_err "Rollback-Tausch fehlgeschlagen ($tmp -> $dest)"
        sudo rm -f "$tmp" 2>/dev/null || true
        [ -n "$svc" ] && sudo systemctl start "$svc" 2>/dev/null
        return 1
    fi
    sudo chmod +x "$dest" 2>/dev/null || true
    [ -n "$svc" ] || { log_ok "Rollback eingespielt"; return 0; }

    sudo systemctl restart "$svc" 2>/dev/null || true
    if service_healthy "$svc"; then
        log_ok "Rollback erfolgreich, $svc laeuft wieder"
        return 0
    fi
    log_err "Rollback eingespielt, aber $svc laeuft NICHT -- Handarbeit noetig"
    return 1
}

# --- service_healthy <dienst> [sekunden] -----------------------------------
# Mehrfach ueber einen Zeitraum pruefen, nicht einmal direkt nach dem Start.
service_healthy() {
    local svc="$1" wait_s="${2:-10}" i
    [ "$DRY_RUN" = "1" ] && { log "TROCKEN wuerde pruefen: $svc"; return 0; }
    for ((i = 0; i < wait_s; i++)); do
        sleep 1
        systemctl is-active --quiet "$svc" || return 1
    done
    return 0
}

# --- apt-Gates -------------------------------------------------------------
# LC_ALL=C ist Pflicht: bei deutscher Locale heissen die Felder
# "Installiert:" / "Installationskandidat:" und das awk-Muster findet nichts.
apt_upgrade_available() {
    local pkg="$1" inst cand policy
    policy="$(LC_ALL=C apt-cache policy "$pkg" 2>/dev/null)"
    inst="$(printf '%s\n' "$policy" | awk '/Installed:/ {print $2}')"
    cand="$(printf '%s\n' "$policy" | awk '/Candidate:/ {print $2}')"

    # Leer heisst "konnte nicht nachsehen", nicht "kein Update".
    if [ -z "$inst" ] || [ -z "$cand" ]; then
        log_warn "apt-cache policy ${pkg}: Felder nicht lesbar -- Gate kann nicht entscheiden"
        return 1
    fi
    [ "$inst" = "(none)" ] && return 1
    [ "$cand" = "(none)" ] && return 1
    [ "$inst" != "$cand" ]
}

apt_candidate_version() {
    LC_ALL=C apt-cache policy "$1" 2>/dev/null | awk '/Candidate:/ {print $2}'
}

# --- find_dietpi_update  ->  Pfad auf stdout, oder Rueckgabe 1 -------------
# dietpi-update liegt unter /boot/dietpi/ und steht in keinem PATH.
find_dietpi_update() {
    local p
    if p="$(command -v dietpi-update 2>/dev/null)" && [ -n "$p" ]; then
        printf '%s\n' "$p"
        return 0
    fi
    for p in /boot/dietpi/dietpi-update /boot/dietpi/func/dietpi-update; do
        if [ -x "$p" ]; then
            printf '%s\n' "$p"
            return 0
        fi
    done
    return 1
}

# --- backup_tree <name> [--exclude=...] <quelle...>  ->  Pfad auf stdout ---
# Sichert VERZEICHNISSE als .tgz. `backup_file` kann nur einzelne Dateien --
# fuer Pi-hole reicht das nicht, dort haengt der wiederherstellbare Zustand an
# /etc/pihole (Konfiguration, Gruppen, Adlists, gravity.db) und an den
# Core-Skripten unter /etc/.pihole.
#
# Gepackt wird ab "/" mit RELATIVEN Pfaden, damit ein Entpacken vorhersehbar
# dorthin zurueckgeht, wo die Dateien herkamen (`tar xzf ... -C /`).
#
# Quellen, die nicht existieren, werden uebersprungen statt den ganzen Lauf zu
# kippen -- tar bricht sonst mit "Cannot stat" ab und es entstuende gar kein
# Backup. Bleibt keine einzige Quelle uebrig, ist das ein Fehler.
#
# Verifiziert wird das Ergebnis durch Lesen des Archivs, nicht durch seine
# blosse Existenz: ein abgebrochener gzip-Lauf hinterlaesst eine Datei, die
# gross genug aussieht und sich nicht entpacken laesst.
#
# Rueckgabe 1, wenn kein verwendbares Backup entstand. Ohne Backup kein
# Eingriff -- der Aufrufer MUSS das auswerten.
backup_tree() {
    local name="$1"; shift
    local keep="${TREE_BACKUP_KEEP:-2}"
    local dest="${BACKUP_DIR}/${name}.${BACKUP_STAMP:-$(date '+%Y%m%d-%H%M%S')}.tgz"
    local -a excl=() srcs=()
    local arg rel

    for arg in "$@"; do
        case "$arg" in
            --exclude=*) excl+=("$arg") ;;
            *)
                if sudo test -e "$arg"; then
                    rel="${arg#/}"
                    srcs+=("$rel")
                else
                    log_warn "Backup-Quelle fehlt, uebersprungen: $arg"
                fi
                ;;
        esac
    done

    if [ "${#srcs[@]}" -eq 0 ]; then
        log_err "Backup ${name}: keine einzige Quelle vorhanden"
        return 1
    fi

    ensure_backup_dir || return 1

    if [ "$DRY_RUN" = "1" ]; then
        log "TROCKEN wuerde packen: ${srcs[*]} -> $dest"
        echo "$dest"
        return 0
    fi

    log "        Packe Backup-Archiv (kann auf schwacher Hardware dauern): $dest"
    if ! sudo tar czf "$dest" "${excl[@]}" -C / "${srcs[@]}" 2>/dev/null; then
        log_err "Backup-Archiv nicht erstellt: $dest"
        sudo rm -f "$dest" 2>/dev/null || true
        return 1
    fi
    if ! sudo tar tzf "$dest" >/dev/null 2>&1; then
        log_err "Backup-Archiv ist unlesbar und damit wertlos: $dest"
        sudo rm -f "$dest" 2>/dev/null || true
        return 1
    fi

    log_ok "Backup angelegt: $dest ($(sudo du -h "$dest" 2>/dev/null | cut -f1))"
    sudo bash -c "ls -1t '${BACKUP_DIR}/${name}.'*.tgz 2>/dev/null | tail -n +$((keep + 1)) | xargs -r rm -f" 2>/dev/null || true
    echo "$dest"
}

# --- restore_tree <archiv> -------------------------------------------------
# Entpackt ein backup_tree-Archiv zurueck nach "/".
#
# ABSICHTLICH NICHT automatisch aufgerufen. Bei einem getauschten Binary ist
# der Rollback eindeutig; bei Pi-hole nicht: ein Update kann das Schema der
# gravity.db migriert haben, und eine alte Datenbank unter einem neuen FTL
# zurueckzuspielen erzeugt einen Zustand, den es nie gab. Deshalb meldet das
# Modul im Fehlerfall den Pfad und diesen Befehl, statt eigenmaechtig zu
# handeln. Wer ihn braucht, entscheidet bewusst.
restore_tree() {
    local bak="$1"
    if [ -z "$bak" ] || ! sudo test -s "$bak"; then
        log_err "ROLLBACK NICHT MOEGLICH -- kein brauchbares Archiv ($bak)"
        return 1
    fi
    if ! sudo tar tzf "$bak" >/dev/null 2>&1; then
        log_err "ROLLBACK NICHT MOEGLICH -- Archiv unlesbar ($bak)"
        return 1
    fi
    log_warn "Rollback aus Archiv: $bak -> /"
    sudo tar xzf "$bak" -C / || { log_err "Entpacken fehlgeschlagen"; return 1; }
    log_ok "Archiv zurueckgespielt -- Dienste pruefen und ggf. neu starten"
}
