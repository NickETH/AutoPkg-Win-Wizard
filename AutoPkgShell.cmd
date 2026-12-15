@echo off
rem Opens the AutoPkg Shell (PowerShell, turquoise text, "autopkg" command).
start "AutoPkg Shell" powershell.exe -NoProfile -NoExit -ExecutionPolicy Bypass -File "%~dp0AutoPkgShell.ps1"
