#!/bin/bash
# gegenprobe_reihenfolge.sh -- belegt, dass test_reihenfolge.sh die
# Reihenfolge nach Stempel wirklich prueft. Je Mutation EINE Stelle in
# lib_common.sh oder der Modulvorlage verfaelscht; der genannte Test muss rot
# werden. Greift die Mutation nicht, gilt sie als unbelegt.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
LIB="${HIER}/../modules/lib_common.sh"
VORLAGE="${HIER}/../templates/modul.sh.template"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-grf.XXXXXX")" || exit 2
[ -n "$W" ] && [ -d "$W" ] || exit 2
trap 'rm -rf "$W"' EXIT

belegt=0; unbelegt=0
mut() {  # mut <kennung> <lib|vorlage> <erwarteter roter Test> <alt> <neu>
    local k="$1" wo="$2" t="$3" orig l="$LIB" v="$VORLAGE"
    if [ "$wo" = lib ]; then orig="$LIB"; l="$W/lib-$k.sh"; m="$l"; else orig="$VORLAGE"; v="$W/vorlage-$k"; m="$v"; fi
    python3 - "$orig" "$m" "$4" "$5" <<'X'
import sys
s = open(sys.argv[1]).read()
open(sys.argv[2], "w").write(s.replace(sys.argv[3], sys.argv[4], 1))
X
    if cmp -s "$orig" "$m"; then echo "UNBELEGT $k -- Mutation griff nicht"; unbelegt=$((unbelegt+1)); return; fi
    if bash "$HIER/test_reihenfolge.sh" "$l" "$v" 2>&1 | grep -q "^ROT   $t"; then
        echo "belegt   $k -> $t rot"; belegt=$((belegt+1))
    else
        echo "UNBELEGT $k -- $t blieb gruen"; unbelegt=$((unbelegt+1))
    fi
}

mut r1 lib     "R1 backup_file"   'behalte "$BACKUP_KEEP" "'"'"'${BACKUP_DIR}/${name}.'"'"'*"'  'sudo bash -c "ls -1t '"'"'${BACKUP_DIR}/${name}.'"'"'* 2>/dev/null | tail -n +$((BACKUP_KEEP + 1)) | xargs -r rm -f"'
mut r2 lib     "R2 backup_file"   'tail -n +$((keep + 1)) \'  'tail -n +$((keep + 2)) \'
mut r3 lib     "R3 backup_tree"   'behalte "$keep" "'"'"'${BACKUP_DIR}/${name}.'"'"'*.tgz"'  'sudo bash -c "ls -1t '"'"'${BACKUP_DIR}/${name}.'"'"'*.tgz 2>/dev/null | tail -n +$((keep + 1)) | xargs -r rm -f"'
mut r4 lib     "R4 nach_stempel"  'printf '"'"'%s\t%s\n'"'"' "${s:-00000000-000000}" "$f"'  'printf '"'"'%s\t%s\n'"'"' "${s:-99999999-999999}" "$f"'
mut r4b lib    "R4 nach_stempel"  'sort -s -r -t'  'sort -s -t'
mut r5 vorlage "R5 --staende: nach" "2>/dev/null\" 2>/dev/null | nach_stempel
}"  "2>/dev/null\" 2>/dev/null
}"
mut r6 vorlage "R6 --rollback ohne" '        BAK="$(staende | head -n1)"'  '        BAK="$(staende | tail -n1)"'
mut r7 vorlage "R7 --staende (Paar)" '2>/dev/null" 2>/dev/null | nach_stempel | while'  '2>/dev/null" 2>/dev/null | while'

echo "---"
echo "$belegt belegt, $unbelegt unbelegt"
[ "$unbelegt" -eq 0 ]
