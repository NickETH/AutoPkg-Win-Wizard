# Fake "autopkg" for the tests: prints typical output and writes a report.
# Called through fake-autopkg.cmd (set as "PythonExe" in the tests, AutoPkgScript empty).
[Console]::OutputEncoding = New-Object Text.UTF8Encoding $false   # like Python with PYTHONIOENCODING=utf-8
$verb = [string]$args[0]
switch ($verb) {
    'version' { '3.0.0'; exit 0 }
    'repo-update' { 'Attempting git pull for com.github.test.recipes...'; 'Already up to date.'; exit 0 }
    'search' {
        'Name                         Repo                 Path'
        '----                         ----                 ----'
        'Firefox.download.recipe.yaml NickETH/recipes-win  Mozilla/Firefox.download.recipe.yaml'
        '7-Zip.download.recipe        NickETH-recipes      7-Zip/7-Zip.download.recipe'
        ''
        "To add a new recipe repo, use 'autopkg repo-add <repo name>'"
        exit 0
    }
    'run' {
        $i = [array]::IndexOf([string[]]$args, '--report-plist')
        $items = @($args | Select-Object -Skip 1 | Where-Object { $_ -notmatch '^-' })
        foreach ($r in $items) { if ($r -ne $args[$i + 1]) { "Processing $r..." } }
        'Ümlaut-Test: Größe'
        if ($i -ge 0) {
            $plist = @'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>failures</key>
  <array>
    <dict>
      <key>message</key><string>Error in local.download.Broken: Download failed</string>
      <key>recipe</key><string>Broken.download</string>
      <key>traceback</key><string>...</string>
    </dict>
  </array>
  <key>summary_results</key>
  <dict>
    <key>url_downloader_summary_result</key>
    <dict>
      <key>data_rows</key>
      <array>
        <dict><key>download_path</key><string>C:\AutoPkg\Cache\local.download.Firefox\downloads\Firefox Setup 130.0.msi</string></dict>
      </array>
      <key>header</key><array><string>download_path</string></array>
      <key>summary_text</key><string>The following new items were downloaded:</string>
    </dict>
    <key>empty_summary_result</key>
    <dict>
      <key>data_rows</key><array/>
      <key>summary_text</key><string>nothing</string>
    </dict>
  </dict>
</dict>
</plist>
'@
            [IO.File]::WriteAllText($args[$i + 1], $plist)
        }
        exit 0
    }
    'make-override' {
        $id = $args[-1]
        $dir = $env:FAKE_OVERRIDE_DIR
        $name = ($id -split '\.')[-1]
        $file = Join-Path $dir "$name.download.recipe.yaml"
        [IO.File]::WriteAllText($file, "Identifier: local.download.$name`nParentRecipe: $id`nInput:`n  NAME: $name`n")
        "Override file saved to $file"
        exit 0
    }
    default { "fake-autopkg: $($args -join ' ')"; exit 0 }
}
