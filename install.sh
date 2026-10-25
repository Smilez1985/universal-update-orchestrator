#!/bin/bash
# install.sh -- Installer und Uninstaller von uuo (DESIGN §9, U11-U13)
#
# Aufruf:
#   install.sh [--dry-run] [--home DIR] [--conf DATEI] [--ziel smb|usb|lokal]
#   install.sh --ziel-neu [--ziel ...]   Sicherungsziel neu waehlen (U17)
#   install.sh --uninstall [--bestand-zurueck] [--dry-run]
#   install.sh --wurzel DIR ...   alle Systempfade unter DIR (fuer Tests)
#
# Idempotent: ein zweiter Lauf aendert nichts. Ein vorgefundener Bestand
# (update_orchestrator.sh ohne uuo) wird uebernommen (migrate_from pre-uuo).
# Jeder Lauf schreibt ein Protokoll nach $UUO_STATE/logs/.
#
# Exitcodes: 0 fertig, 1 gescheitert (bei der Uebernahme: Rueckweg gelaufen),
#            2 Aufruf- oder Umgebungsfehler, nichts geaendert.
#
# Sicherungsziel (DESIGN U17), nur wenn /etc/backup/fullbackup.conf fehlt
# oder mit --ziel-neu. Am Terminal wird gefragt; sonst kommen die Angaben
# aus der Umgebung. Es gibt keine Vorgabe fuer das Ziel.
#   smb:   UUO_ZIEL_HOST, UUO_ZIEL_FREIGABE, UUO_ZIEL_CRED (vorhandene
#          Zugangsdatei, 0600). Das Passwort nie ueber die Umgebung.
#   usb:   UUO_ZIEL_UUID (Dateisystem-UUID, lsblk -o NAME,UUID)
#   lokal: UUO_ZIEL_VERZ (vorhandenes Verzeichnis)
#   wahlweise UUO_ZIEL_ORDNER (Ordner im Ziel, Vorgabe uuo-sicherung)

set -uo pipefail
shopt -u patsub_replacement 2>/dev/null || true   # '&' im Ersatztext woertlich

REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
STEMPEL="$(date '+%Y%m%d-%H%M%S')"

# --- Argumente -------------------------------------------------------------
DRY=0; UNINSTALL=0; ZURUECK=0; WURZEL=""; ARG_HOME=""; ARG_CONF=""; ARG_ZIEL=""; ZIEL_NEU=0; ZIEL_FRAGEN=""
while [ $# -gt 0 ]; do
    case "$1" in
        --dry-run)          DRY=1 ;;
        --uninstall)        UNINSTALL=1 ;;
        --bestand-zurueck)  ZURUECK=1 ;;
        --home)             shift; ARG_HOME="${1:-}" ;;
        --home=*)           ARG_HOME="${1#--home=}" ;;
        --conf)             shift; ARG_CONF="${1:-}" ;;
        --conf=*)           ARG_CONF="${1#--conf=}" ;;
        --wurzel)           shift; WURZEL="${1:-}" ;;
        --ziel)             shift; ARG_ZIEL="${1:-}" ;;
        --ziel=*)           ARG_ZIEL="${1#--ziel=}" ;;
        --ziel-neu)         ZIEL_NEU=1 ;;
        --ziel-fragen)      ZIEL_FRAGEN=1 ;;   # fragen, auch ohne Terminal (Tests)
        --wurzel=*)         WURZEL="${1#--wurzel=}" ;;
        -h|--help)          sed -n '2,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *)                  echo "install.sh: unbekanntes Argument: $1" >&2; exit 2 ;;
    esac
    shift
done
[ -n "$WURZEL" ] && WURZEL="${WURZEL%/}"
[ "$ZURUECK" = 1 ] && [ "$UNINSTALL" = 0 ] && { echo "install.sh: --bestand-zurueck nur mit --uninstall" >&2; exit 2; }
[ -z "$ARG_CONF" ] || [ -r "$ARG_CONF" ] || { echo "install.sh: --conf nicht lesbar: $ARG_CONF" >&2; exit 2; }
case "$ARG_ZIEL" in ""|smb|usb|lokal) ;; *) echo "install.sh: --ziel smb, usb oder lokal, nicht: $ARG_ZIEL" >&2; exit 2 ;; esac
R() { printf '%s%s' "$WURZEL" "$1"; }   # Systempfad, ggf. unter --wurzel

# --- Protokoll -------------------------------------------------------------
PROTO=""; LOGPUFFER=""
p()    { local z; z="$(date '+%Y-%m-%d %H:%M:%S') - [INSTALL] $*"; echo "$z"
         if [ -n "$PROTO" ]; then echo "$z" >>"$PROTO"; else LOGPUFFER+="$z"$'\n'; fi; }
warn() { p "WARNUNG $*"; }
fehl() { p "FEHLER $*"; }
proto_oeffnen() {  # proto_oeffnen <verzeichnis>
    local d="$1"
    if [ "$DRY" = 1 ] || ! mkdir -p "$d" 2>/dev/null; then
        d="${TMPDIR:-/tmp}"; [ -d "$d" ] && [ -w "$d" ] || d=/tmp
    fi
    PROTO="$d/install-${STEMPEL}.log"
    if ! printf '%s' "$LOGPUFFER" >>"$PROTO" 2>/dev/null; then PROTO=""; return 1; fi
    LOGPUFFER=""
}

# --- Konfiguration: Vorgaben < /etc/uuo/uuo.conf < --conf < Umgebung < --home
VARS="UUO_HOME UUO_STATE UUO_LOG_FILE UUO_BACKUP_DIR UUO_TMP UUO_LOCK UUO_ZEITPLAN UUO_BENUTZER UUO_MITGELIEFERT"
for v in $VARS; do eval "UMG_$v=\"\${$v-}\""; unset "$v"; done
KONF="$(R /etc/uuo/uuo.conf)"
ALT_HOME=""
if [ -r "$KONF" ]; then
    ALT_HOME="$(UUO_HOME=""; . "$KONF" >/dev/null 2>&1; printf '%s' "${UUO_HOME:-}")"
    # shellcheck source=/dev/null
    . "$KONF"
fi
# shellcheck source=/dev/null
[ -n "$ARG_CONF" ] && . "$ARG_CONF"
for v in $VARS; do eval "[ -n \"\$UMG_$v\" ] && $v=\"\$UMG_$v\""; done
[ -n "$ARG_HOME" ] && UUO_HOME="$ARG_HOME"
if [ -z "${UUO_HOME:-}" ]; then
    if [ -f "$(R /home/dietpi/scripts/update_orchestrator.sh)" ]; then UUO_HOME=/home/dietpi/scripts
    else UUO_HOME=/opt/uuo; fi
fi
UUO_HOME="${UUO_HOME%/}"
UUO_STATE="${UUO_STATE:-/var/lib/uuo}"
UUO_LOG_FILE="${UUO_LOG_FILE:-/mnt/dietpi_userdata/logs/dietpi_safe_sync.log}"
UUO_BACKUP_DIR="${UUO_BACKUP_DIR:-/var/backups/manual_bins}"
UUO_STATE_VORGABE="${UUO_STATE:-/var/lib/uuo}"
UUO_TMP="${UUO_TMP:-${UUO_STATE_VORGABE%/}/tmp}"
UUO_LOCK="${UUO_LOCK:-/tmp/updateroutine.lock}"
UUO_ZEITPLAN="${UUO_ZEITPLAN:-0 21 * * 5}"
if [ -z "${UUO_BENUTZER:-}" ]; then
    if [ -d "$(R "$UUO_HOME")" ]; then UUO_BENUTZER="$(stat -c %U "$(R "$UUO_HOME")" 2>/dev/null)"; fi
    [ -z "${UUO_BENUTZER:-}" ] || [ "$UUO_BENUTZER" = UNKNOWN ] && UUO_BENUTZER=""
    [ -z "$UUO_BENUTZER" ] && { id dietpi >/dev/null 2>&1 && UUO_BENUTZER=dietpi || UUO_BENUTZER=root; }
fi
UUO_MITGELIEFERT_GESETZT="${UUO_MITGELIEFERT:+1}"
UUO_MITGELIEFERT="${UUO_MITGELIEFERT:-fullbackup system pishrink}"
GRUPPE="$(id -gn "$UUO_BENUTZER" 2>/dev/null || echo "$UUO_BENUTZER")"

H="$(R "$UUO_HOME")"; S="$(R "$UUO_STATE")"
MANIFEST="$S/manifest"
# Pruefsummen dessen, was der Installer geschrieben hat (sha256, Pfad ohne
# Wurzel). Daran erkennt der naechste Lauf, ob eine Datei vor Ort seither
# veraendert wurde -- die Fassung im Kopf sagt das nicht (U11).
PRUEFSUMMEN="$S/pruefsummen"
ICH_ROOT=0; [ "$(id -u)" = 0 ] && ICH_ROOT=1

# --- Hilfen ----------------------------------------------------------------
declare -a NEU_MANIFEST=()
merke() { NEU_MANIFEST+=("$1 $2"); }   # merke <art> <pfad ohne Wurzel>
declare -A NEU_SUMME=()
summe() { sha256sum -- "$1" 2>/dev/null | cut -d' ' -f1; }
gemerkte_summe() {  # gemerkte_summe <pfad ohne Wurzel> -> sha oder leer
    [ -r "$PRUEFSUMMEN" ] || return 0
    awk -v p="$1" '$2 == p {s = $1} END {if (s) print s}' "$PRUEFSUMMEN"
}

kopf_wert() {  # kopf_wert <datei> <schluessel>
    head -n 20 -- "$1" 2>/dev/null \
        | sed -n "s/^#[[:space:]]*uuo-$2:[[:space:]]*\([^[:space:]]*\).*/\1/p" | head -n1
}
name_aus_datei() { local b="${1##*/}"; b="${b%.sh}"; b="${b#[0-9][0-9]-}"; b="${b#update_}"; echo "$b"; }
aelter() {  # aelter <a> <b>: ist Fassung a echt aelter als b?
    [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n1)" = "$1" ]
}
fuellen() {  # fuellen <vorlage> -> stdout, Platzhalter @X@ ersetzt
    local t; t="$(cat -- "$1")" || return 1
    t="${t//@UUO_HOME@/$UUO_HOME}";       t="${t//@UUO_STATE@/$UUO_STATE}"
    t="${t//@UUO_LOG_FILE@/$UUO_LOG_FILE}"; t="${t//@UUO_BACKUP_DIR@/$UUO_BACKUP_DIR}"
    t="${t//@UUO_TMP@/$UUO_TMP}";         t="${t//@UUO_LOCK@/$UUO_LOCK}"
    t="${t//@UUO_ZEITPLAN@/$UUO_ZEITPLAN}"; t="${t//@UUO_BENUTZER@/$UUO_BENUTZER}"
    t="${t//@UUO_GRUPPE@/$GRUPPE}";       t="${t//@UUO_MITGELIEFERT@/$UUO_MITGELIEFERT}"
    t="${t//@UUO_CONF@/\/etc\/uuo\/uuo.conf}"
    case "$t" in *@UUO_*@*) echo "Platzhalter offen in $1" >&2; return 1 ;; esac
    printf '%s\n' "$t"
}

AENDERUNGEN=0
# lege <ziel> <quelle> <modus> <besitzer|-> [art]: schreibt nur bei anderem
# Inhalt, ueber Nebendatei + mv (U8), und prueft das Ergebnis per cmp.
lege() {
    local ziel="$1" quelle="$2" modus="$3" bes="$4" art="${5:-datei}" d
    d="$(dirname -- "$ziel")"
    merke "$art" "${ziel#"$WURZEL"}"
    if [ -f "$ziel" ] && cmp -s -- "$quelle" "$ziel"; then
        NEU_SUMME["${ziel#"$WURZEL"}"]="$(summe "$ziel")"
        p "    unveraendert  ${ziel#"$WURZEL"}"; return 0
    fi
    if [ "$DRY" = 1 ]; then
        p "    WUERDE $([ -e "$ziel" ] && echo ersetzen || echo anlegen)  ${ziel#"$WURZEL"}"; return 0
    fi
    mkdir -p -- "$d" || { fehl "Verzeichnis nicht anlegbar: $d"; return 1; }
    cp -- "$quelle" "$ziel.uuo-neu" && chmod "$modus" "$ziel.uuo-neu" || { rm -f -- "$ziel.uuo-neu"; fehl "nicht schreibbar: $ziel"; return 1; }
    [ "$ICH_ROOT" = 1 ] && [ "$bes" != - ] && chown "$bes" "$ziel.uuo-neu"
    mv -f -- "$ziel.uuo-neu" "$ziel" || { rm -f -- "$ziel.uuo-neu"; fehl "mv gescheitert: $ziel"; return 1; }
    cmp -s -- "$quelle" "$ziel" || { fehl "nach dem Schreiben abweichend: $ziel"; return 1; }
    NEU_SUMME["${ziel#"$WURZEL"}"]="$(summe "$ziel")"
    p "    geschrieben   ${ziel#"$WURZEL"}"; AENDERUNGEN=$((AENDERUNGEN + 1))
}
lege_text() {  # lege_text <ziel> <modus> <besitzer> <art> <text>
    local t; t="$(mktemp "${TMPDIR:-/tmp}/uuo-inst.XXXXXX" 2>/dev/null)" || t="$(mktemp /tmp/uuo-inst.XXXXXX)" || { fehl "mktemp"; return 1; }
    [ -n "$t" ] && [ -f "$t" ] || { fehl "mktemp lieferte keine Datei"; return 1; }
    printf '%s\n' "$5" >"$t"
    [ -s "$t" ] || { rm -f -- "$t"; fehl "leerer Inhalt fuer $1"; return 1; }
    lege "$1" "$t" "$2" "$3" "$4"; local rc=$?; rm -f -- "$t"; return $rc
}
loesche() {  # loesche <pfad mit Wurzel>
    [ -e "$1" ] || [ -L "$1" ] || return 0
    if [ "$DRY" = 1 ]; then p "    WUERDE entfernen  ${1#"$WURZEL"}"; return 0; fi
    rm -f -- "$1" && p "    entfernt      ${1#"$WURZEL"}"
}
als_benutzer() {  # als_benutzer <befehl...>: wie der Cron-Lauf
    if [ "$ICH_ROOT" = 1 ] && [ -z "$WURZEL" ] && [ "$UUO_BENUTZER" != root ]; then
        if command -v runuser >/dev/null 2>&1; then runuser -u "$UUO_BENUTZER" -- "$@"
        else su -s /bin/bash "$UUO_BENUTZER" -c "$(printf '%q ' "$@")"; fi
    else "$@"; fi
}
manifest_schreiben() {
    [ "$DRY" = 1 ] && return 0
    mkdir -p "$S" || return 1
    { [ -r "$MANIFEST" ] && cat -- "$MANIFEST"; printf '%s\n' "${NEU_MANIFEST[@]}"; } \
        | awk 'NF && !seen[$0]++' >"$MANIFEST.neu" && mv -f "$MANIFEST.neu" "$MANIFEST"
    [ -s "$MANIFEST" ] || { fehl "Manifest leer: $MANIFEST"; return 1; }
    local k t
    t="$PRUEFSUMMEN.neu"
    { [ -r "$PRUEFSUMMEN" ] && awk 'NF == 2' "$PRUEFSUMMEN"
      for k in "${!NEU_SUMME[@]}"; do printf '%s %s\n' "${NEU_SUMME[$k]}" "$k"; done; } \
        | awk '{last[$2] = $1} END {for (p in last) print last[p], p}' | LC_ALL=C sort -k2 >"$t" \
        && mv -f "$t" "$PRUEFSUMMEN"
    # Ergebnis pruefen, nicht den Exitcode: steht jede geschriebene Datei drin?
    for k in "${!NEU_SUMME[@]}"; do
        [ "$(gemerkte_summe "$k")" = "${NEU_SUMME[$k]}" ] || { fehl "Pruefsumme nicht gemerkt: $k"; return 1; }
    done
}

# --- Vorpruefung -----------------------------------------------------------
proto_oeffnen "$S/logs" || true
p "=== uuo install.sh $(head -n1 "$REPO/VERSION" 2>/dev/null) -- $([ "$UNINSTALL" = 1 ] && echo Deinstallation || echo Installation)$([ "$DRY" = 1 ] && echo ', TROCKENLAUF') ==="
p "    Zeitzone $(date +%Z%z), Rechner $(hostname 2>/dev/null), $(. /etc/os-release 2>/dev/null && echo "${PRETTY_NAME:-?}"), Aufrufer $(id -un)"
p "    UUO_HOME=$UUO_HOME UUO_STATE=$UUO_STATE Benutzer=$UUO_BENUTZER:$GRUPPE${WURZEL:+ Wurzel=$WURZEL}"
p "    Protokoll ${PROTO:-(nur Konsole)}"

if [ "$DRY" = 0 ] && [ "$ICH_ROOT" = 0 ] && [ -z "$WURZEL" ]; then
    fehl "root noetig (oder --dry-run)"; exit 2
fi
fehlt=""
for w in bash flock find sort sed awk cmp stat head sha256sum; do command -v "$w" >/dev/null 2>&1 || fehlt+=" $w"; done
command -v runuser >/dev/null 2>&1 || command -v su >/dev/null 2>&1 || fehlt+=" runuser/su"
[ -z "$fehlt" ] || { fehl "Werkzeuge fehlen:$fehlt -- nichts geaendert"; exit 2; }
id "$UUO_BENUTZER" >/dev/null 2>&1 || { fehl "Benutzer $UUO_BENUTZER gibt es nicht -- nichts geaendert"; exit 2; }
for f in uuo VERSION modules/lib_common.sh templates/uuo.cron.template templates/uuo-meldung.sh \
         templates/uuo.conf.example templates/uuo.logrotate.template templates/kurzbefehle.sh \
         templates/uuo-aufraeumen.sh templates/uuo-herunterfahren.sh; do
    [ -s "$REPO/$f" ] || { fehl "Repo unvollstaendig: $f fehlt -- nichts geaendert"; exit 2; }
done

repo_modul() {  # repo_modul <name> -> Pfad des mitgelieferten Moduls
    local f n=""
    for f in "$REPO"/modules/[0-9][0-9]-*.sh; do
        [ -f "$f" ] || continue
        [ "$(kopf_wert "$f" modul)" = "$1" ] && { [ -z "$n" ] || return 1; n="$f"; }
    done
    [ -n "$n" ] && printf '%s' "$n"
}
vor_ort() {  # vor_ort <name> -> erkannte Moduldatei(en) in $H/modules
    local f b n
    for f in "$H"/modules/[0-9][0-9]-*.sh; do
        [ -f "$f" ] || continue
        b="${f##*/}"; [[ "$b" =~ ^[0-9]{2}-[a-z0-9_-]+\.sh$ ]] || continue
        n="$(kopf_wert "$f" modul)"; [ -n "$n" ] || n="$(name_aus_datei "$f")"
        [ "$n" = "$1" ] && printf '%s\n' "$f"
    done
}

# ============================== Deinstallation =============================
if [ "$UNINSTALL" = 1 ]; then
    [ -r "$MANIFEST" ] || warn "kein Manifest ($MANIFEST) -- entferne nur, was den uuo-Kopf traegt"
    [ "$DRY" = 1 ] || [ -d "$H" ] || { fehl "UUO_HOME $UUO_HOME fehlt"; exit 1; }
    if [ "$ZURUECK" = 1 ]; then
        b="$(ls -1d "$S"/vor-uuo-* 2>/dev/null | LC_ALL=C sort | tail -n1)"
        [ -n "$b" ] && [ -f "$b/update_orchestrator.sh" ] && [ -d "$b/modules" ] \
            || { fehl "keine Sicherung vor-uuo-* mit Bestand in $S -- nichts geaendert"; exit 1; }
        p "--- Bestand zurueck aus ${b#"$WURZEL"}"
        if [ "$DRY" = 1 ]; then
            p "    WUERDE modules/ ersetzen (aktuell nach $UUO_STATE/nach-uuo-$STEMPEL/), update_orchestrator.sh und Cron zurueckholen"
        else
            mkdir -p "$S/nach-uuo-$STEMPEL" && cp -a "$H/modules" "$S/nach-uuo-$STEMPEL/" \
                || { fehl "aktueller Stand nicht sicherbar -- nichts geaendert"; exit 1; }
            rm -rf -- "$H/modules.uuo-zurueck" && cp -a "$b/modules" "$H/modules.uuo-zurueck" \
                && rm -rf -- "$H/modules" && mv -- "$H/modules.uuo-zurueck" "$H/modules" \
                || { fehl "modules/ nicht zurueckgeholt -- Stand in $S/nach-uuo-$STEMPEL"; exit 1; }
            cp -p -- "$b/update_orchestrator.sh" "$H/update_orchestrator.sh.uuo-neu" \
                && mv -f -- "$H/update_orchestrator.sh.uuo-neu" "$H/update_orchestrator.sh" || fehl "Orchestrator nicht zurueck"
            if [ -f "$b/cron.dietpi-updateroutine" ]; then
                cp -p -- "$b/cron.dietpi-updateroutine" "$(R /etc/cron.d/dietpi-updateroutine)" || fehl "Cron nicht zurueck"
            fi
            for bb in "$b"/befehle/*; do
                [ -f "$bb" ] || continue
                cp -p -- "$bb" "$(R /usr/local/bin)/${bb##*/}.uuo-neu" && mv -f -- "$(R /usr/local/bin)/${bb##*/}.uuo-neu" "$(R /usr/local/bin)/${bb##*/}" \
                    && p "    zurueck: /usr/local/bin/${bb##*/}" || fehl "Befehl ${bb##*/} nicht zurueck"
            done
            n1="$(find "$b/modules" -type f | wc -l)"; n2="$(find "$H/modules" -type f | wc -l)"
            [ "$n1" = "$n2" ] || fehl "modules/: $n2 Dateien statt $n1"
            p "    zurueck: $n2 Dateien in modules/, update_orchestrator.sh, Cron"
        fi
    else
        p "--- Module"
        for f in "$H"/modules/[0-9][0-9]-*.sh; do
            [ -f "$f" ] || continue
            if [ "$(kopf_wert "$f" projekt)" = uuo ]; then loesche "$f"
            else p "    bleibt (Projekt $(kopf_wert "$f" projekt | sed 's/^$/ohne Kopf/')): ${f##*/}"; fi
        done
        rest=0
        for f in "$H"/modules/[0-9][0-9]-*.sh; do [ -f "$f" ] && [ "$(kopf_wert "$f" projekt)" != uuo ] && rest=$((rest+1)); done
        if [ "$rest" -gt 0 ]; then p "    lib_common.sh bleibt: $rest Modul(e) anderer Projekte binden sie ein"
        else loesche "$H/modules/lib_common.sh"; fi
    fi
    if [ "$ZURUECK" = 0 ] && [ -r "$MANIFEST" ]; then
        while read -r art pf; do
            [ "$art" = befehl ] && [ -f "$(R "$pf")" ] && head -n 3 -- "$(R "$pf")" | grep -q '# uuo-weiterleiter' && loesche "$(R "$pf")"
        done <"$MANIFEST"
    fi
    p "--- Programm, Cron, Anmeldung, logrotate"
    for z in "$H/uuo" "$H/VERSION" "$(R /usr/local/bin/uuo)" "$(R /etc/cron.d/uuo)" \
             "$(R /etc/bashrc.d/uuo-meldung.sh)" "$(R /etc/profile.d/uuo-meldung.sh)" "$(R /etc/logrotate.d/uuo)" \
             "$(R /etc/bashrc.d/uuo-kurzbefehle.sh)" "$(R /etc/profile.d/uuo-kurzbefehle.sh)"; do
        loesche "$z"
    done
    for f in "$H"/templates/*; do [ -f "$f" ] && [ -f "$REPO/templates/${f##*/}" ] && loesche "$f"; done
    [ "$DRY" = 1 ] || rmdir -- "$H/templates" 2>/dev/null || true
    if [ "$ZURUECK" = 0 ] && [ -f "$H/update_orchestrator.sh" ] && head -n 3 "$H/update_orchestrator.sh" | grep -q '# uuo-weiterleiter'; then
        loesche "$H/update_orchestrator.sh"
    fi
    p "--- bleibt stehen: /etc/uuo/uuo.conf, $UUO_STATE (Protokolle, Sicherungen, Manifest), $UUO_LOG_FILE, $UUO_BACKUP_DIR"
    [ "$ZURUECK" = 0 ] && ls -d "$S"/vor-uuo-* >/dev/null 2>&1 && p "    Ein Bestand vor uuo liegt in $UUO_STATE/vor-uuo-*: zurueckholen mit --uninstall --bestand-zurueck"
    if [ "$DRY" = 0 ] && [ -e "$H/uuo" ]; then fehl "uuo noch vorhanden"; exit 1; fi
    p "=== Deinstallation fertig ==="
    exit 0
fi

# ============================== Installation ===============================
if [ -n "$ALT_HOME" ] && [ "${ALT_HOME%/}" != "$UUO_HOME" ]; then
    fehl "uuo ist unter $ALT_HOME eingerichtet, verlangt ist $UUO_HOME -- ein Umzug ist nicht vorgesehen, nichts geaendert"; exit 2
fi

zahl_fuer() {  # DESIGN U2
    case "$1" in
        fullbackup) echo 10 ;; system) echo 20 ;; pishrink) echo 25 ;; pihole) echo 30 ;;
        vaultwarden) echo 40 ;; caddy) echo 50 ;; headscale) echo 60 ;; briefkasten) echo 90 ;;
        *) echo "" ;;
    esac
}
ist_mitgeliefert() { case " $UUO_MITGELIEFERT " in *" $1 "*) return 0 ;; esac; return 1; }

# Rollback-Befehle des Bestands (U12): erkannt am Inhalt, nicht am Namen --
# kleine Datei in /usr/local/bin, die --rollback an modules/update_<m>.sh
# eines Moduls aus der Liste weitergibt. Ausgabe: <pfad>\t<modul> je Zeile.
befehle_finden() {
    local f m
    for f in "$(R /usr/local/bin)"/*; do
        [ -f "$f" ] && [ ! -L "$f" ] || continue
        [ "$(stat -c %s -- "$f" 2>/dev/null || echo 99999)" -le 4096 ] || continue
        head -n 3 -- "$f" | grep -q '# uuo-weiterleiter' && continue
        grep -q -- '--rollback' "$f" 2>/dev/null || continue
        for m in "${LISTE[@]}"; do
            if grep -qE "modules/update_${m}\.sh([^A-Za-z0-9_]|\$)" "$f"; then printf '%s\t%s\n' "$f" "$m"; break; fi
        done
    done
}
weiterleiter_befehl() {  # weiterleiter_befehl <befehl> <modul> -> Text
    printf '%s\n' "#!/bin/sh
# uuo-weiterleiter (install.sh) -- $1 ruft uuo (DESIGN U12).
# Original: $UUO_STATE/vor-uuo-*/befehle/$1
case \"\${1:-}\" in
    --list|--list-backups|--staende) exec /bin/bash $UUO_HOME/uuo --staende $2 ;;
    --help|-h) echo \"$1 [stand]  = uuo --rollback $2 [stand]\"; echo \"$1 --list  = uuo --staende $2\"; exit 0 ;;
    *) exec /bin/bash $UUO_HOME/uuo --rollback $2 \"\$@\" ;;
esac"
}

ALTORCH="$H/update_orchestrator.sh"
MIGRATION=0
if [ -f "$ALTORCH" ] && ! head -n 3 "$ALTORCH" | grep -q '# uuo-weiterleiter'; then MIGRATION=1; fi

declare -a LISTE=() PLAN_ALT=() PLAN_NEU=()
SICH=""; KONF_NEU=0; BEFEHLE=""; BES_ALT="${UUO_BENUTZER}:$(id -gn "$UUO_BENUTZER" 2>/dev/null || echo "$UUO_BENUTZER")"
zurueck() {  # Rueckweg aus vor-uuo-<stempel> (U12 Schritt 5)
    fehl "Uebernahme gescheitert: $1 -- Rueckweg aus ${SICH#"$WURZEL"}"
    [ -n "$SICH" ] && [ -d "$SICH/modules" ] || { fehl "keine Sicherung -- Stand bitte von Hand pruefen"; exit 1; }
    rm -rf -- "$H/modules.uuo-zurueck"
    cp -a "$SICH/modules" "$H/modules.uuo-zurueck" && rm -rf -- "$H/modules" && mv -- "$H/modules.uuo-zurueck" "$H/modules" \
        || { fehl "modules/ NICHT zurueck -- liegt in ${SICH#"$WURZEL"}/modules"; exit 1; }
    cp -p -- "$SICH/update_orchestrator.sh" "$ALTORCH.uuo-neu" && mv -f -- "$ALTORCH.uuo-neu" "$ALTORCH" || fehl "Orchestrator nicht zurueck"
    [ -f "$SICH/cron.dietpi-updateroutine" ] && cp -p -- "$SICH/cron.dietpi-updateroutine" "$(R /etc/cron.d/dietpi-updateroutine)"
    for bb in "$SICH"/befehle/*; do [ -f "$bb" ] && cp -p -- "$bb" "$(R /usr/local/bin)/${bb##*/}"; done
    rm -f -- "$H/uuo" "$H/VERSION" "$(R /usr/local/bin/uuo)" "$(R /etc/cron.d/uuo)" \
             "$(R /etc/bashrc.d/uuo-meldung.sh)" "$(R /etc/profile.d/uuo-meldung.sh)" "$(R /etc/logrotate.d/uuo)" \
             "$(R /etc/bashrc.d/uuo-kurzbefehle.sh)" "$(R /etc/profile.d/uuo-kurzbefehle.sh)"
    [ "$KONF_NEU" = 1 ] && rm -f -- "$KONF"
    for t in "$H"/templates/*; do [ -f "$t" ] && [ -f "$REPO/templates/${t##*/}" ] && rm -f -- "$t"; done
    rmdir -- "$H/templates" 2>/dev/null || true
    p "    Bestand wiederhergestellt; Cron wie vorher. Protokoll: ${PROTO:-Konsole}"
    exit 1
}

if [ "$MIGRATION" = 1 ]; then
    p "--- Bestand gefunden: ${ALTORCH#"$WURZEL"} -- migrate_from pre-uuo (U12)"
    zeile="$(grep -m1 -E '^[[:space:]]*MODULES="\$\{MODULES:-[^}]*\}"' "$ALTORCH")"
    liste="$(printf '%s' "$zeile" | sed -E 's/.*MODULES:-([^}]*)\}.*/\1/')"
    [ -n "$zeile" ] && [ -n "$liste" ] || { fehl "Modulliste im Bestand nicht lesbar -- nichts geaendert"; exit 1; }
    read -r -a LISTE <<<"$liste"
    p "    Modulliste des Bestands: ${LISTE[*]}"
    frei=80
    for m in "${LISTE[@]}"; do
        [[ "$m" =~ ^[a-z0-9_-]+$ ]] || { fehl "Modulname '$m' passt nicht zu NN-<name>.sh -- nichts geaendert"; exit 1; }
        [ -f "$H/modules/update_${m}.sh" ] || { fehl "Modul $m in der Liste, Datei update_${m}.sh fehlt -- nichts geaendert"; exit 1; }
        z="$(zahl_fuer "$m")"; [ -n "$z" ] || { z="$frei"; frei=$((frei + 1)); warn "Modul $m nicht in U2 -- bekommt $z"; }
        PLAN_ALT+=("update_${m}.sh"); PLAN_NEU+=("${z}-update_${m}.sh")
    done
    [ "$(printf '%s\n' "${PLAN_NEU[@]}" | sort | uniq -d | wc -l)" = 0 ] || { fehl "Namenskonflikt im Plan -- nichts geaendert"; exit 1; }
    bleib=""
    for f in "$H"/modules/update_*.sh; do
        [ -f "$f" ] || continue; b="${f##*/}"; drin=0
        for a in "${PLAN_ALT[@]}"; do [ "$a" = "$b" ] && drin=1; done
        [ "$drin" = 0 ] && bleib+=" $b"
    done
    [ -n "$bleib" ] && p "    nicht in der Liste, bleibt unter altem Namen (lief nie):$bleib"
    neu_mitg=""
    for m in $UUO_MITGELIEFERT; do for l in "${LISTE[@]}"; do [ "$l" = "$m" ] && neu_mitg+=" $m"; done; done
    neu_mitg="${neu_mitg# }"
    if [ -z "$UUO_MITGELIEFERT_GESETZT" ]; then UUO_MITGELIEFERT="$neu_mitg"; fi
    p "    mitgelieferte Module ersetzen den Bestand: ${UUO_MITGELIEFERT:-keine}"
    BEFEHLE="$(befehle_finden)"
    [ -n "$BEFEHLE" ] && while IFS=$'\t' read -r bf bm; do
        p "    Rollback-Befehl des Bestands: ${bf#"$WURZEL"} (Modul $bm) -> Weiterleiter auf uuo --rollback $bm"
    done <<<"$BEFEHLE"

    # Schritt 1: Sicherung einzeln, wie der Cron-Lauf
    sm="$H/modules/update_fullbackup.sh"
    if [ -f "$sm" ]; then
        p "--- Schritt 1: Sicherung einzeln$([ "$DRY" = 1 ] && echo ' (Trockenlauf: nur Ziel pruefen)')"
        als_benutzer env LOG_FILE="$UUO_LOG_FILE" BACKUP_DIR="$UUO_BACKUP_DIR" DRY_RUN="$DRY" bash "$sm"
        rc=$?
        [ "$rc" = 0 ] || { fehl "Sicherung rc=$rc -- ohne gelungene Sicherung keine Uebernahme, nichts geaendert"; exit 1; }
        p "    Sicherung rc=0"
    else
        warn "kein Sicherungsmodul im Bestand -- Uebernahme ohne frischen Rollback-Anker"
    fi

    if [ "$DRY" = 1 ]; then
        p "--- Schritte 2-5 (Trockenlauf)"
        p "    WUERDE sichern nach $UUO_STATE/vor-uuo-$STEMPEL/: update_orchestrator.sh, modules/, Cron"
        for i in "${!PLAN_ALT[@]}"; do p "    WUERDE umbenennen  ${PLAN_ALT[$i]} -> ${PLAN_NEU[$i]}"; done
        p "    WUERDE update_orchestrator.sh durch einen Weiterleiter auf uuo ersetzen, dietpi-updateroutine durch /etc/cron.d/uuo"
        [ -n "$BEFEHLE" ] && while IFS=$'\t' read -r bf bm; do
            p "    WUERDE ${bf#"$WURZEL"} sichern und durch einen Weiterleiter auf uuo --rollback $bm ersetzen"
        done <<<"$BEFEHLE"
        reihe="$(printf '%s\n' "${PLAN_NEU[@]}" | LC_ALL=C sort | sed -E 's/^[0-9]{2}-update_//; s/\.sh$//' | tr '\n' ' ')"
        [ "${reihe% }" = "${LISTE[*]}" ] || warn "Reihenfolge nach Umbenennung: ${reihe% } (Bestand: ${LISTE[*]})"
    else
        # Schritt 2: alles sichern
        SICH="$S/vor-uuo-$STEMPEL"
        p "--- Schritt 2: Bestand sichern nach ${SICH#"$WURZEL"}"
        mkdir -p "$SICH" && cp -a "$H/modules" "$SICH/" && cp -p "$ALTORCH" "$SICH/update_orchestrator.sh" \
            || { fehl "Sicherung des Bestands gescheitert -- nichts geaendert"; rm -rf -- "$SICH"; exit 1; }
        ac="$(R /etc/cron.d/dietpi-updateroutine)"
        if [ -f "$ac" ]; then cp -p "$ac" "$SICH/cron.dietpi-updateroutine" || { fehl "Cron nicht gesichert -- nichts geaendert"; rm -rf -- "$SICH"; exit 1; }; fi
        n1="$(find "$H/modules" -type f | wc -l)"; n2="$(find "$SICH/modules" -type f | wc -l)"
        [ "$n1" = "$n2" ] && [ "$n1" -gt 0 ] || { fehl "Sicherung unvollstaendig ($n2 von $n1) -- nichts geaendert"; rm -rf -- "$SICH"; exit 1; }
        if [ -n "$BEFEHLE" ]; then
            mkdir -p "$SICH/befehle" || { fehl "Befehle nicht sicherbar -- nichts geaendert"; rm -rf -- "$SICH"; exit 1; }
            while IFS=$'\t' read -r bf bm; do
                cp -p -- "$bf" "$SICH/befehle/${bf##*/}" && cmp -s -- "$bf" "$SICH/befehle/${bf##*/}" \
                    || { fehl "Befehl ${bf##*/} nicht gesichert -- nichts geaendert"; rm -rf -- "$SICH"; exit 1; }
            done <<<"$BEFEHLE"
            p "    gesichert: $(ls "$SICH/befehle" | wc -l) Rollback-Befehl(e) nach befehle/"
        fi
        p "    gesichert: $n2 Dateien in modules/, Orchestrator$([ -f "$ac" ] && echo ', Cron')"

        # Schritt 3: umbenennen, Kopf ergaenzen
        p "--- Schritt 3: umbenennen (E5), Kopf ergaenzen (U3)"
        for i in "${!PLAN_ALT[@]}"; do
            a="$H/modules/${PLAN_ALT[$i]}"; n="$H/modules/${PLAN_NEU[$i]}"; m="${LISTE[$i]}"
            [ -e "$n" ] && zurueck "Ziel ${PLAN_NEU[$i]} existiert schon"
            if [ -n "$(kopf_wert "$a" modul)" ]; then
                cp -p -- "$a" "$n.uuo-neu" || zurueck "Kopie $m"
            else
                proj=lokal; [ "$m" = briefkasten ] && proj=woa-l; ist_mitgeliefert "$m" && proj=uuo
                { head -n1 -- "$a"; printf '# uuo-modul:   %s\n# uuo-fassung: 0.0.0\n# uuo-projekt: %s\n' "$m" "$proj"
                  [ "$m" = fullbackup ] && printf '# uuo-rolle:   sicherung\n'
                  tail -n +2 -- "$a"; } >"$n.uuo-neu" || zurueck "Kopf $m"
                k=3; [ "$m" = fullbackup ] && k=4
                { head -n1 -- "$n.uuo-neu"; tail -n +$((k + 2)) -- "$n.uuo-neu"; } | cmp -s - "$a" \
                    || zurueck "Inhalt von $m nach Kopf veraendert"
            fi
            chmod --reference="$a" "$n.uuo-neu" 2>/dev/null; chmod +x "$n.uuo-neu"
            [ "$ICH_ROOT" = 1 ] && chown --reference="$a" "$n.uuo-neu" 2>/dev/null
            mv -f -- "$n.uuo-neu" "$n" && rm -f -- "$a" || zurueck "Umbenennen $m"
            p "    ${PLAN_ALT[$i]} -> ${PLAN_NEU[$i]}"
        done

        # Rollback-Befehle des Bestands werden Weiterleiter (U12). Die Vorlage
        # in modules/, aus der das Bestandsmodul den Befehl neu schreibt, auch --
        # sonst stellte der naechste Lauf des Moduls den alten wieder her.
        if [ -n "$BEFEHLE" ]; then
            p "--- Rollback-Befehle auf uuo umstellen"
            while IFS=$'\t' read -r bf bm; do
                text="$(weiterleiter_befehl "${bf##*/}" "$bm")"
                for t in "$H"/modules/*; do
                    [ -f "$t" ] && [ "${t%.sh}" = "$t" ] && cmp -s -- "$t" "$SICH/befehle/${bf##*/}" || continue
                    lege_text "$t" "$(stat -c %a -- "$t")" "$BES_ALT" vorlage-befehl "$text" || zurueck "Vorlage ${t##*/} nicht umgestellt"
                done
                lege_text "$bf" 0755 - befehl "$text" || zurueck "Befehl ${bf##*/} nicht umgestellt"
            done <<<"$BEFEHLE"
        fi
    fi
fi

# --- Programm und Bibliothek -----------------------------------------------
p "--- Programm"
BES="$UUO_BENUTZER:$GRUPPE"
[ "$DRY" = 1 ] || { mkdir -p "$H/modules" "$H/templates" && { [ "$ICH_ROOT" = 0 ] || chown "$BES" "$H" "$H/modules" "$H/templates"; }; } \
    || { [ "$MIGRATION" = 1 ] && zurueck "UUO_HOME nicht anlegbar"; fehl "UUO_HOME nicht anlegbar"; exit 1; }
F=0
lege "$H/uuo"     "$REPO/uuo"     0755 "$BES" || F=1
lege "$H/VERSION" "$REPO/VERSION" 0644 "$BES" || F=1
lege "$H/modules/lib_common.sh" "$REPO/modules/lib_common.sh" 0755 "$BES" || F=1
[ -f "$REPO/modules/fullbackup.conf.example" ] && { lege "$H/modules/fullbackup.conf.example" "$REPO/modules/fullbackup.conf.example" 0644 "$BES" || F=1; }
for t in "$REPO"/templates/*; do [ -f "$t" ] && { lege "$H/templates/${t##*/}" "$t" 0644 "$BES" vorlage || F=1; }; done
lege_text "$(R /usr/local/bin/uuo)" 0755 - aufrufer "#!/bin/sh
# uuo-aufrufer (install.sh) -- uuo liegt in $UUO_HOME
exec /bin/bash $UUO_HOME/uuo \"\$@\"" || F=1

p "--- Module (mitgeliefert: ${UUO_MITGELIEFERT:-keine})"
for m in $UUO_MITGELIEFERT; do
    q="$(repo_modul "$m")" || { warn "Modul $m: im Repo nicht eindeutig -- uebersprungen"; continue; }
    [ -n "$q" ] || { warn "Modul $m: nicht im Repo -- uebersprungen"; continue; }
    mapfile -t da < <(vor_ort "$m")
    if [ "${#da[@]}" -gt 1 ]; then warn "Modul $m: ${#da[@]} Dateien vor Ort (${da[*]##*/}) -- unberuehrt"; continue; fi
    if [ "${#da[@]}" = 0 ]; then lege "$H/modules/${q##*/}" "$q" 0755 "$BES" modul || F=1; continue; fi
    v="${da[0]}"; vp="$(kopf_wert "$v" projekt)"; vf="$(kopf_wert "$v" fassung)"; qf="$(kopf_wert "$q" fassung)"
    if [ "$vp" != uuo ]; then warn "Modul $m vor Ort gehoert Projekt '${vp:-ohne Kopf}' -- bleibt"; continue; fi
    # Entschieden wird nach Inhalt (sha256), nicht nur nach der Fassung (U11):
    #   gleicher Inhalt               -> unveraendert
    #   vor Ort neuere Fassung        -> bleibt
    #   vor Ort seit dem letzten Lauf veraendert und gleiche Fassung -> bleibt, laut
    #   sonst                         -> ersetzt; war es vor Ort veraendert oder
    #                                    unbekannt, wird es vorher gesichert
    vs="$(summe "$v")"; qs="$(summe "$q")"; gs="$(gemerkte_summe "${v#"$WURZEL"}")"
    if [ "$vs" = "$qs" ] && [ "$v" = "$H/modules/${q##*/}" ]; then
        lege "$v" "$q" 0755 "$BES" modul || F=1; continue
    fi
    if [ -n "$vf" ] && [ "$vf" != "$qf" ] && ! aelter "$vf" "$qf"; then
        merke modul "${v#"$WURZEL"}"; p "    bleibt        ${v##*/} (vor Ort neuere Fassung $vf, Repo $qf)"; continue
    fi
    lokal=0; [ -n "$gs" ] && [ "$vs" != "$gs" ] && lokal=1
    if [ "$lokal" = 1 ] && [ "$vf" = "$qf" ]; then
        merke modul "${v#"$WURZEL"}"
        warn "Modul $m: vor Ort veraendert seit dem letzten Installer-Lauf (Fassung $vf wie im Repo) -- bleibt. Zurueck auf den Repo-Stand: Datei loeschen und install.sh erneut"
        continue
    fi
    if [ "$vf" = "$qf" ]; then
        warn "Modul $m: Inhalt im Repo geaendert ohne neue Fassung ($qf) -- wird trotzdem ersetzt"
    fi
    if [ "$lokal" = 1 ] || [ -z "$gs" ]; then
        b="$S/ersetzt/$STEMPEL"
        if [ "$DRY" = 1 ]; then p "    WUERDE sichern ${v##*/} -> ${b#"$WURZEL"}/"
        else mkdir -p "$b" && cp -p -- "$v" "$b/" && cmp -s -- "$v" "$b/${v##*/}" \
                 || { fehl "Modul $m: vorhandene Datei nicht sicherbar -- bleibt"; F=1; continue; }
             p "    gesichert     ${v##*/} -> ${b#"$WURZEL"}/$([ "$lokal" = 1 ] && echo ' (vor Ort veraendert)')"
        fi
    fi
    p "    $m: ${vf:-ohne Fassung} -> $qf"
    lege "$H/modules/${q##*/}" "$q" 0755 "$BES" modul || { F=1; continue; }
    [ "$v" != "$H/modules/${q##*/}" ] && loesche "$v"
done
[ "$F" = 0 ] || { [ "$MIGRATION" = 1 ] && [ "$DRY" = 0 ] && zurueck "Dateien nicht geschrieben"; fehl "Dateien nicht geschrieben"; exit 1; }

# --- Sicherungsziel (DESIGN U17) -------------------------------------------
# frage <variable> <text>: liest eine Zeile vom Terminal (bzw. stdin bei
# --ziel-fragen). Leere Antwort = leer.
frage() { local a=""; printf '%s: ' "$2" >&2; IFS= read -r a || a=""; printf -v "$1" '%s' "$a"; }
ziel_konf_text() {  # stdout: Inhalt der fullbackup.conf fuer das gewaehlte Ziel
    local ordner="${UUO_ZIEL_ORDNER:-uuo-sicherung}" mnt="${UUO_ZIEL_MNT:-/mnt/uuo-ziel}"
    printf '%s\n' "# fullbackup.conf -- angelegt von install.sh $(head -n1 "$REPO/VERSION") am ${STEMPEL}" \
        "# Sicherungsziel (DESIGN U17). Neu waehlen: install.sh --ziel-neu" \
        "# Weitere Werte (Historie, Arbeitsverzeichnis, Quelle): siehe" \
        "# $UUO_HOME/modules/fullbackup.conf.example" "ZIEL_ART=\"$Z_ART\""
    case "$Z_ART" in
        smb)   printf '%s\n' "NAS_HOST=\"$Z_HOST\"" "NAS_SHARE=\"$Z_FREIGABE\"" "NAS_CRED=\"$Z_CRED\"" \
                   "NAS_MNT=\"${mnt}\"" "BACKUP_ROOT=\"${mnt}/${ordner}\"" ;;
        usb)   printf '%s\n' "ZIEL_UUID=\"$Z_UUID\"" "ZIEL_MNT=\"${mnt}\"" "BACKUP_ROOT=\"${mnt}/${ordner}\"" ;;
        lokal) printf '%s\n' "ZIEL_VERZ=\"$Z_VERZ\"" "BACKUP_ROOT=\"${Z_VERZ%/}/${ordner}\"" ;;
    esac
}
tmpdatei() {  # tmpdatei <praefix> -> Pfad einer leeren, vorhandenen Datei
    local d f
    for d in "${TMPDIR:-}" /tmp /var/tmp; do
        [ -n "$d" ] && [ -d "$d" ] && [ -w "$d" ] || continue
        f="$(mktemp "$d/$1.XXXXXX" 2>/dev/null)" && [ -n "$f" ] && [ -f "$f" ] && { printf '%s' "$f"; return 0; }
    done
    return 1
}
ziel_einrichten() {
    ist_mitgeliefert fullbackup || return 0
    local fbk fbm t tl rc fragen=0 pw=""
    fbk="$(R /etc/backup/fullbackup.conf)"
    fbm="$REPO/modules/10-update_fullbackup.sh"
    p "--- Sicherungsziel"
    if [ -e "$fbk" ] && [ "$ZIEL_NEU" = 0 ]; then
        p "    vorhanden, bleibt unveraendert  ${fbk#"$WURZEL"} (neu waehlen: --ziel-neu)"
        return 0
    fi
    if [ -n "$ZIEL_FRAGEN" ] || { [ -t 0 ] && [ -z "$ARG_ZIEL" ]; }; then fragen=1; fi
    Z_ART="$ARG_ZIEL"; Z_HOST="${UUO_ZIEL_HOST:-}"; Z_FREIGABE="${UUO_ZIEL_FREIGABE:-}"
    Z_CRED="${UUO_ZIEL_CRED:-}"; Z_UUID="${UUO_ZIEL_UUID:-}"; Z_VERZ="${UUO_ZIEL_VERZ:-}"
    if [ "$fragen" = 1 ]; then
        [ -n "$Z_ART" ] || frage Z_ART "Wohin wird gesichert? smb (NAS), usb (Datentraeger) oder lokal (Verzeichnis)"
        case "$Z_ART" in
            smb)
                [ -n "$Z_HOST" ]     || frage Z_HOST "Adresse des NAS (IP oder Name)"
                [ -n "$Z_FREIGABE" ] || frage Z_FREIGABE "Freigabe (ohne Schraegstriche)"
                if [ -z "$Z_CRED" ]; then
                    local nb=""
                    frage nb "Benutzer auf dem NAS"
                    printf 'Passwort (wird nicht angezeigt): ' >&2; IFS= read -rs pw || pw=""; echo >&2
                    [ -n "$nb" ] && [ -n "$pw" ] || { fehl "Ziel smb: Benutzer und Passwort noetig -- nichts geschrieben"; return 1; }
                    Z_CRED=/etc/backup/nas.cred; Z_CRED_NEU="username=${nb}"$'\n'"password=${pw}"; pw=""
                fi ;;
            usb)
                if [ -z "$Z_UUID" ]; then
                    echo "Datentraeger (ohne den des Systems):" >&2
                    lsblk -rno NAME,SIZE,FSTYPE,UUID,LABEL,PKNAME 2>/dev/null \
                        | awk -v s="$(findmnt -n -o SOURCE / 2>/dev/null | sed 's#.*/##')" '$4!="" && $1!=s && $6!=s {print "  "$0}' >&2
                    frage Z_UUID "UUID des Datentraegers"
                fi ;;
            lokal)
                [ -n "$Z_VERZ" ] || frage Z_VERZ "Verzeichnis (muss vorhanden sein)" ;;
        esac
    fi
    case "$Z_ART" in
        smb)   [ -n "$Z_HOST" ] && [ -n "$Z_FREIGABE" ] && [ -n "$Z_CRED" ] \
                   || { fehl "Ziel smb: UUO_ZIEL_HOST, UUO_ZIEL_FREIGABE und UUO_ZIEL_CRED noetig -- nichts geschrieben"; return 1; } ;;
        usb)   [ -n "$Z_UUID" ] || { fehl "Ziel usb: UUO_ZIEL_UUID noetig -- nichts geschrieben"; return 1; } ;;
        lokal) [ -n "$Z_VERZ" ] || { fehl "Ziel lokal: UUO_ZIEL_VERZ noetig -- nichts geschrieben"; return 1; } ;;
        "")    warn "Kein Sicherungsziel gewaehlt: Die Sicherung hat kein Ziel, uuo pausiert beim ersten Lauf (U5). Waehlen: install.sh --ziel-neu --ziel smb|usb|lokal"
               return 0 ;;
        *)     fehl "Ziel unbekannt: $Z_ART (smb, usb oder lokal) -- nichts geschrieben"; return 1 ;;
    esac
    case "${UUO_ZIEL_ORDNER:-uuo-sicherung}" in */*|.*|"") fehl "UUO_ZIEL_ORDNER: ein Ordnername ohne / -- nichts geschrieben"; return 1 ;; esac
    [ "$Z_ART" != smb ] && ist_mitgeliefert pishrink \
        && warn "Ziel ${Z_ART}: Das PC-Teil (pc/) liest die Abbilder von einer Freigabe und bleibt ungenutzt (U17)"
    if [ "$DRY" = 1 ]; then
        p "    WUERDE anlegen  ${fbk#"$WURZEL"} (ZIEL_ART=${Z_ART}), Ziel vorher pruefen"
        return 0
    fi
    # Zugangsdatei zuerst (die Pruefung braucht sie), 0600 root:root
    if [ -n "${Z_CRED_NEU:-}" ]; then
        tl="$(R "$Z_CRED")"
        mkdir -p "$(dirname -- "$tl")" && ( umask 077; printf '%s\n' "$Z_CRED_NEU" >"$tl.uuo-neu" ) \
            && { [ "$ICH_ROOT" = 0 ] || chown root:root "$tl.uuo-neu"; } && chmod 0600 "$tl.uuo-neu" \
            && mv -f "$tl.uuo-neu" "$tl" || { rm -f "$tl.uuo-neu"; Z_CRED_NEU=""; fehl "Zugangsdatei nicht schreibbar"; return 1; }
        Z_CRED_NEU=""
        Z_CRED="$tl"
        p "    Zugangsdatei geschrieben (0600)  ${tl#"$WURZEL"}"
    fi
    t="$(tmpdatei uuo-ziel)" || { fehl "keine temporaere Datei anlegbar -- nichts geschrieben"; return 1; }
    ziel_konf_text >"$t"
    grep -q '^ZIEL_ART=' "$t" || { rm -f "$t"; fehl "Konfiguration fuer das Ziel leer -- nichts geschrieben"; return 1; }
    # Pruefen mit dem Sicherungsmodul selbst (--reparieren: erreichbar,
    # eingehaengt, Probedatei geschrieben und gelesen), nicht nachgebaut.
    tl="$(tmpdatei uuo-ziel-log)" || { rm -f "$t"; fehl "keine temporaere Datei fuer das Pruefprotokoll -- nichts geschrieben"; return 1; }
    FULLBACKUP_CONF="$t" LOG_FILE="$tl" UPDATEROUTINE_LOG_WIRED=1 DRY_RUN=0 \
        BACKUP_DIR="$(dirname -- "$tl")" bash "$fbm" --reparieren </dev/null >>"$tl" 2>&1
    rc=$?
    while IFS= read -r z; do p "    | ${z#*\] }"; done <"$tl"
    if [ "$rc" = 0 ] && ! grep -q 'Probedatei geschrieben/gelesen' "$tl"; then
        rc=99; fehl "Pruefung meldete rc 0 ohne Probedatei -- nicht als geprueft gewertet"
    fi
    rm -f "$tl"
    if [ "$rc" != 0 ]; then
        rm -f "$t"; fehl "Ziel ${Z_ART} nicht nutzbar (Pruefung rc ${rc}) -- Konfiguration nicht geschrieben"; return 1
    fi
    if [ -e "$fbk" ]; then
        cp -p -- "$fbk" "${fbk}.vor-${STEMPEL}" || { rm -f "$t"; fehl "alte Konfiguration nicht sicherbar"; return 1; }
        p "    alte Konfiguration gesichert  ${fbk#"$WURZEL"}.vor-${STEMPEL}"
    fi
    lege "$fbk" "$t" 0640 "root:$GRUPPE" ziel-konf; rc=$?
    rm -f "$t"
    [ "$rc" = 0 ] && p "    Ziel ${Z_ART} geprueft und eingetragen"
    return "$rc"
}

# --- Konfiguration ---------------------------------------------------------
p "--- Konfiguration"
if [ -f "$KONF" ]; then
    p "    vorhanden, bleibt unveraendert  ${KONF#"$WURZEL"}"
else
    [ -e "$KONF" ] || KONF_NEU=1
    inhalt="$(fuellen "$REPO/templates/uuo.conf.example")" || { fehl "Konfig-Vorlage"; exit 1; }
    lege_text "$KONF" 0644 - konf "$inhalt" || F=1
fi
ziel_einrichten || F=1
if [ "$DRY" = 0 ]; then
    mkdir -p "$S" && { [ "$ICH_ROOT" = 0 ] || chown "$BES" "$S"; } || F=1
fi

# --- Arbeitsverzeichnis (U18) ------------------------------------------------
# Rechte setzt der Installer, nicht das Modul im Lauf. Darin legen die Module
# ihre Pruefkopien an; der Dienstbenutzer (caddy, headscale ...) muss bis zu
# seiner Kopie durchkommen, auflisten darf er den Ordner nicht: 0711.
# Gemessen 10.10.: ein Ordner mit 0700 darueber, und validate scheiterte als
# "Konfiguration abgelehnt", obwohl nur der Weg zur Kopie fehlte.
p "--- Arbeitsverzeichnis"
T="$(R "$UUO_TMP")"
# Rechte setzt der Installer nur auf einen Ordner, der uuo gehoert (unter
# UUO_STATE). Zeigt UUO_TMP woandershin -- alte Konfig mit /var/tmp, oder ein
# Ordner des Nutzers --, wird nichts veraendert: chmod 0711 auf /var/tmp
# naehme allen anderen Programmen ihr Temp-Verzeichnis.
case "${UUO_TMP%/}/" in
    "${UUO_STATE%/}"/*) T_EIGEN=1 ;;
    *) T_EIGEN=0 ;;
esac
if [ "$T_EIGEN" = 0 ]; then
    if [ -d "$T" ]; then
        m="$(stat -c %a "$T" 2>/dev/null)"
        case "${m: -1}" in 1|3|5|7) p "    ${UUO_TMP} ($m) gehoert nicht uuo -- Rechte bleiben, durchlaufbar" ;;
            *) warn "${UUO_TMP} ($m) ist fuer Dienstbenutzer nicht durchlaufbar -- Pruefkopien werden scheitern. UUO_TMP auf ${UUO_STATE%/}/tmp stellen" ;; esac
    else
        warn "UUO_TMP ${UUO_TMP} fehlt und gehoert nicht uuo -- nicht angelegt"
    fi
elif [ "$DRY" = 1 ]; then
    p "    WUERDE anlegen bzw. setzen  ${UUO_TMP} (0711)"
else
    neu_t=0; [ -d "$T" ] || neu_t=1
    # Eigentuemer ist der uuo-Benutzer: Module legen ihr Arbeitsverzeichnis
    # ohne sudo an (mktemp als $UUO_BENUTZER), Pruefkopien mit sudo.
    if mkdir -p -- "$T" && chmod 0711 "$T" && { [ "$ICH_ROOT" = 0 ] || chown "$BES" "$T"; }; then
        [ "$neu_t" = 1 ] && merke verzeichnis "$UUO_TMP"
        [ "$(stat -c %a "$T")" = 711 ] || { fehl "Arbeitsverzeichnis $UUO_TMP hat $(stat -c %a "$T") statt 711"; F=1; }
        # Jeder Ordner darueber muss durchlaufbar sein, sonst hilft 0711 nichts.
        d="$(dirname -- "$T")"
        while [ -n "$d" ] && [ "$d" != / ] && [ "$d" != "${WURZEL:-/}" ] && [ "$d" != . ]; do
            m="$(stat -c %a "$d" 2>/dev/null)"
            case "${m: -1}" in 1|3|5|7) ;; *) warn "Ordner ${d#"$WURZEL"} ($m) ist fuer Dienstbenutzer nicht durchlaufbar -- Pruefkopien werden scheitern" ;; esac
            d="$(dirname -- "$d")"
        done
        p "    ${UUO_TMP} 0711"
    else
        fehl "Arbeitsverzeichnis $UUO_TMP nicht anlegbar"; F=1
    fi
fi

# --- Kurzbefehle (U19) -------------------------------------------------------
# Nur, was es auf dem System noch nicht gibt. Ein vorhandener Befehl gleichen
# Namens (Alias, Funktion, Programm) bleibt und wird gemeldet.
p "--- Kurzbefehle"
if [ -d "$(R /etc/bashrc.d)" ]; then kb="$(R /etc/bashrc.d/uuo-kurzbefehle.sh)"; else kb="$(R /etc/profile.d/uuo-kurzbefehle.sh)"; fi
inhalt="$(cat -- "$REPO/templates/kurzbefehle.sh")" && lege_text "$kb" 0644 - kurzbefehle "$inhalt" || F=1

# --- Cron, Anmeldung, logrotate --------------------------------------------
p "--- Cron, Anmeldung, logrotate"
inhalt="$(fuellen "$REPO/templates/uuo.cron.template")" && lege_text "$(R /etc/cron.d/uuo)" 0644 - cron "$inhalt" || F=1
if [ "$MIGRATION" = 1 ]; then loesche "$(R /etc/cron.d/dietpi-updateroutine)"; fi
if [ -d "$(R /etc/bashrc.d)" ]; then md="$(R /etc/bashrc.d/uuo-meldung.sh)"; else md="$(R /etc/profile.d/uuo-meldung.sh)"; fi
inhalt="$(fuellen "$REPO/templates/uuo-meldung.sh")" && lege_text "$md" 0644 - anmeldung "$inhalt" || F=1
if [ -d "$(R /etc/logrotate.d)" ]; then
    inhalt="$(fuellen "$REPO/templates/uuo.logrotate.template")" && lege_text "$(R /etc/logrotate.d/uuo)" 0644 - logrotate "$inhalt" || F=1
else
    warn "/etc/logrotate.d fehlt -- keine Logrotation fuer $UUO_LOG_FILE"
fi
if [ "$MIGRATION" = 1 ] || { [ -f "$ALTORCH" ] && head -n 3 "$ALTORCH" | grep -q '# uuo-weiterleiter'; }; then
    lege_text "$ALTORCH" 0755 "$BES" weiterleiter "#!/bin/bash
# uuo-weiterleiter (install.sh) -- der Bestand ist von uuo abgeloest.
# Alter Aufruf bleibt gueltig: DRY_RUN=1 und MODULES=\"a b\" wirken wie zuvor.
# Original: $UUO_STATE/vor-uuo-*/update_orchestrator.sh
exec /bin/bash $UUO_HOME/uuo \"\$@\"" || F=1
fi
[ "$F" = 0 ] || { [ "$MIGRATION" = 1 ] && [ "$DRY" = 0 ] && zurueck "Systemdateien nicht geschrieben"; fehl "Systemdateien nicht geschrieben"; exit 1; }

# --- Schritt 5 / Abschluss: erkennt uuo, was es soll? ----------------------
if [ "$DRY" = 0 ]; then
    liste="$(als_benutzer env UUO_CONF="$KONF" UUO_MODULE_DIR="$H/modules" bash "$H/uuo" --liste 2>&1)"; rc=$?
    erkannt="$(printf '%s\n' "$liste" | awk '$2 != "(kein" && NF>2 {print $2}' | tr '\n' ' ')"; erkannt="${erkannt% }"
    p "    uuo --liste (rc $rc): ${erkannt:-nichts}"
    if [ "$MIGRATION" = 1 ]; then
        soll="$(printf '%s\n' "${LISTE[@]}" | LC_ALL=C sort | tr '\n' ' ')"
        ist="$(printf '%s\n' $erkannt | LC_ALL=C sort | tr '\n' ' ')"
        [ "$rc" = 0 ] && [ "$soll" = "$ist" ] || zurueck "erkannt '${erkannt}', Bestand '${LISTE[*]}'"
        p "    Schritt 5: genau die Module des Bestands erkannt (${#LISTE[@]})"
    else
        [ "$rc" = 0 ] && [ -n "$erkannt" ] || { fehl "uuo erkennt keine Module"; exit 1; }
    fi
    v="$(bash "$H/uuo" --version 2>&1)"
    [ "$v" = "uuo $(head -n1 "$REPO/VERSION")" ] || { fehl "uuo --version meldet '$v'"; exit 1; }
    manifest_schreiben || exit 1
fi
p "=== $([ "$DRY" = 1 ] && echo 'Trockenlauf fertig, nichts geaendert' || echo "fertig: $AENDERUNGEN Datei(en) geschrieben$([ "$MIGRATION" = 1 ] && echo ", Bestand uebernommen, Rueckweg: install.sh --uninstall --bestand-zurueck")") ==="
exit 0
