#!/usr/bin/env bash
# uuo-modul:   fullbackup
# uuo-fassung: 0.0.5
# uuo-projekt: uuo
# uuo-rolle:   sicherung
#
# Exitcodes (DESIGN §4):
#   0   Sicherung steht (Datenstand; Vollimage, falls faellig)
#   10  KEIN Rollback-Anker: Datenstand nicht geschrieben (Vorpruefung,
#       NAS, Snapshots oder Archiv gescheitert). uuo wartet, ruft
#       --reparieren und versucht es erneut; danach pausiert es.
#   11  Teilsicherung: Datenstand steht, das faellige Vollimage nicht.
#   --reparieren: Ziel pruefen und wiederherstellen (smb: Port 445, Share neu
#       einhaengen; usb: Datentraeger neu einhaengen; Probedatei schreiben/
#       lesen). 0 = Ziel ist wieder da.
#   --ablegen <datei> <unterordner>: Datei + .sha256 neben die Sicherung
#       (nur ZIEL_ART smb, sonst rc 3).
#
# Ziel (DESIGN U17): ZIEL_ART smb (NAS), usb (Datentraeger per UUID) oder
# lokal (Verzeichnis). Alle Werte stehen in der Konfiguration, keine im Code.
# ---------------------------------------------------------------------------
# Modul: fullbackup -- zwei Sicherungen in einem Modul
#
#   1  DATENSTAND    laeuft JEDEN Lauf. Die Datenbanken und Konfigurationen
#                    als kleines Archiv direkt aufs NAS. Sekunden, kaum Last.
#
#   2  VOLLIMAGE     laeuft NUR, wenn sich das System geaendert hat -- neue
#                    Pakete, neuer Kernel, neuer Dienst, neues Modul in dieser
#                    Routine. Sonst waere es Arbeit ohne neuen Inhalt.
#
# WARUM NICHT JEDE WOCHE EIN VOLLIMAGE
# Gemessen 22.09.2026: ein kompletter Durchlauf mit pishrink und gzip dauerte
# 30 Minuten und hat das Geraet dabei praktisch lahmgelegt -- Ping 300 ms statt
# unter 1 ms, DNS-Antworten um 300 ms, SSH nicht mehr erreichbar. Auf einem
# Rechner, der fuer das ganze Haus Namen aufloest, ist das kein Zustand, den
# man woechentlich herbeifuehrt. Dazu kaeme die Schreiblast auf genau die
# Karte, gegen deren Ausfall gesichert wird.
# Der Ausloeser ist deshalb die Aenderung, nicht der Kalender.
#
# WARUM HIER NICHT MEHR GESCHRUMPFT WIRD
# pishrink und gzip waren der teure Teil. Das Image geht jetzt ungeschrumpft
# aufs NAS; verkleinert und gepackt wird es von einem Rechner, der dabei
# niemanden blockiert. Der Pi kopiert einmal sequenziell und ist fertig.
#
# WARUM KEIN dd
# Ein dd vom laufenden System ist nicht konsistent. Bei ext4 faengt ein fsck
# das meist ab, bei SQLite im WAL-Modus nicht -- und davon laufen hier vier.
# Deshalb rsync in ein Image, Datenbanken separat per "sqlite3 .backup".
# ---------------------------------------------------------------------------

set -uo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
LOG_TAG="FULLBACKUP"
# shellcheck source=lib_common.sh
source "${SCRIPT_DIR}/lib_common.sh"

# --------------------------- Konfiguration ---------------------------------
FULLBACKUP_CONF="${FULLBACKUP_CONF:-/etc/backup/fullbackup.conf}"
if [ -r "$FULLBACKUP_CONF" ]; then
    # shellcheck source=/dev/null
    source "$FULLBACKUP_CONF"
fi

NAS_HOST="${NAS_HOST:-}"
NAS_SHARE="${NAS_SHARE:-}"
NAS_CRED="${NAS_CRED:-/etc/backup/nas.cred}"
NAS_MNT="${NAS_MNT:-/mnt/nas_backup}"
NAS_VERS="${NAS_VERS:-3.0}"
# "hard": bei einer Zeitueberschreitung wartet der CIFS-Client, statt
# aufzugeben. Die Vorgabe "soft" liefert stattdessen einen I/O-Fehler -- was
# am 22.09.2026 sowohl mkfs.ext4 als auch die Uebertragung einer 10-GB-Datei
# zerlegt hat. Fuer ein Backup-Ziel ist Warten richtig und Abbrechen falsch.
NAS_OPTS="${NAS_OPTS:-hard,noatime,rsize=1048576,wsize=1048576}"

# Ziel (DESIGN U17). Fehlt ZIEL_ART und ist NAS_HOST gesetzt, stammt die
# Konfiguration von vor U17: Das ist smb (ein Versionssprung bricht keine
# laufende Installation).
ZIEL_UUID="${ZIEL_UUID:-}"
ZIEL_MNT="${ZIEL_MNT:-/mnt/uuo-ziel}"
ZIEL_VERZ="${ZIEL_VERZ:-}"
ZIEL_ART_ALT=0
if [ -z "${ZIEL_ART:-}" ] && [ -n "$NAS_HOST" ]; then ZIEL_ART=smb; ZIEL_ART_ALT=1; fi
ZIEL_ART="${ZIEL_ART:-}"
case "$ZIEL_ART" in
    smb) ZIEL_EINH="$NAS_MNT" ;;
    usb) ZIEL_EINH="$ZIEL_MNT" ;;
    *)   ZIEL_EINH="" ;;
esac
if [ "$ZIEL_ART" = "lokal" ]; then
    BACKUP_ROOT="${BACKUP_ROOT:-${ZIEL_VERZ}}"
else
    BACKUP_ROOT="${BACKUP_ROOT:-${ZIEL_EINH}/uuo-sicherung}"
fi
DATA_DIR="${DATA_DIR:-${BACKUP_ROOT}/Data}"     # woechentlicher Datenstand
FULL_DIR="${FULL_DIR:-${BACKUP_ROOT}/full}"     # ungeschrumpftes Vollimage
DATA_KEEP="${DATA_KEEP:-3}"
FULL_KEEP="${FULL_KEEP:-1}"

WORK_DIR="${WORK_DIR:-/var/backups/fullbackup}"
# Datenbank-Snapshots: auf der Platte, nicht im tmpfs /tmp. Sie gehen nach
# dem Lauf aufs Ziel und werden danach entfernt. uuo --aufraeumen laesst
# fullbackup-snap.* stehen, solange ein uuo-Lauf die Sperre haelt (U20).
SNAP_BASIS="${SNAP_BASIS:-${UUO_SNAP_BASIS:-/var/tmp}}"
# Namen der Sicherungen kommen vom Geraet, nicht aus dem Repo (DESIGN U17).
# Bereinigt auf [A-Za-z0-9._-]; bleibt nichts uebrig, bricht die
# Vorpruefung ab (rc 10), statt einen Namen zu raten.
HOST_NAME="${HOST_NAME:-$(hostname -s 2>/dev/null || hostname 2>/dev/null)}"
HOST_NAME="$(printf '%s' "$HOST_NAME" | tr -c 'A-Za-z0-9._-' '_')"
HOST_NAME="${HOST_NAME##[._-]}"
IMG_NAME="${IMG_NAME:-${HOST_NAME}.img}"
# Stempel JJJJMMTT-HHMMSS als Muster: die Historie raeumt nur, was sicher
# von diesem Geraet stammt (nicht die von <name>-2 auf demselben Ziel).
STEMPEL_MUSTER='[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9]'
IMG_SIZE_GB="${IMG_SIZE_GB:-10}"
STAND_DATEI="${STAND_DATEI:-${WORK_DIR}/.systemstand}"
FORCE_FULL="${FORCE_FULL:-0}"

SRC_DISK="${SRC_DISK:-/dev/mmcblk0}"
SRC_BOOT="${SRC_BOOT:-/boot/firmware}"

# Datenbanken im WAL-Modus -- duerfen NICHT per rsync oder tar kopiert werden.
declare -a WAL_DBS=(
    "/var/lib/headscale/db.sqlite"
    "/mnt/dietpi_userdata/vaultwarden/db.sqlite3"
    "/etc/pihole/pihole-FTL.db"
    "/etc/pihole/gravity.db"
)

# Was in den woechentlichen Datenstand gehoert. Absichtlich schmal: alles,
# was sich aus dem Netz oder aus Paketen wiederherstellen laesst, bleibt
# draussen -- es blaeht das Archiv und bringt beim Restore nichts.
declare -a DATA_PFADE=(
    "/etc/pihole"
    "/etc/dnsmasq.d"
    "/etc/caddy"
    "/etc/headscale"
    "/etc/wireguard"
    "/etc/unbound"
    "/etc/backup"
    "/etc/network/interfaces"
    "/etc/hosts"
    "/etc/fstab"
    "/etc/sysctl.d"
    "/etc/cron.d"
    "${UUO_HOME:-/opt/uuo}"
    "/var/lib/headscale"
    "/mnt/dietpi_userdata/vaultwarden"
)

# --------------------------- Zustand fuer den Cleanup -----------------------
LOOPDEV=""; IMG_MNT=""; BOOT_MNT=""; ZIEL_WAS_MOUNTED=0; SNAP_DIR=""

cleanup() {
    local rc=$?
    [ -n "$BOOT_MNT" ] && sudo umount "$BOOT_MNT" 2>/dev/null && log "        ausgehaengt: $BOOT_MNT"
    [ -n "$IMG_MNT" ]  && sudo umount "$IMG_MNT"  2>/dev/null && log "        ausgehaengt: $IMG_MNT"
    [ -n "$LOOPDEV" ]  && sudo losetup -d "$LOOPDEV" 2>/dev/null && log "        loop geloest: $LOOPDEV"
    [ -n "$SNAP_DIR" ] && sudo rm -rf "$SNAP_DIR" 2>/dev/null
    if [ "$ZIEL_WAS_MOUNTED" = "1" ]; then
        sync
        sudo umount "$ZIEL_EINH" 2>/dev/null && log "        Ziel ausgehaengt" \
            || { sudo umount -l "$ZIEL_EINH" 2>/dev/null \
                 && log_warn "Ziel war belegt, verzoegert geloest" \
                 || log_warn "Ziel ${ZIEL_EINH} liess sich nicht aushaengen -- bitte pruefen"; }
    fi
    return $rc
}
trap cleanup EXIT INT TERM

# --------------------------- Vorpruefungen ---------------------------------
pruefe_werkzeuge() {
    local fehlt=0 t p werkzeuge="losetup sfdisk mkfs.ext4 mkfs.vfat rsync sqlite3 tar md5sum"
    case "$ZIEL_ART" in
        smb)       werkzeuge="mount.cifs ${werkzeuge}" ;;
        usb|lokal) ;;
        "") log_err "ZIEL_ART nicht gesetzt (smb, usb oder lokal) -- ${FULLBACKUP_CONF} fehlt oder ist unvollstaendig"; fehlt=1 ;;
        *)  log_err "ZIEL_ART unbekannt: ${ZIEL_ART} (smb, usb oder lokal)"; fehlt=1 ;;
    esac
    [ -n "$HOST_NAME" ] || { log_err "Geraetename nicht feststellbar (hostname leer) -- HOST_NAME in ${FULLBACKUP_CONF} setzen"; fehlt=1; }
    for t in $werkzeuge; do
        p="$(command -v "$t" 2>/dev/null || ls /sbin/"$t" /usr/sbin/"$t" 2>/dev/null | head -1)"
        [ -z "$p" ] && { log_err "Werkzeug fehlt: $t"; fehlt=1; }
    done
    case "$ZIEL_ART" in
        smb)
            sudo test -r "$NAS_CRED" || { log_err "Zugangsdatei nicht lesbar: ${NAS_CRED}"; fehlt=1; }
            if [ -z "$NAS_HOST" ] || [ -z "$NAS_SHARE" ]; then
                log_err "NAS_HOST/NAS_SHARE nicht gesetzt -- ${FULLBACKUP_CONF} fehlt oder ist unvollstaendig"
                fehlt=1
            fi ;;
        usb)
            [ -n "$ZIEL_UUID" ] || { log_err "ZIEL_UUID nicht gesetzt (Dateisystem-UUID, siehe lsblk -o NAME,UUID)"; fehlt=1; } ;;
        lokal)
            case "$ZIEL_VERZ" in
                /?*) ;;
                *) log_err "ZIEL_VERZ muss ein absoluter Pfad ungleich / sein (ist: ${ZIEL_VERZ:-leer})"; fehlt=1 ;;
            esac ;;
    esac
    [ "$ZIEL_ART_ALT" = "1" ] && log "        ZIEL_ART fehlt in ${FULLBACKUP_CONF}, NAS_HOST ist gesetzt -- gilt als smb"
    return "$fehlt"
}

ziel_erreichbar() {
    case "$ZIEL_ART" in
        smb)
            if timeout 6 bash -c "cat < /dev/null > /dev/tcp/${NAS_HOST}/445" 2>/dev/null; then
                log_ok "NAS antwortet auf Port 445"; return 0
            fi
            log_err "NAS ${NAS_HOST} antwortet nicht auf Port 445"; return 1 ;;
        usb)
            if sudo blkid -U "$ZIEL_UUID" >/dev/null 2>&1; then
                log_ok "Datentraeger ${ZIEL_UUID} ist angeschlossen"; return 0
            fi
            log_err "Datentraeger mit UUID ${ZIEL_UUID} ist nicht angeschlossen"; return 1 ;;
        lokal)
            if sudo test -d "$ZIEL_VERZ"; then
                log_ok "Zielverzeichnis vorhanden: ${ZIEL_VERZ}"; return 0
            fi
            log_err "Zielverzeichnis fehlt: ${ZIEL_VERZ}"; return 1 ;;
    esac
    log_err "Ziel unbekannt (ZIEL_ART=${ZIEL_ART:-leer})"; return 1
}

# Datentraeger (nicht Partition) hinter einem Pfad, gemessen, nicht am Namen.
datentraeger_von() {
    local q k
    q="$(findmnt -n -o SOURCE --target "$1" 2>/dev/null | head -1)"
    [ -n "$q" ] || return 1
    k="$(lsblk -no PKNAME "$q" 2>/dev/null | head -1)"
    printf '%s' "${k:-${q##*/}}"
}

ziel_einhaengen() {
    local fehler a b
    if [ "$ZIEL_ART" = "lokal" ]; then
        sudo mkdir -p "$DATA_DIR" "$FULL_DIR" || { log_err "Zielverzeichnis nicht beschreibbar: ${ZIEL_VERZ}"; return 1; }
        a="$(datentraeger_von /)"; b="$(datentraeger_von "$ZIEL_VERZ")"
        if [ -z "$a" ] || [ -z "$b" ]; then
            log_warn "Datentraeger des Ziels nicht bestimmbar -- liegt es auf dem Systemdatentraeger, schuetzt es nicht gegen dessen Ausfall"
        elif [ "$a" = "$b" ]; then
            log_warn "Ziel ${ZIEL_VERZ} liegt auf dem Systemdatentraeger (${a}) -- schuetzt nicht gegen dessen Ausfall (U17)"
        fi
        log_ok "Ziel lokal: ${ZIEL_VERZ}, frei: $(sudo df -h "$ZIEL_VERZ" 2>/dev/null | awk 'NR==2{print $4}')"
        return 0
    fi
    # Ein bereits belegter Mountpoint ist kein Fehler, sondern ein Rest aus
    # einem frueheren Lauf oder einer Handarbeit. Gemessen 22.09.2026: ein
    # zweiter mount darauf scheitert mit "Device or resource busy" (rc=32) --
    # und weil die Fehlerausgabe damals unterdrueckt war, stand im Log nur
    # "nicht erreichbar oder Anmeldung abgelehnt". Beides war falsch.
    # Ein vorgefundener Mount wird geloest, nicht weiterverwendet: er koennte
    # mit anderen Optionen gesetzt worden sein (etwa "soft" statt "hard"), und
    # am Ende soll der Share in jedem Fall wieder weg sein. Ein Backup, das der
    # zu sichernde Rechner dauerhaft beschreiben kann, ist keines.
    if mountpoint -q "$ZIEL_EINH" 2>/dev/null; then
        log "        ${ZIEL_EINH} war bereits eingehaengt -- wird geloest und neu gesetzt"
        sudo umount "$ZIEL_EINH" 2>/dev/null || sudo umount -l "$ZIEL_EINH" 2>/dev/null
        sleep 2
        if mountpoint -q "$ZIEL_EINH" 2>/dev/null; then
            log_err "${ZIEL_EINH} laesst sich nicht loesen -- benutzt ihn noch ein Prozess?"
            return 1
        fi
    fi

    sudo mkdir -p "$ZIEL_EINH" || return 1
    # Fehlerausgabe NICHT verschlucken -- sie benennt die Ursache genauer,
    # als eine pauschale Meldung es je koennte.
    if [ "$ZIEL_ART" = "smb" ]; then
        log "        NAS einhaengen (//${NAS_HOST}/${NAS_SHARE})"
        if ! fehler="$(sudo mount -t cifs "//${NAS_HOST}/${NAS_SHARE}" "$ZIEL_EINH" \
                -o "credentials=${NAS_CRED},vers=${NAS_VERS},uid=0,gid=0,file_mode=0600,dir_mode=0700,nobrl,${NAS_OPTS}" 2>&1)"
        then
            log_err "mount fehlgeschlagen: ${fehler:-ohne Meldung}"
            return 1
        fi
    else
        # Ueber die UUID, nie ueber /dev/sdX: der Name wechselt beim Umstecken.
        log "        Datentraeger einhaengen (UUID ${ZIEL_UUID})"
        if ! fehler="$(sudo mount UUID="$ZIEL_UUID" "$ZIEL_EINH" -o noatime 2>&1)"; then
            log_err "mount fehlgeschlagen: ${fehler:-ohne Meldung}"
            return 1
        fi
        if [ "$(findmnt -n -o FSTYPE "$ZIEL_EINH" 2>/dev/null)" = "vfat" ]; then
            log_warn "Ziel ist FAT32: Dateien ueber 4 GB scheitern, ein Vollimage passt dort nicht"
        fi
    fi
    ZIEL_WAS_MOUNTED=1
    sudo mkdir -p "$DATA_DIR" "$FULL_DIR" || return 1
    log_ok "Ziel eingehaengt, frei: $(sudo df -h "$ZIEL_EINH" 2>/dev/null | awk 'NR==2{print $4}')"
    return 0
}

# --------------------------- Datenbank-Snapshots ---------------------------
# Werden von BEIDEN Teilen gebraucht: vom Datenstand und, falls er laeuft,
# vom Vollimage. Deshalb einmal erzeugt und bis zum Ende aufgehoben.
db_snapshots() {
    local db ziel name ok=0
    SNAP_DIR="$(sudo mktemp -d "${SNAP_BASIS%/}/fullbackup-snap.XXXXXX")" && [ -n "$SNAP_DIR" ] || return 1
    for db in "${WAL_DBS[@]}"; do
        sudo test -s "$db" || { log_warn "Datenbank fehlt, uebersprungen: $db"; continue; }
        name="$(echo "$db" | tr '/' '_')"
        ziel="${SNAP_DIR}/${name}"
        if sudo sqlite3 "$db" ".backup '${ziel}'" 2>/dev/null && sudo test -s "$ziel"; then
            log "        Snapshot: ${db} ($(sudo du -h "$ziel" | cut -f1))"
            ok=$((ok + 1))
        else
            log_err "Snapshot fehlgeschlagen: $db"
            return 1
        fi
    done
    log_ok "${ok} Datenbank-Snapshot(s) erstellt"
    return 0
}

# --------------------------- 1. Datenstand ---------------------------------
# tar liest von der Karte und schreibt direkt aufs NAS -- auf der SD entsteht
# dabei nichts ausser den Datenbank-Snapshots, die danach wieder verschwinden.
datenstand_sichern() {
    local stamp ziel
    stamp="$(date '+%Y%m%d-%H%M%S')"
    ziel="${DATA_DIR}/${HOST_NAME}-data-${stamp}.tgz"

    local -a vorhanden=()
    local p
    for p in "${DATA_PFADE[@]}"; do
        if sudo test -e "$p"; then vorhanden+=("${p#/}"); else log_warn "Pfad fehlt, uebersprungen: $p"; fi
    done
    [ "${#vorhanden[@]}" -eq 0 ] && { log_err "Kein einziger Datenpfad vorhanden"; return 1; }

    log "        packe Datenstand -> ${ziel}"
    # Die WAL-Dateien der Datenbanken werden ausgeschlossen: im Archiv liegen
    # stattdessen die konsistenten Snapshots. Ein mitgepacktes db-wal wuerde
    # dem Snapshot widersprechen.
    if ! sudo nice -n 19 ionice -c3 tar czf "$ziel" \
            --exclude='*-wal' --exclude='*-shm' \
            --exclude='/etc/pihole/gravity_old.db' \
            --exclude="${BACKUP_ROOT#/}" \
            -C / "${vorhanden[@]}" \
            -C "$SNAP_DIR" . 2>/dev/null
    then
        log_err "Datenstand nicht gepackt"
        sudo rm -f "$ziel" 2>/dev/null
        return 1
    fi
    if ! sudo tar tzf "$ziel" >/dev/null 2>&1; then
        log_err "Datenstand-Archiv ist unlesbar und damit wertlos"
        sudo rm -f "$ziel" 2>/dev/null
        return 1
    fi
    log_ok "Datenstand: $(basename "$ziel") ($(sudo du -h "$ziel" | cut -f1))"

    sudo bash -c "ls -1t '${DATA_DIR}'/'${HOST_NAME}'-data-${STEMPEL_MUSTER}.tgz 2>/dev/null | tail -n +$((DATA_KEEP + 1)) | xargs -r rm -f"
    log "        Historie Data: $(sudo bash -c "ls -1 '${DATA_DIR}'/'${HOST_NAME}'-data-${STEMPEL_MUSTER}.tgz 2>/dev/null | wc -l") Stand(e), Grenze ${DATA_KEEP}"
    return 0
}

# --------------------------- 2. Systemfingerabdruck ------------------------
# Nur Quellen, die sich bei echten Systemaenderungen bewegen. /etc als Ganzes
# waere zu unruhig -- dort aendern sich staendig Zeitstempel und Zustandsdaten.
systemstand_bilden() {
    {
        dpkg -l 2>/dev/null
        uname -r
        systemctl list-unit-files --state=enabled --no-legend --no-pager 2>/dev/null
        sudo cat /boot/dietpi/.installed 2>/dev/null
        # Nur Hash + Dateiname, ohne Pfad -- sonst aendert sich der
        # Fingerabdruck allein dadurch, dass die Routine woanders liegt.
        # sed statt awk/gensub: gensub gibt es nur in GNU-awk, hier laeuft mawk.
        sudo md5sum "${SCRIPT_DIR}"/*.sh 2>/dev/null | sed -E 's#  .*/#  #'
    } | md5sum | cut -d' ' -f1
}

vollimage_noetig() {
    local jetzt vorher
    jetzt="$(systemstand_bilden)"
    if [ "$FORCE_FULL" = "1" ]; then
        log "        FORCE_FULL gesetzt -- Vollimage wird erzwungen"
        echo "$jetzt"; return 0
    fi
    if ! sudo test -s "$STAND_DATEI"; then
        log "        kein frueherer Systemstand hinterlegt -- erstes Vollimage"
        echo "$jetzt"; return 0
    fi
    vorher="$(sudo cat "$STAND_DATEI" 2>/dev/null | head -1)"
    if [ "$jetzt" != "$vorher" ]; then
        log "        Systemstand hat sich geaendert (${vorher:0:8}... -> ${jetzt:0:8}...)"
        echo "$jetzt"; return 0
    fi
    log "        Systemstand unveraendert (${jetzt:0:8}...)"
    echo "$jetzt"; return 1
}

# --------------------------- Image -----------------------------------------
image_gueltig() {
    local img="$1" n
    sudo test -s "$img" || return 1
    n="$(sudo sfdisk -d "$img" 2>/dev/null | grep -c 'start=')"
    [ "${n:-0}" -ge 2 ]
}

image_anlegen() {
    local img="$1"
    sudo mkdir -p "$WORK_DIR" || { log_err "Arbeitsverzeichnis nicht anlegbar: $WORK_DIR"; return 1; }
    if image_gueltig "$img"; then
        log "        vorhandenes Arbeits-Image wird aktualisiert: $img"
        return 0
    fi
    if sudo test -s "$img"; then
        log_warn "Image vorhanden, aber ohne brauchbare Partitionstabelle -- wird neu aufgesetzt"
    else
        log "        neues Arbeits-Image (${IMG_SIZE_GB} GB): $img"
        sudo truncate -s "${IMG_SIZE_GB}G" "$img" || { log_err "Image nicht anlegbar"; return 1; }
    fi

    # Partitionstabelle aus Einzelwerten bauen, nicht per Regex aus dem Dump:
    # der richtet seine Zahlen mit Leerzeichen aus ("size=      61687808"),
    # woran eine naheliegende Ersetzung scheitert -- und dann steht dort die
    # Groesse der Originalkarte, die in ein kleineres Image nicht passt.
    local dump diskid p1s p1sz p1t p2s p2t z1 z2
    dump="$(sudo sfdisk -d "$SRC_DISK" 2>/dev/null)"
    diskid="$(sudo sfdisk --disk-id "$SRC_DISK" 2>/dev/null)"
    zahl() { echo "$1" | grep -oE "${2}=[[:space:]]*[0-9a-fA-F]+" | grep -oE '[0-9a-fA-F]+$'; }
    z1="$(echo "$dump" | grep -E 'p?1[[:space:]]*:')"
    z2="$(echo "$dump" | grep -E 'p?2[[:space:]]*:')"
    p1s="$(zahl "$z1" start)"; p1sz="$(zahl "$z1" size)"; p1t="$(zahl "$z1" type)"
    p2s="$(zahl "$z2" start)"; p2t="$(zahl "$z2" type)"
    if [ -z "$diskid" ] || [ -z "$p1s" ] || [ -z "$p1sz" ] || [ -z "$p1t" ] || [ -z "$p2s" ] || [ -z "$p2t" ]; then
        log_err "Partitionsdaten von ${SRC_DISK} unvollstaendig gelesen"
        return 1
    fi
    if ! printf 'label: dos\nlabel-id: %s\nunit: sectors\n\nstart=%s, size=%s, type=%s, bootable\nstart=%s, type=%s\n' \
            "$diskid" "$p1s" "$p1sz" "$p1t" "$p2s" "$p2t" \
         | sudo sfdisk --no-reread --no-tell-kernel "$img" >/dev/null 2>&1
    then
        log_err "Partitionstabelle liess sich nicht schreiben"; return 1
    fi
    image_gueltig "$img" || { log_err "Partitionstabelle geschrieben, aber nicht wieder lesbar"; return 1; }
    log_ok "Partitionstabelle gesetzt (Disk-ID ${diskid} wie das Original)"
    return 0
}

image_einhaengen() {
    local img="$1" neu="$2"
    LOOPDEV="$(sudo losetup --find --show --partscan "$img" 2>/dev/null)"
    [ -b "${LOOPDEV:-}" ] || { log_err "losetup fehlgeschlagen fuer $img"; LOOPDEV=""; return 1; }
    log "        loop: ${LOOPDEV} (p1=boot, p2=root)"
    sleep 1
    if [ "$neu" = "1" ]; then
        sudo mkfs.vfat -F 32 -n bootfs "${LOOPDEV}p1" >/dev/null 2>&1 || { log_err "mkfs.vfat fehlgeschlagen"; return 1; }
        log "        Dateisystem boot (vfat) angelegt"
        # lazy_*_init spart sehr viele verstreute Schreibzugriffe beim Anlegen.
        sudo mkfs.ext4 -q -F -L rootfs -E lazy_itable_init=1,lazy_journal_init=1 "${LOOPDEV}p2" \
            || { log_err "mkfs.ext4 fehlgeschlagen"; return 1; }
        log "        Dateisystem root (ext4) angelegt"
    fi
    IMG_MNT="/mnt/img_root"
    sudo mkdir -p "$IMG_MNT"
    sudo mount "${LOOPDEV}p2" "$IMG_MNT" || { log_err "root-Partition nicht mountbar"; IMG_MNT=""; return 1; }
    sudo mkdir -p "${IMG_MNT}/boot/firmware"
    BOOT_MNT="${IMG_MNT}/boot/firmware"
    sudo mount "${LOOPDEV}p1" "$BOOT_MNT" || { log_err "boot-Partition nicht mountbar"; BOOT_MNT=""; return 1; }
    log_ok "Image eingehaengt"
    return 0
}

db_einspielen() {
    local db name quelle
    for db in "${WAL_DBS[@]}"; do
        name="$(echo "$db" | tr '/' '_')"
        quelle="${SNAP_DIR}/${name}"
        sudo test -s "$quelle" || continue
        sudo rm -f "${IMG_MNT}${db}-wal" "${IMG_MNT}${db}-shm" 2>/dev/null
        sudo cp -f "$quelle" "${IMG_MNT}${db}" || { log_err "Snapshot nicht einspielbar: ${db}"; return 1; }
        sudo chown --reference="$db" "${IMG_MNT}${db}" 2>/dev/null || true
        sudo chmod --reference="$db" "${IMG_MNT}${db}" 2>/dev/null || true
    done
    log_ok "Datenbank-Snapshots im Image eingespielt"
    return 0
}

# -x bleibt auf EINEM Dateisystem: tmpfs und andere Mounts fallen von selbst
# raus. WORK_DIR liegt dagegen auf demselben Dateisystem und MUSS ausgeschlossen
# werden -- sonst kopiert sich das Image in sich selbst hinein.
system_rsyncen() {
    local rc
    log "        rsync root -- der erste Lauf dauert, danach nur noch Deltas"
    sudo nice -n 19 ionice -c3 rsync -aHAXx --delete --numeric-ids \
        --exclude="${WORK_DIR}" --exclude='/lost+found' --exclude='/var/swap' \
        --exclude="${SNAP_BASIS%/}/fullbackup-snap.*" --exclude="${BACKUP_ROOT}" --info=stats2 \
        / "${IMG_MNT}/" 2>&1 | tail -5 | while read -r l; do log "          $l"; done
    rc="${PIPESTATUS[0]}"
    if [ "$rc" != "0" ] && [ "$rc" != "24" ]; then log_err "rsync root meldet rc=${rc}"; return 1; fi
    log "        rsync boot"
    sudo nice -n 19 ionice -c3 rsync -aHx --delete "${SRC_BOOT}/" "${BOOT_MNT}/" >/dev/null 2>&1
    rc=$?
    if [ "$rc" != "0" ] && [ "$rc" != "24" ]; then log_err "rsync boot meldet rc=${rc}"; return 1; fi
    log_ok "rsync abgeschlossen"
    return 0
}

image_pruefen() {
    local fehler=0 p_fstab p_cmd img_id
    sudo test -s "${IMG_MNT}/etc/fstab"    || { log_err "fstab fehlt im Image"; fehler=1; }
    sudo test -s "${BOOT_MNT}/cmdline.txt" || { log_err "cmdline.txt fehlt im Image"; fehler=1; }
    sudo test -e "${IMG_MNT}/sbin/init"    || { log_err "/sbin/init fehlt im Image"; fehler=1; }
    p_fstab="$(sudo grep -oE 'PARTUUID=[0-9a-fA-F-]+' "${IMG_MNT}/etc/fstab" | head -1)"
    p_cmd="$(sudo grep -oE 'root=PARTUUID=[0-9a-fA-F-]+' "${BOOT_MNT}/cmdline.txt" | head -1)"
    img_id="$(sudo sfdisk --disk-id "$LOOPDEV" 2>/dev/null)"
    log "        fstab:         ${p_fstab:-keine PARTUUID}"
    log "        cmdline:       ${p_cmd:-keine PARTUUID}"
    log "        Image-Disk-ID: ${img_id:-unbekannt}"
    if [ -n "$p_cmd" ] && [ -n "$img_id" ]; then
        case "$p_cmd" in
            *"${img_id#0x}"*) log_ok "PARTUUID passt zur Disk-ID des Images" ;;
            *) log_err "PARTUUID passt NICHT zur Disk-ID -- das Image wuerde nicht booten"; fehler=1 ;;
        esac
    fi
    log "        belegt im Image: $(sudo df -h "$IMG_MNT" 2>/dev/null | awk 'NR==2{print $3" von "$2}')"
    return "$fehler"
}

# --------------------------- Uebertragung ----------------------------------
# Abschnittsweise mit Fortsetzen, nach dem Muster des Hintergrund-Downloaders
# aus einem frueheren Projekt (Schleife; bei Verbindungsverlust PAUSE statt
# Abbruch; nach Rueckkehr an der letzten bestaetigten Stelle weiter).
#
# Warum: am 02.10.2026 brach die Uebertragung nach 30 Minuten ab --
# Kernel 21:25 "CIFS: sends on sock stuck for 15 seconds", danach cp
# "konnte nicht geschlossen werden: Die Ressource ist zur Zeit nicht
# verfuegbar". Ein einziger cp ueber 10 GB faengt nach so etwas wieder bei
# null an und scheitert genauso.
#
# Ablauf:
#   - Ziel ist <name>.img.part; erst wenn alles da ist und die Groesse
#     stimmt, wird umbenannt. Ein halbes Image traegt nie den Endnamen.
#   - Je Abschnitt (UEB_ABSCHNITT_MB) ein dd mit conv=notrunc,fsync. Ein
#     Abschnitt gilt erst als geschrieben, wenn dd fehlerfrei zurueckkommt;
#     nach einem Fehler wird er komplett neu geschrieben.
#   - Fehler beim Schreiben: Fehlversuch zaehlen (hoechstens UEB_VERSUCHE),
#     UEB_WARTEN_S warten, dann so lange PAUSIEREN, bis der Verbindungstest
#     klappt (Port 445, Share neu eingehaengt, Probedatei schreiben + lesen).
#     Erst dann der naechste Versuch, ab dem letzten bestaetigten Abschnitt.
#   - Die Pause zaehlt NICHT als Fehlversuch (wie beim Downloader), ist aber
#     nach oben begrenzt (UEB_PAUSE_MAX_S): ein Cron-Lauf darf nicht ewig
#     haengen, und die naechste Woche versucht es ohnehin wieder, weil der
#     Systemstand erst nach Erfolg fortgeschrieben wird.
#   - Ohne Loecher (alle Nullen werden geschrieben), aus demselben Grund wie
#     frueher --sparse=never: kein Aufblaehen beim close() ueber SMB.
UEB_ABSCHNITT_MB="${UEB_ABSCHNITT_MB:-256}"
UEB_VERSUCHE="${UEB_VERSUCHE:-3}"
UEB_WARTEN_S="${UEB_WARTEN_S:-60}"
UEB_PRUEF_S="${UEB_PRUEF_S:-30}"
UEB_PAUSE_MAX_S="${UEB_PAUSE_MAX_S:-7200}"
UEB_DD_TIMEOUT_S="${UEB_DD_TIMEOUT_S:-900}"

# Verbindungstest zum Share, nicht nur zum Host: Port 445, Share neu
# eingehaengt, Probedatei im Zielordner geschrieben UND gelesen.
ziel_verbindungstest() {
    local probe inhalt
    ziel_erreichbar >/dev/null 2>&1 || return 1
    if [ -n "$ZIEL_EINH" ]; then
        sudo umount "$ZIEL_EINH" 2>/dev/null || sudo umount -l "$ZIEL_EINH" 2>/dev/null
    fi
    ZIEL_WAS_MOUNTED=0
    ziel_einhaengen >/dev/null 2>&1 || return 1
    probe="${FULL_DIR}/.verbindungstest.$$"
    inhalt="probe-$(date +%s)"
    printf '%s' "$inhalt" | sudo tee "$probe" >/dev/null 2>&1 || return 1
    [ "$(sudo cat "$probe" 2>/dev/null)" = "$inhalt" ] || { sudo rm -f "$probe"; return 1; }
    sudo rm -f "$probe"
    return 0
}

# Pausiert, bis der Verbindungstest klappt. rc 1, wenn UEB_PAUSE_MAX_S
# ueberschritten ist.
warte_auf_ziel() {
    local seit=0
    until ziel_verbindungstest; do
        if [ "$seit" -ge "$UEB_PAUSE_MAX_S" ]; then
            log_err "Ziel seit ${seit}s nicht wieder erreichbar -- Pause beendet"
            return 1
        fi
        log_warn "Verbindungstest zum Ziel gescheitert -- Pause ${UEB_PRUEF_S}s (bisher ${seit}s)"
        sleep "$UEB_PRUEF_S"
        seit=$((seit + UEB_PRUEF_S))
    done
    log_ok "Verbindungstest zum Ziel bestanden (erreichbar, eingehaengt, Probedatei geschrieben/gelesen)"
    return 0
}

image_uebertragen() {
    local img="$1" stamp ziel part gesamt bs abschnitte i=0 fehl=0 fehler a b
    stamp="$(date '+%Y%m%d-%H%M%S')"
    ziel="${FULL_DIR}/${HOST_NAME}-${stamp}.img"
    part="${ziel}.part"
    bs=$((4 * 1024 * 1024))
    gesamt="$(sudo stat -c %s "$img")"
    abschnitte=$(( (gesamt + UEB_ABSCHNITT_MB * 1024 * 1024 - 1) / (UEB_ABSCHNITT_MB * 1024 * 1024) ))
    local je=$((UEB_ABSCHNITT_MB / 4))

    # Reste frueherer abgebrochener Laeufe: sie tragen einen anderen
    # Zeitstempel und waeren nie fortsetzbar.
    sudo bash -c "rm -f '${FULL_DIR}'/'${HOST_NAME}'-${STEMPEL_MUSTER}.img.part" 2>/dev/null

    log "        Uebertragung aufs Ziel ($((gesamt / 1024 / 1024 / 1024)) GB in ${abschnitte} Abschnitten a ${UEB_ABSCHNITT_MB} MB, ohne Loecher)"
    while [ "$i" -lt "$abschnitte" ]; do
        if fehler="$(sudo timeout "$UEB_DD_TIMEOUT_S" nice -n 19 ionice -c3 \
                dd if="$img" of="$part" bs="$bs" skip=$((i * je)) seek=$((i * je)) \
                count="$je" conv=notrunc,fsync iflag=fullblock status=none 2>&1)"; then
            i=$((i + 1))
            [ $((i % 8)) -eq 0 ] && log "          ${i}/${abschnitte} Abschnitte"
            continue
        fi
        fehl=$((fehl + 1))
        log_warn "Abschnitt $((i + 1))/${abschnitte} gescheitert (Versuch ${fehl}/${UEB_VERSUCHE}): ${fehler:-ohne Meldung}"
        if [ "$fehl" -ge "$UEB_VERSUCHE" ]; then
            log_err "Uebertragung nach ${UEB_VERSUCHE} Versuchen aufgegeben -- naechster Lauf versucht es erneut"
            sudo rm -f "$part" 2>/dev/null
            return 1
        fi
        log "        warte ${UEB_WARTEN_S}s, dann Verbindungstest"
        sleep "$UEB_WARTEN_S"
        if ! warte_auf_ziel; then
            sudo rm -f "$part" 2>/dev/null
            return 1
        fi
        log "        setze fort ab Abschnitt $((i + 1))/${abschnitte}"
    done

    sync
    a="$gesamt"
    b="$(sudo stat -c %s "$part" 2>/dev/null)"
    if [ "$a" != "$b" ]; then
        log_err "Groesse am Ziel weicht ab (${a} vs ${b:-nichts}) -- unvollstaendig"
        sudo rm -f "$part" 2>/dev/null
        return 1
    fi
    if ! sudo mv -f "$part" "$ziel"; then
        log_err "Umbenennen ${part##*/} -> ${ziel##*/} misslungen"
        return 1
    fi
    log_ok "am Ziel: $(basename "$ziel") ($(sudo du -h "$ziel" | cut -f1) belegt, ${fehl} Wiederholung(en))"

    # Erst NACH der geglueckten Uebertragung aufraeumen: der alte Stand ist
    # bis dahin der einzige, den es gibt.
    sudo bash -c "ls -1t '${FULL_DIR}'/'${HOST_NAME}'-${STEMPEL_MUSTER}.img 2>/dev/null | tail -n +$((FULL_KEEP + 1)) | xargs -r rm -f"
    log "        Historie full: $(sudo bash -c "ls -1 '${FULL_DIR}'/'${HOST_NAME}'-${STEMPEL_MUSTER}.img 2>/dev/null | wc -l") Stand(e), Grenze ${FULL_KEEP}"
    return 0
}

# ============================== Ablegen ====================================
# Aufruf durch andere Module (pishrink, DESIGN U16/U17):
#   --ablegen <datei> <unterordner>
# legt <datei> und <datei>.sha256 in ${BACKUP_ROOT}/<unterordner>/ ab. Ziel,
# Zugangsdaten und Einhaengen gibt es damit nur hier. Geschrieben wird ueber
# eine .part-Datei; umbenannt erst, wenn die sha256 am Ziel stimmt.
# rc 0 abgelegt, 1 Fehler, 2 Aufruf falsch, 3 Ziel taugt dafuer nicht.
if [ "${1:-}" = "--ablegen" ]; then
    QUELLE="${2:-}"; UNTER="${3:-}"
    if [ -z "$QUELLE" ] || ! [[ "$UNTER" =~ ^[a-z0-9_-]+$ ]]; then
        log_err "Aufruf: --ablegen <datei> <unterordner> (Unterordner nur a-z0-9_-)"; exit 2
    fi
    sudo test -s "$QUELLE" || { log_err "Ablegen: Datei fehlt oder ist leer: ${QUELLE}"; exit 1; }
    if [ "${ZIEL_ART:-smb}" != "smb" ]; then
        log "        Ablegen: Ziel ${ZIEL_ART} ist keine Freigabe -- nichts abgelegt"; exit 3
    fi
    pruefe_werkzeuge || { log_err "Ablegen: Vorpruefung scheitert"; exit 1; }
    NAME="$(basename -- "$QUELLE")"
    ZIEL="${BACKUP_ROOT}/${UNTER}"
    SHA="$(sudo sha256sum "$QUELLE" | cut -d' ' -f1)"
    [ -n "$SHA" ] || { log_err "Ablegen: sha256 nicht berechenbar"; exit 1; }
    if [ "$DRY_RUN" = "1" ]; then
        log "TROCKEN wuerde ablegen: ${QUELLE} -> ${ZIEL}/${NAME} (sha256 ${SHA:0:12})"; exit 0
    fi
    ziel_einhaengen || { log_err "Ablegen: Ziel nicht einhaengbar"; exit 1; }
    sudo mkdir -p "$ZIEL" || { log_err "Ablegen: ${ZIEL} nicht anlegbar"; exit 1; }
    sudo cp -f "$QUELLE" "${ZIEL}/.${NAME}.part" || { log_err "Ablegen: Kopieren gescheitert"; exit 1; }
    if [ "$(sudo sha256sum "${ZIEL}/.${NAME}.part" | cut -d' ' -f1)" != "$SHA" ]; then
        sudo rm -f "${ZIEL}/.${NAME}.part"; log_err "Ablegen: sha256 am Ziel stimmt nicht -- nichts ersetzt"; exit 1
    fi
    printf '%s  %s\n' "$SHA" "$NAME" | sudo tee "${ZIEL}/.${NAME}.sha256.part" >/dev/null \
        || { log_err "Ablegen: Pruefsummendatei nicht schreibbar"; exit 1; }
    sudo mv -f "${ZIEL}/.${NAME}.part" "${ZIEL}/${NAME}" \
        && sudo mv -f "${ZIEL}/.${NAME}.sha256.part" "${ZIEL}/${NAME}.sha256" \
        || { log_err "Ablegen: Umbenennen gescheitert"; exit 1; }
    log_ok "abgelegt: ${ZIEL}/${NAME} (sha256 ${SHA:0:12})"
    exit 0
fi

# ============================== Reparatur ==================================
# Aufruf durch uuo nach rc 10 (DESIGN U5). Prueft das Ziel so, wie die
# Uebertragung es braucht, und haengt den Share neu ein. Der Cleanup haengt
# ihn danach wieder aus -- ein Backup-Ziel bleibt nicht dauerhaft gemountet.
if [ "${1:-}" = "--reparieren" ]; then
    log "Reparatur: Ziel (${ZIEL_ART:-unbekannt}) pruefen"
    pruefe_werkzeuge || { log_err "Reparatur: Vorpruefung scheitert -- das ist kein Netzproblem, bitte Konfiguration pruefen"; exit 1; }
    if ziel_verbindungstest; then
        log_ok "Reparatur: Ziel erreichbar, eingehaengt, Probedatei geschrieben/gelesen"
        exit 0
    fi
    log_err "Reparatur: Ziel weiterhin nicht nutzbar"
    ziel_erreichbar || true
    exit 1
fi

# ============================== Hauptlauf ==================================
log "Sicherung: Datenstand immer, Vollimage nur bei Systemaenderung"

pruefe_werkzeuge || { log_err "Vorpruefung fehlgeschlagen -- kein Rollback-Anker"; exit 10; }

IMG="${WORK_DIR}/${IMG_NAME}"

if [ "$DRY_RUN" = "1" ]; then
    log "TROCKENLAUF -- es wird nichts eingehaengt, angelegt oder geschrieben"
    ziel_erreichbar || { log_err "Trockenlauf: Ziel nicht erreichbar"; exit 10; }
    STAND_NEU="$(vollimage_noetig)" && NOETIG=1 || NOETIG=0
    log "    Name:           ${HOST_NAME}  (${HOST_NAME}-data-<stempel>.tgz, ${HOST_NAME}-<stempel>.img)"
    log "    Datenstand:     ${DATA_DIR}  (immer, Historie ${DATA_KEEP})"
    log "    Vollimage:      ${FULL_DIR}  (Historie ${FULL_KEEP}) -- diesmal $([ "$NOETIG" = "1" ] && echo "FAELLIG" || echo "nicht noetig")"
    log "    Arbeits-Image:  ${IMG}  (lokal, ${IMG_SIZE_GB} GB, inkrementell)"
    log "    Quelle:         ${SRC_DISK}  root=$(df -h / | awk 'NR==2{print $3" belegt von "$2}')"
    log_ok "Trockenlauf ohne Beanstandung"
    exit 0
fi

ziel_einhaengen  || { log_err "Ohne Ziel kein Backup -- kein Rollback-Anker"; exit 10; }
db_snapshots || { log_err "Datenbank-Snapshots gescheitert -- kein Rollback-Anker"; exit 10; }

# ---- 1. Datenstand: laeuft immer ----
datenstand_sichern || { log_err "Datenstand fehlgeschlagen -- kein Rollback-Anker"; exit 10; }

# ---- 2. Braucht es ein Vollimage? ----
STAND_NEU="$(vollimage_noetig)" && NOETIG=1 || NOETIG=0
if [ "$NOETIG" != "1" ]; then
    log_ok "Vollimage uebersprungen -- am System hat sich nichts geaendert"
    log "        erzwingen mit: FORCE_FULL=1 bash ${BASH_SOURCE[0]}"
    exit 0
fi

# ---- 3. Vollimage ----
IMG_NEU=0
image_gueltig "$IMG" || IMG_NEU=1
# Ab hier steht der Datenstand: Scheitern heisst Teilsicherung (rc 11).
teil() { log_warn "Vollimage gescheitert ($1) -- Datenstand steht, Teilsicherung"; exit 11; }
image_anlegen "$IMG"               || teil "anlegen"
image_einhaengen "$IMG" "$IMG_NEU" || teil "einhaengen"
system_rsyncen                     || teil "rsync"
db_einspielen                      || teil "Datenbanken"
image_pruefen || { log_err "Image ist unplausibel -- es wird NICHT uebertragen"; teil "Pruefung"; }

sudo umount "$BOOT_MNT" 2>/dev/null && BOOT_MNT=""
sudo umount "$IMG_MNT"  2>/dev/null && IMG_MNT=""
sync
sudo losetup -d "$LOOPDEV" 2>/dev/null && LOOPDEV=""

image_uebertragen "$IMG" || teil "Uebertragung"

# Systemstand erst jetzt fortschreiben -- ein gescheiterter Lauf soll beim
# naechsten Mal wieder als faellig gelten.
echo "$STAND_NEU" | sudo tee "$STAND_DATEI" >/dev/null
log_ok "Systemstand fortgeschrieben (${STAND_NEU:0:8}...)"

log_ok "Sicherung abgeschlossen"
exit 0
