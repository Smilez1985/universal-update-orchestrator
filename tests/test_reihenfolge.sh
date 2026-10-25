#!/bin/bash
# test_reihenfolge.sh -- Reihenfolge der Sicherungen nach dem Stempel im
# Namen, nicht nach dem Dateidatum (U14).
#
# Aufruf:  bash tests/test_reihenfolge.sh [lib_common.sh] [modul.sh.template]
# Mit Argumenten laesst sich eine andere Fassung pruefen (Gegenprobe).
#
# Hintergrund (gemessen auf dem Host-Geraet, 16.10.): backup_file kopiert mit
# cp -a, die Sicherung traegt das Datum des gesicherten Programms. Pakete wie
# headscale stempeln 1980; caddy-Sicherungen liegen durcheinander. Nach
# ls -t stand eine heute angelegte Sicherung hinten: das Aufraeumen loeschte
# sie, und --rollback ohne Stand nahm einen alten Stand.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
LIB="${1:-${HIER}/../modules/lib_common.sh}"
VORLAGE="${2:-${HIER}/../templates/modul.sh.template}"
[ -r "$LIB" ] && [ -r "$VORLAGE" ] || { echo "Pruefling fehlt" >&2; exit 2; }
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-rf.XXXXXX")" || exit 2
[ -n "$W" ] && [ -d "$W" ] || exit 2
trap 'rm -rf "$W"' EXIT

ok=0; rot=0
pruef() { if [ "$2" = "0" ]; then ok=$((ok+1)); echo "ok    $1"; else rot=$((rot+1)); echo "ROT   $1${3:+ -- $3}"; fi; }

B="$W/bin"; mkdir -p "$B"
printf '#!/bin/sh\n[ "$1" = "-u" ] && shift 2\nexec "$@"\n' >"$B/sudo"
printf '#!/bin/sh\ncase "$1" in is-active) exit 0 ;; esac\nexit 0\n' >"$B/systemctl"
printf '#!/bin/sh\nexit 0\n' >"$B/sleep"
chmod +x "$B"/*
export PATH="$B:$PATH"

# Datum ABSICHTLICH gegen den Stempel: der neueste Stempel ist die aelteste Datei.
leg() {  # leg <datei> <datum>
    printf '%s\n' "${1##*/}" >"$1"; touch -d "$2" "$1"
}

# --- R1/R2 Aufraeumen in backup_file (BACKUP_KEEP) ---------------------------
D="$W/r1"; mkdir -p "$D/bak"
printf '#!/bin/sh\necho prog 2\n' >"$D/prog"; touch -d "1980-01-01 01:00" "$D/prog"
leg "$D/bak/prog.20260925-212823" "2026-10-05 00:00"
leg "$D/bak/prog.20261002-213852" "2026-10-04 00:00"
leg "$D/bak/prog.20261003-142010" "2026-10-03 00:00"
neu="$( LOG_FILE="$W/log" BACKUP_DIR="$D/bak" BACKUP_KEEP=2 DRY_RUN=0 UPDATEROUTINE_LOG_WIRED=1 \
        BACKUP_STAMP=20261016-210500 bash -c "source '$LIB'; backup_file '$D/prog' prog" 2>>"$W/log" )"
[ -f "$D/bak/prog.20261016-210500" ] && [ "$neu" = "$D/bak/prog.20261016-210500" ]
pruef "R1 backup_file: frische Sicherung bleibt, auch mit Datum 1980" $? "da: $(ls "$D/bak" | tr '\n' ' ')"
[ "$(ls "$D/bak" | tr '\n' ' ')" = "prog.20261003-142010 prog.20261016-210500 " ]
pruef "R2 backup_file: es bleiben die zwei juengsten Stempel" $? "da: $(ls "$D/bak" | tr '\n' ' ')"

# --- R3 Aufraeumen in backup_tree (TREE_BACKUP_KEEP) -------------------------
D="$W/r3"; mkdir -p "$D/bak" "$D/quelle"; echo x >"$D/quelle/a"
for s in 20260901-000000 20260915-000000; do tar czf "$D/bak/baum.$s.tgz" -C "$D" quelle; done
touch -d "2026-10-10" "$D/bak/baum.20260901-000000.tgz"; touch -d "2026-09-02" "$D/bak/baum.20260915-000000.tgz"
( LOG_FILE="$W/log" BACKUP_DIR="$D/bak" TREE_BACKUP_KEEP=2 DRY_RUN=0 UPDATEROUTINE_LOG_WIRED=1 \
  BACKUP_STAMP=20261016-210500 bash -c "source '$LIB'; backup_tree baum '$D/quelle'" >/dev/null 2>>"$W/log" )
touch -d "2026-01-01" "$D/bak/baum.20261016-210500.tgz" 2>/dev/null
[ "$(ls "$D/bak" | tr '\n' ' ')" = "baum.20260915-000000.tgz baum.20261016-210500.tgz " ]
pruef "R3 backup_tree: der aelteste Stempel geht, nicht die frische Sicherung" $? "da: $(ls "$D/bak" | tr '\n' ' ')"

# --- R4 nach_stempel: Stempel entscheidet, Pfade ohne Stempel ans Ende -------
out="$(printf '%s\n' /x/a.20260101-000000 /x/handablage /x/a-vor-rollback.20261010-101010 /x/a.20260505-050505 \
       | LOG_FILE="$W/log" UPDATEROUTINE_LOG_WIRED=1 bash -c "source '$LIB'; nach_stempel" 2>>"$W/log" | tr '\n' ' ')"
[ "$out" = "/x/a-vor-rollback.20261010-101010 /x/a.20260505-050505 /x/a.20260101-000000 /x/handablage " ]
pruef "R4 nach_stempel: neuester Stempel zuerst, ohne Stempel zuletzt" $? "out='$out'"

# --- Modul aus der Vorlage: --staende und --rollback ohne Stand ---------------
modul() {  # modul <fall> <quelle_art>
    F="$W/$1"; mkdir -p "$F/modules" "$F/conf" "$F/bak" "$F/ziel"
    cp "$LIB" "$F/modules/lib_common.sh"
    sed -e 's/^# uuo-modul:   <name>/# uuo-modul:   probe/' -e 's/^# uuo-projekt: <projekt>/# uuo-projekt: test/' \
        "$VORLAGE" >"$F/modules/70-update_probe.sh"
    Z="$F/ziel/probe"; printf '#!/bin/sh\necho "probe 9.9.9"\n' >"$Z"; chmod +x "$Z"
}
befehl() {
    ( cd "$F" && env UUO_MODUL_KONF_DIR="$F/conf" UUO_TMP="$F" LOG_FILE="$F/log" BACKUP_DIR="$F/bak" \
        UPDATEROUTINE_LOG_WIRED=1 DRY_RUN=0 bash "$F/modules/70-update_probe.sh" "$@" ) 2>>"$F/log"
}

modul r5
printf 'QUELLE_ART="github-release"\nZIEL="%s"\nGH_REPO="x/probe"\nASSET_MUSTER="p"\nDIENST=""\n' "$Z" >"$F/conf/probe.conf"
for s in 20260912-024248:2026-10-09 20261003-142048:2026-09-12 20261009-221054:2026-01-26; do
    printf '#!/bin/sh\necho "probe %s"\n' "${s%%:*}" >"$F/bak/probe.${s%%:*}"; chmod +x "$F/bak/probe.${s%%:*}"
    touch -d "${s#*:}" "$F/bak/probe.${s%%:*}"
done
out="$(befehl --staende | cut -d' ' -f1 | tr '\n' ' ')"
[ "$out" = "20261009-221054 20261003-142048 20260912-024248 " ]
pruef "R5 --staende: nach Stempel, neuester zuerst" $? "out='$out'"
befehl --rollback >/dev/null
grep -q 'probe 20261009-221054' "$Z"
pruef "R6 --rollback ohne Stand nimmt den juengsten Stempel" $? "ziel: $(cat "$Z" | tail -n1)"

modul r7
cat >"$F/conf/probe.conf" <<EOF
QUELLE_ART="eigener-updater"
UPDATE_BEFEHL="true"
SICHERUNG_PFADE=("$F/ziel")
ZIEL="$Z"
PROGRAMM_NAME="probe-prog"
DIENST=""
EOF
for s in 20260922-030635:2026-10-10 20260922-034659:2026-07-26; do
    tar czf "$F/bak/probe-konfig.${s%%:*}.tgz" -C / "${F#/}/ziel" 2>/dev/null; touch -d "${s#*:}" "$F/bak/probe-konfig.${s%%:*}.tgz"
    printf 'p\n' >"$F/bak/probe-prog.${s%%:*}"
done
out="$(befehl --staende | cut -d' ' -f1 | tr '\n' ' ')"
[ "$out" = "20260922-034659 20260922-030635 " ]
pruef "R7 --staende (Paar): nach Stempel, neuester zuerst" $? "out='$out'"

echo "--- $ok ok, $rot rot"
[ "$rot" = 0 ]
