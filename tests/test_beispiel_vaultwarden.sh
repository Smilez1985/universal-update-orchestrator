#!/bin/bash
# test_beispiel_vaultwarden.sh -- templates/beispiele/vaultwarden.conf.example
# mit der Modulvorlage (apt + BINAER_QUELLE container, db_sichern_mariadb,
# nach_rueckweg; ROADMAP 8, DESIGN U16).
#
# Aufruf: bash tests/test_beispiel_vaultwarden.sh [vorlage] [beispiel-konf] [original]
#
# T  Trockenlauf gegen das Bestandsmodul (UUO_BESTAND_VAULTWARDEN, sonst
#    T2-T4 uebersprungen und als uebersprungen gemeldet): dasselbe Image,
#    derselbe Tag, dieselbe Architektur, derselbe Dump-Name
# S  scharf gegen Attrappen (Registry, apt, MariaDB): Erfolg, Gate ueber das
#    Binary, Build ohne MariaDB, apt scheitert, Dienst tot -> Rollback
#
# Das "neue vaultwarden" ist python3 (echtes ELF); seine Fassung ist die
# von python3, der apt-Kandidat wird darauf gesetzt.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd -- "$HIER/.." && pwd)"
VORLAGE="${1:-$REPO/templates/modul.sh.template}"
BSP="${2:-$REPO/templates/beispiele/vaultwarden.conf.example}"
ORIG="${3:-${UUO_BESTAND_VAULTWARDEN:-}}"
LIB="${UUO_TEST_LIB:-$REPO/modules/lib_common.sh}"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-bv.XXXXXX")" || exit 2
[ -n "$W" ] && [ -d "$W" ] || exit 2
trap '[ -n "${BEHALTEN:-}" ] || rm -rf "$W"' EXIT
ELF="$(command -v python3)"; [ -x "$ELF" ] || { echo "python3 fehlt" >&2; exit 2; }
PYV="$("$ELF" --version 2>&1 | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -n1)"

ok=0; rot=0
pruef() { if [ "$2" = "0" ]; then ok=$((ok+1)); echo "ok    $1"; else rot=$((rot+1)); echo "ROT   $1${3:+ -- $3}"; fi; }

ALT=1.0.0; GEHEIM='pw-Gk7#x'

# --- Attrappen ---------------------------------------------------------------
B="$W/bin"; mkdir -p "$B" "$W/reg" "$W/ziel" "$W/conf" "$W/modules" "$W/backup" "$W/env"
printf '#!/bin/sh\n[ "$1" = "-u" ] && shift 2\nexec "$@"\n' >"$B/sudo"
cat >"$B/systemctl" <<X
#!/bin/sh
echo "systemctl \$*" >>"$W/spur"
case "\$1" in
    is-active) [ -f "$W/tot" ] && exit 3; exit 0 ;;
    show) case "\$*" in *EnvironmentFiles*) echo "$W/env/vaultwarden.env (ignore_errors=no)" ;; *) echo ;; esac ;;
esac
exit 0
X
printf '#!/bin/sh\nexit 0\n' >"$B/sleep"
printf '#!/bin/sh\necho "apt-mark $*" >>"%s/spur"\nexit 0\n' "$W" >"$B/apt-mark"
printf '#!/bin/sh\n[ "$1" = --print-architecture ] && { cat "%s/arch"; exit 0; }\nexit 1\n' "$W" >"$B/dpkg"
cat >"$B/apt-cache" <<X
#!/bin/sh
printf 'vaultwarden:\n  Installed: %s\n  Candidate: %s\n' "\$(cat $W/apt-inst)" "\$(cat $W/apt-kand)"
X
# apt-get: Paket-Binary (SQLite) ans Ziel, wie das echte Paket; scheitert auf Wunsch
cat >"$B/apt-get" <<X
#!/bin/sh
echo "apt-get \$*" >>"$W/spur"
[ -f "$W/apt-kaputt" ] && exit 100
printf '#!/bin/sh\necho "Vaultwarden %s-paket"\n' "\$(cat $W/apt-kand)" >"$W/ziel/vaultwarden"
chmod +x "$W/ziel/vaultwarden"
exit 0
X
# ldd: das neue Binary (Kopie von python3) ist MariaDB-faehig, ausser bei ohne-mariadb
printf '#!/bin/sh\nif cmp -s "$1" "%s" && [ ! -f "%s/ohne-mariadb" ]; then echo "libmariadb.so.3 => /usr/lib/libmariadb.so.3"; fi\necho "libc.so.6 => /lib/libc.so.6"\n' "$ELF" "$W" >"$B/ldd"
# mariadb-dump: Argumente und Optionsdatei mitschreiben
cat >"$B/mariadb-dump" <<X
#!/bin/sh
echo "mariadb-dump \$*" >>"$W/spur"
for a in "\$@"; do case "\$a" in --defaults-extra-file=*) cp "\${a#*=}" "$W/optionsdatei"; stat -c %a "\${a#*=}" >"$W/optionsrechte" ;; esac; done
[ -f "$W/dump-kaputt" ] && exit 2
# Ein Dump dauert: ohne gemeinsamen Stempel bekaemen Dump und Binary verschiedene
$(command -v sleep) 1.5
echo "CREATE TABLE t (x int);"
X
# curl: Registry auf Dateien
cat >"$B/curl" <<X
#!/bin/bash
a=()
for x in "\$@"; do
    case "\$x" in
        https://auth.docker.io/*) echo "\$x" >>"$W/registry"; x="file://$W/reg/token" ;;
        https://registry-1.docker.io/v2/*) echo "\$x" >>"$W/registry"; r="\${x#https://registry-1.docker.io/v2/}"; x="file://$W/reg/\${r//:/_}" ;;
    esac
    a+=("\$x")
done
exec $(command -v curl) "\${a[@]}"
X
chmod +x "$B"/*

# Registry: Index (amd64 + arm64), Manifest mit zwei Layern, Binary im unteren
registry() {  # registry <tag>
    local t="$1" r="$W/reg/vaultwarden/server"
    mkdir -p "$r/manifests" "$r/blobs" "$W/l1" "$W/l2"
    echo '{"token": "tok"}' >"$W/reg/token"
    printf '{"manifests": [{"digest": "sha256:amd", "platform": {"os": "linux", "architecture": "amd64"}}, {"digest": "sha256:arm", "platform": {"os": "linux", "architecture": "arm64"}}]}\n' >"$r/manifests/$t"
    printf '{"layers": [{"digest": "sha256:l1"}, {"digest": "sha256:l2"}]}\n' >"$r/manifests/sha256_arm"
    printf '{"layers": []}\n' >"$r/manifests/sha256_amd"
    cp "$ELF" "$W/l1/vaultwarden"; mkdir -p "$W/l2/web-vault"; echo x >"$W/l2/web-vault/index.html"
    ( cd "$W/l1" && tar cf "$r/blobs/sha256_l1" vaultwarden )
    ( cd "$W/l2" && tar cf "$r/blobs/sha256_l2" web-vault )
}
alt_vw() {
    printf '#!/bin/sh\necho "Vaultwarden %s"\n' "$ALT" >"$W/ziel/vaultwarden"; chmod +x "$W/ziel/vaultwarden"
    printf 'ROCKET_PORT=8000\nDATABASE_URL=mysql://vw:%s@db.example.net:3307/vaultwarden\n' "$GEHEIM" >"$W/env/vaultwarden.env"
    echo arm64 >"$W/arch"; echo "${ALT}-dietpi1" >"$W/apt-inst"; echo "1:${PYV}-dietpi1" >"$W/apt-kand"
    rm -f "$W/tot" "$W/apt-kaputt" "$W/ohne-mariadb" "$W/dump-kaputt" "$W/optionsdatei"
    rm -f "$W"/backup/*; registry "$PYV"
}

cp "$LIB" "$W/modules/lib_common.sh"
sed -e 's/^# uuo-modul:   <name>/# uuo-modul:   vaultwarden/' -e 's/^# uuo-projekt: <projekt>/# uuo-projekt: test/' \
    "$VORLAGE" >"$W/modules/50-update_vaultwarden.sh"
konf() {
    sed -e "s#^ZIEL=\"/opt/vaultwarden/vaultwarden\"#ZIEL=\"$W/ziel/vaultwarden\"#" \
        -e "s#^VW_ENV=\".*\"#VW_ENV=\"$W/env/vaultwarden.env\"#" \
        -e "s#^HEALTH_URL=.*#HEALTH_URL=\"\"#" \
        -e "s#^DIENST_BENUTZER=\"vaultwarden\"#DIENST_BENUTZER=\"$(id -un)\"#" "$BSP" >"$W/conf/vaultwarden.conf"
}
lauf() {
    : >"$W/log"; : >"$W/spur"; : >"$W/registry"
    ( cd "$W" && env PATH="$B:$PATH" UUO_MODUL_KONF_DIR="$W/conf" UUO_TMP="$W" LOG_FILE="$W/log" \
        BACKUP_DIR="$W/backup" UPDATEROUTINE_LOG_WIRED=1 DRY_RUN=0 "$@" \
        bash "$W/modules/50-update_vaultwarden.sh" >>"$W/log" 2>&1 ); RC=$?
}
im_log() { grep -q -- "$1" "$W/log"; echo $?; }
alt_da() { grep -q "Vaultwarden ${ALT}" "$W/ziel/vaultwarden"; echo $?; }
neu_da() { cmp -s "$W/ziel/vaultwarden" "$ELF"; echo $?; }
# Den Stempel setzt die Vorlage selbst (scharf); gesucht wird der Dump
dump_pfad() { ls "$W"/backup/vaultwarden-db.*.sql.gz 2>/dev/null | head -n1; }
stempel() { local b="${1##*/}"; b="${b#vaultwarden-db.}"; b="${b#vaultwarden.}"; printf %s "${b%.sql.gz}"; }

[ -s "$BSP" ] || { echo "Beispiel fehlt: $BSP" >&2; exit 2; }
pruef "B0 Beispiel ohne Geraetewerte (keine Adresse ausser 127.0.0.1, kein Kennwort)" \
    "$(! grep -Ev '127\.0\.0\.1' "$BSP" | grep -Eq '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+|mysql://' ; echo $?)"

# --- T: Trockenlauf ------------------------------------------------------------
alt_vw; konf; echo "1.37.5-dietpi1" >"$W/apt-kand"
lauf DRY_RUN=1 BACKUP_STAMP=20261011-010101; cp "$W/log" "$W/log.vorlage"
holen_aus() { sed -n 's/.*TROCKEN wuerde holen: \([^ ]*\) (\(linux\/[a-z0-9]*\)).*/\1 \2/p' "$1" | head -n1; }
dump_aus() { sed -n 's/.*TROCKEN wuerde sichern: .* -> .*\/\(vaultwarden-db\.[^ ]*\)$/\1/p' "$1" | head -n1; }
H_V="$(holen_aus "$W/log.vorlage")"; D_V="$(dump_aus "$W/log.vorlage")"
pruef "T1 Vorlage Trockenlauf rc 0, Image und Dump benannt" "$([ $RC = 0 ] && [ "$H_V" = "vaultwarden/server:1.37.5 linux/arm64" ] && [ -n "$D_V" ]; echo $?)" "rc=$RC holen='$H_V' dump='$D_V'"
pruef "T1 ... nichts getauscht, kein Dump, kein Kennwort im Protokoll" "$([ "$(alt_da)" = 0 ] && [ -z "$(dump_pfad)" ] && ! grep -qF "$GEHEIM" "$W/log"; echo $?)"
if [ -n "$ORIG" ] && [ -r "$ORIG" ]; then
    mkdir -p "$W/orig"; cp "$ORIG" "$W/orig/update_vaultwarden.sh"; cp "$LIB" "$W/orig/lib_common.sh"
    : >"$W/log.orig"
    ( cd "$W" && env PATH="$B:$PATH" VW_BIN="$W/ziel/vaultwarden" LOG_FILE="$W/log.orig" BACKUP_DIR="$W/backup" \
        UPDATEROUTINE_LOG_WIRED=1 DRY_RUN=1 BACKUP_STAMP=20261011-010101 \
        bash "$W/orig/update_vaultwarden.sh" >>"$W/log.orig" 2>&1 ); rc=$?
    H_O="$(holen_aus "$W/log.orig")"; D_O="$(dump_aus "$W/log.orig")"
    pruef "T2 Bestand Trockenlauf rc 0" "$([ $rc = 0 ] && [ -n "$H_O" ]; echo $?)" "rc=$rc"
    pruef "T3 dasselbe Image, derselbe Tag, dieselbe Architektur" "$([ "$H_V" = "$H_O" ]; echo $?)" "Vorlage='$H_V' Bestand='$H_O'"
    pruef "T4 derselbe Name fuer den Datenbank-Dump" "$([ -n "$D_V" ] && [ "$D_V" = "$D_O" ]; echo $?)" "Vorlage='$D_V' Bestand='$D_O'"
else
    echo "UEBERSPRUNGEN T2-T4 -- Bestandsmodul nicht angegeben (UUO_BESTAND_VAULTWARDEN)"
fi

# --- S: scharf ---------------------------------------------------------------
alt_vw; konf; lauf
pruef "S1 Erfolg rc 0, Binary aus dem Image am Ziel (nicht das Paket-Binary)" "$([ $RC = 0 ] && [ "$(neu_da)" = 0 ]; echo $?)" "rc=$RC"
pruef "S1 ... arm64 aus dem Index gewaehlt, Binary aus dem unteren Layer" "$(grep -q 'manifests/sha256:arm' "$W/registry" && ! grep -q 'sha256:amd' "$W/registry" && grep -q 'blobs/sha256:l1' "$W/registry"; echo $?)"
pruef "S1 ... Tag = apt-Kandidat ohne Epoche und Revision" "$(grep -q "manifests/${PYV}\$" "$W/registry"; echo $?)"
dump="$(dump_pfad)"; bin_bak="$(ls "$W"/backup/vaultwarden.[0-9]* 2>/dev/null | head -n1)"
pruef "S1 ... Datenbank gesichert, gzip lesbar, Stempel wie das Binary" "$([ -n "$dump" ] && gzip -t "$dump" 2>/dev/null && [ -n "$bin_bak" ] && [ "$(stempel "$dump")" = "$(stempel "$bin_bak")" ]; echo $?)" "dump=${dump##*/} binary=${bin_bak##*/}"
pruef "S1 ... Kennwort nur in der Optionsdatei (0600), nie als Argument" "$(grep -qF "password=${GEHEIM}" "$W/optionsdatei" && [ "$(cat "$W/optionsrechte")" = 600 ] && ! grep -qF "$GEHEIM" "$W/spur" && ! grep -qF "$GEHEIM" "$W/log"; echo $?)"
pruef "S1 ... Host, Port, Datenbank aus der URL" "$(grep -qx 'host=db.example.net' "$W/optionsdatei" && grep -qx 'port=3307' "$W/optionsdatei" && grep -q -- '--databases vaultwarden' "$W/spur"; echo $?)"
# Reihenfolge: apt, dann erneut stoppen, dann starten (Postinst kann neu gestartet haben)
folge="$(grep -nE '^(apt-get install|systemctl (stop|start))' "$W/spur" | sed 's/^[0-9]*://' | tr '\n' '|')"
pruef "S1 ... stop, apt, stop, start" "$([ "$folge" = "systemctl stop vaultwarden|apt-get install --only-upgrade -y vaultwarden|systemctl stop vaultwarden|systemctl start vaultwarden|" ]; echo $?)" "folge=$folge"
pruef "S1 ... Paket wieder gehalten" "$(grep -q 'apt-mark hold vaultwarden' "$W/spur"; echo $?)"

# S2 Gate ueber das Binary: Paket schon neu (frueherer Rollback), Binary alt -> Update laeuft
alt_vw; konf; echo "1:${PYV}-dietpi1" >"$W/apt-inst"; lauf
pruef "S2 Paket neu, Binary alt: Update laeuft trotzdem" "$([ $RC = 0 ] && [ "$(neu_da)" = 0 ]; echo $?)" "rc=$RC"
# S2b Binary schon auf der Fassung -> nichts zu tun
alt_vw; konf; cp "$ELF" "$W/ziel/vaultwarden"; lauf
pruef "S2 Binary schon aktuell: rc 0, nichts geladen, kein Dump" "$([ $RC = 0 ] && [ "$(im_log 'nichts zu tun')" = 0 ] && [ ! -s "$W/registry" ] && [ -z "$(dump_pfad)" ]; echo $?)" "rc=$RC"

alt_vw; konf; touch "$W/ohne-mariadb"; lauf
pruef "S3 Build ohne MariaDB: rc 1, Bestand unveraendert, kein apt" "$([ $RC = 1 ] && [ "$(alt_da)" = 0 ] && [ "$(im_log 'kennt kein MariaDB')" = 0 ] && ! grep -q 'apt-get install' "$W/spur"; echo $?)" "rc=$RC"

alt_vw; konf; touch "$W/dump-kaputt"; lauf
pruef "S4 Dump scheitert: rc 1, nichts geladen, Bestand unveraendert" "$([ $RC = 1 ] && [ "$(alt_da)" = 0 ] && [ ! -s "$W/registry" ] && [ -z "$(dump_pfad)" ]; echo $?)" "rc=$RC"

alt_vw; konf; touch "$W/apt-kaputt"; lauf
pruef "S5 apt scheitert: Rollback, kein Ueberlagern, rc 1 (Entscheidung 11.10.)" "$([ $RC = 1 ] && [ "$(alt_da)" = 0 ] && [ "$(im_log 'apt-Upgrade fehlgeschlagen -- Rollback')" = 0 ]; echo $?)" "rc=$RC"
pruef "S5 ... Hinweis auf den Dump (nach_rueckweg)" "$(d="$(dump_pfad)"; [ -n "$d" ] && grep -q "zcat ${d}" "$W/log"; echo $?)"

alt_vw; konf; touch "$W/tot"; lauf
pruef "S6 Dienst tot: Rollback auf das alte Binary, Dump-Hinweis" "$([ $RC = 1 ] && [ "$(alt_da)" = 0 ] && d="$(dump_pfad)" && [ -n "$d" ] && grep -q "zcat ${d}" "$W/log"; echo $?)" "rc=$RC"

alt_vw; konf; echo armhf >"$W/arch"; lauf
pruef "S7 Architektur ohne Abbildung: rc 1, Meldung, unveraendert" "$([ $RC = 1 ] && [ "$(alt_da)" = 0 ] && [ "$(im_log 'Architektur armhf: keine Abbildung')" = 0 ]; echo $?)" "rc=$RC"

echo "---"
echo "$ok ok, $rot rot"
[ "$rot" -eq 0 ]
