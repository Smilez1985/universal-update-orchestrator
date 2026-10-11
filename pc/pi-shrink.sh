#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# pi-shrink.sh -- verkleinert die Vollimages, die das Host-Geraet ablegt
#                 (bis 11.10.2026: pihole-shrink.sh)
#
# Laeuft in WSL auf einem Windows-Rechner, nicht auf dem Pi. Grund: das
# Schrumpfen ist der teure Teil. Gemessen 22.09.2026 auf dem Pi Zero 2 W:
# pishrink plus gzip dauerten 30 Minuten und legten das Geraet dabei lahm --
# Ping 300 ms statt unter 1 ms, DNS traege, SSH nicht erreichbar. Auf einem
# Rechner, der DNS fuer ein ganzes Haus macht, ist das kein Zustand.
# Der Pi kopiert deshalb nur noch ein ungeschrumpftes Image aufs NAS, und
# diese Arbeit hier passiert auf einer Maschine, die dabei niemanden stoert.
#
# ABLAUF
#   1  Sperrdatei -- zwei Laeufe gleichzeitig waeren fatal
#   2  CIFS laden, NAS einhaengen
#   3  in full/ nach Images suchen, die in tiny/ noch kein Gegenstueck haben
#      nichts gefunden -> leise beenden. Kein Polling, kein Laerm.
#   4  pishrink vom Ziel nehmen (abgelegt vom pishrink-Modul, sha256 geprueft)
#   5  Image ins lokale Dateisystem kopieren
#      -- losetup direkt auf einer CIFS-Datei ist genau das, woran der erste
#         Entwurf auf dem Pi gescheitert ist: ein Dateisystem anzulegen oder
#         zu pruefen heisst, verstreut ueber die ganze Datei zu schreiben, und
#         dafuer ist SMB nicht gebaut. Lokal ist es unauffaellig schnell.
#   6  pishrink, Ergebnis nach tiny/, Groesse gegenpruefen
#   7  lokale Kopien loeschen, NAS aushaengen, Sperre loesen
#
# Aufruf:  wsl -d <wsl-distribution> -u root bash /pfad/pi-shrink.sh
#          --dry-run   zeigt nur, was zu tun waere
#          --force     verarbeitet auch Images, die schon ein tiny haben
# ---------------------------------------------------------------------------

set -uo pipefail

# --------------------------- Konfiguration ---------------------------------
# Getrennte Datei, damit Adresse und Zugangsdaten nicht im Script stehen.
# Vor dem 11.10.2026 hiess das PC-Teil pihole-shrink. Ein eingerichteter PC
# hat nur die alten Dateien; die gelten weiter, bis es die neuen gibt
# (DESIGN U17: ein Versionssprung bricht keine laufende Installation).
ETC="${PI_SHRINK_ETC:-/etc}"
ALT_NAME_HINWEIS=""
if [ -z "${CONF:-}" ] && [ ! -e "$ETC/pi-shrink.conf" ] && [ -e "$ETC/pihole-shrink.conf" ]; then
    CONF="$ETC/pihole-shrink.conf"
    ALT_NAME_HINWEIS="Konfiguration unter altem Namen $ETC/pihole-shrink.conf -- gilt weiter, neu: $ETC/pi-shrink.conf"
fi
CONF="${CONF:-$ETC/pi-shrink.conf}"
if [ -r "$CONF" ]; then
    # shellcheck source=/dev/null
    source "$CONF"
fi

NAS_HOST="${NAS_HOST:-}"
NAS_SHARE="${NAS_SHARE:-}"
if [ -z "${NAS_CRED:-}" ] && [ ! -e "$ETC/pi-shrink.cred" ] && [ -e "$ETC/pihole-shrink.cred" ]; then
    NAS_CRED="$ETC/pihole-shrink.cred"
fi
NAS_CRED="${NAS_CRED:-$ETC/pi-shrink.cred}"
NAS_MNT="${NAS_MNT:-/mnt/nas_backup}"
NAS_VERS="${NAS_VERS:-3.0}"
NAS_OPTS="${NAS_OPTS:-hard,noatime,rsize=1048576,wsize=1048576}"

BACKUP_ROOT="${BACKUP_ROOT:-${NAS_MNT}/uuo-sicherung}"
FULL_DIR="${FULL_DIR:-${BACKUP_ROOT}/full}"
TINY_DIR="${TINY_DIR:-${BACKUP_ROOT}/tiny}"
PISHRINK_DIR="${PISHRINK_DIR:-${BACKUP_ROOT}/pishrink}"
PISHRINK="${PISHRINK:-${PISHRINK_DIR}/pishrink.sh}"       # Ablage auf dem NAS
PISHRINK_LOKAL="${PISHRINK_LOKAL:-/opt/pi-shrink/pishrink.sh}"  # was laeuft

WORK_DIR="${WORK_DIR:-/var/tmp/pi-shrink}"
TINY_KEEP="${TINY_KEEP:-3}"
LOG="${LOG:-/var/log/pi-shrink.log}"
LOCK="${LOCK:-/var/lock/pi-shrink.lock}"

DRY_RUN=0
FORCE=0
for a in "$@"; do
    case "$a" in
        --dry-run) DRY_RUN=1 ;;
        --force)   FORCE=1 ;;
        -h|--help) sed -n '2,30p' "$0"; exit 0 ;;
        *) echo "Unbekannte Option: $a" >&2; exit 2 ;;
    esac
done

# --------------------------- Protokoll -------------------------------------
mkdir -p "$(dirname "$LOG")" 2>/dev/null
log()      { printf '%s - %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" | tee -a "$LOG"; }
log_ok()   { log "OK      $*"; }
log_warn() { log "WARNUNG $*"; }
log_err()  { log "FEHLER  $*"; }

# --------------------------- Aufraeumen ------------------------------------
NAS_WAS_MOUNTED=0
LOCK_HELD=0

cleanup() {
    local rc=$?
    if [ "$NAS_WAS_MOUNTED" = "1" ]; then
        sync
        umount "$NAS_MNT" 2>/dev/null && log "        NAS ausgehaengt" \
            || { umount -l "$NAS_MNT" 2>/dev/null && log_warn "NAS war belegt, verzoegert geloest"; }
    fi
    # WORK_DIR wird NICHT pauschal geleert: eine bereits uebertragene
    # Image-Kopie ist zehn Gigabyte und sechs Minuten wert. Sie bleibt nach
    # einem Fehlschlag liegen und wird beim naechsten Lauf wiederverwendet,
    # sofern sie zur Quelle passt. Nach erfolgreicher Verarbeitung raeumt
    # verarbeiten() sie selbst weg.
    [ "$LOCK_HELD" = "1" ] && rm -f "$LOCK" 2>/dev/null
    return $rc
}
trap cleanup EXIT INT TERM

# --------------------------- Sperre ----------------------------------------
# Der Lauf dauert Minuten. Ein zweiter, der parallel startet (Anmeldung waehrend
# der Zeitsteuerung noch laeuft), wuerde dasselbe Image doppelt verarbeiten.
sperre_setzen() {
    mkdir -p "$(dirname "$LOCK")" 2>/dev/null
    if [ -e "$LOCK" ]; then
        local pid
        pid="$(cat "$LOCK" 2>/dev/null)"
        if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
            log "Ein Lauf ist bereits aktiv (PID ${pid}) -- dieser beendet sich"
            LOCK_HELD=0
            return 1
        fi
        log_warn "Verwaiste Sperrdatei gefunden (PID ${pid:-unbekannt}) -- wird entfernt"
        rm -f "$LOCK"
    fi
    echo $$ > "$LOCK" || return 1
    LOCK_HELD=1
    return 0
}

# --------------------------- Vorpruefungen ---------------------------------
pruefe_umgebung() {
    local fehlt=0 t
    for t in mount.cifs losetup e2fsck resize2fs parted tune2fs gzip sha256sum md5sum; do
        command -v "$t" >/dev/null 2>&1 || ls /sbin/"$t" /usr/sbin/"$t" >/dev/null 2>&1 \
            || { log_err "Werkzeug fehlt: $t"; fehlt=1; }
    done
    [ "$(id -u)" = "0" ] || { log_err "Muss als root laufen (losetup, mount)"; fehlt=1; }
    [ -r "$NAS_CRED" ] || { log_err "Zugangsdatei nicht lesbar: ${NAS_CRED}"; fehlt=1; }
    if [ -z "$NAS_HOST" ] || [ -z "$NAS_SHARE" ]; then
        log_err "NAS_HOST/NAS_SHARE nicht gesetzt -- ${CONF} fehlt oder ist unvollstaendig"
        fehlt=1
    fi
    if ! ls /dev/loop* >/dev/null 2>&1; then
        log_err "Keine Loop-Devices vorhanden -- in dieser Umgebung nicht nutzbar"
        fehlt=1
    fi
    return "$fehlt"
}

# --------------------------- NAS -------------------------------------------
# Das cifs-Modul ist im WSL-Kernel vorhanden, aber nicht vorgeladen: nach jedem
# Start der WSL-Maschine muss es einmal geholt werden.
nas_einhaengen() {
    if ! grep -q cifs /proc/filesystems 2>/dev/null; then
        modprobe cifs 2>/dev/null
        grep -q cifs /proc/filesystems 2>/dev/null || { log_err "cifs laesst sich nicht laden"; return 1; }
        log "        cifs-Modul geladen"
    fi

    if mountpoint -q "$NAS_MNT" 2>/dev/null; then
        log "        ${NAS_MNT} war belegt -- wird geloest und neu gesetzt"
        umount "$NAS_MNT" 2>/dev/null || umount -l "$NAS_MNT" 2>/dev/null
        sleep 2
    fi
    mkdir -p "$NAS_MNT" || return 1

    local fehler
    if ! fehler="$(mount -t cifs "//${NAS_HOST}/${NAS_SHARE}" "$NAS_MNT" \
            -o "credentials=${NAS_CRED},vers=${NAS_VERS},uid=0,gid=0,file_mode=0600,dir_mode=0700,${NAS_OPTS}" 2>&1)"
    then
        log_err "mount fehlgeschlagen: ${fehler:-ohne Meldung}"
        return 1
    fi
    NAS_WAS_MOUNTED=1
    mkdir -p "$TINY_DIR" "$PISHRINK_DIR" 2>/dev/null
    return 0
}

# --------------------------- Arbeit finden ---------------------------------
# Ein Image gilt als erledigt, wenn in tiny/ eine Datei mit demselben Stamm und
# der Endung .img.gz liegt. Der Pi vergibt die Namen mit Zeitstempel, ein
# Gegenstueck ist damit eindeutig zuzuordnen.
unverarbeitete_finden() {
    local img stamm
    for img in "$FULL_DIR"/*.img; do
        [ -e "$img" ] || continue
        stamm="$(basename "$img" .img)"
        if [ "$FORCE" = "1" ] || [ ! -e "${TINY_DIR}/${stamm}.img.gz" ]; then
            echo "$img"
        fi
    done
}

# --------------------------- pishrink bereitstellen ------------------------
# pishrink wird hier NICHT heruntergeladen. Das pishrink-Modul auf dem Geraet
# haelt es aktuell und legt es mit Pruefsumme neben die Sicherung
# (DESIGN U16): eine Quelle, ein Weg.
#
# Das Skript wird NICHT vom NAS ausgefuehrt, sondern vorher hierher kopiert.
# Zwei Gruende, der erste gemessen am 22.09.2026:
#   "Permission denied" -- der CIFS-Mount vergibt file_mode=0600, ein chmod +x
#   darauf laeuft ins Leere, weil die Rechte vom Mount kommen und nicht von
#   der Datei.
#   Und grundsaetzlich: das NAS ist Ablage, keine Laufzeitumgebung.
#
# Genommen wird nur eine Fassung, deren sha256 zur abgelegten Pruefsumme
# passt. Sonst bleibt die lokale Fassung (WARNUNG); ohne lokale: Abbruch.
version_von() { grep -m1 -oE '^version="[^"]+"' "$1" 2>/dev/null | cut -d'"' -f2; }

pishrink_bereitstellen() {
    local soll ist grund=""
    if [ ! -s "$PISHRINK" ]; then
        grund="nicht abgelegt: ${PISHRINK}"
    elif [ ! -s "${PISHRINK}.sha256" ]; then
        grund="Pruefsumme fehlt: ${PISHRINK}.sha256"
    else
        soll="$(cut -d' ' -f1 "${PISHRINK}.sha256" | tr -d '\r' | head -1)"
        ist="$(sha256sum "$PISHRINK" | cut -d' ' -f1)"
        [ -n "$soll" ] && [ "$soll" = "$ist" ] || grund="Pruefsumme passt nicht (soll ${soll:0:12}, ist ${ist:0:12})"
    fi
    if [ -n "$grund" ]; then
        if [ -s "$PISHRINK_LOKAL" ] && bash -n "$PISHRINK_LOKAL" 2>/dev/null; then
            log_warn "pishrink auf dem Ziel unbrauchbar (${grund}) -- weiter mit lokaler Fassung $(version_von "$PISHRINK_LOKAL")"
            return 0
        fi
        log_err "pishrink auf dem Ziel unbrauchbar (${grund}) und keine lokale Fassung"
        return 1
    fi
    if [ "$DRY_RUN" = "1" ]; then
        log "TROCKEN wuerde pishrink $(version_von "$PISHRINK") bereitstellen (${PISHRINK_LOKAL})"
        return 0
    fi
    mkdir -p "$(dirname "$PISHRINK_LOKAL")" || return 1
    cp -f "$PISHRINK" "${PISHRINK_LOKAL}.neu" || { log_err "pishrink nicht kopierbar"; return 1; }
    if [ "$(sha256sum "${PISHRINK_LOKAL}.neu" | cut -d' ' -f1)" != "$ist" ]; then
        rm -f "${PISHRINK_LOKAL}.neu"; log_err "Kopie weicht vom Ziel ab"; return 1
    fi
    sed -i 's/\r$//' "${PISHRINK_LOKAL}.neu" 2>/dev/null
    chmod 0750 "${PISHRINK_LOKAL}.neu" || return 1
    bash -n "${PISHRINK_LOKAL}.neu" 2>/dev/null || { rm -f "${PISHRINK_LOKAL}.neu"; log_err "pishrink ist syntaktisch fehlerhaft"; return 1; }
    mv -f "${PISHRINK_LOKAL}.neu" "$PISHRINK_LOKAL" || return 1
    log "        pishrink lokal bereit: $(version_von "$PISHRINK_LOKAL") (${PISHRINK_LOKAL})"
    return 0
}

# --------------------------- Ein Image verarbeiten -------------------------
verarbeiten() {
    local img="$1" stamm lokal ergebnis ziel a b
    stamm="$(basename "$img" .img)"
    lokal="${WORK_DIR}/${stamm}.img"
    ergebnis="${WORK_DIR}/${stamm}-klein.img"
    ziel="${TINY_DIR}/${stamm}.img.gz"

    log "--- ${stamm} ---"
    log "        Quelle: $(du -h "$img" | cut -f1)"

    if [ "$DRY_RUN" = "1" ]; then
        log "TROCKEN wuerde verarbeiten: ${img} -> ${ziel}"
        return 0
    fi

    mkdir -p "$WORK_DIR" || return 1

    # Platz pruefen, bevor eine halbe Kopie entsteht
    local noetig frei
    noetig=$(( $(stat -c %s "$img") / 1073741824 * 2 + 4 ))
    frei=$(df -BG --output=avail "$WORK_DIR" | tail -1 | tr -dc '0-9')
    log "        lokal frei: ${frei} GB, benoetigt etwa ${noetig} GB"
    if [ "${frei:-0}" -lt "$noetig" ]; then
        log_err "Zu wenig lokaler Platz"
        return 1
    fi

    # Eine Kopie aus einem frueheren, gescheiterten Lauf wiederverwenden --
    # aber nur, wenn sie byteweise dieselbe Groesse hat wie die Quelle. Zehn
    # Gigabyte erneut zu uebertragen, nur weil der Schritt danach schiefging,
    # waere Verschwendung.
    local kopieren=1
    if [ -s "$lokal" ] && [ "$(stat -c %s "$lokal")" = "$(stat -c %s "$img")" ]; then
        log "        lokale Kopie aus einem frueheren Lauf passt -- wird wiederverwendet"
        kopieren=0
    fi
    if [ "$kopieren" = "1" ]; then
        rm -f "$lokal" 2>/dev/null
        log "        kopiere ins lokale Dateisystem (losetup braucht echte Blockzugriffe)"
        if ! cp "$img" "$lokal"; then
            log_err "Kopieren fehlgeschlagen"
            rm -f "$lokal" 2>/dev/null
            return 1
        fi
    fi

    log "        pishrink (Auto-Expand aktiv, gzip) -- Ausgabe zwischen den Marken"
    echo "----- pishrink Anfang -----" >> "$LOG"
    if ! "$PISHRINK_LOKAL" -z "$lokal" "$ergebnis" >>"$LOG" 2>&1; then
        echo "----- pishrink Ende -----" >> "$LOG"
        log_err "pishrink fehlgeschlagen -- Quelle auf dem NAS bleibt unberuehrt"
        log "        lokale Kopie bleibt fuer einen zweiten Versuch: ${lokal}"
        rm -f "$ergebnis" "${ergebnis}.gz"
        return 1
    fi
    echo "----- pishrink Ende -----" >> "$LOG"
    [ -s "${ergebnis}.gz" ] || { log_err "pishrink lieferte keine gepackte Datei"; return 1; }
    log_ok "geschrumpft: $(du -h "${ergebnis}.gz" | cut -f1)"

    log "        Uebertragung nach tiny/"
    if ! cp "${ergebnis}.gz" "$ziel"; then
        log_err "Uebertragung fehlgeschlagen"
        rm -f "$ziel"
        return 1
    fi
    sync
    a="$(stat -c %s "${ergebnis}.gz")"
    b="$(stat -c %s "$ziel" 2>/dev/null)"
    if [ "$a" != "$b" ]; then
        log_err "Groesse am Ziel weicht ab (${a} vs ${b:-nichts}) -- unvollstaendig"
        rm -f "$ziel"
        return 1
    fi

    # Gegenprobe: das Archiv einmal komplett durchlesen. Eine Datei, die erst
    # beim Restore als defekt auffaellt, ist schlimmer als gar keine.
    log "        pruefe Archiv (liest es vollstaendig)"
    if ! gzip -t "$ziel"; then
        log_err "Archiv am Ziel ist defekt -- wird entfernt"
        rm -f "$ziel"
        return 1
    fi
    log_ok "abgelegt und geprueft: ${ziel}"

    rm -f "$lokal" "${ergebnis}.gz" "$ergebnis" 2>/dev/null
    return 0
}

# ============================== Hauptlauf ==================================
log "=== pi-shrink gestartet ==="
[ -n "$ALT_NAME_HINWEIS" ] && log "HINWEIS $ALT_NAME_HINWEIS"
[ "$DRY_RUN" = "1" ] && log "TROCKENLAUF -- es wird nichts geschrieben"

sperre_setzen   || exit 0
pruefe_umgebung || { log_err "Vorpruefung fehlgeschlagen"; exit 1; }
nas_einhaengen  || { log_err "Ohne NAS nichts zu tun"; exit 1; }

mapfile -t OFFEN < <(unverarbeitete_finden)
if [ "${#OFFEN[@]}" -eq 0 ]; then
    log_ok "Nichts zu tun -- alle Images in full/ haben ein Gegenstueck in tiny/"
    exit 0
fi
log "        offen: ${#OFFEN[@]} Image(s)"

pishrink_bereitstellen  || { log_err "pishrink nicht lauffaehig"; exit 1; }

FEHLER=0
for IMG in "${OFFEN[@]}"; do
    verarbeiten "$IMG" || FEHLER=$((FEHLER + 1))
done

# Historie erst am Ende begrenzen -- waehrend der Verarbeitung ist jeder
# vorhandene Stand noch der einzige, den es gibt.
if [ "$DRY_RUN" != "1" ]; then
    ls -1t "${TINY_DIR}"/*.img.gz 2>/dev/null | tail -n +$((TINY_KEEP + 1)) | xargs -r rm -f
    log "        Historie tiny: $(ls -1 "${TINY_DIR}"/*.img.gz 2>/dev/null | wc -l) Stand(e), Grenze ${TINY_KEEP}"
fi

if [ "$FEHLER" -eq 0 ]; then
    log_ok "=== Durchlauf abgeschlossen ==="
    exit 0
fi
log_err "=== Durchlauf beendet -- ${FEHLER} Image(s) mit Fehler ==="
exit 1
