#!/bin/bash
# test_sicherungsname.sh -- Namen der Sicherungen vom Geraet (DESIGN U17).
#
# Aufruf: bash tests/test_sicherungsname.sh [pfad-zum-modul]
#
# N  Trockenlauf des echten Moduls: Name aus hostname, IMG_NAME daraus,
#    IMG_NAME aus der Konfiguration bleibt, leerer Name bricht ab (rc 10)
# H  Historie: datenstand_sichern und image_uebertragen, aus der Datei
#    gelesen (nicht nachgebaut), raeumen nur <name>-<stempel>, nicht die
#    Sicherungen eines Geraets <name>-2 und keine Handablage

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MODUL="${1:-${HIER}/../modules/10-update_fullbackup.sh}"
MODUL="$(cd -- "$(dirname -- "$MODUL")" && pwd)/$(basename -- "$MODUL")"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-sn.XXXXXX")" || exit 2
[ -n "$W" ] && [ -d "$W" ] || exit 2
trap 'rm -rf "$W"' EXIT

ok=0; rot=0
pruef() { if [ "$2" = "0" ]; then ok=$((ok+1)); echo "ok    $1"; else rot=$((rot+1)); echo "ROT   $1${3:+ -- $3}"; fi; }

mkdir -p "$W/bin" "$W/mod"
cp "$MODUL" "$W/mod/10-update_fullbackup.sh"
cp "$HIER/../modules/lib_common.sh" "$W/mod/lib_common.sh"
printf '#!/bin/bash\nexec "$@"\n' >"$W/bin/sudo"
for t in mount umount mount.cifs losetup sfdisk mkfs.ext4 mkfs.vfat rsync sqlite3 lsblk blkid; do
    printf '#!/bin/bash\nexit 0\n' >"$W/bin/$t"
done
# timeout <s> <befehl...>: fuehrt den Befehl aus (image_uebertragen braucht dd)
printf '#!/bin/bash\nshift\nexec "$@"\n' >"$W/bin/timeout"
printf '#!/bin/bash\nexit 1\n' >"$W/bin/mountpoint"
printf '#!/bin/bash\nprintf "%%s" "${HOSTNAME_ATTRAPPE-testgeraet}"\n' >"$W/bin/hostname"
printf '#!/bin/bash\necho /dev/sdz1\n' >"$W/bin/findmnt"
# tar: czf <ziel> legt das Ziel an, tzf liest; gepackt wird hier nichts
# (geprueft werden Name und Historie, nicht tar; BusyBox-tar kennt nur ein -C)
printf '#!/bin/bash\n[ "$1" = czf ] && : >"$2"\nexit 0\n' >"$W/bin/tar"
chmod 755 "$W/bin/"*
mkdir -p "$W/ziel"

konf() { printf '%s\n' "ZIEL_ART=lokal" "ZIEL_VERZ=$W/ziel" "WORK_DIR=$W/work" "STAND_DATEI=$W/work/.systemstand" "$@" >"$W/fb.conf"; }
lauf() {
    : >"$W/log"
    PATH="$W/bin:$PATH" FULLBACKUP_CONF="$W/fb.conf" LOG_FILE="$W/log" \
    UPDATEROUTINE_LOG_WIRED=1 BACKUP_DIR="$W/bak" DRY_RUN=1 \
    bash "$W/mod/10-update_fullbackup.sh" </dev/null >>"$W/log" 2>&1
    RC=$?
}
im_log() { grep -qF -- "$1" "$W/log"; echo $?; }

# ============================ N: Name im Trockenlauf =========================
konf; lauf
pruef "N1 Trockenlauf rc 0" "$([ $RC = 0 ]; echo $?)" "rc=$RC"
pruef "N1 Name kommt aus hostname" "$(im_log 'Name:           testgeraet')"
pruef "N2 Arbeits-Image heisst <name>.img" "$(im_log "Arbeits-Image:  $W/work/testgeraet.img")"
pruef "N3 kein fester Geraetename im Modul" "$(! grep -Eq 'pihole(-data)?-[$*]|pihole\.img' "$MODUL"; echo $?)"

HOSTNAME_ATTRAPPE='mein host/1' lauf
pruef "N4 Name bereinigt (Leerzeichen, Schraegstrich)" "$(im_log 'Name:           mein_host_1')"

konf 'IMG_NAME="alt.img"'; lauf
pruef "N5 IMG_NAME aus der Konfiguration bleibt" "$(im_log "Arbeits-Image:  $W/work/alt.img")"

konf 'HOST_NAME="festname"'; lauf
pruef "N6 HOST_NAME aus der Konfiguration geht vor" "$(im_log 'Name:           festname')"

konf; HOSTNAME_ATTRAPPE='' lauf
pruef "N7 Name leer: rc 10, benannt" "$([ $RC = 10 ] && [ "$(im_log 'Geraetename nicht feststellbar')" = 0 ]; echo $?)" "rc=$RC"

# ============================ H: Historie ===================================
# Funktionen und Namensregeln aus der Datei, sonst nichts.
{
    echo 'log() { echo "$*" >&2; }; log_ok() { log "OK $*"; }; log_warn() { log "WARN $*"; }; log_err() { log "FEHLER $*"; }'
    sed -n '/^HOST_NAME="\${HOST_NAME:-/,/^STEMPEL_MUSTER=/p' "$MODUL"
    sed -n '/^datenstand_sichern() {/,/^}/p' "$MODUL"
    sed -n '/^image_uebertragen() {/,/^}/p' "$MODUL"
} >"$W/fn.sh"
pruef "H0 Funktionen gefunden" "$(grep -q '^datenstand_sichern() {' "$W/fn.sh" && grep -q '^image_uebertragen() {' "$W/fn.sh" && grep -q '^STEMPEL_MUSTER=' "$W/fn.sh"; echo $?)"

D="$W/h/Data"; F="$W/h/full"; mkdir -p "$D" "$F" "$W/h/quelle" "$W/h/snap"
echo daten >"$W/h/quelle/a"
alt() { : >"$1"; touch -t "$2" "$1"; }
for i in 1 2 3; do alt "$D/testgeraet-data-2026010${i}-000000.tgz" "2026010${i}0000"; done
for i in 1 2; do alt "$D/testgeraet-2-data-2026010${i}-000000.tgz" "20260101${i}000"; done
alt "$D/testgeraet-data-hand.tgz" 202601010000
for i in 1 2; do alt "$F/testgeraet-2026010${i}-000000.img" "20260101${i}000"; done
alt "$F/testgeraet-2-20260101-000000.img" 202601010000
alt "$F/testgeraet-2-20260101-000000.img.part" 202601010000
alt "$F/testgeraet-20260101-000000.img.part" 202601010000
dd if=/dev/zero of="$W/h/arbeit.img" bs=1024 count=64 status=none

( PATH="$W/bin:$PATH"; HOSTNAME_ATTRAPPE=testgeraet; export HOSTNAME_ATTRAPPE
  . "$W/fn.sh"
  DATA_DIR="$D"; FULL_DIR="$F"; DATA_KEEP=2; FULL_KEEP=1; BACKUP_ROOT="$W/h/ziel"
  SNAP_DIR="$W/h/snap"; DATA_PFADE=("$W/h/quelle")
  UEB_ABSCHNITT_MB=4; UEB_DD_TIMEOUT_S=30; UEB_VERSUCHE=1; UEB_WARTEN_S=0
  datenstand_sichern && image_uebertragen "$W/h/arbeit.img" ) >"$W/hlog" 2>&1
rc=$?
pruef "H1 beide Funktionen rc 0" "$([ $rc = 0 ]; echo $?)" "rc=$rc $(tail -3 "$W/hlog" | tr '\n' ' ')"
neu_d="$(ls "$D" | grep -c '^testgeraet-data-[0-9]\{8\}-[0-9]\{6\}\.tgz$')"
heute="$(ls "$D" | grep -c "^testgeraet-data-$(date +%Y%m%d)-[0-9]\{6\}\.tgz$")"
pruef "H2 Datenstand: eigener Name, Historie auf 2 gekuerzt" "$([ "$neu_d" = 2 ] && [ "$heute" = 1 ] && [ -e "$D/testgeraet-data-20260103-000000.tgz" ]; echo $?)" "$(ls "$D" | tr '\n' ' ')"
pruef "H3 Datenstand von <name>-2 bleibt" "$([ "$(ls "$D" | grep -c '^testgeraet-2-data-')" = 2 ]; echo $?)" "$(ls "$D" | tr '\n' ' ')"
pruef "H4 Handablage bleibt" "$([ -e "$D/testgeraet-data-hand.tgz" ]; echo $?)"
neu_f="$(ls "$F" | grep -c '^testgeraet-[0-9]\{8\}-[0-9]\{6\}\.img$')"
pruef "H5 Vollimage: eigener Name, Historie auf 1" "$([ "$neu_f" = 1 ] && [ ! -e "$F/testgeraet-20260102-000000.img" ]; echo $?)" "$(ls "$F" | tr '\n' ' ')"
pruef "H6 Vollimage von <name>-2 bleibt, samt .part" "$([ -e "$F/testgeraet-2-20260101-000000.img" ] && [ -e "$F/testgeraet-2-20260101-000000.img.part" ]; echo $?)" "$(ls "$F" | tr '\n' ' ')"
pruef "H7 eigener alter .part-Rest weg" "$([ ! -e "$F/testgeraet-20260101-000000.img.part" ]; echo $?)"

echo "---"
echo "$ok ok, $rot rot"
[ "$rot" -eq 0 ]
