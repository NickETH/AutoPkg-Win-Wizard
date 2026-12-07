@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0fake-autopkg.ps1" %*
exit /b %ERRORLEVEL%
