#!/bin/bash
# test_sicherungsziel.sh -- Sicherungsziel smb / usb / lokal im echten
# Sicherungsmodul (DESIGN U17).
#
# Aufruf: bash tests/test_sicherungsziel.sh [pfad-zum-modul]
#
# Das Modul laeuft unveraendert. Ersetzt werden nur Systembefehle (sudo,
# mount, blkid, findmnt, ...) durch Attrappen im PATH. Geprueft wird ueber
# --reparieren (Ziel pruefen + einhaengen + Probedatei) und den Trockenlauf;
# beide gehen durch dieselben Funktionen wie der Hauptlauf.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MODUL="${1:-${HIER}/../modules/10-update_fullbackup.sh}"
MODUL="$(cd -- "$(dirname -- "$MODUL")" && pwd)/$(basename -- "$MODUL")"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-sz.XXXXXX")" || exit 2
[ -n "$W" ] && [ -d "$W" ] || exit 2
trap 'rm -rf "$W"' EXIT

ok=0; rot=0
pruef() { if [ "$2" = "0" ]; then ok=$((ok+1)); echo "ok    $1"; else rot=$((rot+1)); echo "ROT   $1${3:+ -- $3}"; fi; }

mkdir -p "$W/bin" "$W/mod"
cp "$MODUL" "$W/mod/10-update_fullbackup.sh"
cp "$HIER/../modules/lib_common.sh" "$W/mod/lib_common.sh"
printf '#!/bin/bash\nexec "$@"\n' >"$W/bin/sudo"
for t in umount mount.cifs losetup sfdisk mkfs.ext4 mkfs.vfat rsync sqlite3 timeout lsblk; do
    printf '#!/bin/bash\nexit 0\n' >"$W/bin/$t"
done
printf '#!/bin/bash\nexit 1\n' >"$W/bin/mountpoint"
# mount: merkt die Argumente
printf '#!/bin/bash\necho "$*" >>"%s/mount.args"\nexit 0\n' "$W" >"$W/bin/mount"
# blkid -U <uuid>: angeschlossen, wenn $BLKID_DA=1
printf '#!/bin/bash\n[ "${BLKID_DA:-0}" = 1 ]\n' >"$W/bin/blkid"
# findmnt: SOURCE --target / -> $SYS_QUELLE, sonst $ZIEL_QUELLE; FSTYPE -> $FSTYP
cat >"$W/bin/findmnt" <<'X'
#!/bin/bash
case " $* " in
    *" FSTYPE "*) echo "${FSTYP:-ext4}" ;;
    *" --target / "*|*" --target /") echo "${SYS_QUELLE:-/dev/mmcblk0p2}" ;;
    *) echo "${ZIEL_QUELLE:-/dev/sda1}" ;;
esac
X
chmod 755 "$W/bin/"*

konf() {  # konf <zeilen...>
    printf '%s\n' "WORK_DIR=$W/work" "STAND_DATEI=$W/work/.systemstand" "$@" >"$W/fb.conf"
}
lauf() {  # lauf [argumente] -> $RC, Protokoll $W/log
    : >"$W/log"; : >"$W/mount.args"
    PATH="$W/bin:$PATH" FULLBACKUP_CONF="$W/fb.conf" LOG_FILE="$W/log" \
    UPDATEROUTINE_LOG_WIRED=1 BACKUP_DIR="$W/bak" DRY_RUN="${DRY:-0}" \
    bash "$W/mod/10-update_fullbackup.sh" "$@" </dev/null >>"$W/log" 2>&1
    RC=$?
}
im_log() { grep -q -- "$1" "$W/log"; echo $?; }

# --- Ziel fehlt oder ist falsch ---------------------------------------------
konf
lauf --reparieren
pruef "Z1 kein ZIEL_ART, kein NAS: Reparatur rc 1, Grund benannt" "$([ $RC = 1 ] && [ "$(im_log 'ZIEL_ART nicht gesetzt')" = 0 ]; echo $?)" "rc=$RC"
DRY=1 lauf
pruef "Z1 ... Trockenlauf rc 10" "$([ $RC = 10 ]; echo $?)" "rc=$RC"
konf "ZIEL_ART=ftp"
DRY=1 lauf
pruef "Z2 ZIEL_ART unbekannt: rc 10" "$([ $RC = 10 ] && [ "$(im_log 'ZIEL_ART unbekannt')" = 0 ]; echo $?)" "rc=$RC"

# --- Konfiguration von vor U17 ----------------------------------------------
echo "username=x" >"$W/nas.cred"
konf "NAS_HOST=192.0.2.10" "NAS_SHARE=freigabe" "NAS_CRED=$W/nas.cred" "NAS_MNT=$W/nas"
lauf --reparieren
pruef "Z3 alte Konfig ohne ZIEL_ART gilt als smb: rc 0" "$([ $RC = 0 ] && [ "$(im_log 'gilt als smb')" = 0 ]; echo $?)" "rc=$RC"
pruef "Z3 ... eingehaengt per cifs" "$(grep -q '^-t cifs //192.0.2.10/freigabe' "$W/mount.args"; echo $?)"

# --- usb ----------------------------------------------------------------------
konf "ZIEL_ART=usb" "ZIEL_MNT=$W/usb"
DRY=1 lauf
pruef "Z4 usb ohne ZIEL_UUID: rc 10" "$([ $RC = 10 ] && [ "$(im_log 'ZIEL_UUID nicht gesetzt')" = 0 ]; echo $?)" "rc=$RC"
konf "ZIEL_ART=usb" "ZIEL_UUID=1234-ABCD" "ZIEL_MNT=$W/usb"
BLKID_DA=0 DRY=1 lauf
pruef "Z5 usb nicht angeschlossen: Trockenlauf rc 10" "$([ $RC = 10 ] && [ "$(im_log 'nicht angeschlossen')" = 0 ]; echo $?)" "rc=$RC"
BLKID_DA=0 lauf --reparieren
pruef "Z5 ... Reparatur rc 1, nichts eingehaengt" "$([ $RC = 1 ] && [ ! -s "$W/mount.args" ]; echo $?)" "rc=$RC"
BLKID_DA=1 lauf --reparieren
pruef "Z6 usb angeschlossen: Reparatur rc 0" "$([ $RC = 0 ]; echo $?)" "rc=$RC"
pruef "Z6 ... eingehaengt ueber die UUID" "$(grep -q "^UUID=1234-ABCD $W/usb" "$W/mount.args"; echo $?)"
pruef "Z6 ... keine cifs-Vorpruefung (kein NAS noetig)" "$(im_log 'NAS_HOST/NAS_SHARE' | grep -q 1; echo $?)"
# Hauptlauf: die Warnungen kommen aus ziel_einhaengen, und --reparieren
# verschluckt dessen Ausgabe (Verbindungstest in der Warteschleife).
BLKID_DA=1 FSTYP=vfat lauf
pruef "Z7 usb FAT32: WARNUNG 4 GB (Hauptlauf)" "$(im_log 'FAT32')" "rc=$RC"
BLKID_DA=1 lauf --ablegen "$W/fb.conf" pishrink
pruef "Z8 usb --ablegen: rc 3" "$([ $RC = 3 ]; echo $?)" "rc=$RC"

# --- lokal --------------------------------------------------------------------
konf "ZIEL_ART=lokal"
DRY=1 lauf
pruef "Z9 lokal ohne ZIEL_VERZ: rc 10" "$([ $RC = 10 ] && [ "$(im_log 'ZIEL_VERZ muss')" = 0 ]; echo $?)" "rc=$RC"
konf "ZIEL_ART=lokal" "ZIEL_VERZ=/"
DRY=1 lauf
pruef "Z9 lokal ZIEL_VERZ=/: rc 10" "$([ $RC = 10 ]; echo $?)" "rc=$RC"
mkdir -p "$W/lokal"
konf "ZIEL_ART=lokal" "ZIEL_VERZ=$W/lokal"
SYS_QUELLE=/dev/sda1 ZIEL_QUELLE=/dev/sdb1 lauf --reparieren
pruef "Z10 lokal anderer Datentraeger: rc 0, keine Warnung, nichts eingehaengt" \
    "$([ $RC = 0 ] && [ "$(im_log 'Systemdatentraeger')" = 1 ] && [ ! -s "$W/mount.args" ]; echo $?)" "rc=$RC"
pruef "Z10 ... Sicherung landet in ZIEL_VERZ" "$([ -d "$W/lokal/full" ] && [ -d "$W/lokal/Data" ]; echo $?)"
SYS_QUELLE=/dev/mmcblk0p2 ZIEL_QUELLE=/dev/mmcblk0p2 lauf
pruef "Z11 lokal auf dem Systemdatentraeger: WARNUNG (Hauptlauf)" "$(im_log 'liegt auf dem Systemdatentraeger')" "rc=$RC"
rm -rf "$W/lokal"
DRY=1 lauf
pruef "Z12 lokal Verzeichnis fehlt: rc 10" "$([ $RC = 10 ] && [ "$(im_log 'Zielverzeichnis fehlt')" = 0 ]; echo $?)" "rc=$RC"

# --- Quelltext: Ziel nie mitsichern -------------------------------------------
pruef "Z13 rsync schliesst BACKUP_ROOT aus" "$(grep -q -- '--exclude="${BACKUP_ROOT}"' "$MODUL"; echo $?)"
pruef "Z13 tar schliesst BACKUP_ROOT aus"   "$(grep -q -- '--exclude="${BACKUP_ROOT#/}"' "$MODUL"; echo $?)"

echo "---"
echo "$ok ok, $rot rot"
[ "$rot" -eq 0 ]
