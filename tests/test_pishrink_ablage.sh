#!/bin/bash
# test_pishrink_ablage.sh -- pishrink fuers PC-Teil an einer Stelle (DESIGN U16, U17).
#
# Aufruf: bash tests/test_pishrink_ablage.sh [fullbackup] [pishrink-modul] [pc-skript]
#
# A  fullbackup --ablegen: legt Datei + .sha256 ab, nur bei ZIEL_ART smb
# P  pishrink-Modul ruft die Ablage ueber das Sicherungsmodul auf
# C  PC-Teil nimmt pishrink nur mit passender Pruefsumme, laedt nichts selbst
#
# Die Module laufen unveraendert. Ersetzt werden nur Systembefehle (sudo,
# mount, curl, ...) durch Attrappen im PATH. Das PC-Teil wird nicht als
# Ganzes gestartet (es braucht mount, losetup, ein Image); geprueft wird
# seine Funktion pishrink_bereitstellen, aus der Datei gelesen, nicht
# nachgebaut.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
abs() { printf '%s/%s' "$(cd -- "$(dirname -- "$1")" && pwd)" "$(basename -- "$1")"; }
FB="$(abs "${1:-${HIER}/../modules/10-update_fullbackup.sh}")"
PS="$(abs "${2:-${HIER}/../modules/25-update_pishrink.sh}")"
PC="$(abs "${3:-${HIER}/../pc/pihole-shrink.sh}")"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-pa.XXXXXX")" || exit 2
[ -n "$W" ] && [ -d "$W" ] || exit 2
trap 'rm -rf "$W"' EXIT

ok=0; rot=0
pruef() { if [ "$2" = "0" ]; then ok=$((ok+1)); echo "ok    $1"; else rot=$((rot+1)); echo "ROT   $1${3:+ -- $3}"; fi; }

# --- Attrappen -------------------------------------------------------------
mkdir -p "$W/bin" "$W/mod"
cat >"$W/bin/sudo" <<'X'
#!/bin/bash
exec "$@"
X
for t in mount umount mount.cifs losetup sfdisk mkfs.ext4 mkfs.vfat rsync sqlite3 timeout; do
    printf '#!/bin/bash\nexit 0\n' >"$W/bin/$t"
done
printf '#!/bin/bash\nexit 1\n' >"$W/bin/mountpoint"
# install: wie cp (Besitzer/Modus egal)
cat >"$W/bin/install" <<'X'
#!/bin/bash
while [ $# -gt 2 ]; do shift; done
cp -f "$1" "$2"
X
# curl: liefert $CURL_DATEI nach -o
cat >"$W/bin/curl" <<'X'
#!/bin/bash
while [ $# -gt 0 ]; do [ "$1" = "-o" ] && { cp "$CURL_DATEI" "$2"; exit $?; }; shift; done
exit 1
X
chmod 755 "$W/bin/"*

pishrink_datei() {  # pishrink_datei <pfad> <version>
    printf '#!/bin/bash\nversion="%s"\necho "pishrink %s"\n' "$2" "$2" >"$1"
}

cat >"$W/fb.conf" <<X
NAS_HOST=192.0.2.10
NAS_SHARE=testfreigabe
NAS_CRED=$W/nas.cred
NAS_MNT=$W/nas
BACKUP_ROOT=$W/nas/ziel
WORK_DIR=$W/work
X
echo "username=x" >"$W/nas.cred"
mkdir -p "$W/nas"

umg() {  # gemeinsame Umgebung fuer die Module
    env PATH="$W/bin:$PATH" FULLBACKUP_CONF="$W/fb.conf" LOG_FILE="$W/log" \
        UPDATEROUTINE_LOG_WIRED=1 BACKUP_DIR="$W/bak" DRY_RUN="${DRY:-0}" "$@"
}

# ============================ A: --ablegen ==================================
pishrink_datei "$W/quelle.sh" v1
umg bash "$FB" --ablegen "$W/quelle.sh" pishrink >>"$W/log" 2>&1; rc=$?
Z="$W/nas/ziel/pishrink"
pruef "A1 ablegen smb: rc 0" "$([ $rc = 0 ]; echo $?)" "rc=$rc"
pruef "A1 Datei liegt, Inhalt gleich" "$(cmp -s "$W/quelle.sh" "$Z/quelle.sh"; echo $?)"
pruef "A1 Pruefsumme passt zur Datei" "$(cd "$Z" && sha256sum -c quelle.sh.sha256 >/dev/null 2>&1; echo $?)"
pruef "A1 keine .part-Reste" "$([ -z "$(ls -A "$Z" | grep part)" ]; echo $?)"

echo "ZIEL_ART=usb" >>"$W/fb.conf"
rm -rf "$Z"
umg bash "$FB" --ablegen "$W/quelle.sh" pishrink >>"$W/log" 2>&1; rc=$?
pruef "A2 Ziel usb: rc 3, nichts abgelegt" "$([ $rc = 3 ] && [ ! -e "$Z" ]; echo $?)" "rc=$rc"
sed -i '/^ZIEL_ART=/d' "$W/fb.conf"

umg bash "$FB" --ablegen "$W/quelle.sh" '../weg' >>"$W/log" 2>&1; rc=$?
pruef "A3 Unterordner mit ../: rc 2" "$([ $rc = 2 ]; echo $?)" "rc=$rc"
umg bash "$FB" --ablegen "$W/fehlt.sh" pishrink >>"$W/log" 2>&1; rc=$?
pruef "A4 Quelle fehlt: rc 1" "$([ $rc = 1 ]; echo $?)" "rc=$rc"
: >"$W/log"
umg bash "$FB" --ablegen "$W/quelle.sh" pishrink >>"$W/log" 2>&1
pruef "A5 ablegen sichert nicht" "$(grep -q 'abgelegt:' "$W/log" && ! grep -q 'Datenstand' "$W/log"; echo $?)"
DRY=1 umg bash "$FB" --ablegen "$W/quelle.sh" trocken >/dev/null 2>&1; rc=$?
pruef "A6 Trockenlauf: rc 0, nichts geschrieben" "$([ $rc = 0 ] && [ ! -e "$W/nas/ziel/trocken" ]; echo $?)" "rc=$rc"

# ============================ P: pishrink-Modul =============================
cp "$PS" "$W/mod/25-update_pishrink.sh"
cp "$HIER/../modules/lib_common.sh" "$W/mod/"
sicherung() {  # sicherung <rc>: Attrappe eines Sicherungsmoduls, merkt Aufruf
    printf '#!/bin/bash\n# uuo-modul:   fb\n# uuo-rolle:   sicherung\necho "$*" >>"%s/abl"\nexit %s\n' "$W" "$1" \
        >"$W/mod/10-update_fb.sh"
}
pishrink_datei "$W/ps-inst.sh" v2
lauf_p() { : >"$W/abl"; umg PISHRINK="$W/ps-inst.sh" CURL_DATEI="$W/ps-neu.sh" bash "$W/mod/25-update_pishrink.sh" >>"$W/log" 2>&1; }

sicherung 0; pishrink_datei "$W/ps-neu.sh" v2; lauf_p; rc=$?
pruef "P1 aktuell: Ablage aufgerufen, rc 0" "$([ $rc = 0 ] && grep -q "^--ablegen $W/ps-inst.sh pishrink$" "$W/abl"; echo $?)" "rc=$rc"
sicherung 0; pishrink_datei "$W/ps-neu.sh" v3; lauf_p; rc=$?
pruef "P2 aktualisiert: neue Fassung abgelegt" "$([ $rc = 0 ] && grep -q 'v3' "$W/ps-inst.sh" && grep -q -- '--ablegen' "$W/abl"; echo $?)" "rc=$rc"
sicherung 3; lauf_p; rc=$?
pruef "P3 Ziel keine Freigabe (rc 3): rc 0" "$([ $rc = 0 ]; echo $?)" "rc=$rc"
sicherung 1; lauf_p; rc=$?
pruef "P4 Ablage scheitert: rc 1" "$([ $rc = 1 ]; echo $?)" "rc=$rc"
sicherung 0; cp "$W/mod/10-update_fb.sh" "$W/mod/11-update_fb2.sh"; lauf_p; rc=$?
pruef "P5 zwei Sicherungsmodule: rc 1, keine Ablage" "$([ $rc = 1 ] && [ ! -s "$W/abl" ]; echo $?)" "rc=$rc"
rm -f "$W/mod/11-update_fb2.sh"

# ============================ C: PC-Teil ====================================
pruef "C1 PC-Teil laedt nichts selbst (kein curl, kein unzip)" "$(! grep -Eq '^[^#]*\b(curl|wget|unzip)\b' "$PC"; echo $?)"
# Funktionen aus der Datei lesen, nicht nachbauen
{ grep -m1 '^version_von() {.*}$' "$PC"; sed -n '/^pishrink_bereitstellen()/,/^}/p' "$PC"; } >"$W/pcfn.sh"
pruef "C2 Auszug syntaktisch sauber" "$(bash -n "$W/pcfn.sh" 2>/dev/null; echo $?)"
pruef "C2 pishrink_bereitstellen gefunden" "$(grep -q '^pishrink_bereitstellen()' "$W/pcfn.sh"; echo $?)"
lauf_c() {
    ( log() { echo "$*"; }; log_ok() { echo "OK $*"; }; log_warn() { echo "WARNUNG $*"; }; log_err() { echo "FEHLER $*"; }
      DRY_RUN=0; PISHRINK="$W/pc/ziel/pishrink.sh"; PISHRINK_LOKAL="$W/pc/lokal/pishrink.sh"
      . "$W/pcfn.sh"; pishrink_bereitstellen ) >"$W/clog" 2>&1
}
mkdir -p "$W/pc/ziel"
pishrink_datei "$W/pc/ziel/pishrink.sh" v5
(cd "$W/pc/ziel" && sha256sum pishrink.sh >pishrink.sh.sha256)
lauf_c; rc=$?
pruef "C3 Pruefsumme passt: uebernommen" "$([ $rc = 0 ] && cmp -s "$W/pc/ziel/pishrink.sh" "$W/pc/lokal/pishrink.sh"; echo $?)" "rc=$rc"
pishrink_datei "$W/pc/ziel/pishrink.sh" v6
lauf_c; rc=$?
pruef "C4 Pruefsumme passt nicht: lokale Fassung bleibt, WARNUNG" "$([ $rc = 0 ] && grep -q 'v5' "$W/pc/lokal/pishrink.sh" && grep -q 'WARNUNG' "$W/clog"; echo $?)" "rc=$rc"
rm -f "$W/pc/lokal/pishrink.sh"
lauf_c; rc=$?
pruef "C5 Pruefsumme passt nicht, keine lokale: rc 1" "$([ $rc = 1 ] && [ ! -e "$W/pc/lokal/pishrink.sh" ]; echo $?)" "rc=$rc"
mkdir -p "$W/pc/lokal"; pishrink_datei "$W/pc/lokal/pishrink.sh" v5
rm -f "$W/pc/ziel/pishrink.sh.sha256"
lauf_c; rc=$?
pruef "C6 Pruefsumme fehlt: lokale Fassung bleibt, Grund gemeldet" "$([ $rc = 0 ] && grep -q 'v5' "$W/pc/lokal/pishrink.sh" && grep -q 'Pruefsumme fehlt' "$W/clog"; echo $?)" "rc=$rc"
rm -f "$W/pc/lokal/pishrink.sh"
lauf_c; rc=$?
pruef "C7 Pruefsumme fehlt, keine lokale: rc 1" "$([ $rc = 1 ]; echo $?)" "rc=$rc"

echo "---"
echo "$ok ok, $rot rot"
[ "$rot" -eq 0 ]
