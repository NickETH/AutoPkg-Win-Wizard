<#
    AutoPkg Win Wizard - core functions (no GUI).
    Dot-sourced by AutoPkgWinWizard.ps1 (GUI and -Run) and by the tests.
    Expects: $AppRoot (app folder) and $DataDir (settings/logs).
#>

if (-not ('AutoPkgWinWizard.RecipeScanner' -as [type])) {
    Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $AppRoot 'AutoPkgWinWizardTools.cs'))) -Language CSharp -ReferencedAssemblies System.Xml
}
. (Join-Path $AppRoot 'AutoPkgWinWizard.Lang.ps1')
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
# PS 5.1: otherwise ConvertTo-Json serializes PSObject-wrapped arrays as {"value":[...],"Count":n}
Remove-TypeData System.Array -ErrorAction SilentlyContinue

$AppVersion    = '1.0.4'                 # raise the 3rd digit with every change (also in the header of AutoPkgWinWizard.ps1)
$AppTitle      = 'AutoPkg Win Wizard'
$SettingsPath  = Join-Path $DataDir 'settings.json'
$RecipeListPath = Join-Path $DataDir 'recipe_list.txt'
$JobDir        = Join-Path $DataDir 'jobs'
$LastRunPath   = Join-Path $DataDir 'last-run.json'
$LogDir        = Join-Path $DataDir 'logs'
$RepoCachePath = Join-Path $DataDir 'repo-cache.json'
$UserAgent     = 'AutoPkgWinWizard'
$TaskName      = "AutoPkg Win Wizard ($env:USERNAME)"
$OldTaskName   = "AutoPkgr ($env:USERNAME)"            # name before the app was renamed

# Default repos for Windows (marked in the list, can be added with one click)
$DefaultRepos = @(
    'autopkg/NickETH-recipes',
    'autopkg/jgstew-recipes',
    'NickETH/haircut-recipes',
    'NickETH/sebtomasi-recipes',
    'autopkg/jazzace-recipes',
    'autopkg/n8felton-recipes'
)

# ------------------------------------------------------------------ settings

function Find-PythonExe {
    $py = Get-Command py.exe -ErrorAction SilentlyContinue
    if ($py) { return $py.Source }
    $cand = Get-ChildItem "$env:ProgramFiles\Python3*\python.exe" -ErrorAction SilentlyContinue | Sort-Object { [int]($_.Directory.Name -replace '\D', '') } -Descending | Select-Object -First 1
    if ($cand) { return $cand.FullName }
    'python.exe'
}

function Get-DefaultSettings {
    [ordered]@{
        Language            = ''                # '' (automatic) | de | en
        PythonExe           = (Find-PythonExe)
        AutoPkgScript       = 'C:\Tools\AutoPkg\autopkg.py'
        ConfigPath          = ''                # empty = automatic
        RecipeEditorPath    = ''                # empty = automatic (Find-RecipeEditor)
        RepoUpdateBeforeRun = $true
        Verbosity           = 1
        ExtraRunArgs        = ''
        OverrideFormat      = ''                # '' (AutoPkg default) | yaml | plist
        OverrideCopyFolder  = $true             # make-override: copy the support files of the recipe folder
        ScheduleMode        = 'Daily'           # Daily | Weekly | Hours
        ScheduleTime        = '06:00'
        ScheduleDay         = 'Monday'
        ScheduleHours       = 6
        ScheduleJob         = ''                # '' = run list, otherwise name of a job list
        NotifyOnNew         = $true
        NotifyOnFailure     = $true
        MailEnabled         = $false
        MailServer          = ''
        MailPort            = 587
        MailSsl             = $true
        MailUser            = ''
        MailPassword        = ''                # DPAPI-encrypted
        MailFrom            = ''
        MailTo              = ''
        TeamsEnabled        = $false
        TeamsUrl            = ''                # DPAPI-encrypted
        SlackEnabled        = $false
        SlackUrl            = ''                # DPAPI-encrypted
        LogRetentionDays    = 30
    }
}

# Data folder of the app before it was renamed to "AutoPkg Win Wizard": take it over once.
function Move-OldDataDir {
    $old = Join-Path $env:LOCALAPPDATA 'AutoPkgr'
    $default = Join-Path $env:LOCALAPPDATA 'AutoPkgWinWizard'
    if ($DataDir -ne $default -or (Test-Path $DataDir) -or -not (Test-Path $old)) { return $false }
    try { Move-Item $old $DataDir -ErrorAction Stop; $true } catch { $false }
}

function Read-Settings {
    $s = Get-DefaultSettings
    if (Test-Path $SettingsPath) {
        try {
            $j = [IO.File]::ReadAllText($SettingsPath) | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) {
                if ($s.Contains($p.Name) -and $null -ne $p.Value) { $s[$p.Name] = $p.Value }
            }
        } catch {
            Write-Warning ((T 'Einstellungen konnten nicht gelesen werden ({0}): {1}') -f $SettingsPath, $_)
        }
    }
    [pscustomobject]$s
}

function Save-Settings($s) {
    New-Item -ItemType Directory -Force $DataDir | Out-Null
    [IO.File]::WriteAllText($SettingsPath, ($s | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding $false))
}

function Protect-Secret([string]$plain) {
    if (-not $plain) { return '' }
    ConvertTo-SecureString $plain -AsPlainText -Force | ConvertFrom-SecureString
}

function Unprotect-Secret([string]$enc) {
    if (-not $enc) { return '' }
    try {
        $ss = ConvertTo-SecureString $enc
        $b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($ss)
        try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
    } catch { '' }
}

# ------------------------------------------------------------------ recipe list

# The run list (recipe_list.txt) is the default list. Job lists are further named lists
# in <DataDir>\jobs\<name>.txt with the same format; -Job <name> runs one of them.

function Test-JobName([string]$name) {
    $name -match '^\w[\w .()-]{0,59}$' -and $name -notmatch '[. ]$'
}

function Get-JobPath([string]$name) {
    if (-not $name) { return $RecipeListPath }
    if (-not (Test-JobName $name)) { throw ((T 'Ungültiger Name für eine Job-Liste: »{0}« (Buchstaben, Ziffern, Leerzeichen, . _ - ( ), max. 60 Zeichen)') -f $name) }
    Join-Path $JobDir "$name.txt"
}

function Get-JobNames {
    @(Get-ChildItem -LiteralPath $JobDir -Filter '*.txt' -File -ErrorAction SilentlyContinue |
        ForEach-Object { $_.BaseName } | Where-Object { Test-JobName $_ } | Sort-Object)
}

function Test-JobList([string]$name) { (-not $name) -or (Test-Path -LiteralPath (Get-JobPath $name)) }

function Get-RecipeList([string]$Job) {
    $path = Get-JobPath $Job
    if (-not (Test-Path -LiteralPath $path)) { return @() }
    @([IO.File]::ReadAllLines($path) | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') })
}

function Save-RecipeList([string[]]$items, [string]$Job) {
    $path = Get-JobPath $Job
    New-Item -ItemType Directory -Force (Split-Path $path) | Out-Null
    $unique = New-Object Collections.Generic.List[string]
    foreach ($i in $items) { if ($i -and -not $unique.Contains($i)) { $unique.Add($i) } }
    [IO.File]::WriteAllLines($path, [string[]]$unique, (New-Object Text.UTF8Encoding $false))
}

function Remove-JobList([string]$name) {
    if (-not $name) { throw (T 'Die Run-Liste kann nicht gelöscht werden.') }
    Remove-Item -LiteralPath (Get-JobPath $name) -Force -ErrorAction SilentlyContinue
}

# ------------------------------------------------------------------ calling autopkg

# Path from config.json (e.g. "$APPDATA\AutoPkg\Cache") -> real path
function ConvertTo-HostPath($s, [string]$path) {
    if (-not $path) { return $path }
    $path = $path -replace '/', '\'
    $path = $path -replace '^\$(APPDATA|ALLUSERSPROFILE|LOCALAPPDATA|USERPROFILE)', '%$1%'
    [Environment]::ExpandEnvironmentVariables($path)
}

function Get-ConfigPath($s) {
    if ($s.ConfigPath) { return [Environment]::ExpandEnvironmentVariables($s.ConfigPath) }
    Join-Path $env:APPDATA 'AutoPkg\config.json'
}

function Read-AutoPkgConfig($s) {
    $path = Get-ConfigPath $s
    if (-not (Test-Path $path)) { return New-Object PSObject }
    $raw = [IO.File]::ReadAllText($path).TrimStart([char]0xFEFF)
    if ([string]::IsNullOrWhiteSpace($raw)) { return New-Object PSObject }
    $raw | ConvertFrom-Json
}

function Save-AutoPkgConfig($s, $cfg) {
    $path = Get-ConfigPath $s
    New-Item -ItemType Directory -Force (Split-Path $path) | Out-Null
    if (Test-Path $path) { Copy-Item $path "$path.bak" -Force }
    # Python's json module does not like a UTF-8 BOM
    [IO.File]::WriteAllText($path, ($cfg | ConvertTo-Json -Depth 20), (New-Object Text.UTF8Encoding $false))
}

# Returns @{ File; Args; Env; WorkDir } for "autopkg <args>"
function Get-AutoPkgCommand($s, [string[]]$autopkgArgs) {
    $envVars = @{ PYTHONIOENCODING = 'utf-8'; PYTHONUNBUFFERED = '1' }
    $args2 = @()
    if ($s.AutoPkgScript) { $args2 += $s.AutoPkgScript }
    $args2 += $autopkgArgs
    $wd = if ($s.AutoPkgScript -and (Test-Path $s.AutoPkgScript)) { Split-Path $s.AutoPkgScript } else { $DataDir }
    @{ File = $s.PythonExe; Args = [string[]]$args2; Env = $envVars; WorkDir = $wd }
}

function Format-Command($cmd) {
    "> $($cmd.File) $([AutoPkgWinWizard.CommandLine]::Join([string[]]$cmd.Args))"
}

# Synchronous, output goes to RunLog (for -Run)
function Invoke-AutoPkgSync($s, [string[]]$autopkgArgs) {
    $cmd = Get-AutoPkgCommand $s $autopkgArgs
    [AutoPkgWinWizard.RunLog]::Line((Format-Command $cmd))
    [AutoPkgWinWizard.ProcessRunner]::RunSync($cmd.File, $cmd.Args, $cmd.Env, $cmd.WorkDir)
}

# Short query, returns @{ ExitCode; Lines }
function Invoke-Capture([string]$file, [string[]]$arguments, [int]$timeoutMs = 60000) {
    $ec = 0
    try {
        $lines = [AutoPkgWinWizard.ProcessRunner]::Capture($file, $arguments, $null, $null, $timeoutMs, [ref]$ec)
    } catch {
        return @{ ExitCode = -1; Lines = @("$($_.Exception.Message)") }
    }
    @{ ExitCode = $ec; Lines = $lines }
}

# ------------------------------------------------------------------ repos

function Get-InstalledRepos($s) {
    $cfg = Read-AutoPkgConfig $s
    $list = @()
    if ($cfg.PSObject.Properties['RECIPE_REPOS'] -and $cfg.RECIPE_REPOS) {
        foreach ($p in $cfg.RECIPE_REPOS.PSObject.Properties) {
            $url = if ($p.Value.PSObject.Properties['URL']) { [string]$p.Value.URL } else { '' }
            $list += [pscustomobject]@{ Path = $p.Name; HostPath = (ConvertTo-HostPath $s $p.Name); Url = $url }
        }
    }
    $list
}

function Get-RepoKey([string]$url) {
    if ($url -match 'github\.com[/:]([^/]+)/([^/]+?)(\.git)?/?$') { return "$($Matches[1])/$($Matches[2])".ToLowerInvariant() }
    $url.ToLowerInvariant()
}

# Recipe repos: all "*-recipes" of the GitHub organisation autopkg plus the default repos outside of it
function Test-RecipeRepoName([string]$fullName) {
    $fullName -like '*-recipes' -and ($fullName -like 'autopkg/*' -or $DefaultRepos -contains $fullName)
}

function Test-DefaultRepo([string]$fullName) { [bool]($DefaultRepos | Where-Object { $_ -eq $fullName }) }

function Get-AvailableRepos([switch]$Refresh) {
    if (-not $Refresh -and (Test-Path $RepoCachePath)) {
        try {
            $cached = ConvertFrom-Json ([IO.File]::ReadAllText($RepoCachePath))   # PS 5.1: the array arrives as one object
            return @($cached | ForEach-Object { $_ } | Where-Object { Test-RecipeRepoName $_.Name })
        } catch { }
    }
    $headers = @{ 'User-Agent' = $UserAgent; 'Accept' = 'application/vnd.github+json' }
    $all = @()
    for ($page = 1; $page -le 10; $page++) {
        # PS 5.1: @(Invoke-RestMethod ...) returns the whole JSON array as ONE element -> assign first, then unroll
        $resp = Invoke-RestMethod -Uri "https://api.github.com/orgs/autopkg/repos?per_page=100&page=$page" -Headers $headers -UseBasicParsing -TimeoutSec 30
        $r = @($resp | ForEach-Object { $_ })
        $all += $r
        if ($r.Count -lt 100) { break }
    }
    foreach ($full in ($DefaultRepos | Where-Object { $_ -notlike 'autopkg/*' })) {
        try { $all += Invoke-RestMethod -Uri "https://api.github.com/repos/$full" -Headers $headers -UseBasicParsing } catch { }
    }
    $list = @($all | Where-Object { -not $_.archived -and (Test-RecipeRepoName $_.full_name) } | ForEach-Object {
        [pscustomobject]@{
            Name        = $_.full_name
            Url         = $_.html_url
            Stars       = [int]$_.stargazers_count
            Description = [string]$_.description
            Updated     = if ($_.pushed_at) { ([datetime]$_.pushed_at).ToString('yyyy-MM-dd') } else { '' }
        }
    })
    New-Item -ItemType Directory -Force $DataDir | Out-Null
    [IO.File]::WriteAllText($RepoCachePath, (ConvertTo-Json @($list) -Depth 3), (New-Object Text.UTF8Encoding $false))
    $list
}

# ------------------------------------------------------------------ recipes

# Override folders (host paths); the first one is where "make-override" writes
function Get-OverrideDirs($s, $cfg) {
    if (-not $cfg) { $cfg = Read-AutoPkgConfig $s }
    $ovDirs = @()
    if ($cfg.PSObject.Properties['RECIPE_OVERRIDE_DIRS'] -and $cfg.RECIPE_OVERRIDE_DIRS) { $ovDirs = @($cfg.RECIPE_OVERRIDE_DIRS) }
    else { $ovDirs = @((Join-Path $env:APPDATA 'AutoPkg\RecipeOverrides')) }
    @($ovDirs | Where-Object { $_ } | ForEach-Object { ConvertTo-HostPath $s $_ })
}

function Test-SamePath([string]$a, [string]$b) {
    if (-not $a -or -not $b) { return $false }
    [IO.Path]::GetFullPath($a).TrimEnd('\') -eq [IO.Path]::GetFullPath($b).TrimEnd('\')
}

<#
    Copies the folder of the parent recipe (support files such as transforms, scripts, configs)
    into a subfolder of the override folder and moves the override there, so that %RECIPE_DIR%
    of the override points to the same files. AutoPkg finds overrides one folder deep.
    Existing files are only replaced when the source is newer (local changes stay).
    Recipe files of the source folder are not copied (they would show up as overrides).
#>
function Sync-OverrideFolder($s, [string]$overridePath, [string]$parentPath, [string[]]$overrideDirs, [string[]]$repoDirs) {
    $res = [pscustomobject]@{ OverridePath = $overridePath; TargetDir = ''; Added = 0; Updated = 0; Unchanged = 0; Moved = $false; Message = '' }
    if (-not $overrideDirs) { $overrideDirs = @(Get-OverrideDirs $s) }
    if ($null -eq $repoDirs) {
        $repoDirs = @(Get-InstalledRepos $s | ForEach-Object { $_.HostPath })
        $cfg = Read-AutoPkgConfig $s
        if ($cfg.PSObject.Properties['RECIPE_SEARCH_DIRS']) { $repoDirs += @($cfg.RECIPE_SEARCH_DIRS | Where-Object { $_ -and $_ -ne '.' } | ForEach-Object { ConvertTo-HostPath $s $_ }) }
    }
    if (-not (Test-Path -LiteralPath $overridePath)) { $res.Message = (T 'Override nicht gefunden: {0}') -f $overridePath; return $res }
    if (-not $parentPath -or -not (Test-Path -LiteralPath $parentPath)) { $res.Message = (T 'Eltern-Rezept nicht gefunden: {0}') -f $parentPath; return $res }

    $srcDir = Split-Path $parentPath
    foreach ($d in @($repoDirs) + @($overrideDirs)) {
        if (Test-SamePath $srcDir $d) { $res.Message = (T 'Rezept liegt direkt im Repo-Ordner – nichts zu kopieren.'); return $res }
    }
    $ovDir = Split-Path $overridePath
    $ovRoot = @($overrideDirs | Where-Object { (Test-SamePath $ovDir $_) -or $ovDir.StartsWith([IO.Path]::GetFullPath($_).TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase) }) | Select-Object -First 1
    if (-not $ovRoot) { $ovRoot = $ovDir }
    # Override directly in the override folder -> own subfolder named like the recipe folder
    $target = if (Test-SamePath $ovDir $ovRoot) { Join-Path $ovRoot (Split-Path $srcDir -Leaf) } else { $ovDir }
    $res.TargetDir = $target
    New-Item -ItemType Directory -Force $target | Out-Null

    $srcFull = [IO.Path]::GetFullPath($srcDir).TrimEnd('\')
    $stack = New-Object Collections.Stack
    $stack.Push($srcFull)
    while ($stack.Count) {
        $dir = $stack.Pop()
        foreach ($item in @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue)) {
            if ($item.Name.StartsWith('.')) { continue }   # .git, .github, ...
            if ($item.PSIsContainer) { $stack.Push($item.FullName); continue }
            if ([AutoPkgWinWizard.RecipeScanner]::IsRecipeFile($item.FullName)) { continue }
            $rel = $item.FullName.Substring($srcFull.Length + 1)
            $dst = Join-Path $target $rel
            $old = Get-Item -LiteralPath $dst -ErrorAction SilentlyContinue
            if ($old -and $old.LastWriteTimeUtc -ge $item.LastWriteTimeUtc) { $res.Unchanged++; continue }
            New-Item -ItemType Directory -Force (Split-Path $dst) | Out-Null
            Copy-Item -LiteralPath $item.FullName -Destination $dst -Force
            if ($old) { $res.Updated++ } else { $res.Added++ }
        }
    }

    if (-not (Test-SamePath $ovDir $target)) {
        $newPath = Join-Path $target (Split-Path $overridePath -Leaf)
        if (Test-Path -LiteralPath $newPath) {
            $res.Message = (T 'Im Zielordner gibt es schon {0} – Override bleibt, wo es ist.') -f $newPath
        } else {
            Move-Item -LiteralPath $overridePath -Destination $newPath
            $res.OverridePath = $newPath
            $res.Moved = $true
        }
    }
    $res
}

function Format-OverrideSyncResult($r, [string]$name) {
    $t = if ($r.TargetDir) { (T '{0}: {1} neu, {2} aktualisiert, {3} unverändert → {4}') -f $name, $r.Added, $r.Updated, $r.Unchanged, $r.TargetDir } else { "${name}:" }
    if ($r.Message) { $t += " – $($r.Message)" }
    $t
}

function Get-Recipes($s) {
    $dirs = New-Object Collections.Generic.List[string]
    $labels = New-Object Collections.Generic.List[string]
    $ovr = New-Object Collections.Generic.List[bool]
    $cfg = Read-AutoPkgConfig $s

    # Overrides first (AutoPkg looks there first)
    foreach ($d in (Get-OverrideDirs $s $cfg)) { $dirs.Add($d); $labels.Add('(Overrides)'); $ovr.Add($true) }

    foreach ($r in (Get-InstalledRepos $s)) {
        $label = if ($r.Url) { (Get-RepoKey $r.Url) } else { Split-Path $r.HostPath -Leaf }
        $dirs.Add($r.HostPath); $labels.Add($label); $ovr.Add($false)
    }
    if ($cfg.PSObject.Properties['RECIPE_SEARCH_DIRS'] -and $cfg.RECIPE_SEARCH_DIRS) {
        foreach ($d in @($cfg.RECIPE_SEARCH_DIRS)) {
            if (-not $d -or $d -eq '.') { continue }
            $h = ConvertTo-HostPath $s $d
            if ($dirs -contains $h) { continue }
            $dirs.Add($h); $labels.Add((Split-Path $h -Leaf)); $ovr.Add($false)
        }
    }
    [AutoPkgWinWizard.RecipeScanner]::Scan($dirs.ToArray(), $labels.ToArray(), $ovr.ToArray())
}

# "autopkg search" -> SearchResult[]
function ConvertFrom-SearchOutput([string[]]$lines) {
    $res = @()
    $inTable = $false
    $cols = $null
    foreach ($l in $lines) {
        if ($l -match '^Name\s+Repo\s+Path') { $cols = @(0, $l.IndexOf('Repo'), $l.IndexOf('Path')); continue }
        if ($l -match '^\s*-{3,}\s+-{3,}') { $inTable = $true; continue }
        if (-not $inTable) { continue }
        if (-not $l.Trim()) { $inTable = $false; continue }
        # Columns by their position in the header; very long names leave only one space in between
        if ($cols -and $l.Length -gt $cols[2] -and $l[$cols[1] - 1] -eq ' ' -and $l[$cols[2] - 1] -eq ' ') {
            $parts = @($l.Substring(0, $cols[1]).Trim(), $l.Substring($cols[1], $cols[2] - $cols[1]).Trim(), $l.Substring($cols[2]).Trim())
        } else {
            $parts = $l.Trim() -split '\s{2,}'
        }
        if ($parts.Count -ge 2) {
            $o = New-Object AutoPkgWinWizard.SearchResult
            $o.Name = $parts[0]; $o.Repo = $parts[1]; if ($parts.Count -ge 3) { $o.Path = $parts[2] }
            $res += $o
        }
    }
    $res
}

# ------------------------------------------------------------------ report

function Get-ReportSummary([string]$plistPath) {
    $sum = [pscustomobject]@{ Failures = @(); Sections = @(); NewItems = 0; ReportFound = $false }
    if (-not $plistPath -or -not (Test-Path $plistPath)) { return $sum }
    $sum.ReportFound = $true
    $r = [AutoPkgWinWizard.Plist]::ReadFile($plistPath)
    if ($r -isnot [Collections.IDictionary]) { return $sum }

    if ($r.ContainsKey('failures')) {
        $sum.Failures = @($r['failures'] | ForEach-Object {
            $msg = if ($_.ContainsKey('message')) { [string]$_['message'] } else { '' }
            [pscustomobject]@{ Recipe = [string]$_['recipe']; Message = $msg.Trim() }
        })
    }
    if ($r.ContainsKey('summary_results')) {
        foreach ($key in @($r['summary_results'].Keys | Sort-Object)) {
            $sec = $r['summary_results'][$key]
            if ($sec -isnot [Collections.IDictionary]) { continue }
            $rows = @(); if ($sec.ContainsKey('data_rows')) { $rows = @($sec['data_rows']) }
            if (-not $rows) { continue }
            $header = @(); if ($sec.ContainsKey('header')) { $header = @($sec['header'] | ForEach-Object { [string]$_ }) }
            if (-not $header) { $header = @($rows[0].Keys) }
            $title = if ($sec.ContainsKey('summary_text') -and $sec['summary_text']) { [string]$sec['summary_text'] } else { $key }
            $table = @($rows | ForEach-Object {
                $row = $_
                ,@($header | ForEach-Object { if ($row.ContainsKey($_)) { Format-PlistValue $row[$_] } else { '' } })
            })
            $sum.Sections += [pscustomobject]@{ Key = $key; Title = $title.Trim(); Header = $header; Rows = $table }
            $sum.NewItems += $rows.Count
        }
    }
    $sum
}

function Format-PlistValue($v) {
    if ($null -eq $v) { return '' }
    if ($v -is [Collections.IList] -and $v -isnot [string]) { return (@($v | ForEach-Object { Format-PlistValue $_ }) -join ', ') }
    if ($v -is [Collections.IDictionary]) { return (@($v.Keys | ForEach-Object { "$_=$(Format-PlistValue $v[$_])" }) -join '; ') }
    [string]$v
}

function Format-SummaryText($sum) {
    $sb = New-Object Text.StringBuilder
    foreach ($sec in $sum.Sections) {
        [void]$sb.AppendLine($sec.Title)
        foreach ($row in $sec.Rows) {
            $parts = for ($i = 0; $i -lt $sec.Header.Count; $i++) { if ($row[$i]) { "$($sec.Header[$i]): $($row[$i])" } }
            [void]$sb.AppendLine("  - " + ($parts -join ' | '))
        }
        [void]$sb.AppendLine()
    }
    if ($sum.Failures) {
        [void]$sb.AppendLine((T 'Fehler ({0}):') -f $sum.Failures.Count)
        foreach ($f in $sum.Failures) { [void]$sb.AppendLine("  - $($f.Recipe): $($f.Message)") }
    }
    $sb.ToString().TrimEnd()
}

# ------------------------------------------------------------------ notifications

function Get-NotificationSubject($sum) {
    $parts = @()
    if ($sum.NewItems) { $parts += (T '{0} neue(s) Ergebnis(se)') -f $sum.NewItems }
    if ($sum.Failures.Count) { $parts += (T '{0} Fehler') -f $sum.Failures.Count }
    if (-not $parts) { $parts += T 'keine Neuigkeiten' }
    "AutoPkg Win Wizard ($env:COMPUTERNAME): " + ($parts -join ', ')
}

function ConvertTo-HtmlText([string]$t) { [Net.WebUtility]::HtmlEncode($t) }

function Format-SummaryHtml($sum) {
    $sb = New-Object Text.StringBuilder
    [void]$sb.Append('<html><body style="font-family:Segoe UI,Arial,sans-serif;font-size:14px">')
    [void]$sb.Append("<h2 style=""margin:0 0 8px"">$(ConvertTo-HtmlText (Get-NotificationSubject $sum))</h2>")
    foreach ($sec in $sum.Sections) {
        [void]$sb.Append("<h3>$(ConvertTo-HtmlText $sec.Title)</h3><table cellpadding=""4"" cellspacing=""0"" border=""1"" style=""border-collapse:collapse;border-color:#ccc""><tr>")
        foreach ($h in $sec.Header) { [void]$sb.Append("<th style=""background:#f0f0f0;text-align:left"">$(ConvertTo-HtmlText $h)</th>") }
        [void]$sb.Append('</tr>')
        foreach ($row in $sec.Rows) {
            [void]$sb.Append('<tr>')
            foreach ($c in $row) { [void]$sb.Append("<td>$(ConvertTo-HtmlText $c)</td>") }
            [void]$sb.Append('</tr>')
        }
        [void]$sb.Append('</table>')
    }
    if ($sum.Failures) {
        [void]$sb.Append("<h3 style=""color:#b00020"">$(T 'Fehler')</h3><ul>")
        foreach ($f in $sum.Failures) { [void]$sb.Append("<li><b>$(ConvertTo-HtmlText $f.Recipe)</b>: <pre style=""white-space:pre-wrap;margin:2px 0"">$(ConvertTo-HtmlText $f.Message)</pre></li>") }
        [void]$sb.Append('</ul>')
    }
    $footer = (T 'Gesendet von {0} auf {1}, {2}') -f $AppTitle, $env:COMPUTERNAME, (Get-Date -Format 'yyyy-MM-dd HH:mm')
    [void]$sb.Append("<p style=""color:#888;font-size:12px"">$(ConvertTo-HtmlText $footer)</p></body></html>")
    $sb.ToString()
}

function Send-MailNotification($s, $sum) {
    if (-not $s.MailServer -or -not $s.MailFrom -or -not $s.MailTo) { throw (T 'E-Mail: Server, Absender und Empfänger müssen ausgefüllt sein.') }
    $msg = New-Object Net.Mail.MailMessage
    $msg.From = $s.MailFrom
    foreach ($to in ($s.MailTo -split '[;,]')) { if ($to.Trim()) { $msg.To.Add($to.Trim()) } }
    $msg.Subject = Get-NotificationSubject $sum
    $msg.Body = Format-SummaryHtml $sum
    $msg.IsBodyHtml = $true
    $msg.BodyEncoding = [Text.Encoding]::UTF8
    $msg.SubjectEncoding = [Text.Encoding]::UTF8
    $client = New-Object Net.Mail.SmtpClient($s.MailServer, [int]$s.MailPort)
    $client.EnableSsl = [bool]$s.MailSsl
    if ($s.MailUser) { $client.Credentials = New-Object Net.NetworkCredential($s.MailUser, (Unprotect-Secret $s.MailPassword)) }
    else { $client.UseDefaultCredentials = $true }
    try { $client.Send($msg) } finally { $msg.Dispose(); $client.Dispose() }
}

function Invoke-JsonPost([string]$url, $body) {
    $json = $body | ConvertTo-Json -Depth 20 -Compress
    Invoke-RestMethod -Uri $url -Method Post -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($json)) -UseBasicParsing | Out-Null
}

function Send-TeamsNotification($s, $sum) {
    $url = Unprotect-Secret $s.TeamsUrl
    if (-not $url) { throw (T 'Teams: Webhook-URL fehlt.') }
    $items = @(@{ type = 'TextBlock'; text = (Get-NotificationSubject $sum); weight = 'Bolder'; size = 'Medium'; wrap = $true })
    foreach ($sec in $sum.Sections) {
        $items += @{ type = 'TextBlock'; text = $sec.Title; weight = 'Bolder'; wrap = $true; spacing = 'Medium' }
        foreach ($row in $sec.Rows) {
            $facts = @(for ($i = 0; $i -lt $sec.Header.Count; $i++) { if ($row[$i]) { @{ title = $sec.Header[$i]; value = $row[$i] } } })
            $items += @{ type = 'FactSet'; facts = $facts; separator = $true }
        }
    }
    if ($sum.Failures) {
        $items += @{ type = 'TextBlock'; text = ((T 'Fehler ({0}):') -f $sum.Failures.Count); weight = 'Bolder'; color = 'Attention'; spacing = 'Medium' }
        foreach ($f in $sum.Failures) { $items += @{ type = 'TextBlock'; text = "**$($f.Recipe)**: $($f.Message)"; wrap = $true } }
    }
    $card = @{
        type = 'message'
        attachments = @(@{
            contentType = 'application/vnd.microsoft.card.adaptive'
            content = @{ '$schema' = 'http://adaptivecards.io/schemas/adaptive-card.json'; type = 'AdaptiveCard'; version = '1.4'; body = $items; msteams = @{ width = 'Full' } }
        })
    }
    Invoke-JsonPost $url $card
}

function Send-SlackNotification($s, $sum) {
    $url = Unprotect-Secret $s.SlackUrl
    if (-not $url) { throw (T 'Slack: Webhook-URL fehlt.') }
    Invoke-JsonPost $url @{ text = "*$(Get-NotificationSubject $sum)*`n" + (Format-SummaryText $sum) }
}

# Returns a list of messages (success/error per channel)
function Send-Notifications($s, $sum, [switch]$Force) {
    $msgs = @()
    $relevant = ($s.NotifyOnNew -and $sum.NewItems -gt 0) -or ($s.NotifyOnFailure -and $sum.Failures.Count -gt 0)
    if (-not $Force -and -not $relevant) { return @(T 'Keine Benachrichtigung (nichts Neues / keine Fehler).') }
    $channels = @(
        @{ On = $s.MailEnabled;  Name = (T 'E-Mail'); Send = { Send-MailNotification $s $sum } },
        @{ On = $s.TeamsEnabled; Name = 'Teams';  Send = { Send-TeamsNotification $s $sum } },
        @{ On = $s.SlackEnabled; Name = 'Slack';  Send = { Send-SlackNotification $s $sum } }
    )
    foreach ($c in $channels) {
        if (-not $c.On) { continue }
        try { & $c.Send; $msgs += (T '{0}: gesendet.') -f $c.Name }
        catch { $msgs += (T '{0}: FEHLER - {1}') -f $c.Name, $_.Exception.Message }
    }
    if (-not $msgs) { $msgs += T 'Kein Benachrichtigungskanal aktiviert.' }
    $msgs
}

function New-TestSummary {
    [pscustomobject]@{
        ReportFound = $true
        NewItems = 1
        Sections = @([pscustomobject]@{ Key = 'url_downloader_summary_result'; Title = 'The following new items were downloaded:'; Header = @('download_path'); Rows = @(,@('C:\AutoPkg\Cache\local.download.Test\downloads\Test-1.0.msi')) })
        Failures = @([pscustomobject]@{ Recipe = 'Beispiel.download'; Message = (T 'Dies ist eine Testbenachrichtigung.') })
    }
}

# ------------------------------------------------------------------ run (headless)

function Open-RunLock {
    New-Item -ItemType Directory -Force $DataDir | Out-Null
    try {
        New-Object IO.FileStream((Join-Path $DataDir 'run.lock'), [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    } catch { $null }
}

function Get-ReportPath { Join-Path $DataDir 'report.plist' }

function Invoke-WizardRun([string[]]$Recipes, [string]$Job, [switch]$NoRepoUpdate, [switch]$NoNotify) {
    $s = Read-Settings
    Initialize-Language $s
    $lock = Open-RunLock
    if (-not $lock) { [AutoPkgWinWizard.RunLog]::Line((T 'Es läuft bereits ein Lauf (run.lock). Abbruch.')); return 3 }
    $logFile = Join-Path $LogDir ("run-{0:yyyyMMdd-HHmmss}.log" -f (Get-Date))
    [AutoPkgWinWizard.RunLog]::Open($logFile)
    $exit = 0
    try {
        [AutoPkgWinWizard.RunLog]::Line(((T '=== {0} - Lauf gestartet {1} ===') -f $AppTitle, (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')))
        if ($Job -and -not $Recipes) {
            if (-not (Test-JobList $Job)) {
                [AutoPkgWinWizard.RunLog]::Line(((T 'Job-Liste »{0}« gibt es nicht ({1}).') -f $Job, (Get-JobPath $Job)))
                $exit = 1
                return 1
            }
            [AutoPkgWinWizard.RunLog]::Line(((T 'Job-Liste: {0}') -f $Job))
        }
        $items = if ($Recipes) { $Recipes } else { Get-RecipeList $Job }
        if (-not $items) {
            [AutoPkgWinWizard.RunLog]::Line($(if ($Job) { (T 'Die Job-Liste »{0}« ist leer.') -f $Job } else { T 'Die Run-Liste ist leer - im Tab "Rezepte" Rezepte anhaken.' }))
            return 0
        }

        if ($s.RepoUpdateBeforeRun -and -not $NoRepoUpdate) {
            [AutoPkgWinWizard.RunLog]::Line((T '--- Repos aktualisieren ---'))
            $rc = Invoke-AutoPkgSync $s @('repo-update', 'all')
            if ($rc -ne 0) { [AutoPkgWinWizard.RunLog]::Line(((T 'repo-update beendet mit Code {0} (Lauf wird fortgesetzt).') -f $rc)) }
        }

        $report = Get-ReportPath
        $runArgs = @('run')
        if ([int]$s.Verbosity -gt 0) { $runArgs += '-' + ('v' * [Math]::Min(4, [int]$s.Verbosity)) }
        $runArgs += $items
        Remove-Item $report -Force -ErrorAction SilentlyContinue
        $runArgs += @('--report-plist', $report)
        $runArgs += [AutoPkgWinWizard.CommandLine]::Split($s.ExtraRunArgs)

        [AutoPkgWinWizard.RunLog]::Line(((T '--- {0} Rezept(e) ausführen ---') -f $items.Count))
        $exit = Invoke-AutoPkgSync $s $runArgs
        [AutoPkgWinWizard.RunLog]::Line(((T 'autopkg run beendet mit Code {0}') -f $exit))

        $sum = Get-ReportSummary $report
        if ($sum.ReportFound) {
            $text = Format-SummaryText $sum
            [AutoPkgWinWizard.RunLog]::Line((T '--- Ergebnis ---'))
            if ($text) { foreach ($l in ($text -split "`r?`n")) { [AutoPkgWinWizard.RunLog]::Line($l) } } else { [AutoPkgWinWizard.RunLog]::Line((T 'Nichts Neues.')) }
        } else {
            [AutoPkgWinWizard.RunLog]::Line(((T 'Kein Report gefunden ({0}).') -f $report))
            if ($exit -ne 0) { $sum.Failures = @([pscustomobject]@{ Recipe = '(autopkg)'; Message = ((T 'autopkg run beendet mit Code {0}, kein Report erzeugt. Siehe {1}') -f $exit, $logFile) }) }
        }

        $last = [ordered]@{
            Time = (Get-Date).ToString('s'); ExitCode = $exit; Job = $Job; Recipes = $items.Count; NewItems = $sum.NewItems
            Failures = $sum.Failures.Count; Summary = (Format-SummaryText $sum); Log = $logFile
        }
        [IO.File]::WriteAllText($LastRunPath, ($last | ConvertTo-Json), (New-Object Text.UTF8Encoding $false))

        if (-not $NoNotify) {
            foreach ($m in (Send-Notifications $s $sum)) { [AutoPkgWinWizard.RunLog]::Line($m) }
        }
    } catch {
        [AutoPkgWinWizard.RunLog]::Line(((T 'FEHLER: {0}') -f $_.Exception.Message))
        $exit = 1
    } finally {
        [AutoPkgWinWizard.RunLog]::Line(((T '=== Lauf beendet {0} ===') -f (Get-Date -Format 'HH:mm:ss')))
        [AutoPkgWinWizard.RunLog]::Close()
        $lock.Dispose()
        Remove-OldLogs $s
    }
    $exit
}

function Remove-OldLogs($s) {
    $days = [int]$s.LogRetentionDays
    if ($days -le 0 -or -not (Test-Path $LogDir)) { return }
    Get-ChildItem $LogDir -Filter '*.log' | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-$days) } | Remove-Item -Force -ErrorAction SilentlyContinue
}

# ------------------------------------------------------------------ schedule

function Get-ScheduleInfo {
    $t = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if (-not $t) { return $null }
    $i = $t | Get-ScheduledTaskInfo -ErrorAction SilentlyContinue
    $job = ''
    foreach ($a in @($t.Actions)) { if ("$($a.Arguments)" -match '-Job "([^"]+)"') { $job = $Matches[1] } }
    [pscustomobject]@{ State = [string]$t.State; LastRun = $i.LastRunTime; LastResult = $i.LastTaskResult; NextRun = $i.NextRunTime; Job = $job }
}

function Get-WizardTaskArguments($s, [string]$scriptPath) {
    $arg = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$scriptPath`" -Run"
    if ($s.ScheduleJob) {
        [void](Get-JobPath $s.ScheduleJob)   # validates the name (no quotes etc.)
        $arg += " -Job `"$($s.ScheduleJob)`""
    }
    $arg
}

function Register-WizardTask($s, [string]$scriptPath) {
    $time = [datetime]::ParseExact($s.ScheduleTime, 'HH:mm', [Globalization.CultureInfo]::InvariantCulture)
    switch ($s.ScheduleMode) {
        'Weekly' { $trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek $s.ScheduleDay -At $time }
        'Hours'  {
            $h = [Math]::Max(1, [int]$s.ScheduleHours)
            $trigger = New-ScheduledTaskTrigger -Once -At $time -RepetitionInterval (New-TimeSpan -Hours $h)
        }
        default  { $trigger = New-ScheduledTaskTrigger -Daily -At $time }
    }
    $arg = Get-WizardTaskArguments $s $scriptPath
    $list = if ($s.ScheduleJob) { (T 'Job-Liste »{0}«') -f $s.ScheduleJob } else { T 'Run-Liste' }
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arg -WorkingDirectory (Split-Path $scriptPath)
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Hours 8) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    $principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings -Principal $principal `
        -Description ((T 'AutoPkg Win Wizard: führt die {0} aus ({1})') -f $list, $scriptPath) -Force | Out-Null
}

function Unregister-WizardTask {
    if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
    }
}

# The task from before the rename points to AutoPkgr.ps1, which no longer exists:
# register it again under the new name (with the saved schedule) and remove the old one.
function Update-OldTask($s, [string]$scriptPath) {
    if (-not (Get-ScheduledTask -TaskName $OldTaskName -ErrorAction SilentlyContinue)) { return $false }
    Register-WizardTask $s $scriptPath
    Unregister-ScheduledTask -TaskName $OldTaskName -Confirm:$false
    $true
}

# ------------------------------------------------------------------ AutoPkg Recipe Editor

# Path of AutoPkgRecipeEditor.ps1: from the settings, otherwise next to this app
function Find-RecipeEditor($s) {
    $parent = Split-Path $AppRoot -Parent
    $candidates = @(
        $s.RecipeEditorPath,
        (Join-Path $parent 'AutoPkgRecipeEditor\AutoPkgRecipeEditor.ps1'),
        (Join-Path $parent 'AutoPkgProcessorInserter\AutoPkgRecipeEditor.ps1')
    )
    foreach ($c in $candidates) {
        if (-not $c) { continue }
        $c = [Environment]::ExpandEnvironmentVariables($c)
        if (Test-Path $c -PathType Container) { $c = Join-Path $c 'AutoPkgRecipeEditor.ps1' }
        # Start.cmd -> the script next to it (avoids cmd.exe quoting problems with the recipe path)
        if ($c -like '*.cmd') { $ps1 = Join-Path (Split-Path $c) 'AutoPkgRecipeEditor.ps1'; if (Test-Path $ps1) { $c = $ps1 } }
        if (Test-Path $c -PathType Leaf) { return $c }
    }
    $null
}

# Returns @{ File; Args } to open a recipe (or an empty editor) in the Recipe Editor
function Get-RecipeEditorCommand([string]$editorPath, [string]$recipePath) {
    if ($editorPath -like '*.ps1') {
        $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', $editorPath)
        if ($recipePath) { $a += @('-RecipePath', $recipePath) }
        return @{ File = 'powershell.exe'; Args = [string[]]$a }
    }
    @{ File = $editorPath; Args = [string[]]@($(if ($recipePath) { $recipePath })) }
}

function Start-RecipeEditor([string]$editorPath, [string]$recipePath) {
    $cmd = Get-RecipeEditorCommand $editorPath $recipePath
    $argLine = [AutoPkgWinWizard.CommandLine]::Join($cmd.Args)
    if ($argLine) { Start-Process -FilePath $cmd.File -ArgumentList $argLine -WindowStyle Hidden }
    else { Start-Process -FilePath $cmd.File }
}

# ------------------------------------------------------------------ setup

$PreReqScriptUrl  = 'https://raw.githubusercontent.com/NickETH/autopkg-win-scripts/main/AutoPkg-PreReq-Installer.ps1'
$PreReqScriptPage = 'https://github.com/NickETH/autopkg-win-scripts/blob/main/AutoPkg-PreReq-Installer.ps1'
$SetupWorkDir     = Join-Path $DataDir 'setup'
$BmsScriptPath    = Join-Path $AppRoot 'setup\Initialize-AutoPkgBMS.ps1'
$ShareCredScriptPath = Join-Path $AppRoot 'setup\Set-ShareCredential.ps1'
$ReqScriptPath    = Join-Path $AppRoot 'setup\Install-ProcessorRequirements.ps1'
$ToolsDir         = 'C:\Tools'

# Python packages of the processors in autopkg/NickETH-recipes
$ReqFileName      = 'requirements-processors.txt'
$ReqFileUrl       = 'https://raw.githubusercontent.com/autopkg/NickETH-recipes/master/requirements-processors.txt'
$ReqFilePage      = 'https://github.com/autopkg/NickETH-recipes/blob/master/requirements-processors.txt'
$ReqRepoKey       = 'autopkg/nicketh-recipes'

# Keys in config.json written by Initialize-AutoPkgBMS.ps1 -> parameter name of the script
$BmsKeys = [ordered]@{
    BMS_SERVER1         = 'Server'
    BMS_SERVER_PORT     = 'Port'
    BMS_USERNAME1       = 'Username'
    BMS_IMPORT_OU_GUID  = 'ImportOuGuid'
    BMS_IMPORT_PATH_TST = 'ImportPathTst'
    BMS_OS4X64          = 'OsX64'
    BMS_OS4X86          = 'OsX86'
    BMS_OS4SRV          = 'OsSrv'
}

function New-SetupItem([string]$name, [bool]$ok, [string]$detail, [switch]$Optional) {
    $i = New-Object AutoPkgWinWizard.SetupItem
    $i.Name = $name; $i.Ok = $ok; $i.Detail = $detail; $i.Optional = [bool]$Optional
    $i
}

function Find-FirstPath([string[]]$patterns) {
    foreach ($p in $patterns) {
        if (-not $p) { continue }
        $f = Get-Item -Path $p -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($f) { return $f.FullName }
    }
    $null
}

# What the PreReq installer sets up - present or not
function Get-SetupStatus($s) {
    $missing = T 'fehlt'
    $pf86 = ${env:ProgramFiles(x86)}
    $items = New-Object Collections.Generic.List[object]

    $py = Get-Command $s.PythonExe -ErrorAction SilentlyContinue
    $items.Add((New-SetupItem 'Python 3' ([bool]$py) $(if ($py) { $py.Source } else { "$missing ($($s.PythonExe))" })))

    $pyIni = Join-Path $env:LOCALAPPDATA 'py.ini'
    $iniOk = (Test-Path $pyIni) -and ([IO.File]::ReadAllText($pyIni) -match '/usr/local/autopkg/python')
    $items.Add((New-SetupItem 'py.ini' $iniOk $(if ($iniOk) { $pyIni } else { "$missing ($pyIni)" })))

    $git = Get-Command git.exe -ErrorAction SilentlyContinue
    $gitPath = if ($git) { $git.Source } else { Find-FirstPath @("$env:ProgramFiles\Git\cmd\git.exe") }
    $items.Add((New-SetupItem 'Git' ([bool]$gitPath) $(if ($gitPath) { $gitPath } else { $missing })))

    $p = Find-FirstPath @("$env:ProgramFiles\7-Zip\7z.exe")
    $items.Add((New-SetupItem '7-Zip' ([bool]$p) $(if ($p) { $p } else { $missing })))

    $p = Find-FirstPath @($(if ($env:WIX) { Join-Path $env:WIX 'bin\candle.exe' }), "$pf86\WiX Toolset v3*\bin\candle.exe")
    $items.Add((New-SetupItem 'WiX Toolset 3' ([bool]$p) $(if ($p) { $p } else { $missing })))

    $p = Find-FirstPath @("$pf86\Microsoft Visual Studio\*\BuildTools\MSBuild\Current\Bin\MSBuild.exe")
    $items.Add((New-SetupItem 'VS Build Tools (MSBuild)' ([bool]$p) $(if ($p) { $p } else { $missing })))

    $p = Find-FirstPath @("$pf86\Windows Kits\10\bin\*\x86\WiMakCab.vbs")
    $items.Add((New-SetupItem 'Windows SDK (MSI Tools)' ([bool]$p) $(if ($p) { Split-Path $p } else { $missing })))

    $msiTools = Join-Path $ToolsDir 'MSITools'
    $n = @(Get-ChildItem $msiTools -Include 'Msi*.exe', 'Wi*.vbs' -Recurse -ErrorAction SilentlyContinue).Count
    $items.Add((New-SetupItem 'MSITools' ($n -gt 0) $(if ($n) { (T '{0} ({1} Dateien)') -f $msiTools, $n } else { "$missing ($msiTools)" })))
    foreach ($f in 'MultiMakeCab.vbs', 'ResourceHacker.exe') {
        $p = Join-Path $msiTools $f
        $items.Add((New-SetupItem $f (Test-Path $p) $(if (Test-Path $p) { $p } else { $missing })))
    }

    $p = Find-FirstPath @("$ToolsDir\nant*\bin\NAnt.exe")
    $items.Add((New-SetupItem 'NAnt' ([bool]$p) $(if ($p) { $p } else { $missing })))

    $net35 = $false
    try { $net35 = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v3.5' -ErrorAction Stop).Install -eq 1 } catch { }
    $items.Add((New-SetupItem '.NET Framework 3.5' $net35 $(if ($net35) { T 'aktiviert' } else { T 'nicht aktiviert' })))

    $ap = $s.AutoPkgScript -and (Test-Path $s.AutoPkgScript)
    $items.Add((New-SetupItem 'AutoPkg' ([bool]$ap) $(if ($ap) { $s.AutoPkgScript } elseif ($s.AutoPkgScript) { "$missing ($($s.AutoPkgScript))" } else { $missing })))

    # Python packages of the NickETH processors (optional: only needed for those recipes)
    $req = Find-ProcessorRequirements $s
    $reqName = T 'Python-Pakete (NickETH-Processors)'
    if (-not $req) {
        $items.Add((New-SetupItem $reqName $false ((T '{0} nicht gefunden (optional)') -f $ReqFileName) -Optional))
    } else {
        $need = @(Get-RequirementNames $req)
        $have = Get-PythonPackages $s
        if ($null -eq $have) {
            $items.Add((New-SetupItem $reqName $false (T 'konnte nicht geprüft werden (optional)') -Optional))
        } else {
            $miss = @($need | Where-Object { -not $have.Contains($_) })
            $detail = if ($miss) { (T 'fehlt: {0}') -f ($miss -join ', ') } else { (T '{0} Pakete installiert') -f $need.Count }
            $items.Add((New-SetupItem $reqName (-not $miss) $detail -Optional))
        }
    }
    $pw = Find-PlaywrightChromium
    $items.Add((New-SetupItem 'Playwright Chromium' ([bool]$pw) $(if ($pw) { $pw } else { T 'nicht installiert (optional)' }) -Optional))

    $m = Get-Module -ListAvailable -Name bConnect -ErrorAction SilentlyContinue | Sort-Object Version -Descending | Select-Object -First 1
    $items.Add((New-SetupItem (T 'bConnect-Modul (nur für BMS)') ([bool]$m) $(if ($m) { "$($m.Version) – $($m.ModuleBase)" } else { T 'nicht installiert (optional)' }) -Optional))

    $al = Get-AutologonStatus
    $items.Add((New-SetupItem (T 'Autologon (Sysinternals)') $al.Enabled $(if ($al.Enabled) { (T 'aktiv für {0}') -f $al.User } else { T 'nicht aktiv (optional)' }) -Optional))

    $bmsPath = (Get-BmsSettings $s)['BMS_IMPORT_PATH_TST']
    $server = Get-UncServer $bmsPath
    if ($server) {
        $u = Get-ShareCredential $server
        $items.Add((New-SetupItem ((T 'Anmeldeinformation \\{0}') -f $server) ($null -ne $u) $(if ($null -ne $u) { (T 'Benutzer {0}') -f $u } else { T 'nicht hinterlegt (optional)' }) -Optional))
    }

    $items.ToArray()
}

# ---- Python packages for the processors (requirements-processors.txt)

# Local copy: checkout of the NickETH-recipes repo, otherwise the last download
function Find-ProcessorRequirements($s) {
    foreach ($r in @(try { Get-InstalledRepos $s } catch { })) {
        if ((Get-RepoKey $r.Url) -eq $ReqRepoKey -or (Split-Path $r.HostPath -Leaf) -like '*NickETH-recipes') {
            $p = Join-Path $r.HostPath $ReqFileName
            if (Test-Path -LiteralPath $p) { return $p }
        }
    }
    $p = Join-Path $SetupWorkDir "python\$ReqFileName"
    if (Test-Path -LiteralPath $p) { return $p }
    $null
}

function ConvertTo-PackageKey([string]$name) { ($name.Trim().ToLowerInvariant() -replace '[-_.]+', '-') }

# Package names from a requirements file (without versions, options and comments)
function Get-RequirementNames([string]$path) {
    foreach ($l in [IO.File]::ReadAllLines($path)) {
        $l = ($l -replace '(^|\s)#.*$', '').Trim()
        if (-not $l -or $l.StartsWith('-')) { continue }
        if ($l -match '^([A-Za-z0-9][A-Za-z0-9._-]*)') { ConvertTo-PackageKey $Matches[1] }
    }
}

# Installed distributions of the configured Python (HashSet of package keys), $null if that fails
function Get-PythonPackages($s) {
    $code = "import importlib.metadata as m;[print(d.metadata['Name']) for d in m.distributions() if d.metadata['Name']]"
    $r = Invoke-Capture $s.PythonExe @('-c', $code) 30000
    if ($r.ExitCode -ne 0) { return $null }
    $set = New-Object 'Collections.Generic.HashSet[string]'
    foreach ($l in @($r.Lines)) {
        $l = "$l".Trim()
        if (-not $l) { continue }
        if ($l -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$') { return $null }   # not the expected output
        [void]$set.Add((ConvertTo-PackageKey $l))
    }
    , $set
}

function Find-PlaywrightChromium {
    $root = if ($env:PLAYWRIGHT_BROWSERS_PATH -and $env:PLAYWRIGHT_BROWSERS_PATH -ne '0') { $env:PLAYWRIGHT_BROWSERS_PATH } else { Join-Path $env:LOCALAPPDATA 'ms-playwright' }
    $d = Get-ChildItem -LiteralPath $root -Directory -Filter 'chromium-*' -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1
    if ($d) { $d.FullName } else { $null }
}

# The two commands from the NickETH-recipes README (shown in the Setup tab)
function Get-ProcessorRequirementCommands($s, [string]$reqFile) {
    if (-not $reqFile) { $reqFile = $ReqFileName }
    @(
        [AutoPkgWinWizard.CommandLine]::Join([string[]]@($s.PythonExe, '-m', 'pip', 'install', '--prefer-binary', '-r', $reqFile)),
        [AutoPkgWinWizard.CommandLine]::Join([string[]]@($s.PythonExe, '-m', 'playwright', 'install', '--no-shell', 'chromium'))
    )
}

function Get-ProcessorRequirementParams($s, [string]$reqFile, [switch]$SkipPip, [switch]$SkipPlaywright) {
    $p = [ordered]@{
        PythonExe       = $s.PythonExe
        RequirementsUrl = $ReqFileUrl
        DownloadDir     = (Join-Path $SetupWorkDir 'python')
        Lang            = $(if ($global:WizardLang -eq 'en') { 'en' } else { 'de' })
    }
    if ($reqFile) { $p.RequirementsFile = $reqFile }
    if ($SkipPip) { $p.SkipPip = $true }
    if ($SkipPlaywright) { $p.SkipPlaywright = $true }
    $p
}

# ---- Windows credential for the share in BMS_IMPORT_PATH_TST

function Get-UncServer([string]$path) {
    if ("$path".Trim() -match '^\\\\([^\\/]+)(\\|$)') { return $Matches[1] }
    ''
}

# User name of the stored credential for the server, $null if there is none
function Get-ShareCredential([string]$server) {
    if (-not $server) { return $null }
    [AutoPkgWinWizard.CredentialStore]::GetUserName($server)
}

function Remove-ShareCredential([string]$server) { [AutoPkgWinWizard.CredentialStore]::Delete($server) }

function Get-ShareCredentialParams([string]$uncPath, [string]$userName) {
    $server = Get-UncServer $uncPath
    if (-not $server) { throw ((T 'Kein UNC-Pfad (\\server\freigabe\…): {0}') -f $uncPath) }
    if (-not "$userName".Trim()) { throw (T 'Bitte einen Benutzer für den Share-Zugriff angeben.') }
    [ordered]@{
        Server   = $server
        UserName = $userName.Trim()
        TestPath = $uncPath.Trim()
        Lang     = $(if ($global:WizardLang -eq 'en') { 'en' } else { 'de' })
    }
}

# ---- GitLab repository with an API token

# https://gitlab.example.com/group/sub/repo(.git)(/-/tree/...) -> host, project path, clone URL
function ConvertTo-GitLabRepo([string]$url) {
    $u = "$url".Trim()
    if ($u -notmatch '^https://([^/\s@]+)/(.+)$') { throw ((T 'Bitte die HTTPS-Adresse des GitLab-Projekts angeben, z. B. https://gitlab.example.com/gruppe/autopkg-recipes: {0}') -f $url) }
    $gitHost = $Matches[1]
    $path = ($Matches[2] -replace '/-/.*$', '' -replace '/+$', '' -replace '\.git$', '')
    if ($path -notmatch '^[^/]+(/[^/]+)+$') { throw ((T 'Im Pfad fehlt Gruppe/Projekt: {0}') -f $url) }
    [pscustomobject]@{
        Host     = $gitHost
        Path     = $path
        CloneUrl = "https://$gitHost/$path.git"
        WebUrl   = "https://$gitHost/$path"
        ApiUrl   = "https://$gitHost/api/v4/projects/$([uri]::EscapeDataString($path))"
    }
}

function Find-GitExe {
    $g = Get-Command git.exe -ErrorAction SilentlyContinue
    if ($g) { return $g.Source }
    Find-FirstPath @("$env:ProgramFiles\Git\cmd\git.exe")
}

# Checks the token against the GitLab API (needs scope read_api; read_repository alone is enough for cloning)
function Test-GitLabToken($repo, [string]$token) {
    try {
        $p = Invoke-RestMethod -Uri $repo.ApiUrl -Headers @{ 'PRIVATE-TOKEN' = $token } -UseBasicParsing -TimeoutSec 30 -UserAgent $UserAgent
        [pscustomobject]@{ Ok = $true; Message = ((T 'Token gültig: {0} (Standard-Branch {1})') -f $p.name_with_namespace, $p.default_branch) }
    } catch {
        $err = $_.Exception
        $code = 0
        try { $code = [int]$err.Response.StatusCode } catch { }
        $text = $err.Message
        if ($err.InnerException -and $err.InnerException.Message) { $text = $err.InnerException.Message }
        $msg = switch ($code) {
            401 { T 'Token ungültig oder abgelaufen (401).' }
            403 { T 'Kein API-Zugriff (403) – hat das Token den Scope read_api? Für das Klonen genügt read_repository, dann diese Prüfung überspringen.' }
            404 { T 'Projekt nicht gefunden oder kein Zugriff (404) – Pfad und Rolle des Tokens (mind. Reporter) prüfen.' }
            default { (T 'GitLab nicht erreichbar: {0}') -f $text }
        }
        [pscustomobject]@{ Ok = $false; Message = $msg }
    }
}

function Get-GitCredentialHelper {
    $git = Find-GitExe
    if (-not $git) { return $null }
    $r = Invoke-Capture $git @('config', '--get-all', 'credential.helper') 15000
    @($r.Lines | ForEach-Object { "$_".Trim() } | Where-Object { $_ }) -join ', '
}

# git credential approve|reject - the token goes through stdin, never onto a command line
function Invoke-GitCredential([ValidateSet('approve', 'reject')][string]$verb, $repo, [string]$user, [string]$token, [switch]$PerRepo) {
    $git = Find-GitExe
    if (-not $git) { throw (T 'Git nicht gefunden.') }
    $psi = New-Object Diagnostics.ProcessStartInfo $git, "credential $verb"
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.EnvironmentVariables['GIT_TERMINAL_PROMPT'] = '0'
    $psi.EnvironmentVariables['GCM_INTERACTIVE'] = 'never'
    $p = [Diagnostics.Process]::Start($psi)
    $lines = @('protocol=https', "host=$($repo.Host)")
    if ($PerRepo) { $lines += "path=$($repo.Path).git" }
    if ($user) { $lines += "username=$user" }
    if ($token) { $lines += "password=$token" }
    $p.StandardInput.Write((($lines -join "`n") + "`n`n"))
    $p.StandardInput.Close()
    $err = $p.StandardError.ReadToEnd()
    if (-not $p.WaitForExit(30000)) { try { $p.Kill() } catch { }; throw (T 'git credential antwortet nicht.') }
    if ($p.ExitCode) { throw ((T 'git credential {0} fehlgeschlagen: {1}') -f $verb, $err.Trim()) }
}

# Per-repo credentials need credential.<url>.useHttpPath (git config --global)
function Set-GitUseHttpPath($repo) {
    $git = Find-GitExe
    $r = Invoke-Capture $git @('config', '--global', "credential.https://$($repo.Host)/$($repo.Path).git.useHttpPath", 'true') 15000
    if ($r.ExitCode) { throw ((T 'git config fehlgeschlagen: {0}') -f ($r.Lines -join ' ')) }
}

# Stored git credentials for the host (Git Credential Manager keeps them in the Windows Credential Manager)
function Get-GitLabCredentials([string]$gitHost) {
    if (-not $gitHost) { return @() }
    @([AutoPkgWinWizard.CredentialStore]::Find("git:https://$gitHost*") | ForEach-Object {
        $t, $u = $_ -split '\|', 2
        [pscustomobject]@{ Target = $t; User = $u }
    })
}

# ---- Sysinternals Autologon

$AutologonUrl  = 'https://download.sysinternals.com/files/AutoLogon.zip'
$AutologonPage = 'https://learn.microsoft.com/en-us/sysinternals/downloads/autologon'

function Get-AutologonExeName {
    $arch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
    switch ($arch) { 'ARM64' { 'Autologon64a.exe' } 'AMD64' { 'Autologon64.exe' } default { 'Autologon.exe' } }
}

# State of the automatic logon (Winlogon); the password itself is stored by Autologon as an LSA secret
function Get-AutologonStatus {
    $k = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    $v = Get-ItemProperty $k -ErrorAction SilentlyContinue
    $on = $v -and "$($v.AutoAdminLogon)" -eq '1'
    $user = if ($v -and $v.DefaultUserName) { if ($v.DefaultDomainName) { "$($v.DefaultDomainName)\$($v.DefaultUserName)" } else { "$($v.DefaultUserName)" } } else { '' }
    [pscustomobject]@{ Enabled = [bool]$on; User = $user }
}

function Test-MicrosoftSignature([string]$path) {
    $sig = Get-AuthenticodeSignature -LiteralPath $path
    $sig.Status -eq 'Valid' -and $sig.SignerCertificate.Subject -match 'O=Microsoft Corporation'
}

# Downloads Autologon (once) into the setup folder and checks the Microsoft signature
function Save-Autologon([switch]$Force) {
    $dir = Join-Path $SetupWorkDir 'autologon'
    $exe = Join-Path $dir (Get-AutologonExeName)
    if (-not $Force -and (Test-Path -LiteralPath $exe) -and (Test-MicrosoftSignature $exe)) { return $exe }
    New-Item -ItemType Directory -Force $SetupWorkDir | Out-Null
    $zip = Join-Path $SetupWorkDir 'AutoLogon.zip'
    Invoke-WebRequest -Uri $AutologonUrl -OutFile $zip -UseBasicParsing -UserAgent $UserAgent -TimeoutSec 120
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    Expand-Archive -LiteralPath $zip -DestinationPath $dir -Force
    Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue
    if (-not (Test-Path -LiteralPath $exe)) { throw ((T 'Nicht gefunden:') + " $exe") }
    if (-not (Test-MicrosoftSignature $exe)) {
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
        throw (T 'Die Signatur von Autologon ist nicht gültig (nicht von Microsoft signiert) – Datei gelöscht.')
    }
    $exe
}

# Test-Path on a share can hang for a long time when the server is not reachable
function Test-ShareAccess([string]$path, [int]$timeoutSec = 15) {
    $job = Start-Job -ScriptBlock { param($p) Test-Path -LiteralPath $p } -ArgumentList $path
    try {
        if (Wait-Job $job -Timeout $timeoutSec) { return [bool](Receive-Job $job) }
        $null
    } finally { Remove-Job $job -Force -ErrorAction SilentlyContinue }
}

# BMS values from config.json (missing ones with the defaults of the BMS script)
function Get-BmsSettings($s) {
    $defaults = @{
        BMS_SERVER_PORT = '443'
        BMS_USERNAME1   = "$env:USERDOMAIN\$env:USERNAME"
        # same as in Initialize-AutoPkgBMS.ps1
        BMS_OS4X64      = 'Windows7_x64,Windows8_x64,Windows10_x64,Windows11_x64'
        BMS_OS4X86      = 'Windows7,Windows8,Windows10'
        BMS_OS4SRV      = 'WindowsServer2008R2_x64,WindowsServer2012_x64,WindowsServer2016_x64,WindowsServer2019_x64,WindowsServer2022_x64,WindowsServer2025_x64'
    }
    $cfg = try { Read-AutoPkgConfig $s } catch { New-Object PSObject }
    $r = [ordered]@{}
    foreach ($k in $BmsKeys.Keys) {
        $p = $cfg.PSObject.Properties[$k]
        $r[$k] = if ($p -and $null -ne $p.Value -and "$($p.Value)") { [string]$p.Value } elseif ($defaults[$k]) { $defaults[$k] } else { '' }
    }
    $r
}

# Parameters for Initialize-AutoPkgBMS.ps1 from the form values
function Get-BmsScriptParams($s, $values, [ValidateSet('Write', 'ModuleOnly')][string]$Mode, [switch]$SkipTest, [switch]$AcceptSelfSigned) {
    $p = [ordered]@{ ConfigPath = (Get-ConfigPath $s) }
    if ($Mode -eq 'ModuleOnly') {
        $p.ModuleOnly = $true
        $p.Module = 'Install'
        return $p
    }
    # Install the module if it is missing (needed for the connection test), otherwise leave it alone
    $p.Module = if (Get-Module -ListAvailable -Name bConnect -ErrorAction SilentlyContinue) { 'Skip' } else { 'Install' }
    foreach ($k in $BmsKeys.Keys) {
        $v = [string]$values[$k]
        if ($v.Trim()) { $p[$BmsKeys[$k]] = $v.Trim() }   # the script asks for empty values itself
    }
    if ($SkipTest) { $p.SkipTest = $true }
    if ($AcceptSelfSigned) { $p.AcceptSelfSignedCertificate = $true }
    $p
}

function Save-PreReqScript {
    $dir = Join-Path $SetupWorkDir 'prereq'
    New-Item -ItemType Directory -Force $dir | Out-Null
    $path = Join-Path $dir 'AutoPkg-PreReq-Installer.ps1'
    $tmp = "$path.download"
    Invoke-WebRequest -Uri $PreReqScriptUrl -OutFile $tmp -UseBasicParsing -UserAgent $UserAgent -TimeoutSec 60
    if ((Get-Item $tmp).Length -lt 500) { Remove-Item $tmp -Force; throw (T 'Der Download ist unvollständig.') }
    Move-Item $tmp $path -Force
    $path
}

# Programs installed by the PreReq installer change PATH in the registry, but a running
# process keeps its old copy: read PATH again and take over new variables (e.g. WIX).
function Update-EnvironmentPath {
    $parts = New-Object Collections.Generic.List[string]
    foreach ($scope in 'Machine', 'User') {
        foreach ($p in ("$([Environment]::GetEnvironmentVariable('Path', $scope))" -split ';')) {
            if ($p -and -not ($parts | Where-Object { $_.TrimEnd('\') -eq $p.TrimEnd('\') })) { $parts.Add($p) }
        }
    }
    # keep entries that only this process has (e.g. added by the caller)
    foreach ($p in ("$env:Path" -split ';')) {
        if ($p -and -not ($parts | Where-Object { $_.TrimEnd('\') -eq $p.TrimEnd('\') })) { $parts.Add($p) }
    }
    $oldParts = @("$env:Path" -split ';' | Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\') })
    $added = @($parts | Where-Object { $oldParts -notcontains $_.TrimEnd('\') })
    $env:Path = $parts -join ';'
    foreach ($scope in 'Machine', 'User') {
        $vars = [Environment]::GetEnvironmentVariables($scope)
        foreach ($k in $vars.Keys) {
            if ($k -in 'Path', 'PSModulePath') { continue }
            if ($null -eq [Environment]::GetEnvironmentVariable($k, 'Process')) { [Environment]::SetEnvironmentVariable($k, [string]$vars[$k], 'Process') }
        }
    }
    $added.Count -gt 0   # $true = PATH has new entries
}

# AutoPkg Shell: PowerShell window "AutoPkg Shell" with turquoise text and an "autopkg" command
$ShellScriptPath = Join-Path $AppRoot 'AutoPkgShell.ps1'

function Get-AutoPkgShellArguments($s) {
    $a = @('-NoProfile', '-NoExit', '-ExecutionPolicy', 'Bypass', '-File', $ShellScriptPath, '-DataDir', $DataDir)
    if ($s.PythonExe) { $a += @('-PythonExe', [string]$s.PythonExe) }
    if ($s.AutoPkgScript) { $a += @('-AutoPkgScript', [string]$s.AutoPkgScript) }
    [string[]]$a
}

function Start-AutoPkgShell($s) {
    $wd = if ($s.AutoPkgScript -and (Test-Path -LiteralPath $s.AutoPkgScript)) { Split-Path $s.AutoPkgScript } else { $env:USERPROFILE }
    Start-Process powershell.exe -ArgumentList ([AutoPkgWinWizard.CommandLine]::Join([string[]]@(Get-AutoPkgShellArguments $s))) -WorkingDirectory $wd
}

# Starts a script in its own visible PowerShell window (for input such as a password or UAC).
# The window stays open at the end so the result can be read.
# -PassThru: returns the process (to notice when the window was closed) instead of the wrapper path.
function Start-ConsoleScript([string]$scriptPath, $params, [string]$title, [string]$workDir, [switch]$PassThru) {
    if (-not (Test-Path $scriptPath)) { throw ((T 'Nicht gefunden:') + " $scriptPath") }
    New-Item -ItemType Directory -Force $SetupWorkDir | Out-Null
    if (-not $workDir) { $workDir = Split-Path $scriptPath }
    $id = [guid]::NewGuid().ToString('N').Substring(0, 8)
    $paramFile = Join-Path $SetupWorkDir "params-$id.json"
    $h = @{}
    if ($params) { foreach ($k in $params.Keys) { $h[$k] = $params[$k] } }
    [IO.File]::WriteAllText($paramFile, (ConvertTo-Json $h), (New-Object Text.UTF8Encoding $false))

    $q = { param($t) "'" + ($t -replace "'", "''") + "'" }
    $wrapper = Join-Path $SetupWorkDir "run-$id.ps1"
    $code = @"
`$Host.UI.RawUI.WindowTitle = $(& $q $title)
`$p = @{}
`$j = [IO.File]::ReadAllText($(& $q $paramFile)) | ConvertFrom-Json
foreach (`$x in `$j.PSObject.Properties) { `$p[`$x.Name] = `$x.Value }
Remove-Item -LiteralPath $(& $q $paramFile) -Force -ErrorAction SilentlyContinue
Set-Location -LiteralPath $(& $q $workDir)
`$rc = 0
try { & $(& $q $scriptPath) @p; `$rc = `$LASTEXITCODE } catch { Write-Host "`$_" -ForegroundColor Red; `$rc = 1 }
Write-Host ''
if (`$rc) { Write-Host ($(& $q (T 'Beendet mit Exit-Code {0}.')) -f `$rc) -ForegroundColor Yellow } else { Write-Host $(& $q (T 'Fertig.')) -ForegroundColor Green }
Read-Host $(& $q (T 'Enter drücken, um das Fenster zu schliessen')) | Out-Null
Remove-Item -LiteralPath `$PSCommandPath -Force -ErrorAction SilentlyContinue
"@
    [IO.File]::WriteAllText($wrapper, $code, (New-Object Text.UTF8Encoding $true))
    $p = Start-Process powershell.exe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$wrapper`"") -WorkingDirectory $workDir -PassThru
    if ($PassThru) { return $p }
    $wrapper
}
