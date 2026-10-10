#!/bin/bash
# uuo-aufraeumen.sh -- Platz schaffen, ohne einem Lauf etwas wegzunehmen
# (DESIGN U20). Aus pi-cleanup des Bestands, variablisiert und abgesichert.
# Aufruf ueber `uuo --aufraeumen [--trocken]` (nimmt die uuo-Sperre),
# einzeln: bash uuo-aufraeumen.sh [--trocken].
#
# Was es tut, steht in /etc/uuo/uuo.conf (alles mit Vorgabe):
#   UUO_AUFRAEUMEN_TEMP="/tmp /var/tmp"   Temp-Ordner, deren Inhalt geleert wird
#   UUO_AUFRAEUMEN_ALTER_MIN=60           nur Eintraege, die so lange unberuehrt sind
#   UUO_AUFRAEUMEN_JOURNAL="7d"           journalctl --vacuum-time; leer = aus
#   UUO_AUFRAEUMEN_APT=1                  apt clean/autoclean/autoremove
#   UUO_AUFRAEUMEN_LOGS=1                 rotierte Logs (*.gz, *.N, *.old) in /var/log
#   UUO_AUFRAEUMEN_CACHE="/root/.cache"   Cache-Ordner, deren Inhalt geleert wird
#   UUO_AUFRAEUMEN_HISTORY=0              Shell-Verlaeufe loeschen (opt-in)
#
# Was es NIE anfasst, egal wie alt:
#   - das Arbeitsverzeichnis von uuo (UUO_TMP)
#   - uuo-*, uuo.*, fullbackup-snap.*, solange ein uuo-Lauf die Sperre haelt
#     (ohne Lauf sind es Reste eines abgebrochenen Laufs und gehen mit)
#   - systemd-private-* (PrivateTmp laufender Dienste)
#   - alles, worin gerade ein Prozess eine Datei offen hat oder steht
#   - Sockets, Sperren (*.lock, *.pid), .X*-unix
set -uo pipefail

TROCKEN="${UUO_DRY_RUN:-0}"
[ "${1:-}" = --trocken ] && TROCKEN=1

UUO_TMP="${UUO_TMP:-/var/lib/uuo/tmp}"
UUO_LOCK="${UUO_LOCK:-/tmp/updateroutine.lock}"
TEMP="${UUO_AUFRAEUMEN_TEMP-/tmp /var/tmp}"
ALTER="${UUO_AUFRAEUMEN_ALTER_MIN:-60}"
JOURNAL="${UUO_AUFRAEUMEN_JOURNAL-7d}"
APT="${UUO_AUFRAEUMEN_APT:-1}"
LOGS="${UUO_AUFRAEUMEN_LOGS:-1}"
CACHE="${UUO_AUFRAEUMEN_CACHE-/root/.cache}"
HISTORY="${UUO_AUFRAEUMEN_HISTORY:-0}"
PROC="${UUO_AUFRAEUMEN_PROC:-/proc}"      # fuer Tests umlenkbar

SU=""; [ "$(id -u)" = 0 ] || SU="sudo"
sag() { echo "$(date '+%Y-%m-%d %H:%M:%S') - [AUFRAEUMEN] $*"; }
tu()  { if [ "$TROCKEN" = 1 ]; then sag "TROCKEN wuerde: $*"; else $SU "$@"; fi; }

# Laeuft gerade ein uuo-Lauf? Dann gehoeren dessen Dateien ihm. Ruft uuo uns
# selbst unter seiner Sperre auf, laeuft kein Update (uuo hat sie fuer uns).
LAUF=0
if [ "${UUO_AUFRAEUMEN_UNTER_SPERRE:-0}" != 1 ] && [ -e "$UUO_LOCK" ] && ! flock -n "$UUO_LOCK" true 2>/dev/null; then
    LAUF=1
fi

# Offene Pfade aller Prozesse, einmal erhoben: Dateideskriptoren und
# Arbeitsverzeichnisse. (fuser stapelweise ueber xargs taugt nicht: xargs
# meldet 123, sobald EIN Teilaufruf nichts findet -- der Ordner gaelte als frei.)
# Zusaetzlich Geraet:Inode jeder offenen Datei: der Pfad im Link ist nicht
# immer vollstaendig (gemessen unter PRoot: lange Pfade abgeschnitten), die
# Inode schon. Abgeglichen wird dann gegen die Dateien im Kandidaten.
OFFEN="$($SU sh -c "for l in ${PROC}/[0-9]*/fd/* ${PROC}/[0-9]*/cwd; do readlink \"\$l\" 2>/dev/null; done" 2>/dev/null | sort -u)"
OFFEN_INODE="$($SU sh -c "for l in ${PROC}/[0-9]*/fd/* ${PROC}/[0-9]*/cwd; do stat -L -c '%d:%i' \"\$l\" 2>/dev/null; done" 2>/dev/null | sort -u)"
offen_in() {  # offen_in <pfad> -> 0, wenn ein offener Pfad darin liegt oder er es ist
    local p="${1%/}" o
    # Keine Pipe in die Schleife: deren Exitcode waere der der Subshell, und
    # ohne Treffer endet sie ebenfalls mit 0 -- dann galte ALLES als offen.
    while IFS= read -r o; do
        case "$o" in "$p"|"$p"/*) return 0 ;; esac
    done <<<"$OFFEN"
    [ -n "$OFFEN_INODE" ] || return 1
    while IFS= read -r i; do
        [ -n "$i" ] && grep -qxF -- "$i" <<<"$OFFEN_INODE" && return 0
    done < <($SU find "$p" -xdev -exec stat -c '%d:%i' {} + 2>/dev/null)
    return 1
}

geschuetzt() {  # geschuetzt <pfad> -> 0 und Grund auf stdout, wenn er bleiben muss
    local p="$1" b="${1##*/}"
    case "${p%/}/" in "${UUO_TMP%/}"/*) echo "Arbeitsverzeichnis uuo"; return 0 ;; esac
    case "${UUO_TMP%/}/" in "${p%/}"/*) echo "enthaelt das Arbeitsverzeichnis uuo"; return 0 ;; esac
    [ "$p" = "$UUO_LOCK" ] && { echo "uuo-Sperre"; return 0; }
    case "$b" in
        systemd-private-*) echo "PrivateTmp eines Dienstes"; return 0 ;;
        .X*-unix|.ICE-unix|.font-unix|*.lock|*.pid) echo "Sperre/Socket"; return 0 ;;
        uuo-*|uuo.*|fullbackup-snap.*) [ "$LAUF" = 1 ] && { echo "gehoert dem laufenden uuo-Lauf"; return 0; } ;;
    esac
    [ -S "$p" ] && { echo "Socket"; return 0; }
    offen_in "$p" && { echo "in Benutzung (offene Datei oder Arbeitsverzeichnis)"; return 0; }
    # Alter: der juengste Eintrag zaehlt, nicht nur der Ordner selbst
    [ -n "$($SU find "$p" -xdev -mmin "-${ALTER}" -print 2>/dev/null | head -n1)" ] \
        && { echo "juenger als ${ALTER} min"; return 0; }
    return 1
}

frei_vorher="$(df -Pk / 2>/dev/null | awk 'NR==2 {print $4}')"
sag "Start$([ "$TROCKEN" = 1 ] && echo ' (Trockenlauf)'): Temp '${TEMP}' aelter ${ALTER} min, Journal '${JOURNAL:-aus}', apt ${APT}, Logs ${LOGS}, Cache '${CACHE:-aus}', Verlauf ${HISTORY}, uuo-Lauf aktiv ${LAUF}"

weg=0; blieb=0
for d in $TEMP; do
    [ -d "$d" ] || { sag "Temp-Ordner fehlt: $d"; continue; }
    while IFS= read -r -d '' e; do
        if grund="$(geschuetzt "$e")"; then
            blieb=$((blieb + 1)); sag "bleibt: $e ($grund)"
        else
            tu rm -rf -- "$e" && weg=$((weg + 1))
        fi
    done < <($SU find "$d" -mindepth 1 -maxdepth 1 -print0 2>/dev/null)
done
sag "Temp: ${weg} entfernt, ${blieb} geschuetzt"

if [ -n "$JOURNAL" ] && command -v journalctl >/dev/null 2>&1; then
    tu journalctl --vacuum-time="$JOURNAL" >/dev/null 2>&1; sag "Journal: aelter als ${JOURNAL} entfernt"
fi
if [ "$LOGS" = 1 ] && [ -d /var/log ]; then
    n=0
    while IFS= read -r -d '' f; do tu rm -f -- "$f" && n=$((n + 1)); done \
        < <($SU find /var/log -type f \( -name '*.gz' -o -name '*.[0-9]' -o -name '*.old' \) -print0 2>/dev/null)
    sag "Logs: ${n} rotierte Dateien entfernt"
fi
if [ "$APT" = 1 ] && command -v apt-get >/dev/null 2>&1; then
    if offen_in /var/lib/dpkg/lock-frontend || offen_in /var/lib/dpkg/lock; then
        sag "apt: Paketverwaltung laeuft gerade -- uebersprungen"
    else
        tu env DEBIAN_FRONTEND=noninteractive apt-get clean >/dev/null 2>&1
        tu env DEBIAN_FRONTEND=noninteractive apt-get autoclean >/dev/null 2>&1
        tu env DEBIAN_FRONTEND=noninteractive apt-get autoremove --purge -y >/dev/null 2>&1
        sag "apt: clean, autoclean, autoremove"
    fi
fi
for c in $CACHE; do
    [ -d "$c" ] || continue
    tu find "$c" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} + 2>/dev/null; sag "Cache geleert: $c"
done
if [ "$HISTORY" = 1 ]; then
    for hf in /root/.bash_history /home/*/.bash_history; do
        $SU test -f "$hf" && tu rm -f -- "$hf" && sag "Verlauf geloescht: $hf"
    done
fi
[ "$TROCKEN" = 1 ] || sync
frei_nachher="$(df -Pk / 2>/dev/null | awk 'NR==2 {print $4}')"
if [ -n "$frei_vorher" ] && [ -n "$frei_nachher" ]; then
    sag "Fertig: $(( (frei_nachher - frei_vorher) / 1024 )) MB frei geworden, jetzt $(( frei_nachher / 1024 )) MB frei auf /"
else
    sag "Fertig"
fi
exit 0
