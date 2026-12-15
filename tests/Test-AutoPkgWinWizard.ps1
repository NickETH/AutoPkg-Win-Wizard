#Requires -Version 5.1
<#
.SYNOPSIS
    Tests for AutoPkg Win Wizard (without a real AutoPkg, using tests\fake-autopkg.cmd).
.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File tests\Test-AutoPkgWinWizard.ps1
.PARAMETER Gui
    Also load the GUI in smoke test mode (briefly opens a window).
#>
param([switch]$Gui, [string]$WorkDir)

$ErrorActionPreference = 'Stop'
$AppRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
if (-not $WorkDir) { $WorkDir = Join-Path ([IO.Path]::GetTempPath()) ("WizardTest-" + [guid]::NewGuid().ToString('N').Substring(0, 8)) }
$DataDir = Join-Path $WorkDir 'data'
$script:Failed = 0
$script:Passed = 0

function Assert($cond, [string]$what) {
    if ($cond) { $script:Passed++; Write-Host "  ok    $what" -ForegroundColor Green }
    else { $script:Failed++; Write-Host "  FAIL  $what" -ForegroundColor Red }
}

function Write-Utf8([string]$path, [string]$text) {
    New-Item -ItemType Directory -Force (Split-Path $path) | Out-Null
    [IO.File]::WriteAllText($path, $text, (New-Object Text.UTF8Encoding $false))
}

# ------------------------------------------------------------------ test data
$repo = Join-Path $WorkDir 'repos\com.github.test.recipes'
$ovr = Join-Path $WorkDir 'overrides'
Write-Utf8 "$repo\Firefox\Firefox.download.recipe.yaml" @"
Description: |
  Downloads the latest Firefox
  MSI installer.
Identifier: com.github.test.download.Firefox
MinimumVersion: '2.3'
Input:
  NAME: Firefox
  Description: nested, must be ignored
Process:
  - Processor: URLDownloader
"@
Write-Utf8 "$repo\7-Zip\7-Zip.build.recipe" @"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Description</key><string>Builds 7-Zip</string>
  <key>Identifier</key><string>com.github.test.build.7-Zip</string>
  <key>ParentRecipe</key><string>com.github.test.download.7-Zip</string>
  <key>Input</key><dict><key>NAME</key><string>7-Zip</string></dict>
</dict>
</plist>
"@
Write-Utf8 "$repo\.git\ignored.download.recipe.yaml" "Identifier: should.not.appear"
Write-Utf8 "$ovr\Firefox.download.recipe.yaml" "Identifier: local.download.Firefox`nParentRecipe: com.github.test.download.Firefox`nInput:`n  NAME: Firefox`n"

$config = [ordered]@{
    RECIPE_OVERRIDE_DIRS = $ovr
    RECIPE_REPO_DIR      = (Join-Path $WorkDir 'repos')
    RECIPE_REPOS         = @{ $repo = @{ URL = 'https://github.com/test/recipes' } }
    RECIPE_SEARCH_DIRS   = @('.', $repo)
    SOME_FLAG            = $true
}
Write-Utf8 "$WorkDir\config.json" ($config | ConvertTo-Json -Depth 5)

$fake = Join-Path $AppRoot 'tests\fake-autopkg.cmd'
# Fake Recipe Editor: writes the recipe path it was started with
$fakeEditor = Join-Path $WorkDir 'editor\AutoPkgRecipeEditor.ps1'
Write-Utf8 $fakeEditor "param([string]`$RecipePath)`n[IO.File]::WriteAllText('$WorkDir\editor.out', `"[`$RecipePath]`")"
Write-Utf8 (Join-Path $WorkDir 'editor\Start.cmd') '@echo off'
$settings = [ordered]@{
    Language = 'de'; PythonExe = $fake; AutoPkgScript = ''; ConfigPath = "$WorkDir\config.json"; RecipeEditorPath = "$WorkDir\editor\Start.cmd"
    RepoUpdateBeforeRun = $true; Verbosity = 2; ExtraRunArgs = '-k "FOO=a b"'
    NotifyOnNew = $true; NotifyOnFailure = $true
}
Write-Utf8 "$DataDir\settings.json" ($settings | ConvertTo-Json)
Write-Utf8 "$DataDir\recipe_list.txt" "local.download.Firefox`ncom.github.test.build.7-Zip`nUnknown.download`n"
Write-Utf8 "$DataDir\jobs\Browser.txt" "com.github.test.build.7-Zip`n"
Write-Utf8 "$DataDir\repo-cache.json" (ConvertTo-Json @(
    @{ Name = 'autopkg/foo-recipes'; Url = 'https://github.com/autopkg/foo-recipes'; Stars = 3; Description = 'Foo'; Updated = '2026-01-01' },
    @{ Name = 'autopkg/other'; Url = 'https://github.com/autopkg/other'; Stars = 9; Description = 'kein Recipe-Repo'; Updated = '' },
    @{ Name = 'autopkg/NickETH-recipes'; Url = 'https://github.com/autopkg/NickETH-recipes'; Stars = 5; Description = 'Windows'; Updated = '' }))
$env:FAKE_OVERRIDE_DIR = $ovr

. (Join-Path $AppRoot 'AutoPkgWinWizard.Core.ps1')
$s = Read-Settings

Write-Host "Arbeitsordner: $WorkDir"
Write-Host 'CommandLine'
Assert ([AutoPkgWinWizard.CommandLine]::Join([string[]]@('a b', 'c"d', '', 'x\', 'e\\"')) -eq '"a b" "c\"d" "" x\ "e\\\\\""') 'Quote'
Assert (([AutoPkgWinWizard.CommandLine]::Split('-k "FOO=a b" --post  x') -join '|') -eq '-k|FOO=a b|--post|x') 'Split'

Write-Host 'Settings'
Assert ($s.Language -eq 'de' -and $s.Verbosity -eq 2 -and $s.MailPort -eq 587) 'Read-Settings mit Defaults'
$enc = Protect-Secret 'geheim'
Assert ($enc -and $enc -ne 'geheim' -and (Unprotect-Secret $enc) -eq 'geheim') 'DPAPI round trip'

Write-Host 'Rezepte'
$recipes = @(Get-Recipes $s)
Assert ($recipes.Count -eq 3) "3 Rezepte gefunden (.git ignoriert) – $($recipes.Count)"
$ff = $recipes | Where-Object { $_.Identifier -eq 'com.github.test.download.Firefox' }
Assert ($ff -and $ff.Description -eq 'Downloads the latest Firefox MSI installer.') "YAML-Blockbeschreibung: '$($ff.Description)'"
Assert ($ff.MinimumVersion -eq '2.3' -and $ff.Type -eq 'download' -and $ff.Repo -eq 'test/recipes') 'YAML-Felder, Typ, Repo'
Assert ($ff.OverrideName -eq 'Firefox.download') 'Override mit Eltern verknüpft'
$ov = $recipes | Where-Object IsOverride
Assert ($ov.Name -eq 'Firefox.download' -and $ov.RunKey -eq 'Firefox.download' -and $ov.Description -like 'Downloads*') 'Override: RunKey = Name, Beschreibung geerbt'
Assert ($ov.Type -eq 'download') 'Override: Typ vom Eltern-Rezept'
$sz = $recipes | Where-Object Name -eq '7-Zip.build'
Assert ($sz.Format -eq 'plist' -and $sz.ParentRecipe -eq 'com.github.test.download.7-Zip' -and $sz.RunKey -eq 'com.github.test.build.7-Zip') 'Plist-Rezept'

Write-Host 'AutoPkg-Aufruf / Pfade'
$sp = Read-Settings
$sp.PythonExe = 'py.exe'; $sp.AutoPkgScript = 'C:\Tools\AutoPkg\autopkg.py'
$cmd = Get-AutoPkgCommand $sp @('run', '-v', 'Firefox.download')
Assert ($cmd.File -eq 'py.exe' -and ($cmd.Args -join ' ') -eq 'C:\Tools\AutoPkg\autopkg.py run -v Firefox.download' -and $cmd.Env.PYTHONIOENCODING -eq 'utf-8') 'py autopkg.py <Argumente>'
Assert ((ConvertTo-HostPath $s '$APPDATA/AutoPkg/Cache') -eq "$env:APPDATA\AutoPkg\Cache") '$APPDATA in config.json-Pfaden'
Assert ((Get-ReportPath) -eq "$DataDir\report.plist") 'Report-Pfad im Datenordner'

Write-Host 'Repos'
Assert ((Test-RecipeRepoName 'autopkg/jgstew-recipes') -and -not (Test-RecipeRepoName 'autopkg/autopkg') -and -not (Test-RecipeRepoName 'someone/x-recipes') -and (Test-RecipeRepoName 'NickETH/sebtomasi-recipes')) 'nur *-recipes aus autopkg plus Standard-Repos'
Assert ($DefaultRepos.Count -eq 6 -and (Test-DefaultRepo 'autopkg/nicketh-recipes') -and -not (Test-DefaultRepo 'autopkg/foo-recipes')) 'Standard-Repos'
$av = @(Get-AvailableRepos)
Assert (($av.Name -join ',') -eq 'autopkg/foo-recipes,autopkg/NickETH-recipes') "Cache gefiltert: $($av.Name -join ',')"

Write-Host 'Sprache'
Initialize-Language ([pscustomobject]@{ Language = 'en' })
Assert ((T 'Speichern') -eq 'Save' -and ((T '{0} von {1} Rezepten') -f 1, 2) -eq '1 of 2 recipes' -and (T 'gibt es nicht') -eq 'gibt es nicht') 'Englisch, Fallback auf Deutsch'
Initialize-Language $s
Assert ((T 'Speichern') -eq 'Speichern') 'Deutsch'

Write-Host 'Suche / Report'
$sr = @(ConvertFrom-SearchOutput @('Name   Repo   Path', '----   ----   ----', 'A.download.recipe  owner/repo  A/A.download.recipe', 'B.recipe  recipes  B/B.recipe', '', 'To add ...'))
Assert ($sr.Count -eq 2 -and $sr[0].Repo -eq 'owner/repo' -and $sr[1].Path -eq 'B/B.recipe') 'search-Ausgabe parsen'
$sr = @(ConvertFrom-SearchOutput @('Name                 Repo        Path', '----                 ----        ----', 'VeryLongName2.recipe NickETH/x   A/B.recipe'))
Assert ($sr.Count -eq 1 -and $sr[0].Name -eq 'VeryLongName2.recipe' -and $sr[0].Repo -eq 'NickETH/x' -and $sr[0].Path -eq 'A/B.recipe') 'search: Spalten nach Kopf-Position'

Write-Host 'Headless-Lauf (-Run)'
$out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $AppRoot 'AutoPkgWinWizard.ps1') -Run -DataDir $DataDir
$rc = $LASTEXITCODE
Assert ($rc -eq 0) "Exit-Code 0 ($rc)"
$text = $out -join "`n"
Assert ($text -match 'repo-update all') 'repo-update vor dem Lauf'
Assert ($text -match 'run -vv local\.download\.Firefox com\.github\.test\.build\.7-Zip Unknown\.download --report-plist .+ -k "FOO=a b"') 'run-Argumente (Verbosity, Liste, Report, Extra)'
Assert ($text -match 'Processing local.download.Firefox') 'Ausgabe von autopkg weitergereicht'
Assert ($text -match 'The following new items were downloaded') 'Report ausgewertet'
Assert ($text -match 'Kein Benachrichtigungskanal aktiviert') 'Benachrichtigung geprüft'
$last = [IO.File]::ReadAllText("$DataDir\last-run.json") | ConvertFrom-Json
Assert ($last.NewItems -eq 1 -and $last.Failures -eq 1 -and $last.Recipes -eq 3) "last-run.json (neu $($last.NewItems), Fehler $($last.Failures))"
Assert ((Test-Path $last.Log) -and ([IO.File]::ReadAllText($last.Log) -match 'Firefox Setup 130\.0\.msi')) 'Protokolldatei geschrieben'

$out2 = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $AppRoot 'AutoPkgWinWizard.ps1') -Run -DataDir $DataDir -Recipes 'X.download;Y.download' -NoRepoUpdate -NoNotify
$t2 = $out2 -join "`n"
Assert ($LASTEXITCODE -eq 0 -and $t2 -notmatch 'repo-update' -and $t2 -match 'run -vv X\.download Y\.download' -and $t2 -notmatch 'Benachrichtigungskanal') '-Recipes / -NoRepoUpdate / -NoNotify'

$lock = Open-RunLock
$out3 = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $AppRoot 'AutoPkgWinWizard.ps1') -Run -DataDir $DataDir
Assert ($LASTEXITCODE -eq 3 -and ($out3 -join ' ') -match 'run\.lock') 'Paralleler Lauf wird verhindert'
$lock.Dispose()

Write-Host 'Benachrichtigungstexte'
$sum = Get-ReportSummary (Get-ReportPath)
Assert ($sum.Sections.Count -eq 1 -and $sum.Failures[0].Recipe -eq 'Broken.download') 'Leere Abschnitte ignoriert'
$html = Format-SummaryHtml $sum
Assert ($html -match '<th[^>]*>download_path</th>' -and $html -match 'Broken\.download') 'HTML'
Assert ((Get-NotificationSubject $sum) -match '1 neue.*1 Fehler') 'Betreff'

Write-Host 'config.json'
$cfg = Read-AutoPkgConfig $s
$cfg | Add-Member -NotePropertyName NEW_KEY -NotePropertyValue 'ä' -Force
Save-AutoPkgConfig $s $cfg
$bytes = [IO.File]::ReadAllBytes("$WorkDir\config.json")
Assert ($bytes[0] -ne 0xEF -and (Test-Path "$WorkDir\config.json.bak")) 'ohne BOM gespeichert, Backup angelegt'
$cfg2 = Read-AutoPkgConfig $s
Assert ($cfg2.NEW_KEY -eq 'ä' -and @($cfg2.RECIPE_SEARCH_DIRS).Count -eq 2 -and $cfg2.SOME_FLAG -eq $true) 'Werte erhalten'

function Set-TestLanguage([string]$lang) {
    $j = [IO.File]::ReadAllText("$DataDir\settings.json") | ConvertFrom-Json
    $j.Language = $lang
    Write-Utf8 "$DataDir\settings.json" ($j | ConvertTo-Json -Depth 5)
}

function Invoke-GuiSmoke([string]$name) {
    # with a timeout so an unexpected dialog does not block the test
    $outFile = Join-Path $WorkDir "smoke-$name.out"
    $p = Start-Process powershell.exe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', "`"$(Join-Path $AppRoot 'AutoPkgWinWizard.ps1')`"", '-SmokeTest', '-DataDir', "`"$DataDir`"") `
        -RedirectStandardOutput $outFile -PassThru -WindowStyle Hidden
    if (-not $p.WaitForExit(120000)) { $p.Kill(); Write-Host '    TIMEOUT' -ForegroundColor Red }
    $g = @(Get-Content $outFile -Encoding UTF8)
    $g | ForEach-Object { Write-Host "    $_" }
    $g -join "`n"
}

Write-Host 'Setup'
$st = @(Get-SetupStatus $s)
Assert ($st.Count -ge 16 -and ($st | Where-Object Name -eq 'AutoPkg') -and @($st | Where-Object Optional).Count -eq 4 -and ($st[0].State -in [string][char]0x2714, [string][char]0x2718)) 'Komponenten-Status'
$bmsCfg = Join-Path $WorkDir 'bms\config.json'
Write-Utf8 $bmsCfg '{ "BMS_SERVER1": "bms.example.test", "BMS_SERVER_PORT": "8443", "OTHER": 1 }'
$sb = [pscustomobject]@{ ConfigPath = $bmsCfg }
$bv = Get-BmsSettings $sb
Assert ($bv.BMS_SERVER1 -eq 'bms.example.test' -and $bv.BMS_SERVER_PORT -eq '8443' -and $bv.BMS_IMPORT_OU_GUID -eq '' -and $bv.BMS_OS4X86 -match 'Windows10' -and $bv.Count -eq 8) 'BMS-Werte aus config.json, sonst Standardwerte'
$bv.BMS_USERNAME1 = '  DOM\svc  '
$bp = Get-BmsScriptParams $sb $bv -Mode Write -SkipTest
Assert ($bp.ConfigPath -eq $bmsCfg -and $bp.Server -eq 'bms.example.test' -and $bp.Username -eq 'DOM\svc' -and -not $bp.Contains('ImportOuGuid') -and $bp.SkipTest -and -not $bp.Contains('AcceptSelfSignedCertificate') -and $bp.Module -in 'Skip', 'Install') 'BMS-Skript-Parameter (leere Werte fragt das Skript selbst)'
$bm = Get-BmsScriptParams $sb $bv -Mode ModuleOnly
Assert ($bm.ModuleOnly -and $bm.Module -eq 'Install' -and -not $bm.Contains('Server')) 'BMS: nur Modul installieren'
Assert ((Test-Path $BmsScriptPath) -and ((Get-Content $BmsScriptPath -Raw) -match 'param\(')) 'Initialize-AutoPkgBMS.ps1 mitgeliefert'

# Console wrapper: intercept Start-Process, run the wrapper itself non-interactively
$fakeTarget = Join-Path $WorkDir 'setup-target\target.ps1'
Write-Utf8 $fakeTarget "param([string]`$Server, [string]`$Port, [switch]`$SkipTest)`n[IO.File]::WriteAllText('$WorkDir\target.out', `"`$Server|`$Port|`$SkipTest|`$((Get-Location).Path)`")`nexit 2"
function Start-Process { $script:StartedArgs = $args }
$wrapper = Start-ConsoleScript $fakeTarget ([ordered]@{ Server = "it's.test"; Port = '443'; SkipTest = $true }) 'Test' (Split-Path $fakeTarget)
Remove-Item Function:\Start-Process
$wout = '' | & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $wrapper
$res = if (Test-Path "$WorkDir\target.out") { [IO.File]::ReadAllText("$WorkDir\target.out") } else { '' }
Assert ($res -eq "it's.test|443|True|$(Split-Path $fakeTarget)" -and ($wout -join ' ') -match 'Exit-Code 2' -and -not (Test-Path $wrapper) -and -not @(Get-ChildItem $SetupWorkDir -Filter 'params-*.json')) 'Konsolen-Wrapper: Parameter, Arbeitsordner, Exit-Code, räumt auf'

Write-Host 'Python-Pakete / Playwright'
$reqSample = Join-Path $WorkDir 'req\requirements-processors.txt'
Write-Utf8 $reqSample "# comment`n--prefer-binary`npython-msilib        # msilib`nPyWin32`nmsl.loadlib>=1.0`n`nplaywright  # browser`npython_magic_standalone   # x`n"
Assert ((@(Get-RequirementNames $reqSample) -join ',') -eq 'python-msilib,pywin32,msl-loadlib,playwright,python-magic-standalone') 'requirements: Namen ohne Kommentare/Optionen/Versionen, normalisiert'
Assert ($null -eq (Get-PythonPackages $s)) 'Paketliste: unerwartete Ausgabe -> $null (nicht prüfbar)'
Assert ($null -eq (Find-ProcessorRequirements $s)) 'requirements: nicht gefunden ohne NickETH-Repo'
Write-Utf8 (Join-Path $SetupWorkDir "python\$ReqFileName") 'playwright'
Assert ((Find-ProcessorRequirements $s) -eq (Join-Path $SetupWorkDir "python\$ReqFileName")) 'requirements: letzter Download wird gefunden'
$rc2 = Get-ProcessorRequirementCommands ([pscustomobject]@{ PythonExe = 'C:\Program Files\Python314\python.exe' }) 'C:\x y\r.txt'
Assert ($rc2[0] -eq '"C:\Program Files\Python314\python.exe" -m pip install --prefer-binary -r "C:\x y\r.txt"' -and $rc2[1] -eq '"C:\Program Files\Python314\python.exe" -m playwright install --no-shell chromium') 'Befehle wie im NickETH-README'
$rp = Get-ProcessorRequirementParams $s $reqSample -SkipPlaywright
Assert ($rp.PythonExe -eq $fake -and $rp.RequirementsFile -eq $reqSample -and $rp.SkipPlaywright -and -not $rp.Contains('SkipPip') -and $rp.RequirementsUrl -like '*NickETH-recipes/master/requirements-processors.txt') 'Parameter für Install-ProcessorRequirements.ps1'
$io = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $ReqScriptPath -PythonExe $fake -RequirementsFile $reqSample -Lang en
$iot = $io -join "`n"
Assert ($LASTEXITCODE -eq 0 -and $iot -match 'fake-autopkg: -m pip install --prefer-binary -r .*requirements-processors\.txt' -and $iot -match 'fake-autopkg: -m playwright install --no-shell chromium') 'Install-Skript: pip -r und playwright install'

Write-Host 'Share-Anmeldeinformation'
Assert ((Get-UncServer '\\bms01.dom.test\dip$\SW-Packs-in\Apl') -eq 'bms01.dom.test' -and (Get-UncServer '\\srv') -eq 'srv' -and (Get-UncServer 'C:\x') -eq '' -and (Get-UncServer '') -eq '') 'Server aus UNC-Pfad'
Assert ($null -eq (Get-ShareCredential 'wizardtest-nonexistent.invalid') -and -not (Remove-ShareCredential 'wizardtest-nonexistent.invalid')) 'Credential Manager: nicht vorhandene Anmeldeinformation'
$cp = Get-ShareCredentialParams ' \\bms01\dip$\in ' ' DOM\svc '
Assert ($cp.Server -eq 'bms01' -and $cp.UserName -eq 'DOM\svc' -and $cp.TestPath -eq '\\bms01\dip$\in') 'Parameter für Set-ShareCredential.ps1'
$thrown = $false; try { [void](Get-ShareCredentialParams 'D:\in' 'x') } catch { $thrown = $true }
Assert $thrown 'kein UNC-Pfad -> Fehler'
$bmsCfg2 = Join-Path $WorkDir 'bms2\config.json'
Write-Utf8 $bmsCfg2 '{ "BMS_IMPORT_PATH_TST": "\\\\wizardtest-nonexistent.invalid\\in" }'
$st2 = @(Get-SetupStatus ([pscustomobject]@{ ConfigPath = $bmsCfg2; PythonExe = $fake; AutoPkgScript = '' }))
$ci = $st2 | Where-Object Name -like '*wizardtest-nonexistent.invalid*'
Assert ($ci -and $ci.Optional -and -not $ci.Ok) 'Status: Anmeldeinformation für den Import-Server'

Write-Host 'Version / AutoPkg Shell / PATH'
Assert ($AppVersion -match '^\d+\.\d+\.\d+$' -and ((Get-Content (Join-Path $AppRoot 'AutoPkgWinWizard.ps1') -TotalCount 6) -join "`n") -match "Version: $([regex]::Escape($AppVersion))") "Version $AppVersion in Core und Skript-Kopf"
$sa = Get-AutoPkgShellArguments ([pscustomobject]@{ PythonExe = 'C:\P y\py.exe'; AutoPkgScript = 'C:\Tools\AutoPkg\autopkg.py' })
Assert (($sa -join '|') -match '-NoExit\|.*-File\|.*AutoPkgShell\.ps1\|-DataDir\|.*\|-PythonExe\|C:\\P y\\py\.exe\|-AutoPkgScript\|C:\\Tools\\AutoPkg\\autopkg\.py$') 'Shell-Aufruf mit Python und autopkg.py'
$script:shellStart = $null
function Start-Process { $script:shellStart = $args }
try { Start-AutoPkgShell ([pscustomobject]@{ PythonExe = 'C:\P y\py.exe'; AutoPkgScript = 'C:\Tools\AutoPkg\autopkg.py' }) } catch { $script:shellStart = "FEHLER: $_" }
Remove-Item function:Start-Process
Assert ("$script:shellStart" -match 'AutoPkgShell\.ps1' -and "$script:shellStart" -notmatch 'FEHLER') "Start-AutoPkgShell startet die Shell ($script:shellStart)"
$sh = & powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "& '$(Join-Path $AppRoot 'AutoPkgShell.ps1')' -PythonExe '$fake' -DataDir '$DataDir' | Out-Null; `$Host.UI.RawUI.WindowTitle; `$Host.UI.RawUI.ForegroundColor; autopkg version"
$sht = $sh -join "`n"
Assert ($sht -match 'AutoPkg Shell' -and $sht -match 'Cyan' -and $sht -match 'fake-autopkg: C:\\Tools\\AutoPkg\\autopkg\.py version') "Shell: Titel, türkise Schrift, Befehl autopkg ($($sh -join ' | '))"
$savedPath = $env:Path
try {
    $regFirst = @("$([Environment]::GetEnvironmentVariable('Path', 'Machine'))" -split ';' | Where-Object { $_ })[0]
    $env:Path = 'C:\nur\im\prozess'
    $chg = Update-EnvironmentPath
    Assert ($chg -and ($env:Path -split ';') -contains $regFirst -and ($env:Path -split ';') -contains 'C:\nur\im\prozess') 'PATH aus der Registry ergänzt, eigene Einträge bleiben'
    Assert (-not (Update-EnvironmentPath)) 'zweiter Aufruf: nichts Neues'
} finally { $env:Path = $savedPath }

Write-Host 'Job-Listen'
Assert ((Test-JobName 'Browser') -and (Test-JobName 'Wöchentlich (Mo) v1.2') -and -not (Test-JobName 'a"b') -and -not (Test-JobName '..\x') -and -not (Test-JobName 'x.') -and -not (Test-JobName '')) 'gültige/ungültige Namen'
Assert ((Get-JobPath '') -eq $RecipeListPath -and (Get-JobPath 'Browser') -eq "$DataDir\jobs\Browser.txt") 'Pfade: leer = Run-Liste'
Save-RecipeList @('A.download', 'B.download', 'A.download') 'Täglich'
Assert ((@(Get-JobNames) -join ',') -eq 'Browser,Täglich' -and (@(Get-RecipeList 'Täglich') -join ',') -eq 'A.download,B.download' -and @(Get-RecipeList).Count -eq 3) 'speichern, auflisten, Run-Liste unverändert'
$thrown = $false; try { Save-RecipeList @('x') 'a/b' } catch { $thrown = $true }
Assert $thrown 'ungültiger Name -> Fehler'
$ja = Get-WizardTaskArguments ([pscustomobject]@{ ScheduleJob = 'Täglich' }) 'C:\a b\AutoPkgWinWizard.ps1'
Assert ($ja -eq '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "C:\a b\AutoPkgWinWizard.ps1" -Run -Job "Täglich"' -and (Get-WizardTaskArguments ([pscustomobject]@{ ScheduleJob = '' }) 'x.ps1') -notmatch '-Job') "Aufgaben-Argumente: $ja"
$oj = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $AppRoot 'AutoPkgWinWizard.ps1') -Run -DataDir $DataDir -Job 'Täglich' -NoRepoUpdate -NoNotify
$ojt = $oj -join "`n"
Assert ($LASTEXITCODE -eq 0 -and $ojt -match 'Job-Liste: Täglich' -and $ojt -match 'run -vv A\.download B\.download --report-plist') '-Run -Job führt die Job-Liste aus'
Assert (([IO.File]::ReadAllText("$DataDir\last-run.json") | ConvertFrom-Json).Job -eq 'Täglich') 'last-run.json mit Job'
$oj2 = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $AppRoot 'AutoPkgWinWizard.ps1') -Run -DataDir $DataDir -Job 'Gibts nicht' -NoRepoUpdate -NoNotify
Assert ($LASTEXITCODE -eq 1 -and ($oj2 -join ' ') -match 'Job-Liste »Gibts nicht« gibt es nicht') 'fehlende Job-Liste -> Exit-Code 1'
Remove-JobList 'Täglich'
Assert ((@(Get-JobNames) -join ',') -eq 'Browser') 'löschen'

Write-Host 'GitLab'
$gl = ConvertTo-GitLabRepo ' https://gitlab.example.test/grp/sub/autopkg-recipes/-/tree/main '
Assert ($gl.Host -eq 'gitlab.example.test' -and $gl.Path -eq 'grp/sub/autopkg-recipes' -and $gl.CloneUrl -eq 'https://gitlab.example.test/grp/sub/autopkg-recipes.git' -and $gl.ApiUrl -eq 'https://gitlab.example.test/api/v4/projects/grp%2Fsub%2Fautopkg-recipes') 'Projekt-URL -> Host, Pfad, Clone- und API-URL'
Assert ((ConvertTo-GitLabRepo 'https://gitlab.example.test/grp/repo.git/').CloneUrl -eq 'https://gitlab.example.test/grp/repo.git') '.git und / am Ende'
$bad = 0
foreach ($u in 'http://gitlab.example.test/grp/repo', 'https://gitlab.example.test/repo', 'https://user:tok@gitlab.example.test/grp/repo', 'gitlab.example.test/grp/repo') {
    try { [void](ConvertTo-GitLabRepo $u) } catch { $bad++ }
}
Assert ($bad -eq 4) 'ungültige URLs (http, ohne Gruppe, mit Zugangsdaten, ohne https) abgelehnt'
Assert (@(Get-GitLabCredentials 'wizardtest-nonexistent.invalid').Count -eq 0) 'Credential Manager: keine Git-Anmeldeinformation'
$gt = Test-GitLabToken (ConvertTo-GitLabRepo 'https://wizardtest-nonexistent.invalid/grp/repo') 'x'
Assert (-not $gt.Ok -and $gt.Message -match 'nicht erreichbar: \S') "Token-Prüfung ohne Server: $($gt.Message)"

Write-Host 'Autologon'
$an = Get-AutologonExeName
Assert ($an -in 'Autologon64.exe', 'Autologon64a.exe', 'Autologon.exe') "Programm für diese Architektur: $an"
$as = Get-AutologonStatus
Assert ($as.Enabled -is [bool] -and $null -ne $as.User) "Status aus Winlogon (aktiv: $($as.Enabled))"
Assert (Test-MicrosoftSignature "$env:SystemRoot\System32\notepad.exe") 'Signaturprüfung erkennt Microsoft-Datei'
Assert (-not (Test-MicrosoftSignature $fake)) 'Signaturprüfung lehnt unsignierte Datei ab'

Write-Host 'Override-Ordner'
Write-Utf8 "$repo\Firefox\Firefox.mst" 'mst'
Write-Utf8 "$repo\Firefox\sub\install.cmd" 'cmd'
Write-Utf8 "$repo\Firefox\.hidden\x.txt" 'x'
$ov2 = Join-Path $WorkDir 'ov2'
Write-Utf8 "$ov2\Firefox.download.recipe.yaml" "Identifier: local.download.Firefox`nParentRecipe: com.github.test.download.Firefox`n"
$r1 = Sync-OverrideFolder $s "$ov2\Firefox.download.recipe.yaml" "$repo\Firefox\Firefox.download.recipe.yaml" @($ov2) @($repo)
Assert ($r1.Added -eq 2 -and $r1.Moved -and $r1.TargetDir -eq "$ov2\Firefox" -and (Test-Path "$ov2\Firefox\Firefox.mst") -and (Test-Path "$ov2\Firefox\sub\install.cmd") -and -not (Test-Path "$ov2\Firefox\.hidden")) "Zusatzdateien kopiert ($($r1.Added) neu)"
Assert (-not (Test-Path "$ov2\Firefox.download.recipe.yaml") -and ([IO.File]::ReadAllText("$ov2\Firefox\Firefox.download.recipe.yaml") -match 'local\.download') -and $r1.OverridePath -eq "$ov2\Firefox\Firefox.download.recipe.yaml") 'Override in den Unterordner verschoben, Rezept nicht kopiert'
(Get-Item "$repo\Firefox\Firefox.mst").LastWriteTime = (Get-Date).AddMinutes(5)
Write-Utf8 "$ov2\Firefox\sub\install.cmd" 'lokal geändert'
$r2 = Sync-OverrideFolder $s $r1.OverridePath "$repo\Firefox\Firefox.download.recipe.yaml" @($ov2) @($repo)
Assert ($r2.Updated -eq 1 -and $r2.Unchanged -eq 1 -and $r2.Added -eq 0 -and -not $r2.Moved -and ([IO.File]::ReadAllText("$ov2\Firefox\sub\install.cmd") -eq 'lokal geändert')) 'Aktualisieren: neuere Quelle ersetzt, lokale Änderung bleibt'
$fo = Format-OverrideSyncResult $r2 'Firefox.download'
Assert ($fo -match '^Firefox\.download: 0 neu, 1 aktualisiert, 1 unverändert') "Protokollzeile: $fo"
Write-Utf8 "$ov2\Top.download.recipe.yaml" 'Identifier: local.Top'
Write-Utf8 "$repo\Top.download.recipe.yaml.txt" 'x'
$r3 = Sync-OverrideFolder $s "$ov2\Top.download.recipe.yaml" "$repo\Top.download.recipe.yaml.txt" @($ov2) @($repo)
Assert (-not $r3.TargetDir -and $r3.Message -and (Test-Path "$ov2\Top.download.recipe.yaml")) 'Rezept im Repo-Wurzelordner: nichts kopiert'
Remove-Item "$repo\Top.download.recipe.yaml.txt", "$repo\Firefox\Firefox.mst", "$repo\Firefox\sub", "$repo\Firefox\.hidden" -Recurse -Force
Assert ((@(Get-OverrideDirs $s) -join '|') -eq $ovr) 'Override-Ordner aus config.json'

Write-Host 'Recipe Editor'
Assert ((Find-RecipeEditor $s) -eq $fakeEditor) 'Start.cmd in den Einstellungen -> AutoPkgRecipeEditor.ps1 daneben'
Assert ((Find-RecipeEditor ([pscustomobject]@{ RecipeEditorPath = (Split-Path $fakeEditor) })) -eq $fakeEditor) 'Ordner in den Einstellungen'
Assert ((Find-RecipeEditor ([pscustomobject]@{ RecipeEditorPath = 'X:\gibt\es\nicht.ps1' })) -ne 'X:\gibt\es\nicht.ps1') 'falscher Pfad wird nicht verwendet'
$ec = Get-RecipeEditorCommand $fakeEditor 'C:\a b\X.recipe.yaml'
Assert ($ec.File -eq 'powershell.exe' -and ($ec.Args -join '|') -match '-STA\|.*-File\|.*AutoPkgRecipeEditor\.ps1\|-RecipePath\|C:\\a b\\X\.recipe\.yaml$') 'Aufruf mit -RecipePath'
Assert (-not ((Get-RecipeEditorCommand $fakeEditor $null).Args -contains '-RecipePath')) 'Aufruf ohne Rezept (neues Rezept)'
$recipeWithSpace = Join-Path $WorkDir "repos\com.github.test.recipes\Mit Leerzeichen & Co.recipe.yaml"
Start-RecipeEditor $fakeEditor $recipeWithSpace
for ($i = 0; $i -lt 100 -and -not (Test-Path "$WorkDir\editor.out"); $i++) { Start-Sleep -Milliseconds 100 }
$eo = if (Test-Path "$WorkDir\editor.out") { [IO.File]::ReadAllText("$WorkDir\editor.out") } else { '' }
Assert ($eo -eq "[$recipeWithSpace]") "Recipe Editor gestartet, Pfad kommt an: $eo"

Write-Host 'Umbenennung (AutoPkgr -> AutoPkg Win Wizard)'
$savedLocal = $env:LOCALAPPDATA; $savedDataDir = $DataDir
try {
    $env:LOCALAPPDATA = Join-Path $WorkDir 'localappdata'
    Write-Utf8 "$env:LOCALAPPDATA\AutoPkgr\settings.json" '{ "Language": "en" }'
    $DataDir = Join-Path $env:LOCALAPPDATA 'AutoPkgWinWizard'
    $moved = Move-OldDataDir
    Assert ($moved -and (Test-Path "$DataDir\settings.json") -and -not (Test-Path "$env:LOCALAPPDATA\AutoPkgr")) 'alter Datenordner wird übernommen'
    Write-Utf8 "$env:LOCALAPPDATA\AutoPkgr\x.txt" 'x'
    Assert (-not (Move-OldDataDir) -and (Test-Path "$env:LOCALAPPDATA\AutoPkgr\x.txt")) 'nicht, wenn der neue Ordner schon existiert'
} finally { $env:LOCALAPPDATA = $savedLocal; $DataDir = $savedDataDir }
Assert ($OldTaskName -eq "AutoPkgr ($env:USERNAME)" -and $TaskName -eq "AutoPkg Win Wizard ($env:USERNAME)") 'Aufgabennamen alt/neu'

Write-Host 'Englisch (-Run)'
Set-TestLanguage 'en'
$out4 = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $AppRoot 'AutoPkgWinWizard.ps1') -Run -DataDir $DataDir -NoRepoUpdate
$t4 = $out4 -join "`n"
Assert ($t4 -match 'run started' -and $t4 -match '--- Result ---' -and $t4 -match 'No notification channel enabled') 'Lauf-Protokoll und Benachrichtigung auf Englisch'
Set-TestLanguage 'de'

if ($Gui) {
    Write-Host 'GUI Smoke-Test'
    $all = Invoke-GuiSmoke 'de'
    Assert ($all -notmatch 'SMOKE message\[Error\]') 'keine Fehlermeldung'
    Assert ($all -match 'lang=de tab0=Übersicht .*col=Typ ctx=Jetzt ausführen') 'Oberfläche deutsch'
    Assert ($all -match 'recipes=3 repos=8 installed=1 config=6 runlist=3 selected=2') 'GUI lädt Rezepte, Repos, config.json, Run-Liste'
    Assert ($all -match 'repos-list=(\S+\*,){5}\S+\*,test/recipes\+,autopkg/foo-recipes ' -and $all -notmatch 'autopkg/other') 'Repo-Liste: Standard-Repos zuerst, nur *-recipes'
    Assert ($all -match 'add-defaults=Standard-Repos hinzufügen \(6\)') 'Knopf »Standard-Repos hinzufügen (6)«'
    Assert ($all -match 'override-filter=1 override-type=download') 'Override-Filter und Typ-Spalte'
    Assert ($all -match 'runlist-toggle-on=Firefox\.download,com\.github\.test\.build\.7-Zip,Unknown\.download,com\.github\.test\.download\.Firefox') 'Checkbox ergänzt Run-Liste (unbekannte Einträge bleiben)'
    Assert ($all -match 'runlist-toggle-off=Firefox\.download,com\.github\.test\.build\.7-Zip,Unknown\.download\s*(\n|$)') 'Checkbox entfernt aus Run-Liste'
    Assert ($all -match 'SMOKE search=2') 'Suche (asynchron) liefert Treffer'
    Assert ($all -match 'setup-tab=Setup setup-items=1\d .*bms-port=443 bms-server= bms-btn=Einrichten') 'Setup-Reiter: Status-Liste und BMS-Formular'
    Assert ($all -match 'config-default=.*\\AutoPkg\\config\.json  \(Standard\)') 'config.json: Standardpfad als grauer Hinweis'
    Assert ($all -match 'jump-bms=([1-9]\d+) jump-btn=3\. BMS anbinden ↓ bms-header=3\. Optional') "Sprung-Knopf scrollt zum BMS-Bereich ($([regex]::Match($all, 'jump-bms=\d+').Value))"
    Assert ($all -match 'req-source=.*requirements-processors\.txt req-cmd=.*fake-autopkg\.cmd -m pip install --prefer-binary -r .* \| .*-m playwright install --no-shell chromium req-btn=Installieren') 'Python-Pakete: Datei und beide Befehle'
    Assert ($all -match 'share-server=\(der Importpfad ist kein UNC-Pfad .*share-btn=Anmeldeinformation hinterlegen …\|False') 'Share-Anmeldeinformation: ohne UNC-Pfad deaktiviert'
    Assert ($all -match 'gitlab-state=\(Projekt-URL eingeben\) gitlab-btn=Token speichern und Repo hinzufügen\|False gitlab-user=oauth2 autologon-btn=Autologon herunterladen und öffnen …') 'GitLab/Autologon: Ausgangszustand'
    Assert ($all -match 'gitlab-url-btn=True gitlab-url-state=kein Token für gitlab\.example\.test gespeichert') 'GitLab: Projekt-URL erkannt'
    Assert ($all -match 'jobs=\(Run-Liste\)=,Browser=Browser sched-jobs=\(Run-Liste\),Browser sched-sel=\(Run-Liste\)') 'Job-Listen in Rezepte und Zeitplan'
    Assert ($all -match 'job-active=Browser job-selected=com\.github\.test\.build\.7-Zip job-info=Job-Liste »Browser«: 1 Rezept\(e\) .* run-btn=▶ Job-Liste jetzt ausführen job-del=True') 'Job-Liste wählen zeigt ihre Häkchen'
    Assert ($all -match 'job-file=com\.github\.test\.build\.7-Zip,com\.github\.test\.download\.Firefox runlist-unchanged=3') 'Häkchen ändern die Job-Liste, nicht die Run-Liste'
    Assert ($all -match 'job-back=\|2 run-btn0=▶ Run-Liste jetzt ausführen') 'zurück zur Run-Liste'
    Assert ($all -match 'ov-copy=True ov-sync=Override-Ordner aktualisieren ov-ctx=Override-Ordner aktualisieren') 'Override-Ordner: Option und Knöpfe'
    Assert ($all -match "title=AutoPkg Win Wizard $([regex]::Escape($AppVersion)) editor=.*\\editor\\AutoPkgRecipeEditor\.ps1 editor-btn=Im Recipe Editor öffnen\|True editor-ctx=Im Recipe Editor öffnen") 'Fenstertitel und Recipe-Editor-Knopf/Kontextmenü'
    Assert ($all -match 'log-has-result=True' -and $all -match 'lastrun=.*1 neue Ergebnisse, 1 Fehler') 'Lauf aus der GUI, Ausgabe und letzter Lauf'
    Assert ($all -match 'config-saved=RECIPE_OVERRIDE_DIRS,RECIPE_REPO_DIR,RECIPE_REPOS,RECIPE_SEARCH_DIRS,SOME_FLAG,NEW_KEY searchdirs=2 flag=True') 'config.json-Tab speichert verlustfrei'

    Write-Host 'GUI Smoke-Test (English)'
    Set-TestLanguage 'en'
    $en = Invoke-GuiSmoke 'en'
    Set-TestLanguage 'de'
    Assert ($en -notmatch 'SMOKE message\[Error\]') 'keine Fehlermeldung (en)'
    Assert ($en -match 'lang=en tab0=Overview cancel=Cancel col=Type ctx=Run now') 'Oberfläche englisch (Tabs, Knöpfe, Spalten, Kontextmenü)'
    Assert ($en -match 'add-defaults=Add default repos \(6\)' -and $en -match 'status=Ready – 3 recipes') 'Statustexte englisch'
    Assert ($en -match 'lastrun=.*1 new results, 1 errors') 'Letzter Lauf englisch'
    Assert ($en -match 'editor-btn=Open in Recipe Editor\|True editor-ctx=Open in Recipe Editor') 'Recipe Editor englisch'
    Assert ($en -match 'gitlab-btn=Store token and add repo' -and $en -match 'autologon-btn=Download and open Autologon …' -and $en -match 'jobs=\(Run list\)=,Browser' -and $en -match 'run-btn=▶ Run job list now') 'GitLab, Autologon, Job-Listen englisch'
    Assert ($en -match 'jump-btn=3\. Connect BMS ↓ bms-header=3\. Optional: connect' -and $en -match 'req-btn=Install' -and $en -match 'share-btn=Store credential …' -and $en -match 'ov-sync=Update override folder') 'Neue Setup-/Override-Texte englisch'
    Assert ($en -match 'bms-btn=Set up \(config.json \+ password\)' -and $en -match 'setup-summary=(All components|\d+ of \d+ components)') 'Setup-Reiter englisch'
}

Write-Host ''
Write-Host "$script:Passed ok, $script:Failed fehlgeschlagen" -ForegroundColor $(if ($script:Failed) { 'Red' } else { 'Green' })
if (-not $script:Failed) { Remove-Item $WorkDir -Recurse -Force -ErrorAction SilentlyContinue }
exit $script:Failed
