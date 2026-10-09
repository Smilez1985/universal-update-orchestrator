# uuo-meldung.sh -- zeigt eine offene uuo-Meldung beim Anmelden (DESIGN U7).
# Wird von install.sh nach /etc/bashrc.d/ (DietPi) bzw. /etc/profile.d/
# gelegt und dort von der Shell eingelesen -- nicht ausfuehren.
# install.sh setzt den tatsaechlichen UUO_STATE ein.
# Bleibt sichtbar, bis sie mit `uuo --quittieren` quittiert ist.
__uuo_meldung="${UUO_STATE:-@UUO_STATE@}/meldung"
if [ -r "$__uuo_meldung" ] && [ -s "$__uuo_meldung" ]; then
    printf '\n\033[1;31m===== uuo: Meldung der Update-Routine =====\033[0m\n'
    cat -- "$__uuo_meldung"
    printf '\033[1;31m===== quittieren: uuo --quittieren =====\033[0m\n\n'
fi
unset __uuo_meldung
