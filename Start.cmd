@echo off
rem Starts AutoPkg Win Wizard (GUI).
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0AutoPkgWinWizard.ps1"
