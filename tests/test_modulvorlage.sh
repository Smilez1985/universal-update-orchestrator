#!/bin/bash
# test_modulvorlage.sh -- templates/modul.sh.template gegen Attrappen.
#
# Aufruf:  bash tests/test_modulvorlage.sh [pfad-zur-vorlage]
# Ohne Netz und ohne root: Release-API und Download sind file://-Adressen,
# sudo/systemctl/sleep/apt-cache sind Attrappen im PATH. Als "neues Binary"
# dient ein echtes ELF dieses Rechners (python3), dessen --version die
# Release-Fassung vorgibt. Geprueft werden Dateien und Protokoll, nicht nur rc.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd -- "$HIER/.." && pwd)"
VORLAGE="${1:-$REPO/templates/modul.sh.template}"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-mv-test.XXXXXX")" || { echo "mktemp gescheitert" >&2; exit 2; }
[ -n "$W" ] && [ -d "$W" ] || { echo "mktemp lieferte keinen Ordner" >&2; exit 2; }
trap '[ -n "${BEHALTEN:-}" ] || rm -rf "$W"' EXIT

ELF="$(command -v python3)"; [ -x "$ELF" ] || { echo "python3 fehlt" >&2; exit 2; }
NEUFASS="$("$ELF" --version 2>&1 | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -n1)"

ok=0; rot=0
pruef() { if [ "$2" = "0" ]; then ok=$((ok+1)); echo "ok    $1"; else rot=$((rot+1)); echo "ROT   $1"; fi; }

# --- Attrappen -------------------------------------------------------------
B="$W/bin"; mkdir -p "$B"
printf '#!/bin/sh\n[ "$1" = "-u" ] && shift 2\nexec "$@"\n' >"$B/sudo"
printf '#!/bin/sh\necho "systemctl $*" >>"$SPUR"\ncase "$1" in is-active) [ -f "$W_DIENST_TOT" ] && exit 3; exit 0 ;; show) echo ;; esac\nexit 0\n' >"$B/systemctl"
printf '#!/bin/sh\nexit 0\n' >"$B/sleep"
printf '#!/bin/sh\necho "apt-get $*" >>"$SPUR"\nexit 0\n' >"$B/apt-get"
printf '#!/bin/sh\nexit 0\n' >"$B/apt-mark"
printf '#!/bin/sh\nexit 1\n' >"$B/dpkg"
chmod +x "$B"/*

modul() {  # modul <fall> -> legt Modul + Konfig an, setzt M, K, Z
    local f="$1"
    F="$W/$f"; mkdir -p "$F/modules" "$F/conf" "$F/ziel" "$F/backup" "$F/rel"
    cp "$REPO/modules/lib_common.sh" "$F/modules/"
    sed -e 's/^# uuo-modul:   <name>/# uuo-modul:   probe/' -e 's/^# uuo-projekt: <projekt>/# uuo-projekt: test/' \
        "$VORLAGE" >"$F/modules/70-update_probe.sh"
    chmod +x "$F/modules/70-update_probe.sh"
    M="$F/modules/70-update_probe.sh"; K="$F/conf/probe.conf"; Z="$F/ziel/probe"
    printf '#!/bin/sh\necho "probe 1.0.0"\n' >"$Z"; chmod +x "$Z"
    printf '{"tag_name": "v%s", "assets": [{"browser_download_url": "file://%s/rel/probe_%s_linux_%s"}]}\n' \
        "$NEUFASS" "$F" "$NEUFASS" "$(dpkg --print-architecture 2>/dev/null || echo arm64)" >"$F/rel/latest"
    mkdir -p "$F/api/repos/x/probe/releases"; cp "$F/rel/latest" "$F/api/repos/x/probe/releases/latest"
    cp "$ELF" "$F/rel/probe_${NEUFASS}_linux_arm64"; cp "$ELF" "$F/rel/probe_${NEUFASS}_linux_amd64"
    cat >"$K" <<EOF
QUELLE_ART="github-release"
ZIEL="$Z"
DIENST="probe"
DIENST_BENUTZER="$(id -un)"
VERSION_ARGS=(--version)
GH_REPO="x/probe"
ASSET_MUSTER="probe_{version}_linux_{arch}"
FORMAT="binaer"
GH_API="file://$F/api"
EOF
}
lauf() {  # lauf [VAR=wert ...]
    env PATH="$B:$PATH" SPUR="$F/spur" W_DIENST_TOT="$F/tot" UUO_MODUL_KONF_DIR="$F/conf" UUO_TMP="$F" \
        LOG_FILE="$F/log" BACKUP_DIR="$F/backup" UPDATEROUTINE_LOG_WIRED=1 DRY_RUN=0 "$@" \
        bash "$M" >>"$F/log" 2>&1
}
im_log() { grep -q -- "$1" "$F/log"; echo $?; }

# V1 Erfolg github-release binaer
modul v1; lauf; rc=$?
pruef "V1 Erfolg rc 0"                          "$([ $rc = 0 ]; echo $?)"
pruef "V1 Ziel ist das neue Binary"             "$(cmp -s "$Z" "$ELF"; echo $?)"
pruef "V1 Backup des alten Ziels"               "$(grep -q 'probe 1.0.0' "$F"/backup/probe.* 2>/dev/null; echo $?)"
pruef "V1 Dienst gestoppt und gestartet"        "$(grep -q 'systemctl stop probe' "$F/spur" && grep -q 'systemctl start probe' "$F/spur"; echo $?)"

# V2 gleiche Fassung -> nichts zu tun
modul v2; printf '#!/bin/sh\necho "probe %s"\n' "$NEUFASS" >"$Z"; vor="$(sha256sum "$Z")"; lauf; rc=$?
pruef "V2 keine neue Fassung: rc 0, unveraendert" "$([ $rc = 0 ] && [ "$(sha256sum "$Z")" = "$vor" ] && [ "$(im_log 'nichts zu tun')" = 0 ]; echo $?)"

# V3 Pruefung gegen Konfig lehnt ab -> Bestand unveraendert, kein Backup
modul v3; echo 'PRUEF_ARGS=(-c "import sys; sys.exit(4)")' >>"$K"; vor="$(sha256sum "$Z")"; lauf; rc=$?
pruef "V3 Pruefung lehnt ab: rc 1, Ziel unveraendert" "$([ $rc = 1 ] && [ "$(sha256sum "$Z")" = "$vor" ] && [ "$(im_log 'LEHNT')" = 0 ]; echo $?)"
pruef "V3 gesichert vor dem Laden, abgelehnt vor dem Tausch (Backup da, kein stop)" "$([ -n "$(ls "$F/backup")" ] && ! grep -q 'systemctl stop' "$F/spur" 2>/dev/null; echo $?)"

# V4 Pruefung besteht ({neu} wird ersetzt)
modul v4; echo 'PRUEF_ARGS=(-c "import sys,os; sys.exit(0 if os.path.basename(sys.argv[1])==\"neu\" else 5)" "{neu}")' >>"$K"; lauf; rc=$?
pruef "V4 Pruefung mit {neu} besteht"           "$([ $rc = 0 ] && cmp -s "$Z" "$ELF"; echo $?)"

# V5 Dienst laeuft danach nicht -> Rollback
modul v5; touch "$F/tot"; lauf; rc=$?
pruef "V5 Dienst tot: rc 1 und alter Stand zurueck" "$([ $rc = 1 ] && grep -q 'probe 1.0.0' "$Z" && [ "$(im_log 'Rollback')" = 0 ]; echo $?)"

# V6 neues Binary meldet andere Fassung -> abgelehnt
modul v6; sed -i "s/\"v$NEUFASS\"/\"v9.9.9\"/" "$F/api/repos/x/probe/releases/latest"
sed -i "s/probe_${NEUFASS}_/probe_9.9.9_/" "$F/api/repos/x/probe/releases/latest"
cp "$ELF" "$F/rel/probe_9.9.9_linux_arm64"; cp "$ELF" "$F/rel/probe_9.9.9_linux_amd64"
vor="$(sha256sum "$Z")"; lauf; rc=$?
pruef "V6 falsche Fassung im Build: rc 1, unveraendert" "$([ $rc = 1 ] && [ "$(sha256sum "$Z")" = "$vor" ] && [ "$(im_log 'erwartet 9.9.9')" = 0 ]; echo $?)"
pruef "V6 gesichert vor dem Laden, abgelehnt vor dem Tausch (Backup da, kein stop)" "$([ -n "$(ls "$F/backup")" ] && ! grep -q 'systemctl stop' "$F/spur" 2>/dev/null; echo $?)"

# V7 kein ELF -> abgelehnt
modul v7; printf '#!/bin/sh\necho %s\n' "$NEUFASS" >"$F/rel/probe_${NEUFASS}_linux_arm64"; cp "$F/rel/probe_${NEUFASS}_linux_arm64" "$F/rel/probe_${NEUFASS}_linux_amd64"
vor="$(sha256sum "$Z")"; lauf; rc=$?
pruef "V7 kein ELF: rc 1, unveraendert"         "$([ $rc = 1 ] && [ "$(sha256sum "$Z")" = "$vor" ] && [ "$(im_log 'kein ELF')" = 0 ]; echo $?)"

# V8 Trockenlauf aendert nichts
modul v8; vor="$(sha256sum "$Z")"; lauf DRY_RUN=1; rc=$?
pruef "V8 Trockenlauf: rc 0, nichts getauscht, kein Backup" "$([ $rc = 0 ] && [ "$(sha256sum "$Z")" = "$vor" ] && [ -z "$(ls "$F/backup")" ]; echo $?)"

# V9 Release-API weg -> verschoben, rc 0, WARNUNG
modul v9; rm -f "$F/api/repos/x/probe/releases/latest"; lauf; rc=$?
pruef "V9 Quelle weg: rc 0 mit WARNUNG"         "$([ $rc = 0 ] && [ "$(im_log 'WARNUNG.*verschoben')" = 0 ]; echo $?)"

# V10 Konfig fehlt / Kopf leer
modul v10; rm -f "$K"; lauf; rc=$?
pruef "V10 Konfig fehlt: rc 1, Pfad genannt"    "$([ $rc = 1 ] && [ "$(im_log "Konfiguration fehlt: $K")" = 0 ]; echo $?)"
modul v10b; sed -i 's/^# uuo-modul:   probe/# uuo-modul:   <name>/' "$M"; lauf; rc=$?
pruef "V10 Kopf nicht ausgefuellt: rc 1"        "$([ $rc = 1 ] && [ "$(im_log 'Modulkopf unvollstaendig')" = 0 ]; echo $?)"

# V11 zusatz_pruefung lehnt ab
modul v11; echo 'zusatz_pruefung() { return 1; }' >>"$K"; vor="$(sha256sum "$Z")"; lauf; rc=$?
pruef "V11 zusatz_pruefung lehnt ab: unveraendert" "$([ $rc = 1 ] && [ "$(sha256sum "$Z")" = "$vor" ]; echo $?)"

# V12 nach_tausch scheitert -> Rollback
modul v12; echo 'nach_tausch() { return 1; }' >>"$K"; lauf; rc=$?
pruef "V12 nach_tausch scheitert: Rollback"     "$([ $rc = 1 ] && grep -q 'probe 1.0.0' "$Z"; echo $?)"

# V13 skript: Erfolg und Syntaxfehler
modul v13; printf '#!/bin/bash\nversion="v1.0.0"\n' >"$Z"; printf '#!/bin/bash\nversion="v1.2.0"\necho neu\n' >"$F/rel/neu.sh"
cat >"$K" <<EOF
QUELLE_ART="skript"
ZIEL="$Z"
SKRIPT_URL="file://$F/rel/neu.sh"
EOF
lauf; rc=$?
pruef "V13 skript: neue Fassung eingespielt"    "$([ $rc = 0 ] && grep -q 'v1.2.0' "$Z"; echo $?)"
modul v13b; printf '#!/bin/bash\nversion="v1.0.0"\n' >"$Z"; printf '#!/bin/bash\nversion="v1.3.0"\nif then\n' >"$F/rel/neu.sh"
printf 'QUELLE_ART="skript"\nZIEL="%s"\nSKRIPT_URL="file://%s/rel/neu.sh"\n' "$Z" "$F" >"$K"
lauf; rc=$?
pruef "V13 skript mit Syntaxfehler: abgelehnt"  "$([ $rc = 1 ] && grep -q 'v1.0.0' "$Z" && [ "$(im_log 'Syntaxfehler')" = 0 ]; echo $?)"

# V14 eigener-updater scheitert -> Archiv zurueck
modul v14; mkdir -p "$F/daten"; echo alt >"$F/daten/x"
printf 'QUELLE_ART="eigener-updater"\nDIENST="probe"\nUPDATE_BEFEHL="echo kaputt >%s/daten/x; exit 3"\nSICHERUNG_PFADE=(%s/daten)\n' "$F" "$F" >"$K"
lauf; rc=$?
pruef "V14 eigener-updater scheitert: Archiv zurueck" "$([ $rc = 1 ] && grep -qx alt "$F/daten/x"; echo $?)"

# V15 Reihenfolge: gesichert wird VOR dem Laden (Gate > sichern > laden)
modul v15; lauf
s="$(grep -n 'Backup angelegt' "$F/log" | head -n1 | cut -d: -f1)"; l="$(grep -n 'Lade ' "$F/log" | head -n1 | cut -d: -f1)"
pruef "V15 sichern vor laden" "$([ -n "$s" ] && [ -n "$l" ] && [ "$s" -lt "$l" ]; echo $?)"

# V16 Download scheitert -> Sicherung liegt trotzdem, Ziel unveraendert
modul v16; rm -f "$F"/rel/probe_*; vor="$(sha256sum "$Z")"; lauf; rc=$?
pruef "V16 Download weg: rc 1, Ziel unveraendert, Sicherung da" "$([ $rc = 1 ] && [ "$(sha256sum "$Z")" = "$vor" ] && [ -n "$(ls "$F/backup")" ]; echo $?)"

# V17 Pruefkopie hat Rechte des Originals; Benutzer kann sie nicht ausfuehren -> klare Meldung
modul v17; echo 'PRUEF_ARGS=(-c "import sys; sys.exit(0)")' >>"$K"; chmod 0700 "$Z"
printf '#!/bin/sh\n[ "$1" = "-u" ] && shift 2\nif [ "$1" = test ] && [ "$2" = -x ]; then echo "test -x $3 $(stat -c %%a "$3")" >>"$SPUR"; fi\nexec "$@"\n' >"$F/sudo"; chmod +x "$F/sudo"
env PATH="$F:$B:$PATH" SPUR="$F/spur" W_DIENST_TOT="$F/tot" UUO_MODUL_KONF_DIR="$F/conf" UUO_TMP="$F" \
    LOG_FILE="$F/log" BACKUP_DIR="$F/backup" UPDATEROUTINE_LOG_WIRED=1 DRY_RUN=0 bash "$M" >>"$F/log" 2>&1
pruef "V17 Pruefkopie mit Rechten des Originals (0700)" "$(grep -q 'test -x .*/neu 700' "$F/spur"; echo $?)"
modul v17b; echo 'PRUEF_ARGS=(-c "import sys; sys.exit(0)")' >>"$K"
printf '#!/bin/sh\n[ "$1" = "-u" ] && shift 2\n[ "$1" = test ] && [ "$2" = -x ] && exit 1\nexec "$@"\n' >"$F/sudo"; chmod +x "$F/sudo"
vor="$(sha256sum "$Z")"
env PATH="$F:$B:$PATH" SPUR="$F/spur" W_DIENST_TOT="$F/tot" UUO_MODUL_KONF_DIR="$F/conf" UUO_TMP="$F" \
    LOG_FILE="$F/log" BACKUP_DIR="$F/backup" UPDATEROUTINE_LOG_WIRED=1 DRY_RUN=0 bash "$M" >>"$F/log" 2>&1; rc=$?
pruef "V17 nicht ausfuehrbar: rc 1, unveraendert, Meldung nennt die Rechte" "$([ $rc = 1 ] && [ "$(sha256sum "$Z")" = "$vor" ] && [ "$(im_log 'kann die Pruefkopie nicht ausfuehren')" = 0 ] && [ "$(im_log 'LEHNT')" = 1 ]; echo $?)"

# V18 alter Schaltername FORCE_<NAME> wirkt wie FORCE_UPDATE
modul v18; printf '#!/bin/sh\necho "probe %s"\n' "$NEUFASS" >"$Z"; lauf FORCE_PROBE=1; rc=$?
pruef "V18 FORCE_PROBE=1 bezieht neu" "$([ $rc = 0 ] && cmp -s "$Z" "$ELF"; echo $?)"

# V19 --staende und --rollback
modul v19; lauf; lauf_a() { env PATH="$B:$PATH" SPUR="$F/spur" UUO_MODUL_KONF_DIR="$F/conf" UUO_TMP="$F" \
    LOG_FILE="$F/log" BACKUP_DIR="$F/backup" DRY_RUN=0 bash "$M" "$@" 2>>"$F/log"; }
out="$(lauf_a --staende)"
pruef "V19 --staende listet den Stand" "$(printf '%s\n' "$out" | grep -q "/backup/probe\."; echo $?)"
stand="$(printf '%s\n' "$out" | head -n1 | cut -d' ' -f1)"
UPDATEROUTINE_LOG_WIRED=1 lauf_a --rollback "$stand" >>"$F/log"; rc=$?
pruef "V19 --rollback <stand> holt den alten Stand zurueck" "$([ $rc = 0 ] && grep -q 'probe 1.0.0' "$Z"; echo $?)"
pruef "V19 ... und sichert vorher den aktuellen" "$(ls "$F/backup" | grep -q '^probe-vor-rollback\.' && grep -l 'probe' "$F"/backup/probe-vor-rollback.* >/dev/null; cmp -s "$(ls -1t "$F"/backup/probe-vor-rollback.* | head -n1)" "$ELF"; echo $?)"
UPDATEROUTINE_LOG_WIRED=1 lauf_a --rollback gibtsnicht >>"$F/log"; rc=$?
pruef "V19 unbekannter Stand: rc 1, nichts geaendert" "$([ $rc = 1 ] && grep -q 'probe 1.0.0' "$Z"; echo $?)"

# V20 pruef_vorbereiten legt ins Pruefverzeichnis, {pruefdir} zeigt dorthin
modul v20
cat >>"$K" <<'EOF'
pruef_vorbereiten() { echo "daten" >"$1/kopie"; echo "$2" >"$1/benutzer"; }
PRUEF_ARGS=(-c "import sys,os; d=sys.argv[1]; sys.exit(0 if open(os.path.join(d,'kopie')).read()=='daten\n' and os.path.basename(sys.argv[2])=='neu' and os.path.dirname(sys.argv[2])==d else 6)" "{pruefdir}" "{neu}")
EOF
lauf; rc=$?
pruef "V20 pruef_vorbereiten + {pruefdir}: Pruefung sieht die Kopie" "$([ $rc = 0 ] && cmp -s "$Z" "$ELF"; echo $?)"
pruef "V20 ... Pruefverzeichnis danach geraeumt" "$(ls -d "$F"/uuo-pruef-probe.* >/dev/null 2>&1 && echo 1 || echo 0)"
# V21 pruef_vorbereiten scheitert -> abgelehnt vor dem Tausch
modul v21; vor="$(sha256sum "$Z")"
printf '%s\n' 'pruef_vorbereiten() { return 1; }' 'PRUEF_ARGS=(-c "import sys; sys.exit(0)")' >>"$K"
lauf; rc=$?
pruef "V21 pruef_vorbereiten scheitert: rc 1, unveraendert, kein stop" "$([ $rc = 1 ] && [ "$(sha256sum "$Z")" = "$vor" ] && [ "$(im_log 'pruef_vorbereiten gescheitert')" = 0 ] && ! grep -q 'systemctl stop' "$F/spur" 2>/dev/null; echo $?)"

echo "--- $ok ok, $rot rot"
[ "$rot" = 0 ]
