@echo off
rem ---------------------------------------------------------------------------
rem  pihole-shrink.cmd -- Starter fuer den Aufgabenplaner
rem
rem  Zwei Aufgaben:
rem    1. sicherstellen, dass das Arbeitsskript am kanonischen Pfad liegt --
rem       falls nicht, von einer der hinterlegten Quellen holen
rem    2. es in WSL starten
rem
rem  Das Skript wird NICHT direkt von /mnt/c ausgefuehrt, sondern vorher ins
rem  Linux-Dateisystem kopiert. Zwei Gruende: eine unter Windows gespeicherte
rem  Datei traegt CRLF-Zeilenenden, an denen bash scheitert, und auf /mnt/c
rem  laesst sich das Ausfuehrbar-Bit nicht zuverlaessig setzen.
rem
rem  Aufgabenplaner: zwei Ausloeser auf dieselbe Aufgabe
rem    - Bei Systemstart
rem    - Woechentlich, Freitag 23:00   (der Pi sichert um 21:00)
rem  "Nur ausfuehren, wenn angemeldet" NICHT setzen -- sonst laeuft die
rem  Aufgabe beim Systemstart nicht. Hoechste Rechte anhaken.
rem ---------------------------------------------------------------------------
setlocal EnableExtensions

set "DISTRO=<wsl-distribution>"
set "KANON=C:\ProgramData\PiHoleShrink"
set "SCRIPT=%KANON%\pihole-shrink.sh"
set "LOGFILE=%KANON%\starter.log"

rem Quellen in der Reihenfolge, in der sie versucht werden
set "QUELLE1=<lokaler-ordner>\pishrink\pihole-shrink.sh"
set "QUELLE2=\\<nas>\<freigabe>\<sicherungsordner>\pishrink\pihole-shrink.sh"

set "WSLSCRIPT=/mnt/c/ProgramData/PiHoleShrink/pihole-shrink.sh"
set "WSLZIEL=/opt/pihole-shrink/pihole-shrink.sh"

if not exist "%KANON%" mkdir "%KANON%" >nul 2>&1

echo(>>"%LOGFILE%"
echo [%DATE% %TIME%] Start>>"%LOGFILE%"

rem --- 1. Arbeitsskript beschaffen, falls es fehlt ---------------------------
if not exist "%SCRIPT%" (
    echo [%DATE% %TIME%] Skript fehlt am kanonischen Pfad>>"%LOGFILE%"
    if exist "%QUELLE1%" (
        copy /Y "%QUELLE1%" "%SCRIPT%" >nul 2>&1
        echo [%DATE% %TIME%] von Quelle 1 geholt: %QUELLE1%>>"%LOGFILE%"
    )
)
if not exist "%SCRIPT%" (
    if exist "%QUELLE2%" (
        copy /Y "%QUELLE2%" "%SCRIPT%" >nul 2>&1
        echo [%DATE% %TIME%] von Quelle 2 geholt: %QUELLE2%>>"%LOGFILE%"
    )
)
if not exist "%SCRIPT%" (
    echo [%DATE% %TIME%] ABBRUCH: keine Quelle erreichbar>>"%LOGFILE%"
    echo Dritte Quelle ist der Pi-hole selbst:>>"%LOGFILE%"
    echo   <UUO_HOME>/pc/pihole-shrink.sh  -- von Hand holen>>"%LOGFILE%"
    exit /b 1
)

rem --- 2. In WSL kopieren, Zeilenenden geradeziehen, ausfuehren --------------
wsl -d %DISTRO% -u root -- bash -c "mkdir -p /opt/pihole-shrink && cp -f %WSLSCRIPT% %WSLZIEL% && sed -i ^s/\\r$//^ %WSLZIEL% && chmod 0750 %WSLZIEL% && bash %WSLZIEL% %*"
set "RC=%ERRORLEVEL%"

echo [%DATE% %TIME%] Ende, Rueckgabe %RC%>>"%LOGFILE%"
exit /b %RC%
