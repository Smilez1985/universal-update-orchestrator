#!/bin/bash
# test_beispiel_pihole.sh -- templates/beispiele/pihole.conf.example mit der
# Modulvorlage (eigener-updater: update_noetig, Paar mit einem Stempel,
# gestufter Rollback, DIENST_STOPPEN=0; ROADMAP 8, DESIGN U16).
#
# Aufruf: bash tests/test_beispiel_pihole.sh [vorlage] [beispiel-konf] [original]
#
# T  gegen das Bestandsmodul (UUO_BESTAND_PIHOLE, sonst T2-T4 uebersprungen
#    und als uebersprungen gemeldet): dieselbe Entscheidung des Gates fuer
#    dieselbe `pihole -v`-Ausgabe, dieselben gesicherten Pfade
# S  scharf gegen Attrappen (pihole, systemctl, sudo) in einem Wegwerfbaum
#
# Die Sicherungspfade des Beispiels werden in den Wegwerfbaum umgelenkt;
# backup_tree packt ab /, restore_tree entpackt nach / -- also nur Pfade
# unter $W.

set -u
HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd -- "$HIER/.." && pwd)"
VORLAGE="${1:-$REPO/templates/modul.sh.template}"
BSP="${2:-$REPO/templates/beispiele/pihole.conf.example}"
ORIG="${3:-${UUO_BESTAND_PIHOLE:-}}"
LIB="${UUO_TEST_LIB:-$REPO/modules/lib_common.sh}"
TMPBASIS="${TMPDIR:-/tmp}"
[ -d "$TMPBASIS" ] && [ -w "$TMPBASIS" ] || TMPBASIS=/tmp
W="$(mktemp -d "${TMPBASIS}/uuo-bp.XXXXXX")" || exit 2
[ -n "$W" ] && [ -d "$W" ] || exit 2
trap '[ -n "${BEHALTEN:-}" ] || rm -rf "$W"' EXIT
WR="${W#/}"

ok=0; rot=0
pruef() { if [ "$2" = "0" ]; then ok=$((ok+1)); echo "ok    $1"; else rot=$((rot+1)); echo "ROT   $1${3:+ -- $3}"; fi; }

# --- Attrappen -----------------------------------------------------------------
B="$W/bin"; mkdir -p "$B" "$W/ziel" "$W/conf" "$W/modules" "$W/backup"
printf '#!/bin/sh\n[ "$1" = "-u" ] && shift 2\nexec "$@"\n' >"$B/sudo"
# Dienst tot, wenn: Datei tot (immer), Binary kaputt (Stufe 1 hilft), Konfig kaputt (Stufe 2 hilft)
cat >"$B/systemctl" <<X
#!/bin/sh
echo "systemctl \$*" >>"$W/spur"
case "\$1" in
    is-active) [ -f "$W/tot" ] && exit 3
               grep -q kaputt "$W/ziel/pihole-FTL" 2>/dev/null && exit 3
               grep -q kaputt "$W/etc/pihole/pihole.toml" 2>/dev/null && exit 3
               exit 0 ;;
    show) echo ;;
esac
exit 0
X
printf '#!/bin/sh\nexit 0\n' >"$B/sleep"
printf '#!/bin/sh\necho "apt-mark $*" >>"%s/spur"\nexit 0\n' "$W" >"$B/apt-mark"
printf '#!/bin/sh\nexit 1\n' >"$B/dpkg"
# pihole: -v liest die Versionszeilen, -up aktualisiert Konfig + Binary
cat >"$B/pihole" <<X
#!/bin/sh
case "\$1" in
    -v) [ -f "$W/v-kaputt" ] && exit 1; cat "$W/versionen"; exit 0 ;;
    -up) echo "pihole -up" >>"$W/spur"
         if [ -f "$W/up-konfig-kaputt" ]; then echo "kaputt" >"$W/etc/pihole/pihole.toml"; else echo "neu" >"$W/etc/pihole/pihole.toml"; fi
         if [ -f "$W/up-ftl-kaputt" ]; then printf '#!/bin/sh\necho "v6.8 kaputt"\n' >"$W/ziel/pihole-FTL"
         else printf '#!/bin/sh\necho "v6.8"\n' >"$W/ziel/pihole-FTL"; fi
         chmod +x "$W/ziel/pihole-FTL"
         [ -f "$W/up-kaputt" ] && exit 1
         printf 'Core version is v6.4.4 (Latest: v6.4.4)\nFTL version is v6.8 (Latest: v6.8)\n' >"$W/versionen"
         exit 0 ;;
esac
exit 2
X
chmod +x "$B"/*

alt_ph() {
    rm -rf "$W/etc" "$W/usr" "$W/var"; mkdir -p "$W/etc/pihole/listsCache" "$W/etc/.pihole" "$W/usr/local/bin" "$W/var/www/html/admin"
    echo "alt" >"$W/etc/pihole/pihole.toml"; echo "db" >"$W/etc/pihole/gravity.db"
    echo "gross" >"$W/etc/pihole/pihole-FTL.db"; echo "c" >"$W/etc/pihole/listsCache/x"
    echo "core" >"$W/etc/.pihole/x"; echo "cli" >"$W/usr/local/bin/pihole"; echo "web" >"$W/var/www/html/admin/index"
    printf '#!/bin/sh\necho "v6.7.1"\n' >"$W/ziel/pihole-FTL"; chmod +x "$W/ziel/pihole-FTL"
    printf '  Core version is v6.4.3 (Latest: v6.4.4)\n  Web version is v6.6 (Latest: v6.6)\n  FTL version is v6.7.1 (Latest: v6.8)\n' >"$W/versionen"
    rm -f "$W/tot" "$W/up-kaputt" "$W/up-ftl-kaputt" "$W/up-konfig-kaputt" "$W/v-kaputt"
    rm -f "$W"/backup/*
}
aktuell() { printf '  Core version is v6.4.3 (Latest: v6.4.3)\n  FTL version is v6.7.1 (Latest: v6.7.1)\n' >"$W/versionen"; }

cp "$LIB" "$W/modules/lib_common.sh"
sed -e 's/^# uuo-modul:   <name>/# uuo-modul:   pihole/' -e 's/^# uuo-projekt: <projekt>/# uuo-projekt: test/' \
    "$VORLAGE" >"$W/modules/30-update_pihole.sh"
konf() {
    sed -e "s#--exclude=etc/#--exclude=${WR}/etc/#" \
        -e "s# /etc/pihole /etc/.pihole /usr/local/bin/pihole /var/www/html/admin# $W/etc/pihole $W/etc/.pihole $W/usr/local/bin/pihole $W/var/www/html/admin#" \
        -e "s#^ZIEL=\"/usr/bin/pihole-FTL\"#ZIEL=\"$W/ziel/pihole-FTL\"#" "$BSP" >"$W/conf/pihole.conf"
}
lauf() {
    : >"$W/log"; : >"$W/spur"
    ( cd "$W" && env PATH="$B:$PATH" UUO_MODUL_KONF_DIR="$W/conf" UUO_TMP="$W" LOG_FILE="$W/log" \
        BACKUP_DIR="$W/backup" UPDATEROUTINE_LOG_WIRED=1 DRY_RUN=0 "$@" \
        bash "$W/modules/30-update_pihole.sh" >>"$W/log" 2>&1 ); RC=$?
}
befehl() {  # befehl <args...> -> Ausgabe nach $W/aus, rc in RC
    ( cd "$W" && env PATH="$B:$PATH" UUO_MODUL_KONF_DIR="$W/conf" UUO_TMP="$W" LOG_FILE="$W/log" \
        BACKUP_DIR="$W/backup" UPDATEROUTINE_LOG_WIRED=1 DRY_RUN=0 \
        bash "$W/modules/30-update_pihole.sh" "$@" >"$W/aus" 2>&1 ); RC=$?
}
im_log() { grep -q -- "$1" "$W/log"; echo $?; }
konfig() { cat "$W/etc/pihole/pihole.toml"; }
ftl() { "$W/ziel/pihole-FTL"; }
archiv() { ls "$W"/backup/pihole-konfig.[0-9]*.tgz 2>/dev/null | head -n1; }
prog() { ls "$W"/backup/pihole-ftl.[0-9]* 2>/dev/null | head -n1; }

[ -s "$BSP" ] || { echo "Beispiel fehlt: $BSP" >&2; exit 2; }
pruef "B0 Beispiel ohne Geraetewerte (keine Adresse, kein Benutzer-Home)" \
    "$(! grep -Eq '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+|/home/' "$BSP"; echo $?)"

# --- T: Gate und Pfade gegen den Bestand -----------------------------------------
gate_vorlage() { lauf DRY_RUN=1; echo "$RC $(grep -c 'Rueckstand erkannt' "$W/log")"; }
alt_ph; konf
G_V_rueck="$(gate_vorlage)"; aktuell; G_V_akt="$(gate_vorlage)"; touch "$W/v-kaputt"; G_V_unb="$(gate_vorlage)"
pruef "T1 Vorlage: Rueckstand -> weiter, aktuell -> rc 0, nicht feststellbar -> rc 1" \
    "$([ "$G_V_rueck" = "0 1" ] && [ "$G_V_akt" = "0 0" ] && [ "${G_V_unb%% *}" = 1 ] && [ "$(im_log 'NICHT blind')" = 0 ]; echo $?)" \
    "rueck='$G_V_rueck' akt='$G_V_akt' unb='$G_V_unb'"
alt_ph; konf; echo "Pi-hole 7 -- neues Ausgabeformat" >"$W/versionen"; lauf
pruef "T1 unbekanntes Format von pihole -v: rc 1, kein Updater" "$([ $RC = 1 ] && [ "$(im_log 'unerwartetes Format')" = 0 ] && ! grep -q 'pihole -up' "$W/spur"; echo $?)" "rc=$RC"
if [ -n "$ORIG" ] && [ -r "$ORIG" ]; then
    mkdir -p "$W/orig"; cp "$ORIG" "$W/orig/update_pihole.sh"; cp "$LIB" "$W/orig/lib_common.sh"
    gate_orig() {
        : >"$W/log.orig"
        ( cd "$W" && env PATH="$B:$PATH" LOG_FILE="$W/log.orig" BACKUP_DIR="$W/backup.orig" UPDATEROUTINE_LOG_WIRED=1 DRY_RUN=1 \
            bash "$W/orig/update_pihole.sh" >>"$W/log.orig" 2>&1 ); local rc=$?
        # Bei Rueckstand will der Bestand die echten Pfade packen; die fehlen hier (rc 1).
        # Verglichen wird die Entscheidung des Gates, nicht der Rest.
        if grep -q 'Rueckstand erkannt' "$W/log.orig"; then echo "weiter"
        elif grep -q 'nichts zu tun' "$W/log.orig" && [ $rc = 0 ]; then echo "aktuell"
        elif grep -q 'NICHT blind' "$W/log.orig" && [ $rc = 1 ]; then echo "unbekannt"
        else echo "anders rc=$rc"; fi
    }
    alt_ph; O_r="$(gate_orig)"; aktuell; O_a="$(gate_orig)"; touch "$W/v-kaputt"; O_u="$(gate_orig)"
    pruef "T2 Bestand: dieselben drei Entscheidungen" "$([ "$O_r" = weiter ] && [ "$O_a" = aktuell ] && [ "$O_u" = unbekannt ]; echo $?)" "r='$O_r' a='$O_a' u='$O_u'"
    # T3 dieselben Pfade und Ausschluesse: Literale aus beiden Quelltexten
    p_orig="$(sed -n '/backup_tree "\$TREE_NAME"/,/)"/p' "$ORIG" | tr ' \\' '\n\n' | grep -E '^(--exclude=|/)' | sed 's/)"$//' | LC_ALL=C sort)"
    p_bsp="$(bash -c 'log(){ :; }; log_warn(){ :; }; source "$1"; printf "%s\n" "${SICHERUNG_PFADE[@]}"' _ "$BSP" | LC_ALL=C sort)"
    pruef "T3 dieselben Pfade und Ausschluesse wie der Bestand" "$([ -n "$p_orig" ] && [ "$p_orig" = "$p_bsp" ]; echo $?)" "Bestand='$(echo $p_orig)' Beispiel='$(echo $p_bsp)'"
    # T4 dasselbe Programm, derselbe Dienst, dasselbe gehaltene Paket
    w_orig="$(sed -n 's/^FTL_BIN="\(.*\)"/\1/p; s/^FTL_SVC="\(.*\)"/\1/p; s/^META_PKG="\(.*\)"/\1/p' "$ORIG" | tr '\n' ' ')"
    w_bsp="$(bash -c 'log(){ :; }; source "$1"; echo "$ZIEL $DIENST $PAKET_HALTEN "' _ "$BSP")"
    pruef "T4 dasselbe Programm, derselbe Dienst, dasselbe Paket" "$([ "$w_orig" = "$w_bsp" ]; echo $?)" "Bestand='$w_orig' Beispiel='$w_bsp'"
else
    echo "UEBERSPRUNGEN T2-T4 -- Bestandsmodul nicht angegeben (UUO_BESTAND_PIHOLE)"
fi

# --- S: scharf -------------------------------------------------------------------
alt_ph; konf; lauf
pruef "S1 Erfolg rc 0, Updater lief, neue Fassung" "$([ $RC = 0 ] && grep -q 'pihole -up' "$W/spur" && [ "$(ftl)" = v6.8 ] && [ "$(konfig)" = neu ]; echo $?)" "rc=$RC"
a="$(archiv)"; pbak="$(prog)"; st_a="${a##*/pihole-konfig.}"; st_a="${st_a%.tgz}"; st_p="${pbak##*/pihole-ftl.}"
pruef "S1 ... Paar mit einem Stempel: pihole-konfig.<st>.tgz + pihole-ftl.<st>" "$([ -n "$a" ] && [ -n "$pbak" ] && [ "$st_a" = "$st_p" ] && grep -q 'v6.7.1' "$pbak"; echo $?)" "archiv=${a##*/} prog=${pbak##*/}"
pruef "S1 ... Ausschluesse greifen (FTL-Datenbank, listsCache nicht im Archiv)" "$(l="$(tar tzf "$a")"; printf '%s\n' "$l" | grep -q 'etc/pihole/gravity.db$' && ! printf '%s\n' "$l" | grep -qE 'pihole-FTL\.db$|listsCache'; echo $?)"
pruef "S1 ... Dienst nicht gestoppt (DIENST_STOPPEN=0), aber geprueft" "$(! grep -qE 'systemctl (stop|start) pihole-FTL' "$W/spur" && grep -q 'systemctl is-active' "$W/spur"; echo $?)"
pruef "S1 ... Stand nach dem Lauf im Protokoll" "$(grep -A2 'Stand nach dem Lauf' "$W/log" | grep -q 'FTL version is v6.8'; echo $?)"
pruef "S1 ... pihole-meta gehalten" "$(grep -q 'apt-mark hold pihole-meta' "$W/spur"; echo $?)"

alt_ph; konf; aktuell; lauf
pruef "S2 aktuell: rc 0, kein Updater, keine Sicherung" "$([ $RC = 0 ] && ! grep -q 'pihole -up' "$W/spur" && [ -z "$(ls "$W/backup")" ]; echo $?)" "rc=$RC"
alt_ph; konf; aktuell; lauf FORCE_PIHOLE=1
pruef "S2 aktuell + FORCE_PIHOLE=1: Updater laeuft" "$([ $RC = 0 ] && grep -q 'pihole -up' "$W/spur"; echo $?)" "rc=$RC"
alt_ph; konf; touch "$W/v-kaputt"; lauf
pruef "S3 nicht feststellbar: rc 1, kein Updater, keine Sicherung" "$([ $RC = 1 ] && ! grep -q 'pihole -up' "$W/spur" && [ -z "$(ls "$W/backup")" ]; echo $?)" "rc=$RC"

# S4 Stufe 1: neues FTL kaputt -> nur Binary zurueck, Konfig bleibt neu
alt_ph; konf; touch "$W/up-ftl-kaputt"; lauf
pruef "S4 FTL tot: Stufe 1 holt nur das Binary, Archiv unberuehrt, rc 1" "$([ $RC = 1 ] && [ "$(ftl)" = v6.7.1 ] && [ "$(konfig)" = neu ] && [ "$(im_log 'Stufe 1 genuegt')" = 0 ] && [ "$(im_log 'Stufe 2')" = 1 ]; echo $?)" "rc=$RC ftl=$(ftl) konfig=$(konfig)"
# S5 Stufe 2: Konfig kaputt -> Binary zurueck hilft nicht, Archiv zurueck
alt_ph; konf; touch "$W/up-konfig-kaputt"; lauf
pruef "S5 Konfig kaputt: Stufe 2 spielt das Archiv zurueck, Dienst laeuft, rc 1" "$([ $RC = 1 ] && [ "$(ftl)" = v6.7.1 ] && [ "$(konfig)" = alt ] && [ "$(im_log 'Rollback vollstaendig')" = 0 ]; echo $?)" "rc=$RC konfig=$(konfig)"
# S6 Stufe 3: Dienst bleibt tot -> laut
alt_ph; konf; touch "$W/tot"; lauf
pruef "S6 Dienst bleibt tot: laut, Handarbeit, rc 1" "$([ $RC = 1 ] && [ "$(im_log 'Handarbeit noetig')" = 0 ] && [ "$(im_log 'journalctl -u pihole-FTL')" = 0 ]; echo $?)" "rc=$RC"
# S7 Updater meldet Fehler -> sofort zurueck (Entscheidung 11.10.), auch bei gesundem Dienst
alt_ph; konf; touch "$W/up-kaputt"; lauf
pruef "S7 Updater-Fehler: sofort Rollback, rc 1" "$([ $RC = 1 ] && [ "$(im_log 'Updater meldet Fehler -- Rollback')" = 0 ] && [ "$(ftl)" = v6.7.1 ]; echo $?)" "rc=$RC ftl=$(ftl)"

# S8 --staende zeigt Paare, auch unter den Namen des Bestands
alt_ph; konf; lauf
a="$(archiv)"; neu_st="${a##*/pihole-konfig.}"; neu_st="${neu_st%.tgz}"
echo alt >"$W/etc/pihole/pihole.toml"
( cd "$W/backup" && tar czf pihole-config.20260922-030635.tgz -C / "$WR/etc/pihole" 2>/dev/null )
echo neu >"$W/etc/pihole/pihole.toml"
printf '#!/bin/sh\necho "v6.6"\n' >"$W/backup/pihole-FTL.20260922-030635"; chmod +x "$W/backup/pihole-FTL.20260922-030635"
touch -d '2026-09-22 03:06' "$W/backup/pihole-config.20260922-030635.tgz" "$W/backup/pihole-FTL.20260922-030635"
befehl --staende
pruef "S8 --staende: neues Paar zuerst, alter Bestand mit Programm" "$([ $RC = 0 ] && head -n1 "$W/aus" | grep -q "^${neu_st} .*pihole-konfig\..*pihole-ftl\." \
      && grep -q '^20260922-030635 .*pihole-config\.20260922-030635\.tgz .*pihole-FTL\.20260922-030635$' "$W/aus"; echo $?)" "$(tr '\n' '|' <"$W/aus")"
befehl --list
pruef "S8 --list (Name im Bestand) wirkt wie --staende" "$([ $RC = 0 ] && grep -q '^20260922-030635 ' "$W/aus"; echo $?)" "rc=$RC"
# S9 --rollback <alter stand>: beide zurueck, aktueller Stand vorher gesichert
befehl --rollback 20260922-030635
pruef "S9 --rollback <stand des Bestands>: Programm und Archiv zurueck" "$([ $RC = 0 ] && [ "$(ftl)" = v6.6 ] && [ "$(konfig)" = alt ]; echo $?)" "rc=$RC ftl=$(ftl) konfig=$(konfig) $(tail -n3 "$W/aus" | tr '\n' '|')"
pruef "S9 ... vorher gesichert als pihole-konfig-vor-rollback + pihole-ftl-vor-rollback" "$(ls "$W"/backup/pihole-konfig-vor-rollback.*.tgz >/dev/null 2>&1 && grep -q v6.8 "$W"/backup/pihole-ftl-vor-rollback.* ; echo $?)"
ftl_vor="$(ftl)"; befehl --rollback gibtsnicht
pruef "S9 unbekannter Stand: rc 1, nichts geaendert" "$([ $RC = 1 ] && [ "$(ftl)" = "$ftl_vor" ]; echo $?)" "rc=$RC"

echo "---"
echo "$ok ok, $rot rot"
[ "$rot" -eq 0 ]
