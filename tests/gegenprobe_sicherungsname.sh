#!/bin/bash
# gegenprobe_sicherungsname.sh -- belegt, dass test_sicherungsname.sh die
# Namen der Sicherungen (U17) wirklich prueft. Je Mutation EINE Stelle
# verfaelscht; der genannte Test muss rot werden, sonst gilt sie als unbelegt.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ORIG="${HIER}/../modules/10-update_fullbackup.sh"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-gsn.XXXXXX")" || exit 2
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
    if bash "$HIER/test_sicherungsname.sh" "$m" 2>&1 | grep -q "^ROT   $t"; then
        echo "belegt   $k -> $t rot"; belegt=$((belegt+1))
    else
        echo "UNBELEGT $k -- $t blieb gruen"; unbelegt=$((unbelegt+1))
    fi
}

mut n1 "N1 Name kommt aus hostname"     'HOST_NAME="${HOST_NAME:-$(hostname -s 2>/dev/null || hostname 2>/dev/null)}"'  'HOST_NAME="${HOST_NAME:-geraet}"'
mut n2 "N2 Arbeits-Image heisst"        'IMG_NAME="${IMG_NAME:-${HOST_NAME}.img}"'  'IMG_NAME="${IMG_NAME:-pihole.img}"'
mut n3 "N3 kein fester Geraetename"     'ziel="${FULL_DIR}/${HOST_NAME}-${stamp}.img"'  'ziel="${FULL_DIR}/pihole-${stamp}.img"'
mut n4 "N4 Name bereinigt"              "tr -c 'A-Za-z0-9._-' '_'"  "cat"
mut n7 "N7 Name leer"                   '[ -n "$HOST_NAME" ] || { log_err'  'true || { log_err'
mut h2 "H2 Datenstand: eigener Name"    'ziel="${DATA_DIR}/${HOST_NAME}-data-${stamp}.tgz"'  'ziel="${DATA_DIR}/pihole-data-${stamp}.tgz"'
mut h3 "H3 Datenstand von <name>-2"     "'\${DATA_DIR}'/'\${HOST_NAME}'-data-\${STEMPEL_MUSTER}.tgz 2>/dev/null | tail"  "'\${DATA_DIR}'/'\${HOST_NAME}'-*.tgz 2>/dev/null | tail"
mut h4 "H4 Handablage bleibt"           "'\${DATA_DIR}'/'\${HOST_NAME}'-data-\${STEMPEL_MUSTER}.tgz 2>/dev/null | tail"  "'\${DATA_DIR}'/'\${HOST_NAME}'-data-*.tgz 2>/dev/null | tail"
mut h5 "H5 Vollimage: eigener Name"     "'\${FULL_DIR}'/'\${HOST_NAME}'-\${STEMPEL_MUSTER}.img 2>/dev/null | tail -n +\$((FULL_KEEP + 1)) | xargs -r rm -f"  "'\${FULL_DIR}'/'\${HOST_NAME}'-\${STEMPEL_MUSTER}.img 2>/dev/null | tail -n +\$((FULL_KEEP + 1)) | true"
mut h6 "H6 Vollimage von <name>-2"      "rm -f '\${FULL_DIR}'/'\${HOST_NAME}'-\${STEMPEL_MUSTER}.img.part"  "rm -f '\${FULL_DIR}'/'\${HOST_NAME}'-*.img.part"
mut h7 "H7 eigener alter .part-Rest"    "rm -f '\${FULL_DIR}'/'\${HOST_NAME}'-\${STEMPEL_MUSTER}.img.part"  "rm -f '\${FULL_DIR}'/'\${HOST_NAME}'-x.img.part"

echo "--- $belegt belegt, $unbelegt unbelegt"
[ "$unbelegt" -eq 0 ]
