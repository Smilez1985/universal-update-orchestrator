#!/bin/bash
# test_beispiel_headscale.sh -- templates/beispiele/headscale.conf.example mit
# der Modulvorlage (ROADMAP 8, DESIGN U16).
#
# Aufruf: bash tests/test_beispiel_headscale.sh [vorlage] [beispiel-konf] [original]
#
# T  Trockenlauf: Vorlage + Beispiel laedt dasselbe Paket wie das
#    Bestandsmodul (UUO_BESTAND_HEADSCALE, falls gesetzt; sonst wird T2/T3
#    uebersprungen und als uebersprungen gemeldet, nicht als gruen)
# S  scharf gegen Attrappen: Erfolg, configtest lehnt ab, kein SQLite-Pfad,
#    Health antwortet nicht -> Rollback
#
# Das "neue headscale" ist python3 (echtes ELF). `<bin> version` und
# `<bin> configtest --config <datei>` fuehren die gleichnamigen Dateien im
# Arbeitsverzeichnis aus. configtest "migriert" die Datenbank, die es
# oeffnet (haengt eine Zeile an) -- so zeigt der Test, ob die echte
# Datenbank vor dem Tausch angefasst wurde.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd -- "$HIER/.." && pwd)"
VORLAGE="${1:-$REPO/templates/modul.sh.template}"
BSP="${2:-$REPO/templates/beispiele/headscale.conf.example}"
ORIG="${3:-${UUO_BESTAND_HEADSCALE:-}}"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-bh.XXXXXX")" || exit 2
[ -n "$W" ] && [ -d "$W" ] || exit 2
trap '[ -n "${BEHALTEN:-}" ] || rm -rf "$W"' EXIT
ELF="$(command -v python3)"; [ -x "$ELF" ] || { echo "python3 fehlt" >&2; exit 2; }
command -v sqlite3 >/dev/null || { echo "sqlite3 fehlt" >&2; exit 2; }

ok=0; rot=0
pruef() { if [ "$2" = "0" ]; then ok=$((ok+1)); echo "ok    $1"; else rot=$((rot+1)); echo "ROT   $1${3:+ -- $3}"; fi; }

ALT=0.29.4; NEU=0.29.5

# --- Attrappen ---------------------------------------------------------------
B="$W/bin"; mkdir -p "$B" "$W/api/repos/juanfont/headscale/releases" "$W/cwd" "$W/rel"
printf '#!/bin/sh\n[ "$1" = "-u" ] && { echo "sudo $*" >>"%s/spur"; shift 2; }\nexec "$@"\n' "$W" >"$B/sudo"
printf '#!/bin/sh\necho "systemctl $*" >>"%s/spur"\ncase "$1" in is-active) exit 0 ;; show) echo ;; esac\nexit 0\n' "$W" >"$B/systemctl"
printf '#!/bin/sh\nexit 0\n' >"$B/sleep"
printf '#!/bin/sh\necho "chown $*" >>"%s/spur"\nexit 0\n' "$W" >"$B/chown"
# dpkg: Architektur; -i installiert das Binary aus dem "Paket" ans Ziel
cat >"$B/dpkg" <<X
#!/bin/sh
[ "\$1" = --print-architecture ] && { echo arm64; exit 0; }
[ "\$1" = -i ] && { echo "dpkg -i" >>"$W/spur"; cp "$ELF" "$W/ziel/headscale.neu" && mv -f "$W/ziel/headscale.neu" "$W/ziel/headscale"; exit 0; }
exit 1
X
# dpkg-deb -x: Paket mit ZWEI Dateien namens headscale (wie das echte)
cat >"$B/dpkg-deb" <<X
#!/bin/sh
[ "\$1" = -x ] || exit 1
mkdir -p "\$3/usr/bin" "\$3/usr/share/lintian/overrides"
cp "$ELF" "\$3/usr/bin/headscale"
echo "headscale: statically-linked-binary" >"\$3/usr/share/lintian/overrides/headscale"
X
# curl: Release-API auf Dateien, Download auf das Paket, Health je nach Datei
cat >"$B/curl" <<X
#!/bin/bash
a=()
for x in "\$@"; do
    case "\$x" in
        https://api.github.com/*) x="file://$W/api/\${x#https://api.github.com/}" ;;
        https://github.com/*.deb) echo "\$x" >>"$W/geladen"; x="file://$W/rel/paket.deb" ;;
        http://127.0.0.1:8080/health) cat "$W/health" 2>/dev/null || echo 000; exit 0 ;;
    esac
    a+=("\$x")
done
exec $(command -v curl) "\${a[@]}"
X
chmod +x "$B"/*
echo "deb-attrappe" >"$W/rel/paket.deb"
U="https://github.com/juanfont/headscale/releases/download/v${NEU}"
printf '{"tag_name": "v%s", "assets": [{"browser_download_url": "%s/checksums.txt"}, {"browser_download_url": "%s/headscale_%s_linux_amd64.deb"}, {"browser_download_url": "%s/headscale_%s_linux_arm64.deb"}]}\n' \
    "$NEU" "$U" "$U" "$NEU" "$U" "$NEU" >"$W/api/repos/juanfont/headscale/releases/latest"

# python3 <befehl> fuehrt $W/cwd/<befehl> aus
printf 'print("headscale version v%s")\nprint("commit: test")\nprint("built with: go1.26.5 linux/arm64")\n' "$NEU" >"$W/cwd/version"
configtest_ok() {
    cat >"$W/cwd/configtest" <<'X'
import sys, re
k = open(sys.argv[2]).read()
db = re.search(r"^  sqlite:\n(?:.*\n)*?\s+path: (\S+)", k, re.M).group(1)
open(db, "a").write("migriert\n")
print("INF config ok")
X
}
configtest_ok

# Altes headscale, Konfiguration und echte Datenbank
mkdir -p "$W/ziel" "$W/conf" "$W/modules" "$W/backup" "$W/etc" "$W/lib"
alt_hs() {
    printf '#!/bin/sh\n[ "$1" = version ] && { echo "headscale version v%s"; echo "built with: go1.26.5 linux/arm64"; }\n' "$ALT" >"$W/ziel/headscale"
    chmod +x "$W/ziel/headscale"
    rm -f "$W/lib/db.sqlite"; sqlite3 "$W/lib/db.sqlite" 'create table t(x); insert into t values (1);'
    printf 'listen_addr: 127.0.0.1:8080\ndatabase:\n  type: sqlite\n  sqlite:\n    path: %s/lib/db.sqlite\n    write_ahead_log: true\nunix_socket: /var/run/headscale/headscale.sock\n' "$W" >"$W/etc/config.yaml"
    echo 200 >"$W/health"
}

cp "$REPO/modules/lib_common.sh" "$W/modules/"
sed -e 's/^# uuo-modul:   <name>/# uuo-modul:   headscale/' -e 's/^# uuo-projekt: <projekt>/# uuo-projekt: test/' \
    "$VORLAGE" >"$W/modules/50-update_headscale.sh"
konf() {  # Beispiel mit Testpfaden
    sed -e "s#^ZIEL=\"/usr/bin/headscale\"#ZIEL=\"$W/ziel/headscale\"#" \
        -e "s#^HS_KONFIG=\"/etc/headscale/config.yaml\"#HS_KONFIG=\"$W/etc/config.yaml\"#" \
        -e "s#^DIENST_BENUTZER=\"headscale\"#DIENST_BENUTZER=\"$(id -un)\"#" "$BSP" >"$W/conf/headscale.conf"
}
lauf() {  # lauf [VAR=wert ...] -> $RC, Protokoll $W/log
    : >"$W/log"; : >"$W/spur"; : >"$W/geladen"
    ( cd "$W/cwd" && env PATH="$B:$PATH" UUO_MODUL_KONF_DIR="$W/conf" UUO_TMP="$W" LOG_FILE="$W/log" \
        BACKUP_DIR="$W/backup" UPDATEROUTINE_LOG_WIRED=1 DRY_RUN=0 "$@" \
        bash "$W/modules/50-update_headscale.sh" >>"$W/log" 2>&1 ); RC=$?
}
im_log() { grep -q -- "$1" "$W/log"; echo $?; }
db_unberuehrt() { ! grep -q migriert "$W/lib/db.sqlite"; echo $?; }
alt_da() { grep -q "v${ALT}" "$W/ziel/headscale"; echo $?; }

[ -s "$BSP" ] || { echo "Beispiel fehlt: $BSP" >&2; exit 2; }
pruef "B0 Beispiel ohne Geraetewerte (keine Adresse ausser 127.0.0.1, kein Benutzer)" \
    "$(! grep -Ev '127\.0\.0\.1' "$BSP" | grep -Eq '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+|dietpi|/home/'; echo $?)"

# --- T: Trockenlauf gegen das Bestandsmodul ----------------------------------
url_aus() { sed -n 's/.*TROCKEN wuerde ausfuehren: download *-> *curl -fsSL --max-time [0-9]* \([^ ]*\) -o .*/\1/p' "$1" | head -n1; }
alt_hs; konf
lauf DRY_RUN=1
cp "$W/log" "$W/log.vorlage"
U_V="$(url_aus "$W/log.vorlage")"
pruef "T1 Vorlage Trockenlauf rc 0, Paket-URL gebaut" "$([ $RC = 0 ] && [ -n "$U_V" ]; echo $?)" "rc=$RC"
pruef "T1 ... nichts getauscht, Datenbank unberuehrt" "$([ "$(alt_da)" = 0 ] && [ "$(db_unberuehrt)" = 0 ]; echo $?)"
if [ -n "$ORIG" ] && [ -r "$ORIG" ]; then
    mkdir -p "$W/orig"; cp "$ORIG" "$W/orig/update_headscale.sh"; cp "$REPO/modules/lib_common.sh" "$W/orig/"
    : >"$W/log.orig"
    ( cd "$W/cwd" && env PATH="$B:$PATH" HS_BIN="$W/ziel/headscale" HS_CONFIG="$W/etc/config.yaml" \
        LOG_FILE="$W/log.orig" BACKUP_DIR="$W/backup" UPDATEROUTINE_LOG_WIRED=1 DRY_RUN=1 \
        bash "$W/orig/update_headscale.sh" >>"$W/log.orig" 2>&1 ); rc=$?
    U_O="$(url_aus "$W/log.orig")"
    pruef "T2 Bestand Trockenlauf rc 0" "$([ $rc = 0 ] && [ -n "$U_O" ]; echo $?)" "rc=$rc"
    pruef "T3 dasselbe Paket wie der Bestand" "$([ -n "$U_V" ] && [ "$U_V" = "$U_O" ]; echo $?)" "Vorlage=$U_V Bestand=$U_O"
    pruef "T4 beide wuerden mit dpkg -i installieren" "$(grep -q 'TROCKEN wuerde ausfuehren: dpkg -i' "$W/log.vorlage" && grep -q 'TROCKEN wuerde ausfuehren: dpkg -i' "$W/log.orig"; echo $?)"
else
    echo "UEBERSPRUNGEN T2-T4 -- Bestandsmodul nicht angegeben (UUO_BESTAND_HEADSCALE)"
fi

# --- S: scharf ---------------------------------------------------------------
alt_hs; konf
lauf
pruef "S1 Erfolg rc 0, neues Binary am Ziel" "$([ $RC = 0 ] && cmp -s "$W/ziel/headscale" "$ELF"; echo $?)" "rc=$RC"
pruef "S1 ... arm64-Paket geladen, nicht amd64/checksums" "$(grep -q "headscale_${NEU}_linux_arm64.deb" "$W/geladen" && [ "$(wc -l <"$W/geladen")" = 1 ]; echo $?)"
pruef "S1 ... configtest gelaufen, echte Datenbank unberuehrt" "$([ "$(im_log 'besteht die Pruefung')" = 0 ] && [ "$(db_unberuehrt)" = 0 ]; echo $?)"
pruef "S1 ... configtest gegen die Pruefkonfiguration" "$(grep -q "sudo -u $(id -un) .*/neu configtest" "$W/spur" && grep -q 'neu configtest --config .*uuo-pruef-headscale' "$W/spur"; echo $?)"
pruef "S1 ... Pruefverzeichnis geraeumt" "$(ls -d "$W"/uuo-pruef-headscale.* >/dev/null 2>&1 && echo 1 || echo 0)"

alt_hs; konf
printf 'import sys\nprint("INF lade")\nprint("FTL noise key")\nsys.exit(1)\n' >"$W/cwd/configtest"
lauf
pruef "S2 configtest lehnt ab: rc 1, Bestand unveraendert" "$([ $RC = 1 ] && [ "$(alt_da)" = 0 ] && [ "$(im_log 'LEHNT')" = 0 ]; echo $?)" "rc=$RC"
configtest_ok

alt_hs; konf
printf 'listen_addr: 127.0.0.1:8080\ndatabase:\n  type: postgres\n  postgres:\n    host: x\n' >"$W/etc/config.yaml"
lauf
pruef "S3 kein SQLite-Pfad: rc 1, Bestand unveraendert" "$([ $RC = 1 ] && [ "$(alt_da)" = 0 ] && [ "$(im_log 'Datenbankpfad aus')" = 0 ]; echo $?)" "rc=$RC"

alt_hs; konf; echo 503 >"$W/health"
lauf
pruef "S4 Health 503 nach dem Tausch: Rollback, alter Stand zurueck" "$([ $RC = 1 ] && [ "$(alt_da)" = 0 ] && [ "$(im_log 'Rollback')" = 0 ]; echo $?)" "rc=$RC"

echo "---"
echo "$ok ok, $rot rot"
[ "$rot" -eq 0 ]
