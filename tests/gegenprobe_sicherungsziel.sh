#!/bin/bash
# gegenprobe_sicherungsziel.sh -- belegt, dass test_sicherungsziel.sh das
# Sicherungsziel (U17) wirklich prueft. Je Mutation EINE Stelle verfaelscht;
# der genannte Test muss rot werden, sonst gilt sie als unbelegt.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ORIG="${HIER}/../modules/10-update_fullbackup.sh"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-gsz.XXXXXX")" || exit 2
[ -n "$W" ] && [ -d "$W" ] || exit 2
trap 'rm -rf "$W"' EXIT

belegt=0; unbelegt=0
mut() {
    local k="$1" t="$2" m="$W/modul-$1.sh"
    python3 - "$ORIG" "$m" "$3" "$4" <<'X'
import sys
s = open(sys.argv[1]).read()
open(sys.argv[2], "w").write(s.replace(sys.argv[3], sys.argv[4], 1))
X
    if cmp -s "$ORIG" "$m"; then echo "UNBELEGT $k -- Mutation griff nicht"; unbelegt=$((unbelegt+1)); return; fi
    if bash "$HIER/test_sicherungsziel.sh" "$m" 2>&1 | grep -q "^ROT   $t"; then
        echo "belegt   $k -> $t rot"; belegt=$((belegt+1))
    else
        echo "UNBELEGT $k -- $t blieb gruen"; unbelegt=$((unbelegt+1))
    fi
}

mut z1  "Z1 kein ZIEL_ART"       '"") log_err "ZIEL_ART nicht gesetzt'        '"x") log_err "ZIEL_ART nicht gesetzt'
mut z2  "Z2 ZIEL_ART unbekannt"  '*)  log_err "ZIEL_ART unbekannt: ${ZIEL_ART} (smb, usb oder lokal)"; fehlt=1 ;;'  '*) ;;'
mut z3  "Z3 alte Konfig"         'if [ -z "${ZIEL_ART:-}" ] && [ -n "$NAS_HOST" ]; then ZIEL_ART=smb; ZIEL_ART_ALT=1; fi'  ':'
mut z4  "Z4 usb ohne ZIEL_UUID"  '[ -n "$ZIEL_UUID" ] || { log_err'           'true || { log_err'
mut z5  "Z5 usb nicht angeschlossen"  'if sudo blkid -U "$ZIEL_UUID" >/dev/null 2>&1; then'  'if true; then'
mut z6  "Z6 ... eingehaengt ueber die UUID"  'sudo mount UUID="$ZIEL_UUID" "$ZIEL_EINH"'  'sudo mount /dev/sda1 "$ZIEL_EINH"'
mut z6b "Z6 ... keine cifs"      '        usb|lokal) ;;'  '        usb|lokal) [ -n "$NAS_HOST" ] || log_err "NAS_HOST/NAS_SHARE nicht gesetzt" ;;'
mut z7  "Z7 usb FAT32"           '= "vfat" ]; then'                          '= "ntfs" ]; then'
mut z9  "Z9 lokal ZIEL_VERZ=/"   '                /?*) ;;'                    '                /*) ;;'
mut z10 "Z10 ... Sicherung landet"  'BACKUP_ROOT="${BACKUP_ROOT:-${ZIEL_VERZ}}"'  'BACKUP_ROOT="${BACKUP_ROOT:-${ZIEL_VERZ}/x}"; DATA_DIR="${DATA_DIR:-/var/tmp/uuo-gsz-falsch}"'
mut z10b "Z10 lokal anderer"     '    if [ "$ZIEL_ART" = "lokal" ]; then
        sudo mkdir -p "$DATA_DIR" "$FULL_DIR"'  '    if false; then
        sudo mkdir -p "$DATA_DIR" "$FULL_DIR"'
mut z11 "Z11 lokal auf dem"      'elif [ "$a" = "$b" ]; then'                'elif false; then'
mut z12 "Z12 lokal Verzeichnis fehlt"  'if sudo test -d "$ZIEL_VERZ"; then'  'if true; then'
mut z13 "Z13 rsync"              '--exclude="${BACKUP_ROOT}" --info=stats2'  '--info=stats2'
mut z13b "Z13 tar"               '            --exclude="${BACKUP_ROOT#/}" \'  '            \'

echo "--- $belegt belegt, $unbelegt unbelegt"
[ "$unbelegt" = 0 ]
