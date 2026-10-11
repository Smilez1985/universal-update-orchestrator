#!/bin/bash
# test_install.sh -- install.sh gegen eine Scheinwurzel (--wurzel).
#
# Aufruf:  bash tests/test_install.sh [pfad-zu-install.sh]
# Mit Argument laesst sich eine verfaelschte Fassung pruefen (Gegenprobe).
# Der Bestand wird nachgebaut wie auf dem Geraet: update_orchestrator.sh mit
# Modulliste, modules/update_<name>.sh ohne Kopf, Cron-Eintrag. Das
# Sicherungsmodul ist eine Attrappe, die ihren Aufruf in eine Spur schreibt.
# Geprueft werden Dateien und Inhalte, nicht nur Exitcodes.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd -- "$HIER/.." && pwd)"
PRUEFLING="${1:-$REPO/install.sh}"

TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-inst-test.XXXXXX")" || { echo "mktemp gescheitert" >&2; exit 2; }
[ -n "$W" ] && [ -d "$W" ] || { echo "mktemp lieferte keinen Ordner" >&2; exit 2; }
trap '[ -n "${BEHALTEN:-}" ] || rm -rf "$W"' EXIT

# Der Pruefling muss neben dem Repo liegen (er liest uuo, modules, templates
# relativ zu sich). Fuer eine fremde Fassung wird das Repo daneben kopiert.
if [ "$PRUEFLING" != "$REPO/install.sh" ]; then
    mkdir -p "$W/repo" && cp -a "$REPO/uuo" "$REPO/VERSION" "$REPO/modules" "$REPO/templates" "$W/repo/" \
        && cp "$PRUEFLING" "$W/repo/install.sh" || exit 2
    PRUEFLING="$W/repo/install.sh"
fi

ok=0; rot=0
pruef() {  # pruef <name> <0|1>
    if [ "$2" = "0" ]; then ok=$((ok+1)); echo "ok    $1"
    else rot=$((rot+1)); echo "ROT   $1"; fi
}
wahr() { "$@" >/dev/null 2>&1; echo $?; }

bestand() {  # bestand <wurzel> [fullbackup-rc]
    local r="$1" frc="${2:-0}" m="$1/home/dietpi/scripts"
    mkdir -p "$m/modules" "$r/etc/cron.d" "$r/etc/bashrc.d" "$r/etc/logrotate.d" "$r/etc/backup"
    printf '#!/bin/bash\n# update_orchestrator.sh -- Bestand\nMODULES="${MODULES:-fullbackup system pihole briefkasten}"\necho alt\n' >"$m/update_orchestrator.sh"
    printf '#!/bin/bash\necho "fullbackup DRY_RUN=${DRY_RUN:-}" >>"%s/spur"\nexit %s\n' "$r" "$frc" >"$m/modules/update_fullbackup.sh"
    for n in system pihole briefkasten; do printf '#!/bin/bash\n# Bestand %s\necho %s\n' "$n" "$n" >"$m/modules/update_${n}.sh"; done
    printf '#!/bin/bash\necho nie\n' >"$m/modules/update_alt.sh"
    cp "$REPO/modules/lib_common.sh" "$m/modules/"
    echo 'x' >"$m/modules/pihole-rollback.tpl"
    printf '0 21 * * 5 dietpi /usr/bin/flock -n /tmp/updateroutine.lock /bin/bash /home/dietpi/scripts/update_orchestrator.sh\n' >"$r/etc/cron.d/dietpi-updateroutine"
    : >"$r/etc/backup/fullbackup.conf"
}
inst() {  # inst <wurzel> <args...>
    local r="$1"; shift
    UUO_LOG_FILE="$r/log/uuo.log" UUO_LOCK="$r/lock" UUO_BENUTZER="$(id -un)" \
        bash "$PRUEFLING" --wurzel "$r" "$@" >"$r.out" 2>&1
}
baum() { (cd "$1" && find . \( -type f -o -type l \) ! -path './var/lib/uuo/logs/*' ! -name spur -exec sha256sum {} + | LC_ALL=C sort); }

# --- I1: Trockenlauf aendert nichts, prueft aber die Sicherung -------------
A="$W/a"; bestand "$A"; vor="$(baum "$A")"
inst "$A" --dry-run; rc=$?
pruef "I1 Trockenlauf rc 0"                     "$([ $rc = 0 ]; echo $?)"
pruef "I1 Trockenlauf aendert nichts"           "$([ "$(baum "$A")" = "$vor" ]; echo $?)"
pruef "I1 Sicherung im Trockenlauf mit DRY_RUN=1" "$(wahr grep -qx 'fullbackup DRY_RUN=1' "$A/spur")"

# --- I2: Uebernahme des Bestands (U12) -------------------------------------
inst "$A"; rc=$?; M="$A/home/dietpi/scripts/modules"
pruef "I2 Uebernahme rc 0"                      "$([ $rc = 0 ]; echo $?)"
pruef "I2 Sicherung scharf vor der Uebernahme"  "$(wahr grep -qx 'fullbackup DRY_RUN=0' "$A/spur")"
b="$(ls -d "$A"/var/lib/uuo/vor-uuo-* 2>/dev/null | head -n1)"
pruef "I2 Bestand gesichert (Orchestrator, Cron, alle Module)" "$([ -n "$b" ] && grep -q '^echo alt' "$b/update_orchestrator.sh" \
      && [ -f "$b/cron.dietpi-updateroutine" ] && [ "$(ls "$b/modules" | wc -l)" = 7 ]; echo $?)"
pruef "I2 umbenannt nach U2"                    "$([ -x "$M/20-update_system.sh" ] && [ -x "$M/30-update_pihole.sh" ] && [ -x "$M/90-update_briefkasten.sh" ] \
      && [ ! -e "$M/update_system.sh" ] && [ ! -e "$M/update_pihole.sh" ]; echo $?)"
pruef "I2 Kopf ergaenzt, Inhalt unveraendert"   "$({ head -n1 "$M/30-update_pihole.sh"; tail -n +5 "$M/30-update_pihole.sh"; } | cmp -s - "$b/modules/update_pihole.sh" \
      && grep -qx '# uuo-projekt: lokal' "$M/30-update_pihole.sh"; echo $?)"
pruef "I2 briefkasten gehoert woa-l"            "$(wahr grep -qx '# uuo-projekt: woa-l' "$M/90-update_briefkasten.sh")"
pruef "I2 fullbackup/system durch Repo-Fassung ersetzt" "$(cmp -s "$M/10-update_fullbackup.sh" "$REPO/modules/10-update_fullbackup.sh" \
      && cmp -s "$M/20-update_system.sh" "$REPO/modules/20-update_system.sh"; echo $?)"
pruef "I2 pishrink nicht dazu (stand nicht im Bestand)" "$([ ! -e "$M/25-update_pishrink.sh" ]; echo $?)"
pruef "I2 Modul ausserhalb der Liste bleibt alt" "$([ -f "$M/update_alt.sh" ] && ! ls "$M" | grep -qE '^[0-9]{2}-update_alt'; echo $?)"
pruef "I2 alter Cron weg, neuer ohne flock"     "$([ ! -e "$A/etc/cron.d/dietpi-updateroutine" ] && grep -q "/bin/bash /home/dietpi/scripts/uuo" "$A/etc/cron.d/uuo" \
      && ! grep -v '^#' "$A/etc/cron.d/uuo" | grep -q flock; echo $?)"
pruef "I2 Weiterleiter statt Bestand"           "$(wahr grep -q '^# uuo-weiterleiter' "$A/home/dietpi/scripts/update_orchestrator.sh")"
pruef "I2 Konfig, Anmeldung, logrotate"         "$([ -f "$A/etc/uuo/uuo.conf" ] && grep -qF '${UUO_STATE:-/var/lib/uuo}/meldung' "$A/etc/bashrc.d/uuo-meldung.sh" \
      && grep -q 'rotate 12' "$A/etc/logrotate.d/uuo" && ! grep -rq '@UUO_' "$A/etc"; echo $?)"
pruef "I2 VERSION im System"                    "$([ "$(bash "$A/home/dietpi/scripts/uuo" --version)" = "uuo $(head -n1 "$REPO/VERSION")" ]; echo $?)"
pruef "I2 Protokoll geschrieben"                "$(wahr grep -q 'Schritt 5: genau die Module' "$A"/var/lib/uuo/logs/install-*.log)"
pruef "I2 Manifest nennt Cron und Konfig"       "$(grep -qx 'cron /etc/cron.d/uuo' "$A/var/lib/uuo/manifest" && grep -qx 'konf /etc/uuo/uuo.conf' "$A/var/lib/uuo/manifest"; echo $?)"

# --- I3: zweiter Lauf aendert nichts ----------------------------------------
vor="$(baum "$A")"; inst "$A"; rc=$?
pruef "I3 zweiter Lauf rc 0, nichts geaendert"  "$([ $rc = 0 ] && [ "$(baum "$A")" = "$vor" ] && grep -q '0 Datei(en) geschrieben' "$A.out"; echo $?)"

# --- I4: Konfig des Nutzers bleibt, neueres Modul bleibt --------------------
echo '# eigene Zeile' >>"$A/etc/uuo/uuo.conf"
sed -i 's/^# uuo-fassung: .*/# uuo-fassung: 9.9.9/' "$M/20-update_system.sh"
inst "$A"
pruef "I4 vorhandene Konfig unveraendert"       "$(wahr grep -qx '# eigene Zeile' "$A/etc/uuo/uuo.conf")"
pruef "I4 neueres Modul nicht zurueckgestuft"   "$(wahr grep -qx '# uuo-fassung: 9.9.9' "$M/20-update_system.sh")"

# --- I5: Uninstall laesst Fremdes, Protokolle, Konfig stehen ----------------
inst "$A" --uninstall; rc=$?
pruef "I5 Uninstall rc 0"                       "$([ $rc = 0 ]; echo $?)"
pruef "I5 uuo, Cron, Anmeldung, logrotate weg"  "$([ ! -e "$A/home/dietpi/scripts/uuo" ] && [ ! -e "$A/etc/cron.d/uuo" ] \
      && [ ! -e "$A/etc/bashrc.d/uuo-meldung.sh" ] && [ ! -e "$A/etc/logrotate.d/uuo" ] && [ ! -e "$A/usr/local/bin/uuo" ]; echo $?)"
pruef "I5 uuo-Module weg, fremde bleiben"       "$([ ! -e "$M/10-update_fullbackup.sh" ] && [ -f "$M/30-update_pihole.sh" ] && [ -f "$M/90-update_briefkasten.sh" ]; echo $?)"
pruef "I5 lib_common bleibt fuer fremde Module" "$([ -f "$M/lib_common.sh" ]; echo $?)"
pruef "I5 Konfig, Protokolle, Sicherung bleiben" "$([ -f "$A/etc/uuo/uuo.conf" ] && ls "$A"/var/lib/uuo/logs/install-*.log >/dev/null 2>&1 && [ -d "$b" ]; echo $?)"

# --- I6: Bestand zurueck ---------------------------------------------------
inst "$A" --uninstall --bestand-zurueck; rc=$?
pruef "I6 Bestand zurueck"                      "$([ $rc = 0 ] && grep -q '^echo alt' "$A/home/dietpi/scripts/update_orchestrator.sh" \
      && [ -f "$M/update_pihole.sh" ] && [ ! -e "$M/30-update_pihole.sh" ] && [ -f "$A/etc/cron.d/dietpi-updateroutine" ]; echo $?)"

# --- I7: gescheiterte Sicherung -> nichts geaendert -------------------------
B="$W/b"; bestand "$B" 10; vor="$(baum "$B")"
inst "$B"; rc=$?
pruef "I7 Sicherung rc 10 -> Abbruch, nichts geaendert" "$([ $rc = 1 ] && [ "$(baum "$B")" = "$vor" ]; echo $?)"

# --- I8: Schritt 5 scheitert -> Rueckweg ------------------------------------
C="$W/c"; bestand "$C"
printf '#!/bin/bash\n# uuo-modul:   pihole\n# uuo-fassung: 1.0.0\n# uuo-projekt: lokal\necho\n' >"$C/home/dietpi/scripts/modules/update_pihole.sh"
printf '#!/bin/bash\n# uuo-modul:   system\n# uuo-fassung: 1.0.0\n# uuo-projekt: lokal\necho\n' >"$C/home/dietpi/scripts/modules/31-doppelt.sh"
chmod +x "$C/home/dietpi/scripts/modules/31-doppelt.sh"
vor="$(baum "$C")"
inst "$C"; rc=$?
pruef "I8 falsch erkannt -> rc 1 und Rueckweg"  "$([ $rc = 1 ] && grep -q 'Rueckweg' "$C.out" && [ "$(baum "$C" | grep -v '/var/lib/uuo/')" = "$(printf '%s\n' "$vor" | grep -v '/var/lib/uuo/')" ]; echo $?)"

# --- I9: frische Installation ohne Bestand ----------------------------------
D="$W/d"; mkdir -p "$D/etc/cron.d" "$D/etc/profile.d"
UUO_LOG_FILE="$D/log/uuo.log" UUO_BENUTZER="$(id -un)" bash "$PRUEFLING" --wurzel "$D" --home /opt/uuo >"$D.out" 2>&1; rc=$?
pruef "I9 frisch: rc 0, drei Module, profile.d" "$([ $rc = 0 ] && [ "$(ls "$D/opt/uuo/modules" | grep -c '^[0-9][0-9]-')" = 3 ] \
      && [ -f "$D/etc/profile.d/uuo-meldung.sh" ] && grep -q 'Kein Sicherungsziel gewaehlt' "$D.out"; echo $?)"

# --- I10: fremdes Modul gleichen Namens bleibt ------------------------------
printf '#!/bin/bash\n# uuo-modul:   system\n# uuo-fassung: 0.0.0\n# uuo-projekt: woa-l\necho\n' >"$D/opt/uuo/modules/20-update_system.sh"
UUO_LOG_FILE="$D/log/uuo.log" UUO_BENUTZER="$(id -un)" bash "$PRUEFLING" --wurzel "$D" >"$D.out" 2>&1
pruef "I10 Modul eines anderen Projekts bleibt" "$(wahr grep -qx '# uuo-projekt: woa-l' "$D/opt/uuo/modules/20-update_system.sh")"

# --- I11: Arbeitsverzeichnis mit 0711, Konfig zeigt darauf -------------------
pruef "I11 Arbeitsverzeichnis 0711"            "$([ "$(stat -c %a "$D/var/lib/uuo/tmp" 2>/dev/null)" = 711 ]; echo $?)"
pruef "I11 Konfig: UUO_TMP = Arbeitsverzeichnis" "$(wahr grep -qx 'UUO_TMP="/var/lib/uuo/tmp"' "$D/etc/uuo/uuo.conf")"
chmod 0700 "$D/var/lib/uuo/tmp"
UUO_LOG_FILE="$D/log/uuo.log" UUO_BENUTZER="$(id -un)" bash "$PRUEFLING" --wurzel "$D" >"$D.out" 2>&1
pruef "I11 zweiter Lauf setzt 0711 wieder"      "$([ "$(stat -c %a "$D/var/lib/uuo/tmp")" = 711 ]; echo $?)"

# I11b: alte Konfig mit UUO_TMP=/var/tmp-artigem Fremdordner -> Rechte bleiben
E="$W/e"; mkdir -p "$E/etc/cron.d" "$E/etc/profile.d" "$E/etc/uuo" "$E/fremdtmp"; chmod 1777 "$E/fremdtmp"
printf 'UUO_TMP="/fremdtmp"\n' >"$E/etc/uuo/uuo.conf"
UUO_LOG_FILE="$E/log/uuo.log" UUO_BENUTZER="$(id -un)" bash "$PRUEFLING" --wurzel "$E" --home /opt/uuo >"$E.out" 2>&1
pruef "I11 fremder UUO_TMP (1777) bleibt unveraendert" "$([ "$(stat -c %a "$E/fremdtmp")" = 1777 ] && grep -q 'gehoert nicht uuo' "$E.out"; echo $?)"

# --- I12: Kurzbefehle: cls nur, wo es ihn nicht gibt -------------------------
k="$D/etc/profile.d/uuo-kurzbefehle.sh"
pruef "I12 Kurzbefehle abgelegt"                "$([ -f "$k" ]; echo $?)"
out="$(PATH="/usr/bin:/bin" bash -c "shopt -s expand_aliases; . '$k'; alias cls" 2>&1)"
pruef "I12 cls -> clear, wenn es cls nicht gibt" "$(printf '%s' "$out" | grep -q "clear"; echo $?)"
mkdir -p "$W/eigen"; printf '#!/bin/sh\necho eigen\n' >"$W/eigen/cls"; chmod +x "$W/eigen/cls"
out="$(PATH="$W/eigen:/usr/bin:/bin" bash -c "shopt -s expand_aliases; . '$k'; alias cls 2>/dev/null; cls" 2>&1)"
pruef "I12 vorhandenes cls bleibt unberuehrt"   "$([ "$out" = eigen ]; echo $?)"
inst_d_un() { UUO_LOG_FILE="$D/log/uuo.log" UUO_BENUTZER="$(id -un)" bash "$PRUEFLING" --wurzel "$D" --uninstall >"$D.out" 2>&1; }
inst_d_un
pruef "I12 Uninstall entfernt die Kurzbefehle"  "$([ ! -e "$k" ]; echo $?)"

# --- I13: Module nach Inhalt (sha256), nicht nur nach Fassung ----------------
F13="$W/f13"; mkdir -p "$F13/etc/cron.d" "$F13/etc/profile.d"
i13() { UUO_LOG_FILE="$F13/log/uuo.log" UUO_BENUTZER="$(id -un)" bash "$PRUEFLING" --wurzel "$F13" --home /opt/uuo "$@" >"$F13.out" 2>&1; }
i13; M13="$F13/opt/uuo/modules"; S13="$F13/var/lib/uuo"
pruef "I13 Pruefsummen gemerkt"                   "$(grep -q " /opt/uuo/modules/20-update_system.sh$" "$S13/pruefsummen" 2>/dev/null \
      && [ "$(grep ' /opt/uuo/modules/20-update_system.sh$' "$S13/pruefsummen" | cut -d' ' -f1)" = "$(sha256sum "$M13/20-update_system.sh" | cut -d' ' -f1)" ]; echo $?)"
# a) vor Ort veraendert, gleiche Fassung -> bleibt, laut
echo '# Handarbeit' >>"$M13/20-update_system.sh"; i13
pruef "I13 Handarbeit bei gleicher Fassung bleibt" "$(grep -qx '# Handarbeit' "$M13/20-update_system.sh" && grep -q 'vor Ort veraendert seit dem letzten Installer-Lauf' "$F13.out"; echo $?)"
# b) Repo-Inhalt anders bei gleicher Fassung (Datei vor Ort unberuehrt) -> ersetzt, WARNUNG
REPO13="$W/repo13"; rm -rf "$REPO13"; mkdir -p "$REPO13"
cp -a "$(dirname "$PRUEFLING")/uuo" "$(dirname "$PRUEFLING")/VERSION" "$(dirname "$PRUEFLING")/modules" "$(dirname "$PRUEFLING")/templates" "$REPO13/"
cp "$PRUEFLING" "$REPO13/install.sh"
rm -f "$M13/20-update_system.sh"; i13   # Handarbeit weg, sauberer Stand gemerkt
echo '# im Repo geaendert' >>"$REPO13/modules/20-update_system.sh"
UUO_LOG_FILE="$F13/log/uuo.log" UUO_BENUTZER="$(id -un)" bash "$REPO13/install.sh" --wurzel "$F13" --home /opt/uuo >"$F13.out" 2>&1
pruef "I13 Repo geaendert ohne neue Fassung: ersetzt, WARNUNG" "$(grep -qx '# im Repo geaendert' "$M13/20-update_system.sh" && grep -q 'ohne neue Fassung' "$F13.out"; echo $?)"
# c) vor Ort veraendert UND Repo hat neue Fassung -> ersetzt, alte Datei gesichert
echo '# Handarbeit 2' >>"$M13/20-update_system.sh"
sed -i 's/^# uuo-fassung: .*/# uuo-fassung: 9.9.9/' "$REPO13/modules/20-update_system.sh"
UUO_LOG_FILE="$F13/log/uuo.log" UUO_BENUTZER="$(id -un)" bash "$REPO13/install.sh" --wurzel "$F13" --home /opt/uuo >"$F13.out" 2>&1
pruef "I13 neue Fassung ersetzt, Handarbeit vorher gesichert" "$(grep -qx '# uuo-fassung: 9.9.9' "$M13/20-update_system.sh" \
      && grep -lx '# Handarbeit 2' "$S13"/ersetzt/*/20-update_system.sh >/dev/null 2>&1; echo $?)"
# d) unbekannte Datei (keine Summe gemerkt) mit aelterer Fassung -> gesichert und ersetzt
rm -f "$S13/pruefsummen"; sed -i 's/^# uuo-fassung: .*/# uuo-fassung: 0.0.0/' "$M13/20-update_system.sh"; echo '# fremd' >>"$M13/20-update_system.sh"
i13
pruef "I13 ohne gemerkte Summe: vorher gesichert" "$(grep -lx '# fremd' "$S13"/ersetzt/*/20-update_system.sh >/dev/null 2>&1 && ! grep -qx '# fremd' "$M13/20-update_system.sh"; echo $?)"

# --- I14: Rollback-Befehl des Bestands wird Weiterleiter (U12) ---------------
G="$W/g"; bestand "$G"; MG="$G/home/dietpi/scripts/modules"; mkdir -p "$G/usr/local/bin"
printf '#!/bin/bash\n# Rollback des Bestands\nMOD="/home/dietpi/scripts/modules/update_pihole.sh"\ncase "${1:-}" in --list) exec bash "$MOD" --list-backups ;; *) exec bash "$MOD" --rollback "$@" ;; esac\n' >"$MG/pihole-rollback.tpl"
cp "$MG/pihole-rollback.tpl" "$G/usr/local/bin/pihole-rollback"; chmod 755 "$G/usr/local/bin/pihole-rollback"
# Koeder: --rollback auf ein Modul, das nicht in der Liste steht; und eine Datei ohne --rollback
printf '#!/bin/sh\nexec bash /home/dietpi/scripts/modules/update_alt.sh --rollback "$@"\n' >"$G/usr/local/bin/alt-zurueck"
printf '#!/bin/sh\nexec bash /home/dietpi/scripts/modules/update_pihole.sh --help\n' >"$G/usr/local/bin/pihole-hilfe"
koeder_vor="$(cat "$G/usr/local/bin/alt-zurueck" "$G/usr/local/bin/pihole-hilfe" | sha256sum)"
orig_sha="$(sha256sum <"$G/usr/local/bin/pihole-rollback")"
inst "$G" --dry-run
pruef "I14 Trockenlauf nennt den Befehl, aendert ihn nicht" "$(grep -q 'WUERDE /usr/local/bin/pihole-rollback sichern' "$G.out" && [ "$(sha256sum <"$G/usr/local/bin/pihole-rollback")" = "$orig_sha" ]; echo $?)"
inst "$G"; rc=$?; bg="$(ls -d "$G"/var/lib/uuo/vor-uuo-* 2>/dev/null | head -n1)"
pruef "I14 Uebernahme rc 0, Befehl ist Weiterleiter auf uuo --rollback pihole" "$([ $rc = 0 ] && head -n3 "$G/usr/local/bin/pihole-rollback" | grep -q '# uuo-weiterleiter' \
      && grep -q 'uuo --rollback pihole "\$@"' "$G/usr/local/bin/pihole-rollback" && grep -q 'uuo --staende pihole' "$G/usr/local/bin/pihole-rollback" && [ -x "$G/usr/local/bin/pihole-rollback" ]; echo $?)"
pruef "I14 Original gesichert in vor-uuo-*/befehle/" "$([ -n "$bg" ] && [ "$(sha256sum <"$bg/befehle/pihole-rollback")" = "$orig_sha" ]; echo $?)"
pruef "I14 Vorlage des Bestandsmoduls gleich umgestellt" "$(cmp -s "$MG/pihole-rollback.tpl" "$G/usr/local/bin/pihole-rollback"; echo $?)"
pruef "I14 Koeder unberuehrt (anderes Modul, kein --rollback)" "$([ "$(cat "$G/usr/local/bin/alt-zurueck" "$G/usr/local/bin/pihole-hilfe" | sha256sum)" = "$koeder_vor" ]; echo $?)"
# Der Weiterleiter ruft wirklich uuo: UUO_HOME auf die Scheinwurzel umbiegen
sed "s#/home/dietpi/scripts/uuo#$G/home/dietpi/scripts/uuo#" "$G/usr/local/bin/pihole-rollback" >"$W/wl"
printf '#!/bin/bash\necho "args=[$*]" >"%s/uuo-spur"\n' "$W" >"$G/home/dietpi/scripts/uuo.echt"
mv "$G/home/dietpi/scripts/uuo" "$G/home/dietpi/scripts/uuo.sich"; cp "$G/home/dietpi/scripts/uuo.echt" "$G/home/dietpi/scripts/uuo"
sh "$W/wl" 20260922-030635; a1="$(cat "$W/uuo-spur")"; sh "$W/wl" --list; a2="$(cat "$W/uuo-spur")"
mv -f "$G/home/dietpi/scripts/uuo.sich" "$G/home/dietpi/scripts/uuo"; rm -f "$G/home/dietpi/scripts/uuo.echt"
pruef "I14 Aufruf: <stand> -> --rollback pihole <stand>, --list -> --staende pihole" "$([ "$a1" = "args=[--rollback pihole 20260922-030635]" ] && [ "$a2" = "args=[--staende pihole]" ]; echo $?)" 
vor="$(baum "$G")"; inst "$G"
pruef "I14 zweiter Lauf aendert nichts" "$([ "$(baum "$G")" = "$vor" ]; echo $?)"
inst "$G" --uninstall
pruef "I14 Uninstall entfernt den Weiterleiter" "$([ ! -e "$G/usr/local/bin/pihole-rollback" ]; echo $?)"
inst "$G" --uninstall --bestand-zurueck
pruef "I14 --bestand-zurueck holt das Original" "$([ "$(sha256sum <"$G/usr/local/bin/pihole-rollback" 2>/dev/null)" = "$orig_sha" ]; echo $?)"
# Rueckweg bei gescheiterter Uebernahme holt den Befehl ebenso zurueck
H14="$W/h14"; bestand "$H14"; mkdir -p "$H14/usr/local/bin"; cp "$G/home/dietpi/scripts/modules/pihole-rollback.tpl" "$H14/home/dietpi/scripts/modules/" 2>/dev/null
cp "$bg/befehle/pihole-rollback" "$H14/usr/local/bin/pihole-rollback"; cp "$bg/befehle/pihole-rollback" "$H14/home/dietpi/scripts/modules/pihole-rollback.tpl"
printf '#!/bin/bash\n# uuo-modul:   system\n# uuo-fassung: 1.0.0\n# uuo-projekt: lokal\necho\n' >"$H14/home/dietpi/scripts/modules/31-doppelt.sh"; chmod +x "$H14/home/dietpi/scripts/modules/31-doppelt.sh"
inst "$H14"; rc=$?
pruef "I14 Rueckweg holt den Befehl zurueck" "$([ $rc = 1 ] && [ "$(sha256sum <"$H14/usr/local/bin/pihole-rollback")" = "$orig_sha" ]; echo $?)" 

echo "--- $ok ok, $rot rot"
[ "$rot" = 0 ]
