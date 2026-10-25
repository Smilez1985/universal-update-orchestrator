#!/bin/bash
# alle.sh -- die ganze Testsuite in einem Lauf, wie die CI.
# Gedacht fuer den abgekoppelten Lauf ueber ci-klingel (Regel: auf Tests
# wird nie im Turn gewartet):
#   sh ci-klingel.sh lokal uuo-<stempel> -- bash tests/alle.sh
# rc = Zahl der gescheiterten Stufen.

HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd -- "$HIER/.." || exit 2
rot=0
stufe() {  # stufe <name> <befehl...>
    local n="$1"; shift
    if out="$("$@" 2>&1)"; then
        echo "ok    $n: $(printf '%s\n' "$out" | tail -n1)"
    else
        echo "ROT   $n"; printf '%s\n' "$out" | grep -E '^(ROT|UNBELEGT|SYNTAX)' | head -20
        rot=$((rot + 1))
    fi
}
syntax() { local f r=0; for f in uuo install.sh modules/*.sh pc/*.sh tests/*.sh templates/*.sh; do bash -n "$f" || { echo "SYNTAX $f"; r=1; }; done; echo "bash -n"; return $r; }
stufe Syntax       syntax
stufe uuo          bash tests/test_uuo.sh
stufe fullbackup   bash tests/test_fullbackup_rc.sh
stufe Gegenprobe   bash tests/gegenprobe_uuo.sh
stufe install      bash tests/test_install.sh
stufe Gegenprobe-install bash tests/gegenprobe_install.sh
stufe Modulvorlage  bash tests/test_modulvorlage.sh
stufe Gegenprobe-Modulvorlage bash tests/gegenprobe_modulvorlage.sh
stufe Reihenfolge bash tests/test_reihenfolge.sh
stufe Gegenprobe-Reihenfolge bash tests/gegenprobe_reihenfolge.sh
stufe Sicherungsvorlage bash tests/test_sicherungsvorlage.sh
stufe Gegenprobe-Sicherungsvorlage bash tests/gegenprobe_sicherungsvorlage.sh
stufe pishrink-Ablage bash tests/test_pishrink_ablage.sh
stufe Gegenprobe-pishrink-Ablage bash tests/gegenprobe_pishrink_ablage.sh
stufe Sicherungsziel bash tests/test_sicherungsziel.sh
stufe Sicherungsname bash tests/test_sicherungsname.sh
stufe Gegenprobe-Sicherungsname bash tests/gegenprobe_sicherungsname.sh
stufe pishrink-Altname bash tests/test_pishrink_altname.sh
stufe Gegenprobe-pishrink-Altname bash tests/gegenprobe_pishrink_altname.sh
stufe Gegenprobe-Sicherungsziel bash tests/gegenprobe_sicherungsziel.sh
stufe install-Ziel bash tests/test_install_ziel.sh
stufe Gegenprobe-install-Ziel bash tests/gegenprobe_install_ziel.sh
stufe Beispiel-caddy bash tests/test_beispiel_caddy.sh
stufe Gegenprobe-Beispiel-caddy bash tests/gegenprobe_beispiel_caddy.sh
stufe Beispiel-headscale bash tests/test_beispiel_headscale.sh
stufe Gegenprobe-Beispiel-headscale bash tests/gegenprobe_beispiel_headscale.sh
stufe Beispiel-vaultwarden bash tests/test_beispiel_vaultwarden.sh
stufe Gegenprobe-Beispiel-vaultwarden bash tests/gegenprobe_beispiel_vaultwarden.sh
stufe Beispiel-pihole bash tests/test_beispiel_pihole.sh
stufe Gegenprobe-Beispiel-pihole bash tests/gegenprobe_beispiel_pihole.sh
stufe Aufraeumen bash tests/test_aufraeumen.sh
stufe Gegenprobe-Aufraeumen bash tests/gegenprobe_aufraeumen.sh
echo "--- $rot Stufe(n) rot"
exit "$rot"
