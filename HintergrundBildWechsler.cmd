@echo off
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if defined PROCESSOR_ARCHITEW6432 set "PS=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
start "" "%PS%" -NoProfile -Sta -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0HintergrundBildWechsler.ps1"
endlocal
