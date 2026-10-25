#!/bin/bash
# test_install_ziel.sh -- Sicherungsziel im Installer (DESIGN U17).
#
# Aufruf: bash tests/test_install_ziel.sh [pfad-zu-install.sh]
#
# Der Installer laeuft unveraendert unter --wurzel. Die Pruefung des Ziels
# macht das echte Sicherungsmodul (--reparieren); ersetzt werden nur die
# Systembefehle (mount, blkid, findmnt, ...) durch Attrappen im PATH.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd -- "$HIER/.." && pwd)"
PRUEFLING="${1:-$REPO/install.sh}"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-iz.XXXXXX")" || exit 2
[ -n "$W" ] && [ -d "$W" ] || exit 2
trap 'rm -rf "$W"' EXIT

# Pruefling neben die echten Module legen (install.sh nimmt REPO aus seinem Ort)
mkdir -p "$W/repo" && (cd "$REPO" && tar cf - --exclude=./.git .) | (cd "$W/repo" && tar xf -) || exit 2
[ -s "$W/repo/modules/10-update_fullbackup.sh" ] || exit 2
cp "$PRUEFLING" "$W/repo/install.sh"

ok=0; rot=0
pruef() { if [ "$2" = "0" ]; then ok=$((ok+1)); echo "ok    $1"; else rot=$((rot+1)); echo "ROT   $1${3:+ -- $3}"; fi; }

mkdir -p "$W/bin"
printf '#!/bin/bash\nexec "$@"\n' >"$W/bin/sudo"
for t in umount mount.cifs losetup sfdisk mkfs.ext4 mkfs.vfat rsync sqlite3 lsblk; do printf '#!/bin/bash\nexit 0\n' >"$W/bin/$t"; done
printf '#!/bin/bash\nexit 1\n' >"$W/bin/mountpoint"
printf '#!/bin/bash\necho "$*" >>"%s/mount.args"\nexit 0\n' "$W" >"$W/bin/mount"
printf '#!/bin/bash\n[ "${BLKID_DA:-0}" = 1 ]\n' >"$W/bin/blkid"
printf '#!/bin/bash\ncase " $* " in *" FSTYPE "*) echo ext4 ;; *" --target / "*) echo /dev/sda1 ;; *) echo /dev/sdb1 ;; esac\n' >"$W/bin/findmnt"
# Port 445: erreichbar, wenn $PORT_DA=1
printf '#!/bin/bash\n[ "${PORT_DA:-1}" = 1 ]\n' >"$W/bin/timeout"
chmod 755 "$W/bin/"*

# Einhaengestelle im Wegwerf-Ordner, nie das echte /mnt: Als Nicht-root
# (GitHub-CI) ist /mnt/uuo-ziel nicht anlegbar, als root bliebe es liegen.
export UUO_ZIEL_MNT="$W/mnt/uuo-ziel"
N=0
inst() {  # inst <args...> -> $RC, $D (Wurzel), Ausgabe $D.out
    N=$((N+1)); D="$W/w$N"; mkdir -p "$D/etc/cron.d" "$D/etc/profile.d"
    PATH="$W/bin:$PATH" UUO_LOG_FILE="$D/log/uuo.log" UUO_LOCK="$D/lock" UUO_BENUTZER="$(id -un)" \
        bash "$W/repo/install.sh" --wurzel "$D" --home /opt/uuo "$@" >"$D.out" 2>&1 </dev/null
    RC=$?
}
nochmal() {  # nochmal <args...>: zweiter Lauf auf derselben Wurzel
    PATH="$W/bin:$PATH" UUO_LOG_FILE="$D/log/uuo.log" UUO_LOCK="$D/lock" UUO_BENUTZER="$(id -un)" \
        bash "$W/repo/install.sh" --wurzel "$D" --home /opt/uuo "$@" >"$D.out" 2>&1 </dev/null
    RC=$?
}
FB() { printf '%s' "$D/etc/backup/fullbackup.conf"; }
out() { grep -q -- "$1" "$D.out"; echo $?; }

# --- ohne Angabe: kein geratenes Ziel ----------------------------------------
inst
pruef "J1 ohne Ziel: rc 0, keine Konfig, laute Warnung" "$([ $RC = 0 ] && [ ! -e "$(FB)" ] && [ "$(out 'Kein Sicherungsziel gewaehlt')" = 0 ]; echo $?)" "rc=$RC"
inst --ziel ftp
pruef "J2 --ziel unbekannt: rc 2" "$([ $RC = 2 ]; echo $?)" "rc=$RC"

# --- lokal --------------------------------------------------------------------
mkdir -p "$W/platte"
UUO_ZIEL_VERZ="$W/platte" inst --ziel lokal
pruef "J3 lokal: rc 0, Konfig angelegt" "$([ $RC = 0 ] && grep -q '^ZIEL_ART="lokal"' "$(FB)"; echo $?)" "rc=$RC"
pruef "J3 ... Modus 0640" "$([ "$(stat -c %a "$(FB)")" = 640 ]; echo $?)"
pruef "J3 ... Ziel vorher geprueft (Probedatei)" "$(out 'Probedatei geschrieben/gelesen')"
vor="$(sha256sum "$(FB)")"
UUO_ZIEL_VERZ="$W/anders" nochmal --ziel lokal
pruef "J4 zweiter Lauf ohne --ziel-neu: Konfig unveraendert" "$([ $RC = 0 ] && [ "$(sha256sum "$(FB)")" = "$vor" ]; echo $?)" "rc=$RC"
mkdir -p "$W/platte2"
UUO_ZIEL_VERZ="$W/platte2" nochmal --ziel-neu --ziel lokal
pruef "J5 --ziel-neu: neue Konfig, alte gesichert" "$([ $RC = 0 ] && grep -q "platte2" "$(FB)" && ls "$(FB)".vor-* >/dev/null 2>&1; echo $?)" "rc=$RC"
UUO_ZIEL_VERZ="$W/gibtsnicht" inst --ziel lokal
pruef "J6 lokal Verzeichnis fehlt: rc 1, nichts geschrieben" "$([ $RC = 1 ] && [ ! -e "$(FB)" ] && [ "$(out 'nicht nutzbar')" = 0 ]; echo $?)" "rc=$RC"
inst --ziel lokal
pruef "J7 lokal ohne UUO_ZIEL_VERZ: rc 1, Name genannt" "$([ $RC = 1 ] && [ ! -e "$(FB)" ] && [ "$(out 'UUO_ZIEL_VERZ noetig')" = 0 ]; echo $?)" "rc=$RC"
UUO_ZIEL_VERZ="$W/platte" UUO_ZIEL_ORDNER="../weg" inst --ziel lokal
pruef "J8 Ordner mit ../: rc 1" "$([ $RC = 1 ] && [ ! -e "$(FB)" ]; echo $?)" "rc=$RC"
mkdir -p "$W/platte9"
UUO_ZIEL_VERZ="$W/platte9" inst --ziel lokal --dry-run
pruef "J9 Trockenlauf: nichts geschrieben, Ziel nicht angefasst" \
    "$([ $RC = 0 ] && [ ! -e "$(FB)" ] && [ "$(out 'WUERDE anlegen')" = 0 ] && [ -z "$(ls -A "$W/platte9")" ]; echo $?)" "rc=$RC"

# --- usb ----------------------------------------------------------------------
UUO_ZIEL_UUID=1234-ABCD BLKID_DA=1 inst --ziel usb
pruef "J10 usb angeschlossen: rc 0, UUID in der Konfig" "$([ $RC = 0 ] && grep -q '^ZIEL_UUID="1234-ABCD"' "$(FB)"; echo $?)" "rc=$RC"
pruef "J10 ... PC-Teil-Hinweis" "$(out 'PC-Teil')"
pruef "J10 ... Einhaengestelle aus UUO_ZIEL_MNT, nicht fest /mnt" "$(grep -qx "ZIEL_MNT=\"$UUO_ZIEL_MNT\"" "$(FB)"; echo $?)"
UUO_ZIEL_UUID=1234-ABCD BLKID_DA=0 inst --ziel usb
pruef "J11 usb nicht angeschlossen: rc 1, nichts geschrieben" "$([ $RC = 1 ] && [ ! -e "$(FB)" ]; echo $?)" "rc=$RC"

# --- smb ----------------------------------------------------------------------
echo "username=x" >"$W/cred"; chmod 600 "$W/cred"
UUO_ZIEL_HOST=192.0.2.10 UUO_ZIEL_FREIGABE=frei UUO_ZIEL_CRED="$W/cred" inst --ziel smb
pruef "J12 smb erreichbar: rc 0, Werte in der Konfig" "$([ $RC = 0 ] && grep -q '^NAS_HOST="192.0.2.10"' "$(FB)" && grep -q '^NAS_SHARE="frei"' "$(FB)"; echo $?)" "rc=$RC"
UUO_ZIEL_HOST=192.0.2.10 UUO_ZIEL_FREIGABE=frei UUO_ZIEL_CRED="$W/cred" PORT_DA=0 inst --ziel smb
pruef "J13 smb nicht erreichbar: rc 1, nichts geschrieben" "$([ $RC = 1 ] && [ ! -e "$(FB)" ]; echo $?)" "rc=$RC"
UUO_ZIEL_HOST=192.0.2.10 inst --ziel smb
pruef "J14 smb unvollstaendig: rc 1, Namen genannt" "$([ $RC = 1 ] && [ "$(out 'UUO_ZIEL_FREIGABE')" = 0 ]; echo $?)" "rc=$RC"

# --- Abfrage am Terminal (stdin mit --ziel-fragen) ----------------------------
N=$((N+1)); D="$W/w$N"; mkdir -p "$D/etc/cron.d" "$D/etc/profile.d"
printf 'smb\n192.0.2.10\nfrei\nnasbenutzer\nGeheim-123\n' | PATH="$W/bin:$PATH" UUO_LOG_FILE="$D/log/uuo.log" UUO_LOCK="$D/lock" \
    UUO_BENUTZER="$(id -un)" bash "$W/repo/install.sh" --wurzel "$D" --home /opt/uuo --ziel-fragen >"$D.out" 2>&1; RC=$?
C="$D/etc/backup/nas.cred"
pruef "J15 Abfrage smb: rc 0, Konfig und Zugangsdatei" "$([ $RC = 0 ] && [ -f "$(FB)" ] && [ -f "$C" ]; echo $?)" "rc=$RC"
pruef "J15 ... Zugangsdatei 0600 mit Benutzer und Passwort" "$([ "$(stat -c %a "$C")" = 600 ] && grep -qx 'username=nasbenutzer' "$C" && grep -qx 'password=Geheim-123' "$C"; echo $?)"
pruef "J16 Passwort nicht in Konfig, Ausgabe, Protokoll" \
    "$(! grep -rq 'Geheim-123' "$(FB)" "$D.out" "$D/var/lib/uuo/logs" 2>/dev/null; echo $?)"

echo "---"
echo "$ok ok, $rot rot"
[ "$rot" -eq 0 ]
