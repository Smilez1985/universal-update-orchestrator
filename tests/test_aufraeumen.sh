#!/bin/bash
# test_aufraeumen.sh -- templates/uuo-aufraeumen.sh und uuo-herunterfahren.sh
# (DESIGN U20) gegen einen Schein-Temp-Ordner.
#
# Aufruf:  bash tests/test_aufraeumen.sh [aufraeumen.sh] [herunterfahren.sh]
# Ohne root: sudo, systemctl, journalctl, apt-get sind Attrappen im PATH.
# Geprueft wird, was danach im Ordner STEHT, nicht nur der Exitcode.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd -- "$HIER/.." && pwd)"
AUF="${1:-$REPO/templates/uuo-aufraeumen.sh}"
HER="${2:-$REPO/templates/uuo-herunterfahren.sh}"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-auf-test.XXXXXX")" || { echo "mktemp gescheitert" >&2; exit 2; }
[ -n "$W" ] && [ -d "$W" ] || { echo "mktemp lieferte keinen Ordner" >&2; exit 2; }
PIDS=""
trap 'for p in $PIDS; do kill "$p" 2>/dev/null; done; rm -rf "$W"' EXIT

ok=0; rot=0
pruef() { if [ "$2" = "0" ]; then ok=$((ok+1)); echo "ok    $1"; else rot=$((rot+1)); echo "ROT   $1${3:+ -- $3}"; fi; }

B="$W/bin"; mkdir -p "$B"
printf '#!/bin/sh\nexec "$@"\n' >"$B/sudo"
printf '#!/bin/sh\necho "systemctl $*" >>"%s/spur"\ncase "$1" in is-active) shift; [ "$1" = --quiet ] && shift; grep -qx "$1" "%s/aktiv" 2>/dev/null; exit $? ;; esac\nexit 0\n' "$W" "$W" >"$B/systemctl"
printf '#!/bin/sh\necho "journalctl $*" >>"%s/spur"\n' "$W" >"$B/journalctl"
printf '#!/bin/sh\necho "apt-get $*" >>"%s/spur"\n' "$W" >"$B/apt-get"
printf '#!/bin/sh\nexit 0\n' >"$B/sleep"
chmod +x "$B"/*
alt() { touch -t 202601011200 "$@"; }

aufbau() {  # Schein-Temp mit allen Faellen
    T="$W/t"; rm -rf "$T"; mkdir -p "$T" "$W/state/tmp"; : >"$W/spur"
    mkdir -p "$T/fullbackup-snap.AbC123"; echo db >"$T/fullbackup-snap.AbC123/_etc_pihole_gravity.db"
    mkdir -p "$T/uuo-caddy.Xy12"; echo bin >"$T/uuo-caddy.Xy12/paket"
    mkdir -p "$T/systemd-private-123-caddy.service-ab/tmp"
    mkdir -p "$T/altes-zeug"; echo x >"$T/altes-zeug/a"
    echo x >"$T/alte-datei.txt"
    echo x >"$T/frisch.txt"
    mkdir -p "$T/offen-ordner"; echo x >"$T/offen-ordner/log"
    echo x >"$T/irgendwas.lock"
    alt -d "$T"/fullbackup-snap.AbC123 "$T"/fullbackup-snap.AbC123/* "$T"/uuo-caddy.Xy12 "$T"/uuo-caddy.Xy12/* \
        "$T"/systemd-private-123-caddy.service-ab "$T"/altes-zeug "$T"/altes-zeug/a "$T"/alte-datei.txt \
        "$T"/offen-ordner "$T"/offen-ordner/log "$T"/irgendwas.lock 2>/dev/null
    for f in "$T"/fullbackup-snap.AbC123 "$T"/fullbackup-snap.AbC123/* "$T"/uuo-caddy.Xy12 "$T"/uuo-caddy.Xy12/* \
             "$T"/systemd-private-123-caddy.service-ab "$T"/systemd-private-123-caddy.service-ab/tmp "$T"/altes-zeug "$T"/altes-zeug/a "$T"/alte-datei.txt \
             "$T"/offen-ordner "$T"/offen-ordner/log "$T"/irgendwas.lock; do alt "$f"; done
}
auf() {  # auf [VAR=wert ...] -> $W/out
    env PATH="$B:$PATH" UUO_TMP="$W/state/tmp" UUO_LOCK="$W/lock" UUO_AUFRAEUMEN_TEMP="$T" \
        UUO_AUFRAEUMEN_CACHE="" UUO_AUFRAEUMEN_LOGS=0 "$@" bash "$AUF" >"$W/out" 2>&1
}

# A1 ohne Lauf: Altes weg, Reste eines abgebrochenen Laufs weg, Geschuetztes bleibt
aufbau
( exec 7<"$T/offen-ordner/log"; exec sleep 30 ) & PIDS="$PIDS $!"; sleep 1
auf; rc=$?
pruef "A1 rc 0"                                   "$([ $rc = 0 ]; echo $?)"
pruef "A1 altes Verzeichnis und alte Datei weg"   "$([ ! -e "$T/altes-zeug" ] && [ ! -e "$T/alte-datei.txt" ]; echo $?)"
pruef "A1 frische Datei bleibt (Alter)"           "$([ -e "$T/frisch.txt" ]; echo $?)"
pruef "A1 PrivateTmp eines Dienstes bleibt"       "$([ -d "$T/systemd-private-123-caddy.service-ab" ]; echo $?)"
pruef "A1 Ordner mit offener Datei bleibt"        "$([ -e "$T/offen-ordner/log" ]; echo $?)" "$(grep -E 'offen|Benutzung' "$W/out"; ls -l /proc/${PIDS##* }/fd 2>&1 | tail -2)"
pruef "A1 Sperrdatei bleibt"                      "$([ -e "$T/irgendwas.lock" ]; echo $?)"
pruef "A1 ohne Lauf: Snapshot-Rest weg"           "$([ ! -e "$T/fullbackup-snap.AbC123" ] && [ ! -e "$T/uuo-caddy.Xy12" ]; echo $?)"
pruef "A1 Journal und apt gelaufen"               "$(grep -q 'journalctl --vacuum-time=7d' "$W/spur" && grep -q 'apt-get autoremove' "$W/spur"; echo $?)"

# A2 waehrend eines uuo-Laufs (Sperre belegt): Snapshot und Pruefkopie bleiben
aufbau
( exec 9>>"$W/lock"; flock -n 9; exec sleep 30 ) & PIDS="$PIDS $!"; sleep 1
auf; rc=$?
pruef "A2 Lauf aktiv: Snapshot bleibt"            "$([ -s "$T/fullbackup-snap.AbC123/_etc_pihole_gravity.db" ]; echo $?)" "$(grep -i snap "$W/out" | head -2)"
pruef "A2 Lauf aktiv: Pruefkopie bleibt"          "$([ -e "$T/uuo-caddy.Xy12/paket" ]; echo $?)"
pruef "A2 ... Altes geht trotzdem"                "$([ ! -e "$T/altes-zeug" ]; echo $?)"

# A3 das Arbeitsverzeichnis von uuo bleibt, auch wenn es im Temp-Ordner liegt
aufbau; mkdir -p "$T/uuo-arbeit/x"; echo x >"$T/uuo-arbeit/x/f"; alt "$T/uuo-arbeit" "$T/uuo-arbeit/x" "$T/uuo-arbeit/x/f"
env PATH="$B:$PATH" UUO_TMP="$T/uuo-arbeit" UUO_LOCK="$W/lock-frei" UUO_AUFRAEUMEN_TEMP="$T" \
    UUO_AUFRAEUMEN_CACHE="" UUO_AUFRAEUMEN_LOGS=0 bash "$AUF" >"$W/out" 2>&1
pruef "A3 Arbeitsverzeichnis uuo bleibt"          "$([ -e "$T/uuo-arbeit/x/f" ]; echo $?)"
# A3b Arbeitsverzeichnis tiefer im Eintrag (UUO_TMP=$T/lib/uuo/tmp): der Eintrag lib bleibt
aufbau; mkdir -p "$T/lib/uuo/tmp"; for f in "$T/lib" "$T/lib/uuo" "$T/lib/uuo/tmp"; do alt "$f"; done
env PATH="$B:$PATH" UUO_TMP="$T/lib/uuo/tmp" UUO_LOCK="$W/lock-frei" UUO_AUFRAEUMEN_TEMP="$T" \
    UUO_AUFRAEUMEN_CACHE="" UUO_AUFRAEUMEN_LOGS=0 bash "$AUF" >"$W/out" 2>&1
pruef "A3 Arbeitsverzeichnis tiefer im Eintrag bleibt" "$([ -d "$T/lib/uuo/tmp" ]; echo $?)"

# A4 Trockenlauf aendert nichts
aufbau; vor="$(cd "$T" && find . | sort)"
auf UUO_DRY_RUN=1; rc=$?
pruef "A4 Trockenlauf: rc 0, nichts entfernt"     "$([ $rc = 0 ] && [ "$(cd "$T" && find . | sort)" = "$vor" ] && ! grep -q '^journalctl' "$W/spur"; echo $?)"

# A5 Verlauf nur auf Wunsch (opt-in), Journal abschaltbar
aufbau; auf UUO_AUFRAEUMEN_JOURNAL=""
pruef "A5 Journal leer = nicht angefasst"         "$(! grep -q journalctl "$W/spur"; echo $?)"
pruef "A5 Verlauf ohne Opt-in nicht geloescht"    "$(! grep -q 'Verlauf geloescht' "$W/out"; echo $?)"

# H1 Herunterfahren: Reihenfolge aus der Konfig, nicht laufende uebersprungen
: >"$W/spur"; printf 'b\na\n' >"$W/aktiv"
env PATH="$B:$PATH" UUO_LOCK="$W/lock-frei" UUO_HERUNTERFAHREN_DIENSTE="a x b" bash "$HER" >"$W/out" 2>&1; rc=$?
pruef "H1 rc 0, Reihenfolge a, b; x uebersprungen" "$([ $rc = 0 ] && [ "$(grep 'systemctl stop' "$W/spur" | tr '\n' ' ')" = "systemctl stop a systemctl stop b " ] \
      && grep -q 'x: laeuft nicht' "$W/out" && grep -q 'systemctl poweroff' "$W/spur"; echo $?)" "$(tr '\n' '|' <"$W/spur")"

# H2 leer = laufende Kandidaten ermitteln
: >"$W/spur"; printf 'caddy\nunbound\n' >"$W/aktiv"
env PATH="$B:$PATH" UUO_LOCK="$W/lock-frei" UUO_HERUNTERFAHREN_KANDIDATEN="vaultwarden caddy unbound" bash "$HER" --neustart >"$W/out" 2>&1
pruef "H2 ermittelt caddy, unbound; --neustart"   "$([ "$(grep 'systemctl stop' "$W/spur" | tr '\n' ' ')" = "systemctl stop caddy systemctl stop unbound " ] && grep -q 'systemctl reboot' "$W/spur" \
      && grep -q 'Dienste ermittelt: caddy unbound$' "$W/out"; echo $?)"

# H3 waehrend eines uuo-Laufs: nicht herunterfahren
: >"$W/spur"; printf 'caddy\n' >"$W/aktiv"
env PATH="$B:$PATH" UUO_LOCK="$W/lock" UUO_HERUNTERFAHREN_DIENSTE="caddy" bash "$HER" >"$W/out" 2>&1; rc=$?
pruef "H3 Lauf aktiv: rc 75, nichts gestoppt"     "$([ $rc = 75 ] && ! grep -q 'systemctl stop' "$W/spur" && ! grep -q poweroff "$W/spur"; echo $?)"

# H4 Trockenlauf stoppt nichts
: >"$W/spur"; printf 'caddy\n' >"$W/aktiv"
env PATH="$B:$PATH" UUO_LOCK="$W/lock-frei" UUO_HERUNTERFAHREN_DIENSTE="caddy" bash "$HER" --trocken >"$W/out" 2>&1
pruef "H4 Trockenlauf: nichts gestoppt"           "$(! grep -qE 'systemctl (stop|poweroff)' "$W/spur"; echo $?)"

# K1 Kurzbefehl sd nur, wenn es sd noch nicht gibt
K="$REPO/templates/kurzbefehle.sh"; mkdir -p "$W/u"; printf '#!/bin/sh\n' >"$W/u/uuo"; chmod +x "$W/u/uuo"
out="$(PATH="$W/u:/usr/bin:/bin" bash -c "shopt -s expand_aliases; . '$K'; alias sd" 2>&1)"
pruef "K1 sd -> uuo --herunterfahren"             "$(printf '%s' "$out" | grep -q 'uuo --herunterfahren'; echo $?)"
printf '#!/bin/sh\necho eigen\n' >"$W/u/sd"; chmod +x "$W/u/sd"
out="$(PATH="$W/u:/usr/bin:/bin" bash -c "shopt -s expand_aliases; . '$K'; sd" 2>&1)"
pruef "K1 vorhandenes sd bleibt"                  "$([ "$out" = eigen ]; echo $?)"

echo "--- $ok ok, $rot rot"
[ "$rot" = 0 ]
