#!/bin/bash
# betroffen.sh -- lokaler Lauf: nur was die Aenderung beruehrt.
# Die ganze Suite (tests/alle.sh) laeuft in der GitHub-CI auf entwicklung.
#
# Regel (wie woa-l): lokal die betroffene Testdatei; ihre Gegenprobe nur,
# wenn Test oder Gegenprobe selbst neu bzw. geaendert sind. Ganze Suite
# lokal nur bei Arbeit an der CI oder unerklaerlich roter GitHub-CI.
#
# Aenderung = git diff gegen HEAD plus neue, nicht ignorierte Dateien.
# rc = Zahl der gescheiterten Stufen.

HIER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd -- "$HIER/.." || exit 2
export GIT_CONFIG_NOSYSTEM=1

geaendert="$( { git diff --name-only HEAD && git ls-files --others --exclude-standard; } 2>/dev/null | sort -u)"
[ -n "$geaendert" ] || { echo "keine Aenderung gegen HEAD -- nichts zu pruefen"; exit 0; }
hat() { printf '%s\n' "$geaendert" | grep -qE "$1"; }

rot=0; lief=0
stufe() {
    local n="$1"; shift; lief=$((lief + 1))
    if out="$("$@" 2>&1)"; then
        echo "ok    $n: $(printf '%s\n' "$out" | tail -n1)"
    else
        echo "ROT   $n"; printf '%s\n' "$out" | grep -E '^(ROT|UNBELEGT|SYNTAX)' | head -20
        rot=$((rot + 1))
    fi
}
syntax() { local f r=0; for f in uuo install.sh modules/*.sh pc/*.sh tests/*.sh templates/*.sh; do bash -n "$f" || { echo "SYNTAX $f"; r=1; }; done; echo "bash -n"; return $r; }

stufe Syntax syntax
if hat '^(uuo|modules/lib_common\.sh|templates/uuo-meldung\.sh|tests/test_uuo\.sh|tests/gegenprobe_uuo\.sh)$'; then
    stufe uuo bash tests/test_uuo.sh
    hat '^tests/(test_uuo|gegenprobe_uuo)\.sh$' && stufe Gegenprobe-uuo bash tests/gegenprobe_uuo.sh
fi
if hat '^(modules/10-update_fullbackup\.sh|modules/lib_common\.sh|tests/test_fullbackup_rc\.sh)$'; then
    stufe fullbackup bash tests/test_fullbackup_rc.sh
fi
if hat '^(install\.sh|uuo|VERSION|modules/|templates/|tests/test_install\.sh|tests/gegenprobe_install\.sh)'; then
    stufe install bash tests/test_install.sh
    hat '^tests/(test_install|gegenprobe_install)\.sh$' && stufe Gegenprobe-install bash tests/gegenprobe_install.sh
fi
if hat '^(templates/modul\.sh\.template|modules/lib_common\.sh|tests/test_modulvorlage\.sh|tests/gegenprobe_modulvorlage\.sh)$'; then
    stufe Modulvorlage bash tests/test_modulvorlage.sh
    hat '^tests/(test_modulvorlage|gegenprobe_modulvorlage)\.sh$' && stufe Gegenprobe-Modulvorlage bash tests/gegenprobe_modulvorlage.sh
fi
if hat '^(templates/modul\.sh\.template|modules/lib_common\.sh|tests/test_reihenfolge\.sh|tests/gegenprobe_reihenfolge\.sh)$'; then
    stufe Reihenfolge bash tests/test_reihenfolge.sh
    hat '^(templates/modul\.sh\.template|modules/lib_common\.sh|tests/(test_reihenfolge|gegenprobe_reihenfolge)\.sh)$' && stufe Gegenprobe-Reihenfolge bash tests/gegenprobe_reihenfolge.sh
fi
if hat '^(templates/sicherung\.sh\.template|uuo|modules/lib_common\.sh|tests/test_sicherungsvorlage\.sh|tests/gegenprobe_sicherungsvorlage\.sh)$'; then
    stufe Sicherungsvorlage bash tests/test_sicherungsvorlage.sh
    hat '^tests/(test_sicherungsvorlage|gegenprobe_sicherungsvorlage)\.sh$' && stufe Gegenprobe-Sicherungsvorlage bash tests/gegenprobe_sicherungsvorlage.sh
fi
if hat '^(modules/10-update_fullbackup\.sh|modules/25-update_pishrink\.sh|modules/lib_common\.sh|pc/pi-shrink\.sh|tests/test_pishrink_ablage\.sh|tests/gegenprobe_pishrink_ablage\.sh)$'; then
    stufe pishrink-Ablage bash tests/test_pishrink_ablage.sh
    hat '^tests/(test_pishrink_ablage|gegenprobe_pishrink_ablage)\.sh$' && stufe Gegenprobe-pishrink-Ablage bash tests/gegenprobe_pishrink_ablage.sh
fi
if hat '^(modules/10-update_fullbackup\.sh|modules/lib_common\.sh|tests/test_sicherungsziel\.sh|tests/gegenprobe_sicherungsziel\.sh)$'; then
    stufe Sicherungsziel bash tests/test_sicherungsziel.sh
    hat '^tests/(test_sicherungsziel|gegenprobe_sicherungsziel)\.sh$' && stufe Gegenprobe-Sicherungsziel bash tests/gegenprobe_sicherungsziel.sh
fi
if hat '^(modules/10-update_fullbackup\.sh|modules/lib_common\.sh|tests/test_sicherungsname\.sh|tests/gegenprobe_sicherungsname\.sh)$'; then
    stufe Sicherungsname bash tests/test_sicherungsname.sh
    hat '^(modules/10-update_fullbackup\.sh|tests/(test_sicherungsname|gegenprobe_sicherungsname)\.sh)$' && stufe Gegenprobe-Sicherungsname bash tests/gegenprobe_sicherungsname.sh
fi
if hat '^(pc/pi-shrink\.sh|tests/test_pishrink_altname\.sh|tests/gegenprobe_pishrink_altname\.sh)$'; then
    stufe pishrink-Altname bash tests/test_pishrink_altname.sh
    stufe Gegenprobe-pishrink-Altname bash tests/gegenprobe_pishrink_altname.sh
fi
if hat '^(install\.sh|modules/10-update_fullbackup\.sh|tests/test_install_ziel\.sh|tests/gegenprobe_install_ziel\.sh)$'; then
    stufe install-Ziel bash tests/test_install_ziel.sh
    hat '^tests/(test_install_ziel|gegenprobe_install_ziel)\.sh$' && stufe Gegenprobe-install-Ziel bash tests/gegenprobe_install_ziel.sh
fi
if hat '^(templates/modul\.sh\.template|templates/beispiele/caddy\.conf\.example|modules/lib_common\.sh|tests/test_beispiel_caddy\.sh|tests/gegenprobe_beispiel_caddy\.sh)$'; then
    stufe Beispiel-caddy bash tests/test_beispiel_caddy.sh
    hat '^tests/(test_beispiel_caddy|gegenprobe_beispiel_caddy)\.sh$' && stufe Gegenprobe-Beispiel-caddy bash tests/gegenprobe_beispiel_caddy.sh
fi
if hat '^(templates/modul\.sh\.template|templates/beispiele/headscale\.conf\.example|modules/lib_common\.sh|tests/test_beispiel_headscale\.sh|tests/gegenprobe_beispiel_headscale\.sh)$'; then
    stufe Beispiel-headscale bash tests/test_beispiel_headscale.sh
    hat '^tests/(test_beispiel_headscale|gegenprobe_beispiel_headscale)\.sh$' && stufe Gegenprobe-Beispiel-headscale bash tests/gegenprobe_beispiel_headscale.sh
fi
if hat '^(templates/modul\.sh\.template|templates/beispiele/vaultwarden\.conf\.example|modules/lib_common\.sh|tests/test_beispiel_vaultwarden\.sh|tests/gegenprobe_beispiel_vaultwarden\.sh)$'; then
    stufe Beispiel-vaultwarden bash tests/test_beispiel_vaultwarden.sh
    hat '^tests/(test_beispiel_vaultwarden|gegenprobe_beispiel_vaultwarden)\.sh$' && stufe Gegenprobe-Beispiel-vaultwarden bash tests/gegenprobe_beispiel_vaultwarden.sh
fi
if hat '^(templates/modul\.sh\.template|templates/beispiele/pihole\.conf\.example|modules/lib_common\.sh|tests/test_beispiel_pihole\.sh|tests/gegenprobe_beispiel_pihole\.sh)$'; then
    stufe Beispiel-pihole bash tests/test_beispiel_pihole.sh
    hat '^tests/(test_beispiel_pihole|gegenprobe_beispiel_pihole)\.sh$' && stufe Gegenprobe-Beispiel-pihole bash tests/gegenprobe_beispiel_pihole.sh
fi
if hat '^(templates/uuo-aufraeumen\.sh|templates/uuo-herunterfahren\.sh|templates/kurzbefehle\.sh|tests/test_aufraeumen\.sh|tests/gegenprobe_aufraeumen\.sh)$'; then
    stufe Aufraeumen bash tests/test_aufraeumen.sh
    hat '^tests/(test_aufraeumen|gegenprobe_aufraeumen)\.sh$' && stufe Gegenprobe-Aufraeumen bash tests/gegenprobe_aufraeumen.sh
fi
echo "--- $lief Stufe(n), $rot rot (ganze Suite: GitHub-CI)"
exit "$rot"
