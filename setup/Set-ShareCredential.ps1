<#
    Stores a Windows credential (Credential Manager, "cmdkey /add") for the server of the
    BMS import share (BMS_IMPORT_PATH_TST) and then tests the access to the share.
    The password is entered in this console window; cmdkey prompts for it itself, so it
    never appears on a command line. Started by AutoPkg Win Wizard (Setup tab).
#>
param(
    [Parameter(Mandatory = $true)][string]$Server,
    [Parameter(Mandatory = $true)][string]$UserName,
    [string]$TestPath,
    [ValidateSet('de', 'en')][string]$Lang = 'de'
)
$ErrorActionPreference = 'Stop'

$msg = @{
    de = @{
        Title    = 'Windows-Anmeldeinformation für \\{0} (Benutzer {1})'
        Prompt   = 'cmdkey fragt jetzt nach dem Kennwort (die Eingabe ist nicht sichtbar).'
        Failed   = 'cmdkey ist fehlgeschlagen (Exit-Code {0}).'
        Testing  = 'Teste den Zugriff auf {0} …'
        Ok       = 'Zugriff OK.'
        NoAccess = 'Kein Zugriff. Prüfen Sie Benutzer/Kennwort und Freigabe-Rechte. Besteht schon eine Verbindung mit einem anderen Konto, gilt die neue Anmeldeinformation erst nach »net use \\{0} /delete« bzw. nach einer Neuanmeldung.'
    }
    en = @{
        Title    = 'Windows credential for \\{0} (user {1})'
        Prompt   = 'cmdkey now asks for the password (input is not shown).'
        Failed   = 'cmdkey failed (exit code {0}).'
        Testing  = 'Testing access to {0} …'
        Ok       = 'Access OK.'
        NoAccess = 'No access. Check user/password and share permissions. If a connection with another account already exists, the new credential only applies after "net use \\{0} /delete" or after signing in again.'
    }
}[$Lang]

Write-Host ($msg.Title -f $Server, $UserName) -ForegroundColor Cyan
Write-Host $msg.Prompt
& cmdkey.exe "/add:$Server" "/user:$UserName" /pass
if ($LASTEXITCODE) { throw ($msg.Failed -f $LASTEXITCODE) }

if ($TestPath) {
    Write-Host ''
    Write-Host ($msg.Testing -f $TestPath)
    if (Test-Path -LiteralPath $TestPath) { Write-Host $msg.Ok -ForegroundColor Green }
    else { Write-Host ($msg.NoAccess -f $Server) -ForegroundColor Yellow; exit 2 }
}
