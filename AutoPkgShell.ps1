<#
    AutoPkg Shell - PowerShell console for AutoPkg for Windows.
    Window title "AutoPkg Shell", turquoise (cyan) text, current folder = AutoPkg folder,
    command "autopkg <args>" calls autopkg.py with the Python from the AutoPkg Win Wizard settings.
    Started by AutoPkg Win Wizard (Overview) or by AutoPkgShell.cmd, inside "powershell.exe -NoExit".
#>
param(
    [string]$PythonExe,
    [string]$AutoPkgScript,
    [string]$DataDir = (Join-Path $env:LOCALAPPDATA 'AutoPkgWinWizard')
)

# Settings of the wizard, unless given as parameters
$settingsPath = Join-Path $DataDir 'settings.json'
if ((-not $PythonExe -or -not $AutoPkgScript) -and (Test-Path -LiteralPath $settingsPath)) {
    try {
        $s = [IO.File]::ReadAllText($settingsPath) | ConvertFrom-Json
        if (-not $PythonExe -and $s.PythonExe) { $PythonExe = [string]$s.PythonExe }
        if (-not $AutoPkgScript -and $s.AutoPkgScript) { $AutoPkgScript = [string]$s.AutoPkgScript }
    } catch { }
}
if (-not $PythonExe) { $PythonExe = 'py.exe' }
if (-not $AutoPkgScript) { $AutoPkgScript = 'C:\Tools\AutoPkg\autopkg.py' }

$Host.UI.RawUI.WindowTitle = 'AutoPkg Shell'
$Host.UI.RawUI.ForegroundColor = 'Cyan'
# Typed text: PSReadLine 2.x / 1.x
try { Set-PSReadLineOption -Colors @{ Default = 'Cyan' } -ErrorAction Stop } catch {
    try { Set-PSReadLineOption -TokenKind None -ForegroundColor Cyan -ErrorAction Stop } catch { }
}

$env:PYTHONIOENCODING = 'utf-8'
$global:AutoPkgPython = $PythonExe
$global:AutoPkgScriptPath = $AutoPkgScript
function global:autopkg { & $global:AutoPkgPython $global:AutoPkgScriptPath @args }

if (Test-Path -LiteralPath $AutoPkgScript) { Set-Location -LiteralPath (Split-Path $AutoPkgScript) }
Write-Host 'AutoPkg Shell'
Write-Host "  autopkg <command>  =  $PythonExe $AutoPkgScript <command>"
Write-Host '  e.g. autopkg version, autopkg list-recipes, autopkg run -v Firefox.download'
Write-Host ''
