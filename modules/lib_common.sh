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

# --- nach_stempel: Pfade (stdin) nach dem Stempel im Namen, neuester zuerst --
# Nicht nach dem Dateidatum: cp -a erhaelt das Datum des gesicherten Programms
# (headscale-Pakete tragen 1980), eine heute angelegte Sicherung stuende sonst
# hinten -- und das Aufraeumen loeschte genau sie. Stempel JJJJMMTT-HHMMSS;
# Pfade ohne Stempel kommen ans Ende.
nach_stempel() {
    local f s
    while IFS= read -r f; do
        [ -n "$f" ] || continue
        s="$(printf '%s' "${f##*/}" | sed -n 's/.*\([0-9]\{8\}-[0-9]\{6\}\).*/\1/p')"
        printf '%s\t%s\n' "${s:-00000000-000000}" "$f"
    done | LC_ALL=C sort -s -r -t "$(printf '\t')" -k1,1 | cut -f2-
}

# --- behalte <anzahl> <glob...>: nur die neuesten <anzahl> Stände behalten --
behalte() {
    local keep="$1" f; shift
    sudo sh -c "ls -1d -- $* 2>/dev/null" 2>/dev/null | nach_stempel | tail -n +$((keep + 1)) \
        | while IFS= read -r f; do sudo rm -f -- "$f" 2>/dev/null; done
    return 0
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
    behalte "$BACKUP_KEEP" "'${BACKUP_DIR}/${name}.'*"
    echo "$dest"
}

# --- rollback_vermerken <gelungen|misslungen> -------------------------------
# Fuer die Bilanz (U6: Rollback ja/nein je Modul). uuo nennt je Modul eine
# Markendatei in UUO_ROLLBACK_MARKE; ohne sie (Modul von Hand) nichts.
# Die letzte Zeile gilt: ein gestufter Rollback kann erst scheitern und
# dann ueber das Archiv gelingen.
rollback_vermerken() {
    [ -n "${UUO_ROLLBACK_MARKE:-}" ] || return 0
    printf '%s\n' "$1" >>"$UUO_ROLLBACK_MARKE" 2>/dev/null || true
}

# --- restore_file <backup> <ziel> [dienst] ---------------------------------
restore_file() {
    local bak="$1" dest="$2" svc="${3:-}"
    if [ -z "$bak" ] || ! sudo test -s "$bak"; then
        log_err "ROLLBACK NICHT MOEGLICH -- kein brauchbares Backup ($bak)"
        rollback_vermerken misslungen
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
        rollback_vermerken misslungen
        return 1
    fi
    if ! sudo mv -f "$tmp" "$dest" 2>/dev/null; then
        log_err "Rollback-Tausch fehlgeschlagen ($tmp -> $dest)"
        sudo rm -f "$tmp" 2>/dev/null || true
        [ -n "$svc" ] && sudo systemctl start "$svc" 2>/dev/null
        rollback_vermerken misslungen
        return 1
    fi
    sudo chmod +x "$dest" 2>/dev/null || true
    [ -n "$svc" ] || { log_ok "Rollback eingespielt"; rollback_vermerken gelungen; return 0; }

    sudo systemctl restart "$svc" 2>/dev/null || true
    if service_healthy "$svc"; then
        log_ok "Rollback erfolgreich, $svc laeuft wieder"
        rollback_vermerken gelungen
        return 0
    fi
    log_err "Rollback eingespielt, aber $svc laeuft NICHT -- Handarbeit noetig"
    rollback_vermerken misslungen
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
    behalte "$keep" "'${BACKUP_DIR}/${name}.'*.tgz"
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
        rollback_vermerken misslungen
        return 1
    fi
    if ! sudo tar tzf "$bak" >/dev/null 2>&1; then
        log_err "ROLLBACK NICHT MOEGLICH -- Archiv unlesbar ($bak)"
        rollback_vermerken misslungen
        return 1
    fi
    log_warn "Rollback aus Archiv: $bak -> /"
    sudo tar xzf "$bak" -C / || { log_err "Entpacken fehlgeschlagen"; rollback_vermerken misslungen; return 1; }
    log_ok "Archiv zurueckgespielt -- Dienste pruefen und ggf. neu starten"
    rollback_vermerken gelungen
}

# --- db_sichern_mariadb <name> <env-datei> [behalten]  ->  Pfad auf stdout --
# Aus dem Bestand (vaultwarden), DESIGN U16. Liest DATABASE_URL aus der
# Env-Datei; nur mysql:// und mariadb:// werden gesichert. Ohne URL oder bei
# einer anderen Datenbank: nichts zu tun, rc 0, keine Ausgabe.
# Das Passwort geht NIE als Argument an den Client: Kommandozeilen sind fuer
# jeden Prozess lesbar. Stattdessen eine Optionsdatei mit 0600, die sofort
# nach dem Dump verschwindet. Ein gzip, das sich nicht lesen laesst, ist
# kein Backup -- also gzip -t. Behalten werden die neuesten <behalten> (2).
db_sichern_mariadb() {
    local name="$1" envfile="$2" keep="${3:-2}" url creds user pass hostport host port db dest cfg ok=0
    if ! sudo test -r "$envfile"; then
        log_err "Env-Datei nicht lesbar (${envfile}) -- Datenbank nicht sicherbar"
        return 1
    fi
    url="$(sudo grep -E '^DATABASE_URL=' "$envfile" 2>/dev/null | head -1 | cut -d= -f2-)"
    url="${url%\"}"; url="${url#\"}"
    if [ -z "$url" ]; then
        log "Kein DATABASE_URL in ${envfile} -- keine Server-Datenbank, kein Dump"
        return 0
    fi
    case "$url" in
        mysql://*|mariadb://*) ;;
        *) log_warn "DATABASE_URL ist kein MySQL/MariaDB (${url%%://*}://...) -- Dump uebersprungen"; return 0 ;;
    esac
    creds="${url#*://}"
    user="${creds%%:*}"; creds="${creds#*:}"
    pass="${creds%@*}"; hostport="${creds##*@}"
    db="${hostport##*/}"; db="${db%%\?*}"; hostport="${hostport%%/*}"
    host="${hostport%%:*}"; port="${hostport##*:}"
    [ "$port" = "$host" ] && port=3306
    dest="${BACKUP_DIR}/${name}-db.${BACKUP_STAMP:-$(date '+%Y%m%d-%H%M%S')}.sql.gz"
    if [ "$DRY_RUN" = "1" ]; then
        log "TROCKEN wuerde sichern: Datenbank ${db} -> ${dest}"
        printf '%s\n' "$dest"
        return 0
    fi
    ensure_backup_dir || return 1
    command -v mariadb-dump >/dev/null 2>&1 || { log_err "mariadb-dump fehlt -- Datenbank nicht sicherbar"; return 1; }
    # Im Arbeitsverzeichnis von uuo, nicht in $TMPDIR: das kann ins Leere zeigen.
    cfg="$(mktemp "${UUO_TMP:-/tmp}/uuo-db.XXXXXX" 2>/dev/null)"
    [ -n "$cfg" ] && [ -f "$cfg" ] || { log_err "Keine Optionsdatei anlegbar (mktemp) -- Datenbank nicht sicherbar"; return 1; }
    chmod 600 "$cfg"
    printf '[client]\nuser=%s\npassword=%s\nhost=%s\nport=%s\n' "$user" "$pass" "$host" "$port" >"$cfg"
    if mariadb-dump --defaults-extra-file="$cfg" --single-transaction --quick \
            --routines --events --databases "$db" 2>/dev/null | gzip -c | sudo tee "$dest" >/dev/null; then
        ok=1
    fi
    shred -u "$cfg" 2>/dev/null || rm -f "$cfg"
    if [ "$ok" != 1 ] || ! sudo test -s "$dest"; then
        log_err "Datenbank-Dump fehlgeschlagen oder leer"
        sudo rm -f "$dest" 2>/dev/null
        return 1
    fi
    if ! sudo gzip -t "$dest" 2>/dev/null; then
        log_err "Dump ist unlesbar und damit wertlos: ${dest}"
        sudo rm -f "$dest" 2>/dev/null
        return 1
    fi
    log_ok "Datenbank gesichert: ${dest}"
    behalte "$keep" "'${BACKUP_DIR}/${name}-db.'*.sql.gz"
    printf '%s\n' "$dest"
}
