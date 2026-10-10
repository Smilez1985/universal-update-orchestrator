#!/bin/bash
# test_beispiel_caddy.sh -- templates/beispiele/caddy.conf.example mit der Modulvorlage
# (ROADMAP 8, DESIGN U16).
#
# Aufruf: bash tests/test_beispiel_caddy.sh [vorlage] [beispiel-konf] [original]
#
# T  Trockenlauf: Vorlage + Beispiel laedt dieselbe URL wie das
#    Bestandsmodul (quelle-live/update_caddy.sh, falls vorhanden; sonst
#    wird T uebersprungen und als uebersprungen gemeldet, nicht als gruen)
# S  scharf gegen Attrappen: Erfolg, DNS-Modul fehlt, validate lehnt ab,
#    Modul nach dem Tausch weg -> Rollback
#
# Das "neue caddy" ist python3 (echtes ELF, besteht ist_elf). Aufgerufen als
# `<bin> version`, `<bin> list-modules`, `<bin> validate ...` fuehrt python3
# die gleichnamige Datei im Arbeitsverzeichnis aus -- so antwortet die
# Attrappe auf alle drei Befehle, ohne Compiler.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd -- "$HIER/.." && pwd)"
VORLAGE="${1:-$REPO/templates/modul.sh.template}"
BSP="${2:-$REPO/templates/beispiele/caddy.conf.example}"
ORIG="${3:-${UUO_BESTAND_CADDY:-}}"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-bc.XXXXXX")" || exit 2
[ -n "$W" ] && [ -d "$W" ] || exit 2
trap '[ -n "${BEHALTEN:-}" ] || rm -rf "$W"' EXIT
ELF="$(command -v python3)"; [ -x "$ELF" ] || { echo "python3 fehlt" >&2; exit 2; }

ok=0; rot=0
pruef() { if [ "$2" = "0" ]; then ok=$((ok+1)); echo "ok    $1"; else rot=$((rot+1)); echo "ROT   $1${3:+ -- $3}"; fi; }

ALT=2.11.6; NEU=2.11.7; PROV=testdns

# --- Attrappen ---------------------------------------------------------------
B="$W/bin"; mkdir -p "$B" "$W/api/repos/caddyserver/caddy/releases" "$W/cwd"
printf '#!/bin/sh\n[ "$1" = "-u" ] && shift 2\nexec "$@"\n' >"$B/sudo"
printf '#!/bin/sh\necho "systemctl $*" >>"%s/spur"\ncase "$1" in is-active) exit 0 ;; show) echo ;; esac\nexit 0\n' "$W" >"$B/systemctl"
printf '#!/bin/sh\nexit 0\n' >"$B/sleep"
printf '#!/bin/sh\necho "apt-mark $*" >>"%s/spur"\nexit 0\n' "$W" >"$B/apt-mark"
printf '#!/bin/sh\n[ "$1" = --print-architecture ] && { echo arm64; exit 0; }\nexit 1\n' >"$B/dpkg"
# curl: api.github.com und caddyserver.com auf Dateien, Rest unveraendert
cat >"$B/curl" <<X
#!/bin/bash
a=()
for x in "\$@"; do
    case "\$x" in
        https://api.github.com/*) x="file://$W/api/\${x#https://api.github.com/}" ;;
        https://caddyserver.com/api/download*) echo "\$x" >>"$W/geladen"; x="file://$W/neu-caddy" ;;
    esac
    a+=("\$x")
done
exec $(command -v curl) "\${a[@]}"
X
chmod +x "$B"/*
printf '{"tag_name": "v%s"}\n' "$NEU" >"$W/api/repos/caddyserver/caddy/releases/latest"
cp "$ELF" "$W/neu-caddy"

# python3 <befehl> fuehrt $W/cwd/<befehl> aus
printf 'print("v%s h1:test")\n' "$NEU" >"$W/cwd/version"
printf 'import sys\nsys.exit(0)\n' >"$W/cwd/validate"
module_neu() { printf 'print("http.handlers.file_server")\n%s\n' "$1" >"$W/cwd/list-modules"; }

# Altes caddy: Skript, antwortet je nach Datei
mkdir -p "$W/ziel" "$W/conf" "$W/modules" "$W/backup"
alt_caddy() {
    printf '#!/bin/sh\ncase "$1" in version) echo "v%s h1:alt" ;; list-modules) echo "dns.providers.%s" ;; esac\n' "$ALT" "$PROV" >"$W/ziel/caddy"
    chmod +x "$W/ziel/caddy"
}

cp "$REPO/modules/lib_common.sh" "$W/modules/"
sed -e 's/^# uuo-modul:   <name>/# uuo-modul:   caddy/' -e 's/^# uuo-projekt: <projekt>/# uuo-projekt: test/' \
    "$VORLAGE" >"$W/modules/50-update_caddy.sh"
konf() {  # Beispiel mit Testwerten: Provider, Ziel ins Testverzeichnis
    sed -e "s/<dns-provider>/${PROV}/g" -e "s#^ZIEL=\"/usr/bin/caddy\"#ZIEL=\"$W/ziel/caddy\"#" \
        -e "s#^DIENST_BENUTZER=\"caddy\"#DIENST_BENUTZER=\"$(id -un)\"#" "$BSP" >"$W/conf/caddy.conf"
}
lauf() {  # lauf [VAR=wert ...] -> $RC, Protokoll $W/log
    : >"$W/log"; : >"$W/spur"; : >"$W/geladen"
    ( cd "$W/cwd" && env PATH="$B:$PATH" UUO_MODUL_KONF_DIR="$W/conf" UUO_TMP="$W" LOG_FILE="$W/log" \
        BACKUP_DIR="$W/backup" UPDATEROUTINE_LOG_WIRED=1 DRY_RUN=0 "$@" \
        bash "$W/modules/50-update_caddy.sh" >>"$W/log" 2>&1 ); RC=$?
}
im_log() { grep -q -- "$1" "$W/log"; echo $?; }

[ -s "$BSP" ] || { echo "Beispiel fehlt: $BSP" >&2; exit 2; }
pruef "B0 Beispiel ohne Geraetewerte (Platzhalter <dns-provider>)" \
    "$(grep -q '<dns-provider>' "$BSP" && ! grep -Eq 'duckdns|[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' "$BSP"; echo $?)"

# --- T: Trockenlauf gegen das Bestandsmodul ----------------------------------
url_aus() { sed -n 's/.*TROCKEN wuerde ausfuehren: download *-> *curl -fsSL --max-time 600 \([^ ]*\) -o .*/\1/p' "$1" | head -n1; }
alt_caddy; konf
lauf DRY_RUN=1
cp "$W/log" "$W/log.vorlage"
U_V="$(url_aus "$W/log.vorlage")"
pruef "T1 Vorlage Trockenlauf rc 0, URL gebaut" "$([ $RC = 0 ] && [ -n "$U_V" ]; echo $?)" "rc=$RC"
pruef "T1 ... nichts getauscht" "$(grep -q "v${ALT}" "$W/ziel/caddy"; echo $?)"
if [ -n "$ORIG" ] && [ -r "$ORIG" ]; then
    mkdir -p "$W/orig"; cp "$ORIG" "$W/orig/update_caddy.sh"; cp "$REPO/modules/lib_common.sh" "$W/orig/"
    : >"$W/log.orig"
    ( cd "$W/cwd" && env PATH="$B:$PATH" CADDY_BIN="$W/ziel/caddy" REQUIRED_MODULE="dns.providers.${PROV}" \
        CADDY_URL="https://caddyserver.com/api/download?os=linux&arch=arm64&p=github.com%2Fcaddy-dns%2F${PROV}" \
        LOG_FILE="$W/log.orig" BACKUP_DIR="$W/backup" UPDATEROUTINE_LOG_WIRED=1 DRY_RUN=1 \
        bash "$W/orig/update_caddy.sh" >>"$W/log.orig" 2>&1 ); rc=$?
    U_O="$(url_aus "$W/log.orig")"
    pruef "T2 Bestand Trockenlauf rc 0" "$([ $rc = 0 ] && [ -n "$U_O" ]; echo $?)" "rc=$rc"
    pruef "T3 dieselbe Download-URL wie der Bestand" "$([ -n "$U_V" ] && [ "$U_V" = "$U_O" ]; echo $?)" "Vorlage=$U_V Bestand=$U_O"
else
    echo "UEBERSPRUNGEN T2/T3 -- Bestandsmodul nicht angegeben (UUO_BESTAND_CADDY)"
fi

# --- S: scharf ---------------------------------------------------------------
alt_caddy; konf; module_neu "print(\"dns.providers.${PROV}\")"
lauf
pruef "S1 Erfolg rc 0, neues Binary am Ziel" "$([ $RC = 0 ] && cmp -s "$W/ziel/caddy" "$ELF"; echo $?)" "rc=$RC"
pruef "S1 ... geladen ueber den Build-Dienst mit Fassung" "$(grep -q "version=v${NEU}" "$W/geladen" && grep -q "arch=arm64" "$W/geladen"; echo $?)"
pruef "S1 ... Paket wieder gehalten" "$(grep -q 'apt-mark hold caddy' "$W/spur"; echo $?)"
pruef "S1 ... validate gegen die Caddyfile gelaufen" "$(im_log 'besteht die Pruefung')"

alt_caddy; konf; module_neu 'print("dns.providers.anderes")'
lauf
pruef "S2 DNS-Modul fehlt im neuen Build: rc 1, Bestand unveraendert" "$([ $RC = 1 ] && grep -q "v${ALT}" "$W/ziel/caddy" && [ "$(im_log 'zusatz_pruefung lehnt')" = 0 ]; echo $?)" "rc=$RC"

alt_caddy; konf; module_neu "print(\"dns.providers.${PROV}\")"
printf 'import sys\nprint("Error: adapting config")\nsys.exit(1)\n' >"$W/cwd/validate"
lauf
pruef "S3 validate lehnt ab: rc 1, Bestand unveraendert" "$([ $RC = 1 ] && grep -q "v${ALT}" "$W/ziel/caddy" && [ "$(im_log 'LEHNT')" = 0 ]; echo $?)" "rc=$RC"
printf 'import sys\nsys.exit(0)\n' >"$W/cwd/validate"

# S4: neuer Build hat das Modul, das installierte meldet es danach nicht
alt_caddy; konf; module_neu "print(\"dns.providers.${PROV}\")"
echo 'nach_tausch() { "$ZIEL" list-modules 2>/dev/null | grep -qx "dns.providers.weg"; }' >>"$W/conf/caddy.conf"
lauf
pruef "S4 nach dem Tausch kein Modul: Rollback, alter Stand zurueck" "$([ $RC = 1 ] && grep -q "v${ALT}" "$W/ziel/caddy" && [ "$(im_log 'Rollback')" = 0 ]; echo $?)" "rc=$RC"

echo "---"
echo "$ok ok, $rot rot"
[ "$rot" -eq 0 ]
