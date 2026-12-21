@echo off
setlocal DisableDelayedExpansion
set "swHost=%SHELLWAVE_PS%"
if not defined swHost for %%I in (pwsh.exe) do set "swHost=%%~$PATH:I"
if not defined swHost set "swHost=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
rem timeout exits with an error for a non-console input handle.
set "swMode="
"%SystemRoot%\System32\timeout.exe" /t 0 /nobreak >nul 2>&1
if errorlevel 1 set "swMode=-NonInteractive"
"%swHost%" -NoProfile %swMode% -File "%~dp0src\Entry.ps1" %*
exit /b %errorlevel%
