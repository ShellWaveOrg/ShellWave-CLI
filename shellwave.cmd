@echo off
setlocal DisableDelayedExpansion
rem cmd.exe drops everything after a line break, and runs words after an & that a quote let out.
rem Look at the whole line first. Only the kind of problem goes to Entry.ps1, never the text.
set "SHELLWAVE_LINE="
set "swLeave=/b"
set "swSelf=%~f0"
setlocal EnableDelayedExpansion
set "swLine=!cmdcmdline!"
set swFeed=^


rem The two empty lines above belong to swFeed.
rem PowerShell starts a .cmd file as: cmd.exe /c ""PATH\shellwave.cmd" WORDS"
set "swTail="
set "swRest=!swLine:*cmd.exe /c ""=!"
if not "!swRest!"=="!swLine!" for /f delims^=^" %%P in ("!swRest!") do if /i "%%~nxP"=="shellwave.cmd" set "swTail=!swRest:*"=!"
rem Any other file name is a batch file that calls us. Its own words are not ours.
if not "!swRest!"=="!swLine!" if not defined swTail goto run
if defined swTail set "swLeave=" & set "swTail=!swTail:~0,-1!"
for %%F in ("!swFeed!") do set "swRest=!swLine:*%%~F=!"
if "!swRest!"=="!swLine!" goto word
rem A break in another command is not ours. Our name must come before the first one.
if defined swTail goto lost
set "swOurs="
for %%S in (".cmd" " " "	" "," ";") do (
    set "swName=!swLine:*shellwave%%~S=!"
    if not "!swName!"=="!swLine!" for %%F in ("!swFeed!") do if "!swName:*%%~F=!"=="!swRest!" set "swOurs=1"
)
set "swName=!swLine:*shellwave"=!"
if not "!swName!"=="!swLine!" for %%F in ("!swFeed!") do if "!swName:*%%~F=!"=="!swRest!" set "swOurs=1"
if not defined swOurs goto word
:lost
rem Nothing is lost when only spaces, tabs, quotes and more breaks follow.
if defined swRest set "swRest=!swRest:"=!"
if defined swRest set "swRest=!swRest: =!"
if defined swRest set "swRest=!swRest:	=!"
if defined swRest for /f delims^=^ eol^= %%A in ("!swRest!") do set "SHELLWAVE_LINE=break" & goto refuse

:word
rem Only commands that take free text are checked further, and only when PowerShell started them.
if not defined swTail goto run
rem The tail can still hold breaks at its end, so take the words of the first line.
set "swName="
for /f "tokens=1,2" %%A in ("!swTail!") do if not defined swName set "swName=%%A" & set "swWord=%%B"
if defined swName set "swName=!swName:"=!"
if not defined swName goto run
rem With options first, finding the command would need the rules for quotes. Check the text of any command then.
if "!swName:~0,1!"=="-" goto scan
if /i "!swName!"=="session" (
    if not defined swWord goto run
    set "swName=session-!swWord:"=!"
    if "!swName:~8,1!"=="-" goto scan
)
for %%N in (ask explain compare session-send session-note) do if /i "!swName!"=="%%N" goto scan
goto run

:scan
set "swRest="
for %%S in ("&" "|" "<" ">") do if not "!swTail:%%~S=!"=="!swTail!" set "swRest=1"
if not defined swRest goto run
rem cmd.exe ignores a carriage return, but for /f would skip a part that holds only one. copy /z prints one.
for /f %%C in ('copy /z "!swSelf!" nul') do set "swTail=!swTail:%%C=!"
rem Put each part between quotes on its own line. A symbol in an odd part is outside quotes and active.
rem Two quotes together change nothing, so drop them. Then only the last part can be empty, and the text
rem never grows past the limit of cmd.exe, which would crash it.
set "swParts=.!swTail:""=!"
for %%F in ("!swFeed!") do set "swParts=!swParts:"=%%~F!"
set "swFirst=1"
set "swOutside="
for /f delims^=^ eol^= %%A in ("!swParts!") do (
    rem Delayed expansion would drop text between exclamation marks from here on.
    if defined swFirst setlocal DisableDelayedExpansion
    set "swFirst="
    if defined swOutside (set "swOutside=") else (
        set "swOutside=1"
        rem A caret can hide a quote from cmd.exe the first time it reads the words, so take no chances.
        for /f "delims=&|<>^" %%P in (".%%A") do if not "%%P"==".%%A" goto active
    )
)
endlocal
goto run

:active
endlocal
set "SHELLWAVE_LINE=symbol"

:refuse
rem Entry.ps1 prints the message. For PowerShell, a plain exit ends cmd.exe before it runs the rest.
set "swJson="
if not "!swLine: --json=!"=="!swLine!" set "swJson=--json"
endlocal & set "SHELLWAVE_LINE=%SHELLWAVE_LINE%" & set "swLeave=%swLeave%" & set "swJson=%swJson%"
goto host

:run
endlocal
:host
set "swSelf="
set "swHost=%SHELLWAVE_PS%"
if not defined swHost for %%I in (pwsh.exe) do set "swHost=%%~$PATH:I"
if not defined swHost set "swHost=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if defined SHELLWAVE_LINE (
    "%swHost%" -NoProfile -NonInteractive -File "%~dp0src\Entry.ps1" %swJson%
    goto leave
)
rem timeout exits with an error for a non-console input handle.
set "swMode="
"%SystemRoot%\System32\timeout.exe" /t 0 /nobreak >nul 2>&1
if errorlevel 1 set "swMode=-NonInteractive"
"%swHost%" -NoProfile %swMode% -File "%~dp0src\Entry.ps1" %*
exit /b %errorlevel%

:leave
exit %swLeave% %errorlevel%
