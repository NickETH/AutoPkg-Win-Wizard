<#
    Installs the Python packages of the processors in autopkg/NickETH-recipes
    (requirements-processors.txt) and initializes Playwright (Chromium browser).
    Same commands as in the NickETH-recipes README:
        py -m pip install --prefer-binary -r requirements-processors.txt
        py -m playwright install --no-shell chromium
    Started by AutoPkg Win Wizard (Setup tab) in its own console window.
#>
param(
    [string]$PythonExe = 'py',
    [string]$RequirementsFile,          # local file (e.g. from the repo checkout); empty = download
    [string]$RequirementsUrl = 'https://raw.githubusercontent.com/autopkg/NickETH-recipes/master/requirements-processors.txt',
    [string]$DownloadDir = $PWD.Path,
    [switch]$SkipPip,
    [switch]$SkipPlaywright,
    [ValidateSet('de', 'en')][string]$Lang = 'de'
)
$ErrorActionPreference = 'Stop'

$msg = @{
    de = @{
        Download = 'Lade {0} …'
        File     = 'Requirements-Datei: {0}'
        Pip      = 'Installiere die Python-Pakete (pip) …'
        Pw       = 'Initialisiere Playwright (Chromium wird heruntergeladen) …'
        Failed   = '{0} ist fehlgeschlagen (Exit-Code {1}).'
        UserHint = 'Hinweis: Ist Python für alle Benutzer installiert, installiert pip ohne Administratorrechte in das Benutzerprofil. Das genügt für AutoPkg unter diesem Konto.'
    }
    en = @{
        Download = 'Downloading {0} …'
        File     = 'Requirements file: {0}'
        Pip      = 'Installing the Python packages (pip) …'
        Pw       = 'Initializing Playwright (downloading Chromium) …'
        Failed   = '{0} failed (exit code {1}).'
        UserHint = 'Note: if Python is installed for all users, pip installs into the user profile without admin rights. That is enough for AutoPkg under this account.'
    }
}[$Lang]

function Invoke-Step([string]$title, [string[]]$arguments) {
    Write-Host ''
    Write-Host $title -ForegroundColor Cyan
    Write-Host ("> $PythonExe " + ($arguments -join ' ')) -ForegroundColor DarkGray
    & $PythonExe @arguments
    if ($LASTEXITCODE) { throw ($msg.Failed -f $arguments[1], $LASTEXITCODE) }
}

if (-not $SkipPip) {
    if (-not $RequirementsFile -or -not (Test-Path -LiteralPath $RequirementsFile)) {
        New-Item -ItemType Directory -Force $DownloadDir | Out-Null
        $RequirementsFile = Join-Path $DownloadDir 'requirements-processors.txt'
        Write-Host ($msg.Download -f $RequirementsUrl)
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri $RequirementsUrl -OutFile $RequirementsFile -UseBasicParsing -TimeoutSec 60
    }
    Write-Host ($msg.File -f $RequirementsFile)
    Write-Host $msg.UserHint -ForegroundColor DarkGray
    Invoke-Step $msg.Pip @('-m', 'pip', 'install', '--prefer-binary', '-r', $RequirementsFile)
}
if (-not $SkipPlaywright) {
    Invoke-Step $msg.Pw @('-m', 'playwright', 'install', '--no-shell', 'chromium')
}
