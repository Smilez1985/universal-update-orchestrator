#!/bin/bash
# test_fullbackup_rc.sh -- Exitcodes des echten Sicherungsmoduls (DESIGN §4).
#
# Aufruf: bash tests/test_fullbackup_rc.sh [pfad-zum-modul]
#
# Das Modul wird unveraendert ausgefuehrt. Ersetzt werden nur die Befehle,
# die das System anfassen (sudo, mount, timeout, ...), durch Attrappen in
# einem eigenen PATH. Jede Attrappe scheitert, wenn ihr Name in $SCHEITERN
# steht. So laesst sich jede Stufe gezielt brechen.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MODUL="${1:-${HIER}/../modules/10-update_fullbackup.sh}"
MODUL="$(cd -- "$(dirname -- "$MODUL")" && pwd)/$(basename -- "$MODUL")"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/fb-test.XXXXXX")" || exit 2
[ -n "$W" ] && [ -d "$W" ] || exit 2
trap 'rm -rf "$W"' EXIT

mkdir -p "$W/bin" "$W/mod"
cp "$MODUL" "$W/mod/10-update_fullbackup.sh"
cp "$HIER/../modules/lib_common.sh" "$W/mod/lib_common.sh"

# sudo: fuehrt den Befehl ohne Rechte aus (Attrappen liegen im PATH vorn)
cat >"$W/bin/sudo" <<'X'
#!/bin/bash
case " $SCHEITERN " in *" sudo-$1 "*) exit 1;; esac
exec "$@"
X
# Attrappen: rc 1, wenn ihr Name in $SCHEITERN steht, sonst 0
for t in mount umount mountpoint mount.cifs losetup sfdisk mkfs.ext4 mkfs.vfat \
         rsync sqlite3 timeout truncate dd blkid fsck.ext4 e2fsck; do
    cat >"$W/bin/$t" <<X
#!/bin/bash
case " \$SCHEITERN " in *" $t "*) exit 1;; esac
exit 0
X
done
# mountpoint: "nicht eingehaengt" ist der Normalfall vor dem Lauf
cat >"$W/bin/mountpoint" <<'X'
#!/bin/bash
exit 1
X
# timeout: der Port-Test des Moduls (bash -c "... /dev/tcp/...")
cat >"$W/bin/timeout" <<'X'
#!/bin/bash
case " $SCHEITERN " in *" port445 "*) exit 1;; esac
exit 0
X
chmod 755 "$W/bin/"*

# Konfiguration: alle Pfade in den Testordner
cat >"$W/fb.conf" <<X
NAS_HOST=192.0.2.10
NAS_SHARE=testfreigabe
NAS_CRED=$W/nas.cred
NAS_MNT=$W/nas
BACKUP_ROOT=$W/nas/ziel
WORK_DIR=$W/work
STAND_DATEI=$W/work/.systemstand
X
echo "username=x" >"$W/nas.cred"

ok=0; rot=0
pruef() { if [ "$2" = "0" ]; then ok=$((ok+1)); echo "ok    $1"; else rot=$((rot+1)); echo "ROT   $1${3:+ -- $3}"; fi; }

# lauf <SCHEITERN> [argumente] -> $RC, Protokoll in $W/log
lauf() {
    local s="$1"; shift
    : >"$W/log"
    SCHEITERN="$s" PATH="$W/bin:$PATH" FULLBACKUP_CONF="$W/fb.conf" \
    LOG_FILE="$W/log" UPDATEROUTINE_LOG_WIRED=1 DRY_RUN="${DRY:-0}" \
    bash "$W/mod/10-update_fullbackup.sh" "$@" </dev/null >>"$W/log" 2>&1
    RC=$?
}

# F1 Zugangsdatei fehlt -> Vorpruefung -> kein Anker
mv "$W/nas.cred" "$W/nas.cred.weg"
lauf ""
[ "$RC" = "10" ]; pruef "F1 Vorpruefung scheitert -> rc 10" $? "rc=$RC"
mv "$W/nas.cred.weg" "$W/nas.cred"

# F2 NAS laesst sich nicht einhaengen -> rc 10
lauf "mount"
[ "$RC" = "10" ]; pruef "F2 NAS nicht einhaengbar -> rc 10" $? "rc=$RC"

# F3 Trockenlauf, Ziel nicht erreichbar -> rc 10
DRY=1 lauf "port445"
[ "$RC" = "10" ]; pruef "F3 Trockenlauf ohne Ziel -> rc 10" $? "rc=$RC"

# F4 Trockenlauf mit Ziel -> rc 0
DRY=1 lauf ""
[ "$RC" = "0" ]; pruef "F4 Trockenlauf mit Ziel -> rc 0" $? "rc=$RC"

# F5 --reparieren: Ziel weg -> rc 1, Ziel da -> rc 0
lauf "port445" --reparieren
[ "$RC" = "1" ]; pruef "F5 --reparieren ohne Ziel -> rc 1" $? "rc=$RC"
grep -q 'Reparatur: Ziel weiterhin nicht nutzbar' "$W/log"; pruef "F5 Reparatur im Protokoll" $?
lauf "" --reparieren
[ "$RC" = "0" ]; pruef "F6 --reparieren mit Ziel -> rc 0" $? "rc=$RC"
# Die Reparatur darf nicht in den Hauptlauf fallen
! grep -q 'Datenstand' "$W/log"; pruef "F6 --reparieren sichert nicht" $?

# F7 rc 11: Nach dem Datenstand gibt es kein "exit 10" und kein "exit 1"
# mehr; jeder Schritt des Vollimages endet ueber teil() mit rc 11.
# (Am Quelltext geprueft: den ganzen Weg bis zum Vollimage per Attrappe zu
# tragen, waere ein Nachbau des Systems, kein Test.)
nach="$(sed -n '/^datenstand_sichern ||/,$p' "$MODUL" | sed 1d)"
! printf '%s\n' "$nach" | grep -Eq 'exit (1|10)\b'; pruef "F7 nach dem Datenstand kein rc 1/10" $?
printf '%s\n' "$nach" | grep -q 'teil() {.*exit 11' ; pruef "F7 teil() endet mit rc 11" $?
for s in image_anlegen image_einhaengen system_rsyncen db_einspielen image_uebertragen; do
    printf '%s\n' "$nach" | grep -Eq "^${s} .*\|\| teil " || { pruef "F7 ${s} endet ueber teil()" 1; continue; }
    pruef "F7 ${s} endet ueber teil()" 0
done

echo "---"
echo "$ok ok, $rot rot"
[ "$rot" -eq 0 ]
