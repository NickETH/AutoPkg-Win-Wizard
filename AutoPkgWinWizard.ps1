#Requires -Version 5.1
<#
.SYNOPSIS
    AutoPkg Win Wizard - GUI for AutoPkg for Windows.
    Version: 1.0.4
.DESCRIPTION
    Without parameters: starts the GUI.
    -Run: runs the run list without GUI (for Task Scheduler), with report and notifications.
.PARAMETER Run
    Run the run list instead of starting the GUI.
.PARAMETER Recipes
    Only with -Run: these recipes instead of the run list (separated by ;).
.PARAMETER Job
    Only with -Run: run this job list (saved on the Recipes tab) instead of the run list.
.PARAMETER NoRepoUpdate
    Only with -Run: no "repo-update all" before the run.
.PARAMETER NoNotify
    Only with -Run: do not send notifications.
.PARAMETER DataDir
    Other folder for settings, run list and logs (default: %LOCALAPPDATA%\AutoPkgWinWizard).
.EXAMPLE
    .\AutoPkgWinWizard.ps1 -Run
.EXAMPLE
    .\AutoPkgWinWizard.ps1 -Run -Recipes "Firefox.download;local.build.7-Zip" -NoRepoUpdate -NoNotify
.EXAMPLE
    .\AutoPkgWinWizard.ps1 -Run -Job "Browser"
#>
param(
    [switch]$Run,
    [string]$Recipes,
    # name of a job list (<DataDir>\jobs\<name>.txt) instead of the run list
    [string]$Job,
    [switch]$NoRepoUpdate,
    [switch]$NoNotify,
    [string]$DataDir,
    # for automated tests only: load the GUI, initialise, print the state, close
    [switch]$SmokeTest
)

$ErrorActionPreference = 'Stop'
$AppRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $DataDir) { $DataDir = Join-Path $env:LOCALAPPDATA 'AutoPkgWinWizard' }
. (Join-Path $AppRoot 'AutoPkgWinWizard.Core.ps1')
$script:DataDirMoved = Move-OldDataDir

# ================================================================== headless

if ($Run) {
    try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding $false } catch { }
    $list = $null
    if ($Recipes) { $list = @($Recipes -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
    $rc = Invoke-WizardRun -Recipes $list -Job $Job -NoRepoUpdate:$NoRepoUpdate -NoNotify:$NoNotify
    exit $rc
}

# ================================================================== GUI

# WPF needs an STA thread
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    if ($PSBoundParameters.ContainsKey('DataDir')) { $argList += @('-DataDir', "`"$DataDir`"") }
    Start-Process powershell.exe -ArgumentList $argList -WindowStyle Hidden
    return
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, System.Windows.Forms
if ($SmokeTest) { try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding $false } catch { } }

$script:Settings = Read-Settings
Initialize-Language $script:Settings

$xaml = [IO.File]::ReadAllText((Join-Path $AppRoot 'MainWindow.xaml'))
$Window = [Windows.Markup.XamlReader]::Parse($xaml)
foreach ($m in [regex]::Matches($xaml, '\bName="(\w+)"')) {
    Set-Variable -Name $m.Groups[1].Value -Value $Window.FindName($m.Groups[1].Value) -Scope Script
}
$Window.Title = "$AppTitle $AppVersion"

# Translate the UI texts (key = German text from MainWindow.xaml)
function Convert-UiTexts($o) {
    if ($o -isnot [Windows.DependencyObject]) { return }
    foreach ($p in 'Content', 'Header', 'Text', 'ToolTip') {
        try {
            $pi = $o.GetType().GetProperty($p)
            if (-not $pi -or -not $pi.CanWrite) { continue }
            $v = $pi.GetValue($o, $null)
            if ($v -is [string] -and $v) { $t = T $v; if ($t -ne $v) { $pi.SetValue($o, $t, $null) } }
        } catch { }
    }
    if ($o -is [Windows.Controls.DataGrid]) { foreach ($c in $o.Columns) { if ($c.Header -is [string]) { $c.Header = T $c.Header } } }
    if ($o -is [Windows.FrameworkElement] -and $o.ContextMenu) { Convert-UiTexts $o.ContextMenu }
    foreach ($c in @([Windows.LogicalTreeHelper]::GetChildren($o))) { Convert-UiTexts $c }
}
if ((Get-Language) -ne 'de') { Convert-UiTexts $Window }

$script:Runner = $null
$script:RunnerDone = $null
$script:Sequence = $null
$script:RecipeRows = New-Object 'System.Collections.ObjectModel.ObservableCollection[AutoPkgWinWizard.RecipeInfo]'
$script:Repos = New-Object 'System.Collections.ObjectModel.ObservableCollection[AutoPkgWinWizard.RepoInfo]'
$script:ConfigEntries = New-Object 'System.Collections.ObjectModel.ObservableCollection[AutoPkgWinWizard.ConfigEntry]'
$script:AvailableRepos = @()
$script:LoadingRecipes = $false

# ------------------------------------------------------------------ helpers

function Show-Message([string]$text, [string]$icon = 'Information', [string]$buttons = 'OK') {
    if ($SmokeTest) { [Console]::WriteLine("SMOKE message[$icon]: $text"); return 'No' }
    [Windows.MessageBox]::Show($Window, $text, $AppTitle, $buttons, $icon)
}

function Show-Error($err) {
    $msg = if ($err -is [Management.Automation.ErrorRecord]) { $err.Exception.Message } elseif ($err -is [Exception]) { $err.Message } else { "$err" }
    [void](Show-Message $msg 'Error')
}

function Set-Status([string]$text) { $txtStatus.Text = $text }

function Add-Log([string[]]$lines) {
    if (-not $lines) { return }
    $txtLog.AppendText(($lines -join "`r`n") + "`r`n")
    if ($txtLog.Text.Length -gt 600000) { $txtLog.Text = $txtLog.Text.Substring($txtLog.Text.Length - 400000) }
    $txtLog.ScrollToEnd()
}

function Open-Path([string]$path) {
    if (-not $path) { return }
    if (-not (Test-Path $path)) { Show-Message ((T 'Nicht gefunden:') + "`n$path") 'Warning'; return }
    Start-Process explorer.exe -ArgumentList "`"$path`""
}

function Open-File([string]$path) {
    if (-not (Test-Path $path)) { Show-Message ((T 'Nicht gefunden:') + "`n$path") 'Warning'; return }
    try { Start-Process -FilePath $path -ErrorAction Stop } catch { Start-Process notepad.exe -ArgumentList "`"$path`"" }
}

# Open a guide (Markdown) in the current language
function Open-Doc([string]$name) {
    $lang = Get-Language
    $path = Join-Path $AppRoot "docs\$name.$lang.md"
    if (-not (Test-Path $path)) { $path = Join-Path $AppRoot "docs\$name.de.md" }
    if (-not (Test-Path $path)) { Show-Message ((T 'Nicht gefunden:') + "`n$path") 'Warning'; return }
    Start-Process notepad.exe -ArgumentList "`"$path`""
}

# Items: @(display text (German, gets translated), value)
function Get-Combo([Windows.Controls.ComboBox]$c, [object[]]$items, $selected) {
    $c.Items.Clear()
    foreach ($i in $items) {
        $ci = New-Object Windows.Controls.ComboBoxItem
        $ci.Content = T $i[0]; $ci.Tag = $i[1]
        [void]$c.Items.Add($ci)
        if ("$($i[1])" -eq "$selected") { $c.SelectedItem = $ci }
    }
    if (-not $c.SelectedItem -and $c.Items.Count) { $c.SelectedIndex = 0 }
}

function Get-ComboTag([Windows.Controls.ComboBox]$c) { if ($c.SelectedItem) { $c.SelectedItem.Tag } }

# ------------------------------------------------------------------ async processes

$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(150)
$timer.Add_Tick({ Update-Runner })

function Set-Busy([bool]$busy) {
    $btnCancel.IsEnabled = $busy
    foreach ($b in $btnRunNow, $btnRunSelected, $btnRepoAdd, $btnRepoRemove, $btnRepoUpdate, $btnRepoAddUrl, $btnMakeOverride, $btnSearch, $btnCheck, $btnUpdateTrust, $btnVerifyTrust, $btnRecipeInfo, $btnSearchAddRepo) {
        $b.IsEnabled = -not $busy
    }
    $btnRepoAddDefaults.IsEnabled = -not $busy -and [bool]@($script:Repos | Where-Object { $_.IsDefault -and -not $_.Installed }).Count
    $Window.Cursor = if ($busy) { [Windows.Input.Cursors]::AppStarting } else { $null }
}

function Start-Async([string]$title, [string]$file, [string[]]$arguments, $envVars, [string]$workDir, [scriptblock]$onDone) {
    if ($script:Runner) { Show-Message (T 'Es läuft bereits ein Vorgang. Bitte warten oder abbrechen.') 'Warning'; return $false }
    Add-Log @('', "### $title  ($(Get-Date -Format 'HH:mm:ss'))", "> $file $([AutoPkgWinWizard.CommandLine]::Join($arguments))")
    $r = New-Object AutoPkgWinWizard.ProcessRunner
    $r.Title = $title
    try { $r.Start($file, $arguments, $envVars, $workDir) }
    catch {
        Add-Log ((T 'FEHLER: {0}') -f $_.Exception.Message)
        Show-Error (((T 'Start fehlgeschlagen ({0}):') -f $file) + "`n$($_.Exception.Message)")
        return $false
    }
    $script:Runner = $r
    $script:RunnerDone = $onDone
    Set-Busy $true
    Set-Status "$title …"
    $timer.Start()
    $true
}

function Start-AutoPkgAsync([string]$title, [string[]]$autopkgArgs, [scriptblock]$onDone) {
    try { $cmd = Get-AutoPkgCommand $script:Settings $autopkgArgs } catch { Show-Error $_; return $false }
    Start-Async $title $cmd.File $cmd.Args $cmd.Env $cmd.WorkDir $onDone
}

# Several autopkg calls one after another (steps: @{ Title; Args }), then $onDone
function Start-AutoPkgSequence([object[]]$steps, [scriptblock]$onDone) {
    $script:Sequence = @{ Steps = [Collections.Queue]::new(@($steps)); Done = $onDone; Failed = 0 }
    Start-NextSequenceStep
}

function Start-NextSequenceStep {
    $seq = $script:Sequence
    if (-not $seq) { return }
    if ($seq.Steps.Count -eq 0) {
        $script:Sequence = $null
        if ($seq.Done) { & $seq.Done $seq.Failed }
        return
    }
    $st = $seq.Steps.Dequeue()
    $ok = Start-AutoPkgAsync $st.Title $st.Args {
        param($code)
        if ($code -ne 0) { $script:Sequence.Failed++ }
        Start-NextSequenceStep
    }
    if (-not $ok) { $script:Sequence = $null }
}

function Update-Runner {
    $r = $script:Runner
    if (-not $r) { $timer.Stop(); return }
    $lines = $r.Drain()
    if ($lines.Count) { Add-Log $lines }
    if (-not $r.IsDone) { return }
    Add-Log $r.Drain()
    $timer.Stop()
    $code = $r.ExitCode
    $cb = $script:RunnerDone
    $script:Runner = $null
    $script:RunnerDone = $null
    Add-Log ((T '### {0} beendet (Code {1})') -f $r.Title, $code)
    Set-Busy $false
    Set-Status $(if ($code -eq 0) { (T '{0}: fertig') -f $r.Title } else { (T '{0}: beendet mit Code {1}') -f $r.Title, $code })
    if ($cb) {
        try { & $cb $code $r.AllLines } catch { Show-Error $_ }
    }
}

function Stop-Runner {
    $r = $script:Runner
    if (-not $r) { return }
    $script:Sequence = $null
    Add-Log (T '### Abbruch angefordert …')
    $r.KillTree()
}

# Starts this script with -Run as a child process (same logic as the schedule)
function Start-RunProcess([string[]]$recipeKeys, [switch]$Adhoc) {
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, '-Run', '-DataDir', $DataDir)
    $title = T 'Run-Liste ausführen'
    if (-not $recipeKeys -and $script:ActiveJob) { $a += @('-Job', $script:ActiveJob); $title = (T 'Job-Liste »{0}« ausführen') -f $script:ActiveJob }
    if ($recipeKeys) { $a += @('-Recipes', ($recipeKeys -join ';')); $title = (T '{0} Rezept(e) ausführen') -f $recipeKeys.Count }
    if ($Adhoc) { $a += @('-NoRepoUpdate', '-NoNotify') }
    [void](Start-Async $title 'powershell.exe' $a $null $AppRoot { Update-LastRun })
}

# ------------------------------------------------------------------ settings <-> UI

function Show-AutoPkgSettings {
    $s = $script:Settings
    $txtPython.Text = $s.PythonExe
    $txtAutoPkgScript.Text = $s.AutoPkgScript
    $txtConfigPath.Text = $s.ConfigPath
    $txtConfigPathDefault.Text = (Join-Path $env:APPDATA 'AutoPkg\config.json') + '  ' + (T '(Standard)')
    $txtRecipeEditor.Text = $s.RecipeEditorPath
    Update-RecipeEditorState
    Get-Combo $cmbLanguage @(@('Automatisch (Windows)', ''), @('Deutsch', 'de'), @('English', 'en')) $s.Language
}

function Save-AutoPkgSettings {
    $s = $script:Settings
    $s.PythonExe = $txtPython.Text.Trim()
    $s.AutoPkgScript = $txtAutoPkgScript.Text.Trim()
    $s.ConfigPath = $txtConfigPath.Text.Trim()
    $s.RecipeEditorPath = $txtRecipeEditor.Text.Trim()
    $s.Language = [string](Get-ComboTag $cmbLanguage)
    Save-Settings $s
    Update-RecipeEditorState
}

# Grey hint with the path that is found automatically; enables the "Recipe Editor" buttons
function Update-RecipeEditorState {
    $tmp = [pscustomobject]@{ RecipeEditorPath = '' }
    $auto = Find-RecipeEditor $tmp
    $txtRecipeEditorDefault.Text = if ($auto) { $auto + '  ' + (T '(automatisch gefunden)') } else { T 'nicht gefunden – Pfad zu AutoPkgRecipeEditor.ps1 oder Start.cmd angeben' }
    $script:RecipeEditor = Find-RecipeEditor $script:Settings
    $ok = [bool]$script:RecipeEditor
    foreach ($c in $btnRecipeEditor, $ctxRecipeEditor, $btnRecipeEditorNew) { $c.IsEnabled = $ok }
    $tip = if ($ok) { $script:RecipeEditor } else { T 'AutoPkg Recipe Editor nicht gefunden (Übersicht → Recipe Editor)' }
    $btnRecipeEditor.ToolTip = $tip; $btnRecipeEditorNew.ToolTip = $tip
}

function Open-InRecipeEditor([string]$recipePath) {
    if (-not $script:RecipeEditor) { Show-Message (T 'AutoPkg Recipe Editor nicht gefunden (Übersicht → Recipe Editor)') 'Warning'; return }
    try { Start-RecipeEditor $script:RecipeEditor $recipePath } catch { Show-Error $_; return }
    Set-Status $(if ($recipePath) { (T 'Im Recipe Editor geöffnet: {0}') -f (Split-Path $recipePath -Leaf) } else { T 'Recipe Editor gestartet' })
}

function Show-RunSettings {
    $s = $script:Settings
    $rbDaily.IsChecked = $s.ScheduleMode -eq 'Daily'
    $rbWeekly.IsChecked = $s.ScheduleMode -eq 'Weekly'
    $rbHours.IsChecked = $s.ScheduleMode -eq 'Hours'
    $txtTime.Text = $s.ScheduleTime
    $txtHours.Text = "$($s.ScheduleHours)"
    Update-JobCombos ([string]$s.ScheduleJob)
    Get-Combo $cmbDay @(@('Montag', 'Monday'), @('Dienstag', 'Tuesday'), @('Mittwoch', 'Wednesday'), @('Donnerstag', 'Thursday'), @('Freitag', 'Friday'), @('Samstag', 'Saturday'), @('Sonntag', 'Sunday')) $s.ScheduleDay
    $chkRepoUpdate.IsChecked = [bool]$s.RepoUpdateBeforeRun
    Get-Combo $cmbVerbosity @(@('still', 0), @('-v', 1), @('-vv', 2), @('-vvv', 3), @('-vvvv', 4)) ([int]$s.Verbosity)
    $txtExtraArgs.Text = $s.ExtraRunArgs
    Get-Combo $cmbOverrideFormat @(@('AutoPkg-Standard', ''), @('yaml', 'yaml'), @('plist', 'plist')) $s.OverrideFormat
    $chkOverrideCopyFolder.IsChecked = [bool]$s.OverrideCopyFolder
    $txtLogDays.Text = "$($s.LogRetentionDays)"
}

function Save-RunSettings {
    $s = $script:Settings
    if ($txtTime.Text.Trim() -notmatch '^([01]?\d|2[0-3]):[0-5]\d$') { throw (T 'Uhrzeit bitte als HH:mm angeben (z. B. 06:30).') }
    $h = 0
    if (-not [int]::TryParse($txtHours.Text.Trim(), [ref]$h) -or $h -lt 1 -or $h -gt 168) { throw (T 'Stunden-Intervall: Zahl zwischen 1 und 168.') }
    $d = 0
    if (-not [int]::TryParse($txtLogDays.Text.Trim(), [ref]$d) -or $d -lt 0) { throw (T 'Protokolle behalten: Anzahl Tage (0 = nie löschen).') }
    $s.ScheduleMode = if ($rbWeekly.IsChecked) { 'Weekly' } elseif ($rbHours.IsChecked) { 'Hours' } else { 'Daily' }
    $s.ScheduleTime = ([datetime]::ParseExact($txtTime.Text.Trim().PadLeft(5, '0'), 'HH:mm', $null)).ToString('HH:mm')
    $s.ScheduleDay = Get-ComboTag $cmbDay
    $s.ScheduleHours = $h
    $s.ScheduleJob = [string](Get-ComboTag $cmbScheduleJob)
    $s.RepoUpdateBeforeRun = [bool]$chkRepoUpdate.IsChecked
    $s.Verbosity = [int](Get-ComboTag $cmbVerbosity)
    $s.ExtraRunArgs = $txtExtraArgs.Text.Trim()
    $s.OverrideFormat = [string](Get-ComboTag $cmbOverrideFormat)
    $s.OverrideCopyFolder = [bool]$chkOverrideCopyFolder.IsChecked
    $s.LogRetentionDays = $d
    Save-Settings $s
}

function Show-NotifySettings {
    $s = $script:Settings
    $chkNotifyNew.IsChecked = [bool]$s.NotifyOnNew
    $chkNotifyFail.IsChecked = [bool]$s.NotifyOnFailure
    $chkMail.IsChecked = [bool]$s.MailEnabled
    $txtMailServer.Text = $s.MailServer
    $txtMailPort.Text = "$($s.MailPort)"
    $chkMailSsl.IsChecked = [bool]$s.MailSsl
    $txtMailUser.Text = $s.MailUser
    $txtMailFrom.Text = $s.MailFrom
    $txtMailTo.Text = $s.MailTo
    $chkTeams.IsChecked = [bool]$s.TeamsEnabled
    $chkSlack.IsChecked = [bool]$s.SlackEnabled
    foreach ($p in @(@($pwdMail, $s.MailPassword), @($pwdTeams, $s.TeamsUrl), @($pwdSlack, $s.SlackUrl))) {
        $p[0].Password = ''
        $p[0].Tag = if ($p[1]) { 'gespeichert' } else { '' }
    }
}

function Save-NotifySettings {
    $s = $script:Settings
    $port = 0
    if (-not [int]::TryParse($txtMailPort.Text.Trim(), [ref]$port)) { throw (T 'SMTP-Port muss eine Zahl sein.') }
    $s.NotifyOnNew = [bool]$chkNotifyNew.IsChecked
    $s.NotifyOnFailure = [bool]$chkNotifyFail.IsChecked
    $s.MailEnabled = [bool]$chkMail.IsChecked
    $s.MailServer = $txtMailServer.Text.Trim()
    $s.MailPort = $port
    $s.MailSsl = [bool]$chkMailSsl.IsChecked
    $s.MailUser = $txtMailUser.Text.Trim()
    $s.MailFrom = $txtMailFrom.Text.Trim()
    $s.MailTo = $txtMailTo.Text.Trim()
    $s.TeamsEnabled = [bool]$chkTeams.IsChecked
    $s.SlackEnabled = [bool]$chkSlack.IsChecked
    if ($pwdMail.Password) { $s.MailPassword = Protect-Secret $pwdMail.Password }
    if ($pwdTeams.Password) { $s.TeamsUrl = Protect-Secret $pwdTeams.Password.Trim() }
    if ($pwdSlack.Password) { $s.SlackUrl = Protect-Secret $pwdSlack.Password.Trim() }
    Save-Settings $s
    Show-NotifySettings
}

# ------------------------------------------------------------------ overview

function Update-ConfigInfo {
    $cfg = try { Get-ConfigPath $script:Settings } catch { '?' }
    $txtConfigInfo.Text = "config.json: $cfg"
}

function Update-LastRun {
    if (-not (Test-Path $LastRunPath)) { $txtLastRun.Text = T 'Noch kein Lauf.'; return }
    try {
        $l = [IO.File]::ReadAllText($LastRunPath) | ConvertFrom-Json
        $t = ([datetime]$l.Time).ToString('yyyy-MM-dd HH:mm')
        $txtLastRun.Text = ((T '{0} – {1} Rezept(e), {2} neue Ergebnisse, {3} Fehler, Exit-Code {4}') -f $t, $l.Recipes, $l.NewItems, $l.Failures, $l.ExitCode) + "`r`n`r`n$($l.Summary)"
        $btnOpenLastLog.Tag = $l.Log
    } catch { $txtLastRun.Text = (T 'last-run.json nicht lesbar: {0}') -f $_ }
}

function Invoke-InstallCheck {
    Save-AutoPkgSettings
    $s = $script:Settings
    $notFound = T 'NICHT gefunden'
    $out = New-Object Collections.Generic.List[string]
    $py = Get-Command $s.PythonExe -ErrorAction SilentlyContinue
    $out.Add("Python: $(if ($py) { $py.Source } else { "$notFound ($($s.PythonExe))" })")
    $out.Add("autopkg.py: $(if ($s.AutoPkgScript -and (Test-Path $s.AutoPkgScript)) { $s.AutoPkgScript } else { "$notFound ($($s.AutoPkgScript))" })")
    $cfg = Read-AutoPkgConfig $s
    $git = if ($cfg.PSObject.Properties['GIT_PATH'] -and $cfg.GIT_PATH) { $cfg.GIT_PATH } else { 'git.exe' }
    $r = Invoke-Capture $git @('--version') 15000
    $out.Add("Git: $(if ($r.ExitCode -eq 0) { $r.Lines -join ' ' } else { "$notFound ($git)" })")
    $cfgPath = try { Get-ConfigPath $s } catch { "$_" }
    $out.Add("config.json: $cfgPath$(if (-not (Test-Path $cfgPath)) { '  ' + (T '(existiert noch nicht)') })")
    $pending = T 'AutoPkg-Version: wird abgefragt …'
    $out.Add($pending)
    $txtCheck.Text = $out -join "`r`n"
    Update-ConfigInfo
    [void](Start-AutoPkgAsync 'autopkg version' @('version') {
        param($code, $lines)
        $v = @($lines | Where-Object { $_ -match '^\d+\.\d+' } | Select-Object -Last 1)
        $txt = if ($code -eq 0 -and $v) { $v[0] } else { (T 'FEHLER (Code {0}) – Details in der Ausgabe unten') -f $code }
        $txtCheck.Text = $txtCheck.Text.Replace((T 'AutoPkg-Version: wird abgefragt …'), "AutoPkg-Version: $txt")
    })
}

# ------------------------------------------------------------------ setup

function Update-SetupStatus {
    # new programs (PreReq installer) are only found with the current PATH from the registry
    if (Update-EnvironmentPath) { Add-Log (T 'PATH aus der Registry neu geladen.') }
    $items = @(Get-SetupStatus $script:Settings)
    $gridSetup.ItemsSource = $items
    $missing = @($items | Where-Object { -not $_.Ok -and -not $_.Optional })
    if ($missing) {
        $txtSetupSummary.Text = (T '{0} von {1} Komponenten fehlen.') -f $missing.Count, @($items | Where-Object { -not $_.Optional }).Count
        $txtSetupSummary.Foreground = [Windows.Media.Brushes]::Firebrick
    } else {
        $txtSetupSummary.Text = T 'Alle Komponenten vorhanden.'
        $txtSetupSummary.Foreground = [Windows.Media.Brushes]::ForestGreen
    }
}

$script:BmsBoxes = [ordered]@{
    BMS_SERVER1 = $txtBmsServer; BMS_SERVER_PORT = $txtBmsPort; BMS_USERNAME1 = $txtBmsUser; BMS_IMPORT_OU_GUID = $txtBmsOu
    BMS_IMPORT_PATH_TST = $txtBmsPath; BMS_OS4X64 = $txtBmsOsX64; BMS_OS4X86 = $txtBmsOsX86; BMS_OS4SRV = $txtBmsOsSrv
}

function Show-BmsSettings {
    $v = Get-BmsSettings $script:Settings
    foreach ($k in $script:BmsBoxes.Keys) { $script:BmsBoxes[$k].Text = $v[$k] }
}

function Start-PreReqInstaller {
    $q = T "Der PreReq-Installer lädt mehrere GB herunter und installiert Software mit Administratorrechten (UAC-Abfrage). Das dauert 15–45 Minuten; das Konsolenfenster bitte offen lassen.`n`nSkript: {0}`nArbeitsordner: {1}`n`nJetzt herunterladen und starten?"
    if ((Show-Message ($q -f $PreReqScriptUrl, (Join-Path $SetupWorkDir 'prereq')) 'Question' 'YesNo') -ne 'Yes') { return }
    $Window.Cursor = [Windows.Input.Cursors]::Wait
    try { $path = Save-PreReqScript } catch { $Window.Cursor = $null; Show-Message ((T 'Download fehlgeschlagen:') + "`n$($_.Exception.Message)") 'Error'; return }
    $Window.Cursor = $null
    Add-Log ((T 'PreReq-Installer gestartet: {0}') -f $path)
    $script:PrereqProcess = Start-ConsoleScript $path $null 'AutoPkg PreReq-Installer' (Split-Path $path) -PassThru
    $script:PrereqTimer.Start()
    Set-Status (T 'PreReq-Installer läuft im eigenen Fenster – danach »Neu prüfen« klicken.')
}

# When the PreReq console window is closed: reload PATH, check again and offer a restart of the wizard,
# because programs started from here (Python, Git, autopkg) must see the new PATH.
$script:PrereqTimer = New-Object Windows.Threading.DispatcherTimer
$script:PrereqTimer.Interval = [TimeSpan]::FromSeconds(2)
$script:PrereqTimer.Add_Tick({
    $p = $script:PrereqProcess
    if ($p -and -not $p.HasExited) { return }
    $script:PrereqTimer.Stop()
    $script:PrereqProcess = $null
    Update-SetupStatus
    Update-ReqInfo
    $q = T "Der PreReq-Installer ist beendet.`n`nDamit neu installierte Programme (Python, Git, WiX …) überall gefunden werden, sollte AutoPkg Win Wizard neu gestartet werden. Jetzt neu starten?"
    if ((Show-Message $q 'Question' 'YesNo') -eq 'Yes') { Restart-Wizard }
})

function Restart-Wizard {
    if ($script:Runner) { Show-Message (T 'Es läuft noch ein Vorgang – bitte warten oder abbrechen und dann neu starten.'); return }
    [void](Update-EnvironmentPath)   # the new instance inherits the environment of this process
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"", '-DataDir', "`"$DataDir`"")
    Start-Process powershell.exe -ArgumentList $a -WindowStyle Hidden
    $Window.Close()
}

function Start-BmsSetup([string]$mode) {
    $values = @{}
    foreach ($k in $script:BmsBoxes.Keys) { $values[$k] = $script:BmsBoxes[$k].Text }
    $p = Get-BmsScriptParams $script:Settings $values -Mode $mode -SkipTest:(-not $chkBmsTest.IsChecked) -AcceptSelfSigned:([bool]$chkBmsSelfSigned.IsChecked)
    try {
        [void](Start-ConsoleScript $BmsScriptPath $p 'AutoPkg BMS-Setup' $SetupWorkDir)
    } catch { Show-Error $_; return }
    Add-Log ('> Initialize-AutoPkgBMS.ps1 ' + (@($p.Keys | ForEach-Object { if ($p[$_] -is [bool]) { "-$_" } else { "-$_ $($p[$_])" } }) -join ' '))
    Set-Status (T 'BMS-Setup läuft im eigenen Fenster – danach »Aus config.json neu laden« klicken.')
}

# Scrolls the Setup page so that the section is at the top
function Show-SetupSection($section) {
    $tabs.SelectedItem = $tabSetup
    $svSetup.UpdateLayout()
    try {
        $y = $section.TransformToAncestor($pnlSetup).Transform((New-Object Windows.Point 0, 0)).Y
        $svSetup.ScrollToVerticalOffset([Math]::Max(0, $y))
        $svSetup.UpdateLayout()
    } catch { $section.BringIntoView() }
}

# ---- Python packages / Playwright

function Update-ReqInfo {
    $script:ReqFile = Find-ProcessorRequirements $script:Settings
    if ($script:ReqFile) {
        $txtReqSource.Text = $script:ReqFile
        $txtReqSource.Foreground = [Windows.Media.Brushes]::Black
    } else {
        $txtReqSource.Text = T 'nicht lokal vorhanden – wird beim Installieren von GitHub geladen'
        $txtReqSource.Foreground = [Windows.Media.Brushes]::Gray
    }
    $txtReqCommands.Text = (Get-ProcessorRequirementCommands $script:Settings $(if ($script:ReqFile) { $script:ReqFile } else { $ReqFileName })) -join "`r`n"
}

function Start-ReqInstall {
    $pip = [bool]$chkReqPip.IsChecked
    $pw = [bool]$chkReqPlaywright.IsChecked
    if (-not $pip -and -not $pw) { Show-Message (T 'Bitte mindestens einen Schritt auswählen.'); return }
    $p = Get-ProcessorRequirementParams $script:Settings $script:ReqFile -SkipPip:(-not $pip) -SkipPlaywright:(-not $pw)
    try { [void](Start-ConsoleScript $ReqScriptPath $p (T 'AutoPkg Python-Pakete') $SetupWorkDir) } catch { Show-Error $_; return }
    Add-Log ((T 'Python-Pakete / Playwright: gestartet im eigenen Fenster') + "`r`n  " + ($txtReqCommands.Text -replace "`r`n", "`r`n  "))
    Set-Status (T 'Installation läuft im eigenen Fenster – danach »Neu prüfen« klicken.')
}

# ---- Windows credential for the import share

function Update-ShareCredState {
    $server = Get-UncServer $txtBmsPath.Text
    $btnShareCredSave.IsEnabled = [bool]$server
    $btnShareTest.IsEnabled = [bool]$server
    if (-not $server) {
        $txtShareServer.Text = T '(der Importpfad ist kein UNC-Pfad \\server\freigabe)'
        $txtShareCredState.Text = ''
        $btnShareCredRemove.IsEnabled = $false
        return
    }
    $txtShareServer.Text = "\\$server"
    $u = Get-ShareCredential $server
    $btnShareCredRemove.IsEnabled = $null -ne $u
    if ($null -ne $u) {
        $txtShareCredState.Text = (T '✔ hinterlegt für Benutzer {0}') -f $u
        $txtShareCredState.Foreground = [Windows.Media.Brushes]::ForestGreen
        if (-not $txtShareUser.Text) { $txtShareUser.Text = $u }
    } else {
        $txtShareCredState.Text = T 'keine Anmeldeinformation hinterlegt (es gilt das angemeldete Konto)'
        $txtShareCredState.Foreground = [Windows.Media.Brushes]::Gray
    }
}

function Start-ShareCredentialSetup {
    try {
        $p = Get-ShareCredentialParams $txtBmsPath.Text $txtShareUser.Text
        [void](Start-ConsoleScript $ShareCredScriptPath $p (T 'AutoPkg Share-Anmeldeinformation') $SetupWorkDir)
    } catch { Show-Error $_; return }
    Add-Log ("> cmdkey /add:$($p.Server) /user:$($p.UserName) /pass")
    Set-Status (T 'Kennwort im Konsolenfenster eingeben – der Status wird beim Zurückwechseln aktualisiert.')
}

function Remove-ShareCredentialUi {
    $server = Get-UncServer $txtBmsPath.Text
    if (-not $server) { return }
    if ((Show-Message ((T 'Windows-Anmeldeinformation für \\{0} entfernen?') -f $server) 'Question' 'YesNo') -ne 'Yes') { return }
    if (Remove-ShareCredential $server) { Add-Log ("> cmdkey /delete:$server"); Set-Status (T 'Anmeldeinformation entfernt') }
    else { Show-Message (T 'Die Anmeldeinformation konnte nicht entfernt werden.') 'Warning' }
    Update-ShareCredState
    Update-SetupStatus
}

# ---- GitLab repository

function Get-GitLabRepoFromUi {
    try { ConvertTo-GitLabRepo $txtGitLabUrl.Text } catch { Show-Error $_; $null }
}

function Update-GitLabState {
    $repo = $null
    try { $repo = ConvertTo-GitLabRepo $txtGitLabUrl.Text } catch { }
    $ok = [bool]$repo
    foreach ($b in $btnGitLabTest, $btnGitLabAdd, $btnGitLabRemove, $btnGitLabOpen) { $b.IsEnabled = $ok }
    if (-not $repo) { $txtGitLabState.Text = T '(Projekt-URL eingeben)'; $txtGitLabState.Foreground = [Windows.Media.Brushes]::Gray; return }
    $c = @(Get-GitLabCredentials $repo.Host)
    if ($c) {
        $txtGitLabState.Text = @($c | ForEach-Object { "✔ $($_.Target)  ($($_.User))" }) -join "`n"
        $txtGitLabState.Foreground = [Windows.Media.Brushes]::ForestGreen
    } else {
        $txtGitLabState.Text = (T 'kein Token für {0} gespeichert') -f $repo.Host
        $txtGitLabState.Foreground = [Windows.Media.Brushes]::Gray
    }
}

function Test-GitLabTokenUi {
    $repo = Get-GitLabRepoFromUi
    if (-not $repo) { return }
    if (-not $pwdGitLabToken.Password) { Show-Message (T 'Bitte das API-Token eingeben.'); return }
    $Window.Cursor = [Windows.Input.Cursors]::Wait
    try { $r = Test-GitLabToken $repo $pwdGitLabToken.Password } finally { $Window.Cursor = $null }
    Show-Message $r.Message $(if ($r.Ok) { 'Information' } else { 'Warning' })
}

function Add-GitLabRepo {
    $repo = Get-GitLabRepoFromUi
    if (-not $repo) { return }
    $token = $pwdGitLabToken.Password
    $user = $txtGitLabUser.Text.Trim()
    if (-not $user) { $user = 'oauth2' }
    if (-not (Find-GitExe)) { Show-Message (T 'Git nicht gefunden – zuerst den PreReq-Installer ausführen.') 'Warning'; return }
    if ($token) {
        $helper = Get-GitCredentialHelper
        if (-not $helper) {
            $q = T "Git hat keinen Credential-Helper eingerichtet, das Token könnte nicht gespeichert werden.`n`nGit Credential Manager als Helper einrichten (git config --global credential.helper manager)?"
            if ((Show-Message $q 'Question' 'YesNo') -ne 'Yes') { return }
            $r = Invoke-Capture (Find-GitExe) @('config', '--global', 'credential.helper', 'manager') 15000
            if ($r.ExitCode) { Show-Message ($r.Lines -join "`n") 'Error'; return }
            Add-Log '> git config --global credential.helper manager'
        }
        try {
            if ($chkGitLabPerRepo.IsChecked) {
                Set-GitUseHttpPath $repo
                Add-Log "> git config --global credential.https://$($repo.Host)/$($repo.Path).git.useHttpPath true"
            }
            Invoke-GitCredential approve $repo $user $token -PerRepo:([bool]$chkGitLabPerRepo.IsChecked)
        } catch { Show-Error $_; return }
        Add-Log ((T 'GitLab-Token für {0} gespeichert (Benutzer {1}).') -f $(if ($chkGitLabPerRepo.IsChecked) { "$($repo.Host)/$($repo.Path).git" } else { $repo.Host }), $user)
        $pwdGitLabToken.Clear()
    } elseif (-not @(Get-GitLabCredentials $repo.Host)) {
        if ((Show-Message (T 'Kein Token eingegeben und keins gespeichert. Trotzdem hinzufügen (nur für öffentliche Projekte)?') 'Question' 'YesNo') -ne 'Yes') { return }
    }
    Update-GitLabState
    [void](Start-AutoPkgAsync "repo-add $($repo.CloneUrl)" @('repo-add', $repo.CloneUrl) { Update-Repos; Update-Recipes })
    Set-Status ((T 'GitLab-Repo wird hinzugefügt: {0}') -f $repo.CloneUrl)
}

function Remove-GitLabToken {
    $repo = Get-GitLabRepoFromUi
    if (-not $repo) { return }
    if ((Show-Message ((T 'Gespeichertes Token für {0} entfernen? Danach funktioniert repo-update für dieses Repo nicht mehr.') -f $repo.Host) 'Question' 'YesNo') -ne 'Yes') { return }
    $user = $txtGitLabUser.Text.Trim()
    try {
        Invoke-GitCredential reject $repo $user $null -PerRepo:([bool]$chkGitLabPerRepo.IsChecked)
    } catch { Show-Error $_ }
    Update-GitLabState
    Set-Status (T 'Token entfernt')
}

# ---- Sysinternals Autologon

function Update-AutologonState {
    $a = Get-AutologonStatus
    if ($a.Enabled) {
        $txtAutologonState.Text = (T '✔ aktiv – meldet {0} automatisch an') -f $a.User
        $txtAutologonState.Foreground = [Windows.Media.Brushes]::ForestGreen
    } else {
        $txtAutologonState.Text = T 'nicht aktiv'
        $txtAutologonState.Foreground = [Windows.Media.Brushes]::Gray
    }
}

function Start-AutologonUi {
    $q = (T "Autologon wird von Microsoft geladen ({0}), die Signatur geprüft und mit Administratorrechten gestartet.`n`nIm Autologon-Fenster Benutzer, Domäne und Kennwort eingeben und »Enable« klicken (»Disable« schaltet es wieder aus). Beim ersten Start fragt Autologon nach den Lizenzbedingungen.`n`nFortfahren?") -f $AutologonUrl
    if ((Show-Message $q 'Question' 'YesNo') -ne 'Yes') { return }
    $Window.Cursor = [Windows.Input.Cursors]::Wait
    try { $exe = Save-Autologon } catch { $Window.Cursor = $null; Show-Message ((T 'Download fehlgeschlagen:') + "`n$($_.Exception.Message)") 'Error'; return }
    $Window.Cursor = $null
    try { Start-Process -FilePath $exe -Verb RunAs -WorkingDirectory (Split-Path $exe) } catch { Show-Error $_; return }
    Add-Log ((T 'Autologon gestartet: {0}') -f $exe)
    Set-Status (T 'Autologon-Fenster geöffnet – danach »Status prüfen« klicken.')
}

function Test-ShareAccessUi {
    $path = $txtBmsPath.Text.Trim()
    if (-not (Get-UncServer $path)) { return }
    $Window.Cursor = [Windows.Input.Cursors]::Wait
    try { $ok = Test-ShareAccess $path } finally { $Window.Cursor = $null }
    if ($ok) { Show-Message ((T 'Zugriff auf {0} ist OK.') -f $path) }
    elseif ($null -eq $ok) { Show-Message ((T 'Keine Antwort von {0} innerhalb von 15 Sekunden.') -f $path) 'Warning' }
    else { Show-Message ((T 'Kein Zugriff auf {0}. Anmeldeinformation, Freigabe- und NTFS-Rechte prüfen.') -f $path) 'Warning' }
}

# ------------------------------------------------------------------ repos

function Update-Repos([switch]$Refresh) {
    $s = $script:Settings
    if ($Refresh -or -not $script:AvailableRepos) {
        try { $script:AvailableRepos = @(Get-AvailableRepos -Refresh:$Refresh) }
        catch {
            Add-Log ((T 'Repo-Liste von GitHub nicht verfügbar: {0}') -f $_.Exception.Message)
            if ($Refresh) { Show-Message ((T 'Repo-Liste konnte nicht von GitHub geladen werden:') + "`n$($_.Exception.Message)") 'Warning' }
        }
    }
    $installed = @()
    try { $installed = @(Get-InstalledRepos $s) } catch { Add-Log "config.json: $($_.Exception.Message)" }
    $instByKey = @{}
    foreach ($i in $installed) { $instByKey[(Get-RepoKey $(if ($i.Url) { $i.Url } else { $i.Path }))] = $i }

    $script:Repos.Clear()
    $seen = @{}
    $rows = @()
    $avail = @($script:AvailableRepos)
    # Always show the default repos, even if GitHub cannot be reached right now
    foreach ($full in $DefaultRepos) {
        if (-not ($avail | Where-Object { $_.Name -eq $full })) {
            $avail += [pscustomobject]@{ Name = $full; Url = "https://github.com/$full"; Stars = 0; Description = ''; Updated = '' }
        }
    }
    foreach ($a in $avail) {
        $k = Get-RepoKey $a.Url
        $seen[$k] = $true
        $r = New-Object AutoPkgWinWizard.RepoInfo
        $r.Name = $a.Name; $r.Url = $a.Url; $r.Stars = $a.Stars; $r.Description = $a.Description; $r.Updated = $a.Updated
        $r.IsDefault = Test-DefaultRepo $a.Name
        if ($instByKey.ContainsKey($k)) { $r.Installed = $true; $r.LocalPath = $instByKey[$k].Path }
        $rows += $r
    }
    foreach ($k in $instByKey.Keys) {
        if ($seen.ContainsKey($k)) { continue }
        $i = $instByKey[$k]
        $r = New-Object AutoPkgWinWizard.RepoInfo
        $r.Name = $k; $r.Url = $i.Url; $r.Installed = $true; $r.LocalPath = $i.Path; $r.Description = "$(T '(eigenes Repo)') $($i.HostPath)"
        $rows += $r
    }
    $sort = @(@{ e = { $_.IsDefault }; Descending = $true }, @{ e = { $_.Installed }; Descending = $true }, @{ e = { $_.Stars }; Descending = $true }, 'Name')
    foreach ($r in ($rows | Sort-Object $sort)) { $script:Repos.Add($r) }
    Update-RepoFilter
    $missing = @($script:Repos | Where-Object { $_.IsDefault -and -not $_.Installed }).Count
    $btnRepoAddDefaults.IsEnabled = $missing -gt 0 -and -not $script:Runner
    $btnRepoAddDefaults.Content = if ($missing) { (T 'Standard-Repos hinzufügen ({0})') -f $missing } else { T 'Standard-Repos hinzugefügt' }
}

function Update-RepoFilter {
    $view = [Windows.Data.CollectionViewSource]::GetDefaultView($script:Repos)
    $words = @($txtRepoFilter.Text.ToLowerInvariant() -split '\s+' | Where-Object { $_ })
    $onlyInst = [bool]$chkReposInstalledOnly.IsChecked
    if (-not $words -and -not $onlyInst) { $view.Filter = $null; return }
    $view.Filter = [Predicate[object]] {
        param($r)
        if ($onlyInst -and -not $r.Installed) { return $false }
        $hay = "$($r.Name) $($r.Description)".ToLowerInvariant()
        foreach ($w in $words) { if (-not $hay.Contains($w)) { return $false } }
        $true
    }.GetNewClosure()
}

function Add-SelectedRepos {
    $sel = @($gridRepos.SelectedItems | Where-Object { -not $_.Installed })
    if (-not $sel) { Show-Message (T 'Bitte ein oder mehrere noch nicht hinzugefügte Repos markieren.'); return }
    [void](Start-AutoPkgAsync "repo-add ($($sel.Count))" (@('repo-add') + @($sel | ForEach-Object { $_.Url })) { Update-Repos; Update-Recipes })
}

function Add-DefaultRepos {
    $missing = @($script:Repos | Where-Object { $_.IsDefault -and -not $_.Installed })
    if (-not $missing) { Show-Message (T 'Alle Standard-Repos sind bereits hinzugefügt.'); return }
    [void](Start-AutoPkgAsync ((T 'Standard-Repos hinzufügen ({0})') -f $missing.Count) (@('repo-add') + @($missing | ForEach-Object { $_.Url })) { Update-Repos; Update-Recipes })
}

function Remove-SelectedRepos {
    $sel = @($gridRepos.SelectedItems | Where-Object { $_.Installed })
    if (-not $sel) { Show-Message (T 'Bitte ein oder mehrere hinzugefügte Repos markieren.'); return }
    $names = ($sel | ForEach-Object { $_.Name }) -join "`n"
    if ((Show-Message ((T 'Diese Repos entfernen (Ordner wird gelöscht)?') + "`n`n$names") 'Question' 'YesNo') -ne 'Yes') { return }
    [void](Start-AutoPkgAsync "repo-delete ($($sel.Count))" (@('repo-delete') + @($sel | ForEach-Object { $_.LocalPath })) { Update-Repos; Update-Recipes })
}

# ------------------------------------------------------------------ recipes

# Index: run list entry (name or identifier) -> matching recipes
function Get-RunKeyIndex($recipes) {
    $ovNames = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($r in $recipes) { if ($r.IsOverride) { [void]$ovNames.Add($r.Name) } }
    $idx = New-Object 'Collections.Generic.Dictionary[string,Collections.Generic.List[object]]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($r in $recipes) {
        $keys = @()
        if ($r.Identifier) { $keys += $r.Identifier }
        # A name matches a parent recipe only if there is no override with the same name
        if ($r.IsOverride -or -not $ovNames.Contains($r.Name)) { $keys += $r.Name }
        foreach ($k in $keys) {
            if (-not $idx.ContainsKey($k)) { $idx[$k] = New-Object 'Collections.Generic.List[object]' }
            if (-not $idx[$k].Contains($r)) { $idx[$k].Add($r) }
        }
    }
    $idx
}

function Update-Recipes {
    $s = $script:Settings
    $script:LoadingRecipes = $true
    try {
        $list = @()
        try { $list = @(Get-Recipes $s) } catch { Add-Log ((T 'Rezepte einlesen: {0}') -f $_.Exception.Message) }
        $script:RunKeyIndex = Get-RunKeyIndex $list
        foreach ($e in @(Get-RecipeList $script:ActiveJob)) {
            if ($script:RunKeyIndex.ContainsKey($e)) { foreach ($r in $script:RunKeyIndex[$e]) { $r.Selected = $true } }
        }
        $script:RecipeRows.Clear()
        foreach ($r in $list) {
            $r.add_PropertyChanged({ param($sender, $e) if ($e.PropertyName -eq 'Selected' -and -not $script:LoadingRecipes) { Save-RunListFromGrid } })
            $script:RecipeRows.Add($r)
        }
        $types = @($list | ForEach-Object { $_.Type } | Where-Object { $_ } | Sort-Object -Unique)
        $cur = Get-ComboTag $cmbRecipeType
        Get-Combo $cmbRecipeType (@(, @('(alle)', '')) + @($types | ForEach-Object { , @($_, $_) })) $cur
    } finally { $script:LoadingRecipes = $false }
    Update-RecipeFilter
    Update-RunListInfo
}

function Save-RunListFromGrid {
    $old = @(Get-RecipeList $script:ActiveJob)
    $result = New-Object Collections.Generic.List[string]
    $handled = New-Object 'Collections.Generic.HashSet[object]'
    foreach ($e in $old) {
        if (-not $script:RunKeyIndex -or -not $script:RunKeyIndex.ContainsKey($e)) {
            if (-not $result.Contains($e)) { $result.Add($e) }    # unknown (repo missing?) -> keep
            continue
        }
        foreach ($m in $script:RunKeyIndex[$e]) {
            [void]$handled.Add($m)
            if ($m.Selected -and -not $result.Contains($m.RunKey)) { $result.Add($m.RunKey) }
        }
    }
    foreach ($r in $script:RecipeRows) {
        if ($r.Selected -and -not $handled.Contains($r) -and -not $result.Contains($r.RunKey)) { $result.Add($r.RunKey) }
    }
    Save-RecipeList $result.ToArray() $script:ActiveJob
    Update-RunListInfo
}

function Update-RunListInfo {
    $n = @(Get-RecipeList $script:ActiveJob).Count
    if ($script:ActiveJob) {
        $txtRunList.Text = (T 'Job-Liste »{0}«: {1} Rezept(e)  –  {2}') -f $script:ActiveJob, $n, (Get-JobPath $script:ActiveJob)
        $btnRunNow.Content = T '▶ Job-Liste jetzt ausführen'
    } else {
        $txtRunList.Text = (T 'Run-Liste: {0} Rezept(e)  –  {1}') -f $n, $RecipeListPath
        $btnRunNow.Content = T '▶ Run-Liste jetzt ausführen'
    }
    $txtJobInfo.Text = (T '{0} Rezept(e) angehakt') -f $n
    $btnJobDelete.IsEnabled = [bool]$script:ActiveJob
}

# ---- job lists

$script:ActiveJob = ''
$script:LoadingJobs = $false

function Update-JobCombos([string]$scheduleJob) {
    $jobs = @(Get-JobNames)
    if ($script:ActiveJob -and $jobs -notcontains $script:ActiveJob) { $script:ActiveJob = '' }
    if ($PSBoundParameters.ContainsKey('scheduleJob') -eq $false) {
        $scheduleJob = if ($cmbScheduleJob.SelectedItem) { [string](Get-ComboTag $cmbScheduleJob) } else { [string]$script:Settings.ScheduleJob }
    }
    $items = @(, @('(Run-Liste)', '')) + @($jobs | ForEach-Object { , @($_, $_) })
    $script:LoadingJobs = $true
    try {
        Get-Combo $cmbJobList $items $script:ActiveJob
        # a job list that no longer exists stays visible in the schedule (marked), so nothing changes silently
        $sItems = $items
        if ($scheduleJob -and $jobs -notcontains $scheduleJob) { $sItems += , @(((T '{0} (fehlt)') -f $scheduleJob), $scheduleJob) }
        Get-Combo $cmbScheduleJob $sItems $scheduleJob
    } finally { $script:LoadingJobs = $false }
}

# Shows the given list in the "Run" column
function Set-ActiveJob([string]$name) {
    $script:ActiveJob = $name
    $script:LoadingRecipes = $true
    try {
        foreach ($r in $script:RecipeRows) { $r.Selected = $false }
        foreach ($e in @(Get-RecipeList $name)) {
            if ($script:RunKeyIndex -and $script:RunKeyIndex.ContainsKey($e)) { foreach ($r in $script:RunKeyIndex[$e]) { $r.Selected = $true } }
        }
    } finally { $script:LoadingRecipes = $false }
    Update-RecipeFilter
    Update-RunListInfo
}

# Small modal input dialog; $null = cancelled
function Show-InputDialog([string]$title, [string]$prompt, [string]$default) {
    if ($SmokeTest) { return $null }
    $w = New-Object Windows.Window
    $w.Title = $title; $w.SizeToContent = 'WidthAndHeight'; $w.ResizeMode = 'NoResize'; $w.ShowInTaskbar = $false
    $w.Owner = $Window; $w.WindowStartupLocation = 'CenterOwner'
    $sp = New-Object Windows.Controls.StackPanel; $sp.Margin = '14'
    $lbl = New-Object Windows.Controls.TextBlock; $lbl.Text = $prompt
    $tx = New-Object Windows.Controls.TextBox; $tx.Text = $default; $tx.Width = 340; $tx.Margin = '0,6,0,12'; $tx.Padding = '2'
    $bp = New-Object Windows.Controls.StackPanel; $bp.Orientation = 'Horizontal'; $bp.HorizontalAlignment = 'Right'
    $ok = New-Object Windows.Controls.Button; $ok.Content = T 'OK'; $ok.IsDefault = $true; $ok.MinWidth = 80; $ok.Margin = '0,0,6,0'; $ok.Padding = '8,2'
    $cancel = New-Object Windows.Controls.Button; $cancel.Content = T 'Abbrechen'; $cancel.IsCancel = $true; $cancel.MinWidth = 80; $cancel.Padding = '8,2'
    $ok.Add_Click({ $w.DialogResult = $true }.GetNewClosure())
    [void]$bp.Children.Add($ok); [void]$bp.Children.Add($cancel)
    [void]$sp.Children.Add($lbl); [void]$sp.Children.Add($tx); [void]$sp.Children.Add($bp)
    $w.Content = $sp
    $w.Add_Loaded({ [void]$tx.Focus(); $tx.SelectAll() }.GetNewClosure())
    if ($w.ShowDialog()) { $tx.Text } else { $null }
}

function Save-JobListAs([string]$name) {
    if (-not $PSBoundParameters.ContainsKey('name')) {
        $name = Show-InputDialog (T 'Auswahl als Job-Liste speichern') (T 'Name der Job-Liste (z. B. »Browser« oder »Wöchentlich«):') $script:ActiveJob
        if ($null -eq $name) { return }
    }
    $name = $name.Trim()
    if (-not (Test-JobName $name)) { Show-Message ((T 'Ungültiger Name für eine Job-Liste: »{0}« (Buchstaben, Ziffern, Leerzeichen, . _ - ( ), max. 60 Zeichen)') -f $name) 'Warning'; return }
    if ($name -ne $script:ActiveJob -and (Test-JobList $name)) {
        if ((Show-Message ((T 'Job-Liste »{0}« gibt es schon. Überschreiben?') -f $name) 'Question' 'YesNo') -ne 'Yes') { return }
    }
    $items = @(Get-RecipeList $script:ActiveJob)
    Save-RecipeList $items $name
    $script:ActiveJob = $name
    Update-JobCombos
    Update-RunListInfo
    Add-Log ((T 'Job-Liste »{0}« gespeichert ({1} Rezepte): {2}') -f $name, $items.Count, (Get-JobPath $name))
    Set-Status ((T 'Job-Liste »{0}« gespeichert – im Tab »Zeitplan« auswählbar') -f $name)
}

function Remove-ActiveJobList {
    $name = $script:ActiveJob
    if (-not $name) { Show-Message (T 'Die Run-Liste kann nicht gelöscht werden.'); return }
    $q = (T 'Job-Liste »{0}« löschen?') -f $name
    if ($script:Settings.ScheduleJob -eq $name) { $q += "`n`n" + (T 'Sie ist im Zeitplan ausgewählt. Die geplante Aufgabe meldet dann einen Fehler, bis eine andere Liste gewählt ist.') }
    if ((Show-Message $q 'Question' 'YesNo') -ne 'Yes') { return }
    Remove-JobList $name
    Set-ActiveJob ''
    Update-JobCombos
    Add-Log ((T 'Job-Liste »{0}« gelöscht') -f $name)
}

function Update-RecipeFilter {
    $view = [Windows.Data.CollectionViewSource]::GetDefaultView($script:RecipeRows)
    $words = @($txtRecipeFilter.Text.ToLowerInvariant() -split '\s+' | Where-Object { $_ })
    $type = [string](Get-ComboTag $cmbRecipeType)
    $ovMode = [string](Get-ComboTag $cmbOverrideFilter)
    $selOnly = [bool]$chkSelectedOnly.IsChecked
    $hideOv = [bool]$chkHideOverridden.IsChecked
    if (-not $words -and -not $type -and -not $ovMode -and -not $selOnly -and -not $hideOv) { $view.Filter = $null }
    else {
        $view.Filter = [Predicate[object]] {
            param($r)
            if ($selOnly -and -not $r.Selected) { return $false }
            if ($hideOv -and $r.HasOverride) { return $false }
            if ($ovMode -eq 'only' -and -not $r.IsOverride) { return $false }
            if ($ovMode -eq 'none' -and $r.IsOverride) { return $false }
            if ($type -and $r.Type -ne $type) { return $false }
            if ($words) {
                $hay = "$($r.Name) $($r.Identifier) $($r.Repo) $($r.Description)".ToLowerInvariant()
                foreach ($w in $words) { if (-not $hay.Contains($w)) { return $false } }
            }
            $true
        }.GetNewClosure()
    }
    $shown = @($view).Count
    $txtRecipeCount.Text = (T '{0} von {1} Rezepten') -f $shown, $script:RecipeRows.Count
}

function Get-SelectedRecipes {
    $sel = @($gridRecipes.SelectedItems | Where-Object { $_ -is [AutoPkgWinWizard.RecipeInfo] })
    if (-not $sel -and $gridRecipes.CurrentItem -is [AutoPkgWinWizard.RecipeInfo]) { $sel = @($gridRecipes.CurrentItem) }
    if (-not $sel) { Show-Message (T 'Bitte zuerst ein Rezept markieren.') }
    $sel
}

function New-OverridesForSelection {
    $sel = @(Get-SelectedRecipes)
    if (-not $sel) { return }
    $already = @($sel | Where-Object { $_.IsOverride })
    if ($already) { Show-Message ((T 'Das ist bereits ein Override: {0}') -f $already[0].Name) 'Warning'; return }
    $fmt = @()
    if ($script:Settings.OverrideFormat) { $fmt = @('--format', $script:Settings.OverrideFormat) }
    $steps = @($sel | ForEach-Object { @{ Title = "make-override $($_.Name)"; Args = @('make-override') + $fmt + @($_.Identifier) } })
    $script:NewOverrideParents = @($sel | ForEach-Object { $_.Identifier })
    Start-AutoPkgSequence $steps {
        param($failed)
        Update-Recipes
        if ($script:Settings.OverrideCopyFolder) {
            $ids = $script:NewOverrideParents
            $ov = @($script:RecipeRows | Where-Object { $_.IsOverride -and $ids -contains $_.ParentRecipe })
            if ($ov) { Sync-OverrideFolders $ov }
        }
        if ($failed) { Set-Status ((T '{0} Override(s) fehlgeschlagen – siehe Ausgabe') -f $failed) }
    }
}

# Copies/updates the support files of the parent recipe folder into the override folder
function Sync-OverrideFolders($overrides) {
    $s = $script:Settings
    $ovDirs = @(Get-OverrideDirs $s)
    $byId = @{}
    foreach ($r in $script:RecipeRows) {
        if (-not $r.IsOverride -and $r.Identifier -and -not $byId.ContainsKey($r.Identifier)) { $byId[$r.Identifier] = $r }
    }
    $lines = @()
    $moved = $false
    $n = 0
    foreach ($o in @($overrides)) {
        $parent = if ($o.ParentRecipe) { $byId[$o.ParentRecipe] }
        if (-not $parent) { $lines += (T '{0}: Eltern-Rezept {1} nicht gefunden') -f $o.Name, $o.ParentRecipe; continue }
        try { $res = Sync-OverrideFolder $s $o.Path $parent.Path $ovDirs $null }
        catch { $lines += "$($o.Name): $($_.Exception.Message)"; continue }
        if ($res.Moved) { $moved = $true }
        if ($res.TargetDir) { $n++ }
        $lines += Format-OverrideSyncResult $res $o.Name
    }
    Add-Log (@(T 'Override-Ordner:') + @($lines | ForEach-Object { "  $_" }))
    if ($moved) { Update-Recipes }
    Set-Status ((T 'Override-Ordner aktualisiert: {0} von {1} – Details in der Ausgabe') -f $n, @($overrides).Count)
}

function Sync-OverrideFoldersForSelection {
    $sel = @(Get-SelectedRecipes)
    if (-not $sel) { return }
    # a selected parent recipe stands for its override(s)
    $ov = @($sel | ForEach-Object {
        $r = $_
        if ($r.IsOverride) { $r }
        elseif ($r.Identifier) { $script:RecipeRows | Where-Object { $_.IsOverride -and $_.ParentRecipe -eq $r.Identifier } }
    } | Select-Object -Unique)
    if (-not $ov) { Show-Message (T 'Bitte Override(s) markieren (oder Rezepte, die schon ein Override haben).'); return }
    Sync-OverrideFolders $ov
}

function Invoke-TrustCommand([string]$verb) {
    $sel = @(Get-SelectedRecipes | Where-Object { $_.IsOverride })
    if (-not $sel) { Show-Message (T 'Trust-Infos gibt es nur für Overrides – bitte Override(s) markieren.'); return }
    $a = @($verb)
    if ($verb -eq 'verify-trust-info') { $a += '-vv' }
    [void](Start-AutoPkgAsync "$verb ($($sel.Count))" ($a + @($sel | ForEach-Object { $_.Name })) $null)
}

function Invoke-Search {
    $term = $txtSearch.Text.Trim()
    if (-not $term) { return }
    $gridSearch.ItemsSource = $null
    [void](Start-AutoPkgAsync "search $term" @('search', $term) {
        param($code, $lines)
        $res = @(ConvertFrom-SearchOutput $lines)
        $gridSearch.ItemsSource = $res
        Set-Status ((T '{0} Treffer') -f $res.Count)
    })
}

# ------------------------------------------------------------------ config.json

function Update-ConfigGrid {
    $script:ConfigEntries.Clear()
    $s = $script:Settings
    try {
        $path = Get-ConfigPath $s
        $txtConfigFile.Text = "$path$(if (-not (Test-Path $path)) { '  ' + (T '(existiert noch nicht – wird beim Speichern angelegt)') })"
        $cfg = Read-AutoPkgConfig $s
    } catch { $txtConfigFile.Text = (T 'FEHLER: {0}') -f $_.Exception.Message; return }
    foreach ($p in $cfg.PSObject.Properties) {
        $e = New-Object AutoPkgWinWizard.ConfigEntry
        $e.Key = $p.Name
        $v = $p.Value
        if ($v -is [bool]) { $e.Kind = 'bool'; $e.Value = "$v".ToLowerInvariant() }
        elseif ($v -is [int] -or $v -is [long] -or $v -is [double] -or $v -is [decimal]) { $e.Kind = 'number'; $e.Value = [string]::Format([Globalization.CultureInfo]::InvariantCulture, '{0}', $v) }
        elseif ($null -eq $v -or $v -is [string]) { $e.Kind = 'string'; $e.Value = [string]$v }
        else { $e.Kind = 'json'; $e.Value = ConvertTo-Json -InputObject $v -Depth 20 -Compress }
        $script:ConfigEntries.Add($e)
    }
}

function Save-ConfigGrid {
    $gridConfig.CommitEdit() | Out-Null
    $gridConfig.CommitEdit() | Out-Null
    $o = [ordered]@{}
    foreach ($e in $script:ConfigEntries) {
        $k = "$($e.Key)".Trim()
        if (-not $k) { continue }
        if ($o.Contains($k)) { throw ((T 'Schlüssel doppelt: {0}') -f $k) }
        $val = "$($e.Value)"
        switch ($e.Kind) {
            'bool' {
                if ($val -notmatch '^(true|false|1|0|yes|no)$') { throw ((T '{0}: bool erwartet (true/false)') -f $k) }
                $o[$k] = $val -match '^(true|1|yes)$'
            }
            'number' {
                $l = 0L; $d = 0.0
                if ([long]::TryParse($val, [ref]$l)) { $o[$k] = $l }
                elseif ([double]::TryParse($val, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$d)) { $o[$k] = $d }
                else { throw ((T '{0}: Zahl erwartet') -f $k) }
            }
            'json' {
                try { $o[$k] = ConvertFrom-Json -InputObject $val } catch { throw ((T '{0}: ungültiges JSON – {1}') -f $k, $_.Exception.Message) }
            }
            default { $o[$k] = $val }
        }
    }
    Save-AutoPkgConfig $script:Settings ([pscustomobject]$o)
    Set-Status (T 'config.json gespeichert')
    Update-ConfigGrid
}

# ------------------------------------------------------------------ schedule

function Update-ScheduleState {
    try {
        $i = Get-ScheduleInfo
        if (-not $i) { $txtScheduleState.Text = (T 'Aufgabe »{0}«: nicht eingerichtet.') -f $TaskName; return }
        $next = if ($i.NextRun) { $i.NextRun.ToString('yyyy-MM-dd HH:mm') } else { '–' }
        $last = if ($i.LastRun -and $i.LastRun.Year -gt 2000) { $i.LastRun.ToString('yyyy-MM-dd HH:mm') + (" (0x{0:X})" -f $i.LastResult) } else { '–' }
        $txtScheduleState.Text = (T "Aufgabe »{0}«: {1}`r`nNächster Lauf: {2}`r`nLetzter Lauf:  {3}") -f $TaskName, $i.State, $next, $last
        $list = if ($i.Job) { (T 'Job-Liste »{0}«') -f $i.Job } else { T 'Run-Liste' }
        $txtScheduleState.Text += "`r`n" + ((T 'Liste:         {0}') -f $list)
        if ($i.Job -and -not (Test-JobList $i.Job)) { $txtScheduleState.Text += '  ' + (T '– fehlt! Bitte eine andere Liste wählen und den Zeitplan aktualisieren.') }
    } catch { $txtScheduleState.Text = (T 'Aufgabenplanung nicht abfragbar: {0}') -f $_.Exception.Message }
}

# ------------------------------------------------------------------ events

$Window.Dispatcher.Add_UnhandledException({
    param($sender, $e)
    Show-Error $e.Exception
    $e.Handled = $true
    if ($SmokeTest) { $Window.Close() }
})

$btnSaveAutoPkg.Add_Click({
    $oldLang = Get-Language
    Save-AutoPkgSettings
    Update-ConfigInfo; Update-ConfigGrid; Update-Repos; Update-Recipes
    Set-Status (T 'Einstellungen gespeichert')
    Initialize-Language $script:Settings
    if ((Get-Language) -ne $oldLang) { Show-Message (T 'Die Sprache wird beim nächsten Start von AutoPkg Win Wizard übernommen.') }
})
$btnCheck.Add_Click({ Invoke-InstallCheck })
$btnLinkAutoPkg.Add_Click({ Start-Process 'https://github.com/NickETH/autopkg/releases' })
$btnLinkPrereq.Add_Click({ $tabs.SelectedItem = $tabSetup })

# Setup
$btnPrereqRun.Add_Click({ Start-PreReqInstaller })
$btnAutoPkgShell.Add_Click({ try { Start-AutoPkgShell $script:Settings; Set-Status (T 'AutoPkg Shell geöffnet') } catch { Show-Error $_ } })
$btnPrereqView.Add_Click({ Start-Process $PreReqScriptPage })
$btnPrereqDir.Add_Click({ $d = Join-Path $SetupWorkDir 'prereq'; New-Item -ItemType Directory -Force $d | Out-Null; Open-Path $d })
$btnSetupRefresh.Add_Click({ Update-SetupStatus; Update-ReqInfo; Update-ShareCredState; Set-Status (T 'Status aktualisiert') })
$btnBmsApply.Add_Click({ Start-BmsSetup 'Write' })
$btnBmsModule.Add_Click({ Start-BmsSetup 'ModuleOnly' })
$btnBmsReload.Add_Click({ Show-BmsSettings; Update-SetupStatus; Update-ConfigGrid })
$btnJumpPrereq.Add_Click({ Show-SetupSection $grpSetupPrereq })
$btnJumpStatus.Add_Click({ Show-SetupSection $grpSetupStatus })
$btnJumpPython.Add_Click({ Show-SetupSection $grpSetupPython })
$btnJumpBms.Add_Click({ Show-SetupSection $grpSetupBms })
$btnJumpGitLab.Add_Click({ Show-SetupSection $grpSetupGitLab })
$btnJumpAutologon.Add_Click({ Show-SetupSection $grpSetupAutologon })
$txtGitLabUrl.Add_TextChanged({ Update-GitLabState })
$btnGitLabTest.Add_Click({ Test-GitLabTokenUi })
$btnGitLabAdd.Add_Click({ Add-GitLabRepo })
$btnGitLabRemove.Add_Click({ Remove-GitLabToken })
$btnGitLabOpen.Add_Click({ $r = Get-GitLabRepoFromUi; if ($r) { Start-Process $r.WebUrl } })
$btnAutologonRun.Add_Click({ Start-AutologonUi })
$btnAutologonRefresh.Add_Click({ Update-AutologonState; Update-SetupStatus })
$btnAutologonPage.Add_Click({ Start-Process $AutologonPage })
$btnReqRun.Add_Click({ Start-ReqInstall })
$btnReqView.Add_Click({ if ($script:ReqFile) { Open-File $script:ReqFile } else { Start-Process $ReqFilePage } })
$btnReqCopy.Add_Click({ [Windows.Clipboard]::SetText($txtReqCommands.Text); Set-Status (T 'Befehle in die Zwischenablage kopiert') })
$txtBmsPath.Add_TextChanged({ Update-ShareCredState })
$btnShareCredSave.Add_Click({ Start-ShareCredentialSetup })
$btnShareCredRemove.Add_Click({ Remove-ShareCredentialUi })
$btnShareTest.Add_Click({ Test-ShareAccessUi })
$btnShareCredManager.Add_Click({ Start-Process control.exe -ArgumentList '/name Microsoft.CredentialManager' })
# back from a console window (credential, pip): refresh the cheap states
$Window.Add_Activated({ if ($tabs.SelectedItem -eq $tabSetup) { Update-ShareCredState; Update-AutologonState } })
$btnBmsScript.Add_Click({ if (Test-Path $BmsScriptPath) { Start-Process notepad.exe -ArgumentList "`"$BmsScriptPath`"" } else { Show-Message ((T 'Nicht gefunden:') + "`n$BmsScriptPath") 'Warning' } })

function Select-File([string]$filter, [string]$current) {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Filter = $filter
    if ($current -and (Test-Path $current)) { $dlg.InitialDirectory = Split-Path $current; $dlg.FileName = Split-Path $current -Leaf }
    if ($dlg.ShowDialog($Window)) { return $dlg.FileName }
    $null
}
$btnBrowsePython.Add_Click({ $f = Select-File ('Python (py.exe, python.exe)|py.exe;python*.exe|' + (T 'Alle Dateien') + '|*.*') $txtPython.Text; if ($f) { $txtPython.Text = $f } })
$btnBrowseScript.Add_Click({ $f = Select-File 'autopkg.py|autopkg.py|Python|*.py' $txtAutoPkgScript.Text; if ($f) { $txtAutoPkgScript.Text = $f } })
$btnBrowseConfig.Add_Click({ $f = Select-File 'config.json|*.json' $txtConfigPath.Text; if ($f) { $txtConfigPath.Text = $f } })
$btnBrowseRecipeEditor.Add_Click({
    $cur = if ($txtRecipeEditor.Text) { $txtRecipeEditor.Text } else { $script:RecipeEditor }
    $f = Select-File 'AutoPkg Recipe Editor|AutoPkgRecipeEditor.ps1;Start.cmd' $cur
    if ($f) { $txtRecipeEditor.Text = $f }
})

function Get-ConfigDirValue([string]$key, [string]$fallback) {
    $s = $script:Settings
    $cfg = Read-AutoPkgConfig $s
    $v = if ($cfg.PSObject.Properties[$key] -and $cfg.$key) { @($cfg.$key)[0] } else { $fallback }
    ConvertTo-HostPath $s $v
}
$btnDirCache.Add_Click({ Open-Path (Get-ConfigDirValue 'CACHE_DIR' '$APPDATA\AutoPkg\Cache') })
$btnDirBuild.Add_Click({ Open-Path (Get-ConfigDirValue 'BUILD_DIR' '$APPDATA\AutoPkg\Build') })
$btnDirOverrides.Add_Click({ Open-Path (Get-ConfigDirValue 'RECIPE_OVERRIDE_DIRS' '$APPDATA\AutoPkg\RecipeOverrides') })
$btnDirRepos.Add_Click({ Open-Path (Get-ConfigDirValue 'RECIPE_REPO_DIR' '$APPDATA\AutoPkg\RecipeRepos') })
$btnDirConfig.Add_Click({ Open-Path (Split-Path (Get-ConfigPath $script:Settings)) })
$btnDirData.Add_Click({ New-Item -ItemType Directory -Force $DataDir | Out-Null; Open-Path $DataDir })
$btnOpenLastLog.Add_Click({ if ($btnOpenLastLog.Tag) { Open-File $btnOpenLastLog.Tag } })
$btnOpenLogDir.Add_Click({ New-Item -ItemType Directory -Force $LogDir | Out-Null; Open-Path $LogDir })

# Repos
$txtRepoFilter.Add_TextChanged({ Update-RepoFilter })
$chkReposInstalledOnly.Add_Click({ Update-RepoFilter })
$btnRepoAddDefaults.Add_Click({ Add-DefaultRepos })
$btnRepoAdd.Add_Click({ Add-SelectedRepos })
$btnRepoRemove.Add_Click({ Remove-SelectedRepos })
$gridRepos.Add_MouseDoubleClick({ $r = $gridRepos.SelectedItem; if ($r -and $r.Url) { Start-Process $r.Url } })
$btnRepoUpdate.Add_Click({ [void](Start-AutoPkgAsync 'repo-update all' @('repo-update', 'all') { Update-Recipes }) })
$btnRepoRefreshList.Add_Click({
    Set-Status (T 'Lade Repo-Liste von GitHub …')
    $Window.Cursor = [Windows.Input.Cursors]::Wait
    try { Update-Repos -Refresh } finally { $Window.Cursor = $null }
    Set-Status ((T '{0} Repos') -f $script:Repos.Count)
})
$btnRepoAddUrl.Add_Click({
    $u = $txtRepoUrl.Text.Trim()
    if (-not $u) { return }
    [void](Start-AutoPkgAsync "repo-add $u" @('repo-add', $u) { $txtRepoUrl.Text = ''; Update-Repos; Update-Recipes })
})

# Recipes
$txtRecipeFilter.Add_TextChanged({ Update-RecipeFilter })
$cmbRecipeType.Add_SelectionChanged({ if (-not $script:LoadingRecipes) { Update-RecipeFilter } })
$cmbOverrideFilter.Add_SelectionChanged({ if (-not $script:LoadingRecipes) { Update-RecipeFilter } })
$chkSelectedOnly.Add_Click({ Update-RecipeFilter })
$chkHideOverridden.Add_Click({ Update-RecipeFilter })
$btnRecipesReload.Add_Click({ Update-Recipes; Set-Status ((T '{0} Rezepte eingelesen') -f $script:RecipeRows.Count) })
$btnMakeOverride.Add_Click({ New-OverridesForSelection })
$ctxOverride.Add_Click({ New-OverridesForSelection })
$btnSyncOverride.Add_Click({ Sync-OverrideFoldersForSelection })
$ctxSyncOverride.Add_Click({ Sync-OverrideFoldersForSelection })
$btnRunSelected.Add_Click({ $sel = @(Get-SelectedRecipes); if ($sel) { Start-RunProcess @($sel | ForEach-Object { $_.RunKey }) -Adhoc } })
$ctxRun.Add_Click({ $sel = @(Get-SelectedRecipes); if ($sel) { Start-RunProcess @($sel | ForEach-Object { $_.RunKey }) -Adhoc } })
$btnRecipeInfo.Add_Click({ $sel = @(Get-SelectedRecipes); if ($sel) { [void](Start-AutoPkgAsync "info $($sel[0].Name)" @('info', $sel[0].RunKey) $null) } })
$ctxInfo.Add_Click({ $sel = @(Get-SelectedRecipes); if ($sel) { [void](Start-AutoPkgAsync "info $($sel[0].Name)" @('info', $sel[0].RunKey) $null) } })
$btnOpenRecipe.Add_Click({ $sel = @(Get-SelectedRecipes); if ($sel) { Open-File $sel[0].Path } })
$ctxOpen.Add_Click({ $sel = @(Get-SelectedRecipes); if ($sel) { Open-File $sel[0].Path } })
$gridRecipes.Add_MouseDoubleClick({
    param($sender, $e)
    # A double click on the checkbox column is not "open"
    if ($e.OriginalSource -is [Windows.Controls.Primitives.ToggleButton]) { return }
    $r = $gridRecipes.SelectedItem
    if ($r -is [AutoPkgWinWizard.RecipeInfo]) { Open-File $r.Path }
})
$ctxReveal.Add_Click({ $sel = @(Get-SelectedRecipes); if ($sel) { Start-Process explorer.exe -ArgumentList "/select,`"$($sel[0].Path)`"" } })
$ctxCopyId.Add_Click({ $sel = @(Get-SelectedRecipes); if ($sel) { [Windows.Clipboard]::SetText((@($sel | ForEach-Object { $_.Identifier }) -join "`r`n")) } })
function Set-RecipesSelected([bool]$value) {
    $sel = @(Get-SelectedRecipes)
    if (-not $sel) { return }
    $script:LoadingRecipes = $true
    try { foreach ($r in $sel) { $r.Selected = $value } } finally { $script:LoadingRecipes = $false }
    Save-RunListFromGrid
}
$cmbJobList.Add_SelectionChanged({ if (-not $script:LoadingJobs) { Set-ActiveJob ([string](Get-ComboTag $cmbJobList)) } })
$btnJobSaveAs.Add_Click({ Save-JobListAs })
$btnJobDelete.Add_Click({ Remove-ActiveJobList })
$ctxAddToList.Add_Click({ Set-RecipesSelected $true })
$ctxRemoveFromList.Add_Click({ Set-RecipesSelected $false })
$btnRecipeEditor.Add_Click({ $sel = @(Get-SelectedRecipes); if ($sel) { Open-InRecipeEditor $sel[0].Path } })
$ctxRecipeEditor.Add_Click({ $sel = @(Get-SelectedRecipes); if ($sel) { Open-InRecipeEditor $sel[0].Path } })
$btnRecipeEditorNew.Add_Click({ Open-InRecipeEditor $null })
$btnUpdateTrust.Add_Click({ Invoke-TrustCommand 'update-trust-info' })
$btnVerifyTrust.Add_Click({ Invoke-TrustCommand 'verify-trust-info' })
$btnSearch.Add_Click({ Invoke-Search })
$txtSearch.Add_KeyDown({ param($sender, $e) if ($e.Key -eq 'Return') { Invoke-Search } })
$btnSearchAddRepo.Add_Click({
    $r = $gridSearch.SelectedItem
    if (-not $r) { Show-Message (T 'Bitte einen Suchtreffer markieren.'); return }
    [void](Start-AutoPkgAsync "repo-add $($r.Repo)" @('repo-add', $r.Repo) { Update-Repos; Update-Recipes })
})

# Schedule
$btnSaveRunOptions.Add_Click({ Save-RunSettings; Set-Status (T 'Lauf-Optionen gespeichert') })
$btnScheduleApply.Add_Click({
    Save-RunSettings
    Register-WizardTask $script:Settings $PSCommandPath
    Update-ScheduleState
    Set-Status (T 'Zeitplan eingerichtet')
})
$btnScheduleRemove.Add_Click({
    if ((Show-Message ((T 'Geplante Aufgabe »{0}« entfernen?') -f $TaskName) 'Question' 'YesNo') -ne 'Yes') { return }
    Unregister-WizardTask; Update-ScheduleState
})
$btnScheduleRunNow.Add_Click({
    if (-not (Get-ScheduleInfo)) { Show-Message (T 'Zeitplan ist noch nicht eingerichtet.'); return }
    Start-ScheduledTask -TaskName $TaskName; Start-Sleep -Milliseconds 500; Update-ScheduleState
    Set-Status (T 'Aufgabe gestartet – Ergebnis unter »Übersicht → Letzter Lauf«')
})
$btnTaskScheduler.Add_Click({ Start-Process taskschd.msc })

# Notifications
$btnSaveNotify.Add_Click({ Save-NotifySettings; Set-Status (T 'Benachrichtigungen gespeichert') })
$btnTestNotify.Add_Click({
    Save-NotifySettings
    $Window.Cursor = [Windows.Input.Cursors]::Wait
    try { $msgs = Send-Notifications $script:Settings (New-TestSummary) -Force } finally { $Window.Cursor = $null }
    Show-Message ($msgs -join "`n")
})
$btnHelpTeams.Add_Click({ Open-Doc 'Teams-Webhook' })
$btnHelpSlack.Add_Click({ Open-Doc 'Slack-Webhook' })

# config.json
$btnConfigReload.Add_Click({ Update-ConfigGrid })
$btnConfigAdd.Add_Click({
    $e = New-Object AutoPkgWinWizard.ConfigEntry
    $e.Key = T 'NEUER_SCHLUESSEL'; $e.Kind = 'string'; $e.Value = ''
    $script:ConfigEntries.Add($e)
    $gridConfig.SelectedItem = $e; $gridConfig.ScrollIntoView($e)
})
$btnConfigRemove.Add_Click({ if ($gridConfig.SelectedItem -is [AutoPkgWinWizard.ConfigEntry]) { [void]$script:ConfigEntries.Remove($gridConfig.SelectedItem) } })
$btnConfigSave.Add_Click({ Save-ConfigGrid })
$btnConfigOpen.Add_Click({ Open-File (Get-ConfigPath $script:Settings) })

# Run / output
$btnRunNow.Add_Click({
    if (-not @(Get-RecipeList $script:ActiveJob).Count) { Show-Message (T 'Die Run-Liste ist leer. Im Tab »Rezepte« die gewünschten Rezepte in der Spalte »Run« anhaken.'); return }
    Start-RunProcess
})
$btnCancel.Add_Click({ Stop-Runner })
$btnClearLog.Add_Click({ $txtLog.Clear() })

$Window.Add_Closing({
    param($sender, $e)
    if ($script:Runner) {
        if ((Show-Message (T 'Es läuft noch ein Vorgang. Abbrechen und beenden?') 'Question' 'YesNo') -ne 'Yes') { $e.Cancel = $true; return }
        Stop-Runner
    }
})

$Window.Add_Loaded({
    $gridRecipes.ItemsSource = $script:RecipeRows
    $gridRepos.ItemsSource = $script:Repos
    $gridConfig.ItemsSource = $script:ConfigEntries
    $col = $gridConfig.Columns | Where-Object { $_ -is [Windows.Controls.DataGridComboBoxColumn] } | Select-Object -First 1
    if ($col) { $col.ItemsSource = [string[]]@('string', 'bool', 'number', 'json') }
    $script:LoadingRecipes = $true
    Get-Combo $cmbOverrideFilter @(@('(alle)', ''), @('nur Overrides', 'only'), @('ohne Overrides', 'none')) ''
    $script:LoadingRecipes = $false

    Show-AutoPkgSettings
    Show-RunSettings
    Show-NotifySettings
    Update-ConfigInfo
    Update-LastRun
    # Schedule from before the rename (AutoPkgr) -> move it to the new task name and script
    if (-not $SmokeTest) {
        try { if (Update-OldTask $script:Settings $PSCommandPath) { Add-Log ((T 'Geplante Aufgabe »{0}« übernommen als »{1}«.') -f $OldTaskName, $TaskName) } }
        catch { Add-Log ((T 'Alte geplante Aufgabe »{0}« konnte nicht übernommen werden: {1}') -f $OldTaskName, $_.Exception.Message) }
    }
    if ($script:DataDirMoved) { Add-Log ((T 'Daten aus {0} übernommen.') -f (Join-Path $env:LOCALAPPDATA 'AutoPkgr')) }
    Update-ScheduleState
    Update-RunListInfo
    Update-ConfigGrid
    Show-BmsSettings
    Update-ShareCredState
    if (-not $txtShareUser.Text) { $txtShareUser.Text = $txtBmsUser.Text }
    Update-ReqInfo
    $txtGitLabUser.Text = 'oauth2'
    Update-GitLabState
    Update-AutologonState
    Update-SetupStatus
    # AutoPkg not installed yet -> show the Setup tab right away
    if ($script:Settings.AutoPkgScript -and -not (Test-Path $script:Settings.AutoPkgScript)) { $tabs.SelectedItem = $tabSetup }
    Update-Recipes
    Set-Status (T 'Lade Repo-Liste …')
    $Window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background, [Action] {
        Update-Repos
        Set-Status ((T 'Bereit – {0} Rezepte, {1} Repos hinzugefügt') -f $script:RecipeRows.Count, @($script:Repos | Where-Object Installed).Count)
        if ($SmokeTest) {
            [Console]::WriteLine("SMOKE lang=$(Get-Language) tab0=$($tabs.Items[0].Header) cancel=$($btnCancel.Content) col=$($gridRecipes.Columns[2].Header) ctx=$($ctxRun.Header)")
            [Console]::WriteLine("SMOKE recipes=$($script:RecipeRows.Count) repos=$($script:Repos.Count) installed=$(@($script:Repos | Where-Object Installed).Count) config=$($script:ConfigEntries.Count) runlist=$(@(Get-RecipeList).Count) selected=$(@($script:RecipeRows | Where-Object Selected).Count)")
            [Console]::WriteLine("SMOKE repos-list=$(@($script:Repos | ForEach-Object { "$($_.Name)$(if ($_.IsDefault) { '*' })$(if ($_.Installed) { '+' })" }) -join ',') add-defaults=$($btnRepoAddDefaults.Content)")
            [Console]::WriteLine("SMOKE status=$($txtStatus.Text)")
            [Console]::WriteLine("SMOKE setup-tab=$($tabSetup.Header) setup-items=$(@($gridSetup.ItemsSource).Count) setup-summary=$($txtSetupSummary.Text) bms-port=$($txtBmsPort.Text) bms-server=$($txtBmsServer.Text) bms-btn=$($btnBmsApply.Content)")
            [Console]::WriteLine("SMOKE config-default-visible=$($txtConfigPathDefault.IsVisible) config-default=$($txtConfigPathDefault.Text)")
            [Console]::WriteLine("SMOKE schedule=$($txtScheduleState.Text -replace "`r`n", ' / ')")
            $ov = @($script:RecipeRows | Where-Object IsOverride)
            $cmbOverrideFilter.SelectedIndex = 1
            [Console]::WriteLine("SMOKE override-filter=$(@([Windows.Data.CollectionViewSource]::GetDefaultView($script:RecipeRows)).Count) override-type=$(if ($ov) { $ov[0].Type })")
            $cmbOverrideFilter.SelectedIndex = 0
            $ff = $script:RecipeRows | Where-Object { $_.Identifier -eq 'com.github.test.download.Firefox' }
            if ($ff) {
                $ff.Selected = $true
                [Console]::WriteLine("SMOKE runlist-toggle-on=$((Get-RecipeList) -join ',')")
                $ff.Selected = $false
                [Console]::WriteLine("SMOKE runlist-toggle-off=$((Get-RecipeList) -join ',')")
            }
            $selTab = $tabs.SelectedItem
            Show-SetupSection $grpSetupBms
            [Console]::WriteLine("SMOKE jump-bms=$([int]$svSetup.VerticalOffset) jump-btn=$($btnJumpBms.Content) bms-header=$($grpSetupBms.Header)")
            $tabs.SelectedItem = $selTab
            [Console]::WriteLine("SMOKE req-source=$($txtReqSource.Text) req-cmd=$($txtReqCommands.Text -replace "`r`n", ' | ') req-btn=$($btnReqRun.Content)")
            [Console]::WriteLine("SMOKE share-server=$($txtShareServer.Text) share-user=$($txtShareUser.Text) share-state=$($txtShareCredState.Text) share-btn=$($btnShareCredSave.Content)|$($btnShareCredSave.IsEnabled)")
            [Console]::WriteLine("SMOKE gitlab-state=$($txtGitLabState.Text) gitlab-btn=$($btnGitLabAdd.Content)|$($btnGitLabAdd.IsEnabled) gitlab-user=$($txtGitLabUser.Text) autologon-btn=$($btnAutologonRun.Content) autologon-state=$($txtAutologonState.Text)")
            $txtGitLabUrl.Text = 'https://gitlab.example.test/grp/sub/autopkg-recipes/-/tree/main'
            [Console]::WriteLine("SMOKE gitlab-url-btn=$($btnGitLabAdd.IsEnabled) gitlab-url-state=$($txtGitLabState.Text)")
            $txtGitLabUrl.Text = ''
            [Console]::WriteLine("SMOKE jobs=$(@($cmbJobList.Items | ForEach-Object { "$($_.Content)=$($_.Tag)" }) -join ',') sched-jobs=$(@($cmbScheduleJob.Items | ForEach-Object { $_.Content }) -join ',') sched-sel=$($cmbScheduleJob.SelectedItem.Content)")
            $cmbJobList.SelectedIndex = 1
            [Console]::WriteLine("SMOKE job-active=$($script:ActiveJob) job-selected=$(@($script:RecipeRows | Where-Object Selected | ForEach-Object { $_.RunKey }) -join ',') job-info=$($txtRunList.Text) run-btn=$($btnRunNow.Content) job-del=$($btnJobDelete.IsEnabled)")
            $sz = $script:RecipeRows | Where-Object { $_.Name -eq 'Firefox.download' -and -not $_.IsOverride }
            if ($sz) { $sz.Selected = $true }
            [Console]::WriteLine("SMOKE job-file=$((Get-RecipeList 'Browser') -join ',') runlist-unchanged=$(@(Get-RecipeList).Count)")
            $cmbJobList.SelectedIndex = 0
            [Console]::WriteLine("SMOKE job-back=$($script:ActiveJob)|$(@($script:RecipeRows | Where-Object Selected).Count) run-btn0=$($btnRunNow.Content)")
            [Console]::WriteLine("SMOKE ov-copy=$($chkOverrideCopyFolder.IsChecked) ov-sync=$($btnSyncOverride.Content) ov-ctx=$($ctxSyncOverride.Header)")
            [Console]::WriteLine("SMOKE title=$($Window.Title) editor=$($script:RecipeEditor) editor-btn=$($btnRecipeEditor.Content)|$($btnRecipeEditor.IsEnabled) editor-ctx=$($ctxRecipeEditor.Header)")
            # asynchronous: search, then ad-hoc run, then close
            $script:SmokeStep = 0
            $script:SmokeTimer = New-Object Windows.Threading.DispatcherTimer
            $script:SmokeTimer.Interval = [TimeSpan]::FromMilliseconds(300)
            $script:SmokeTimer.Add_Tick({
                if ($script:Runner) { return }
                switch ($script:SmokeStep) {
                    0 { $txtSearch.Text = 'firefox'; Invoke-Search }
                    1 { [Console]::WriteLine("SMOKE search=$(@($gridSearch.ItemsSource).Count)"); Start-RunProcess @('local.download.Firefox') -Adhoc }
                    default {
                        [Console]::WriteLine("SMOKE log-has-result=$($txtLog.Text -match 'The following new items were downloaded')")
                        [Console]::WriteLine("SMOKE lastrun=$($txtLastRun.Text.Split("`n")[0].Trim())")
                        Save-ConfigGrid
                        $c = Read-AutoPkgConfig $script:Settings
                        [Console]::WriteLine("SMOKE config-saved=$($c.PSObject.Properties.Name -join ',') searchdirs=$(@($c.RECIPE_SEARCH_DIRS).Count) flag=$($c.SOME_FLAG)")
                        if ($env:WIZARD_SMOKE_PNG) {
                            # one picture per tab, plus the Setup tab scrolled to the BMS section and to the Python section
                            $shots = @(0..($tabs.Items.Count - 1) | ForEach-Object { @{ Tab = $_; Name = "tab$_"; Section = $null } })
                            $si = $tabs.Items.IndexOf($tabSetup)
                            $shots += @{ Tab = $si; Name = 'setup-python'; Section = $grpSetupPython }, @{ Tab = $si; Name = 'setup-bms'; Section = $grpSetupBms }, @{ Tab = $si; Name = 'setup-gitlab'; Section = $grpSetupGitLab }
                            foreach ($shot in $shots) {
                                $i = $shot.Tab
                                $tabs.SelectedIndex = $i
                                if ($shot.Section) { Show-SetupSection $shot.Section } elseif ($i -eq $si) { $svSetup.ScrollToTop() }
                                $Window.UpdateLayout()
                                for ($k = 0; $k -lt 3; $k++) {
                                    $frame = New-Object Windows.Threading.DispatcherFrame
                                    [void]$Window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::ContextIdle, [Action] { $frame.Continue = $false })
                                    [Windows.Threading.Dispatcher]::PushFrame($frame)
                                }
                                $bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap([int]$Window.ActualWidth, [int]$Window.ActualHeight, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
                                $bmp.Render($Window)
                                $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
                                $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
                                $fs = [IO.File]::Create((Join-Path $env:WIZARD_SMOKE_PNG "$($shot.Name).png"))
                                try { $enc.Save($fs) } finally { $fs.Dispose() }
                            }
                        }
                        $script:SmokeTimer.Stop()
                        $Window.Close()
                    }
                }
                $script:SmokeStep++
            })
            $script:SmokeTimer.Start()
        }
    }) | Out-Null
})

[void]$Window.ShowDialog()
