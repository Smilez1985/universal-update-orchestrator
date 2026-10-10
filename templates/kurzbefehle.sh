# uuo-kurzbefehle.sh -- kleine Kurzbefehle fuer die Shell (DESIGN U19).
# Wird von install.sh nach /etc/bashrc.d/ (DietPi) bzw. /etc/profile.d/
# gelegt und dort von der Shell eingelesen -- nicht ausfuehren.
# Jeder Befehl wird nur angelegt, wenn es ihn noch nicht gibt (Alias,
# Funktion oder Programm gleichen Namens bleiben unberuehrt).

# cls -- Bildschirm leeren, wie unter Windows gewohnt
if ! command -v cls >/dev/null 2>&1 && command -v clear >/dev/null 2>&1; then
    alias cls='clear'
fi
