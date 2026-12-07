# AutoPkg Win Wizard

*[Deutsche Version](README.md)*

Graphical user interface for **AutoPkg for Windows** ([NickETH/autopkg](https://github.com/NickETH/autopkg)),
modelled on [AutoPkgr](https://github.com/lindegroup/autopkgr) for macOS and aimed mainly at beginners.
WPF/PowerShell 5.1, no installation, no .NET SDK required. User interface in **English and German**.

Requirement: AutoPkg for Windows is installed (`py C:\Tools\AutoPkg\autopkg.py`, e.g. via MSI / PreReq installer).

## Start

Double-click **`Start.cmd`**. Settings, run list and logs are stored in `%LOCALAPPDATA%\AutoPkgWinWizard`.

First steps:

1. **Setup**: nothing installed yet? **Download and run** starts the PreReq installer
   (Python, Git, WiX, Windows SDK … and AutoPkg). Then click **Check again**.
   **Overview → Check installation**: checks Python, autopkg.py, Git and the AutoPkg version.
2. **Repos → Add default repos**: adds the recommended Windows repos in one go.
3. **Recipes**: tick the recipes you want in the **Run** column (ideally **Make override** first).
4. **▶ Run the run list now** – or let it run automatically under **Schedule**.
5. Optional: **Notifications** via e-mail, Teams or Slack.

## Features

| AutoPkgr (macOS) | AutoPkg Win Wizard |
|---|---|
| Install tab | **Overview**: Python/autopkg.py/config.json (empty = default path, shown in grey), Recipe Editor, language, "Check installation", last run, folders |
| – | **Setup**: download and start [AutoPkg-PreReq-Installer.ps1](https://github.com/NickETH/autopkg-win-scripts/blob/main/AutoPkg-PreReq-Installer.ps1), status of all components, optional BMS connection with `setup\Initialize-AutoPkgBMS.ps1` |
| Repos & Recipes | **Repos**: all `*-recipes` repos of the GitHub organisation [autopkg](https://github.com/autopkg) plus the default repos, add/remove, own repo by URL, `repo-update all` |
| Recipe list with checkboxes | **Recipes**: all recipes from repos, overrides and `RECIPE_SEARCH_DIRS` (YAML and plist). Columns **Run** (= run list), **Type**, **Override**, **Has override**. Filter by text, type and override. Make override, info, trust info, open, **Open in Recipe Editor**, `autopkg search` |
| Schedule | **Schedule**: Windows Task Scheduler (daily, weekly, every n hours), run options |
| Notifications | **Notifications**: e-mail (SMTP), Microsoft Teams (Workflows webhook, Adaptive Card), Slack (incoming webhook) |
| Folders & Integrations | **config.json**: edit AutoPkg's keys/values (with backup) |

At the bottom of the window: **▶ Run the run list now**, **Cancel** and the live output of all AutoPkg calls.

### Default repos

Ticked in the **Default** column on the **Repos** tab and added with one click:

* [autopkg/NickETH-recipes](https://github.com/autopkg/NickETH-recipes)
* [autopkg/jgstew-recipes](https://github.com/autopkg/jgstew-recipes)
* [NickETH/haircut-recipes](https://github.com/NickETH/haircut-recipes)
* [NickETH/sebtomasi-recipes](https://github.com/NickETH/sebtomasi-recipes)
* [autopkg/jazzace-recipes](https://github.com/autopkg/jazzace-recipes)
* [autopkg/n8felton-recipes](https://github.com/autopkg/n8felton-recipes)

The rest of the list comes from [github.com/autopkg](https://github.com/autopkg) (every repo whose name ends in `-recipes`,
archived ones excluded) and is cached in `repo-cache.json`. **Reload list from GitHub** fetches it again.
The list in `AutoPkgWinWizard.Core.ps1` (`$DefaultRepos`) can be changed.

### Setup

* **PreReq installer**: AutoPkg Win Wizard downloads the script from GitHub each time into `%LOCALAPPDATA%\AutoPkgWinWizard\setup\prereq`
  and starts it in its own PowerShell window (UAC prompt). The window stays open at the end.
* **BMS (baramundi)**: the fields are pre-filled from config.json. **Set up** calls
  `setup\Initialize-AutoPkgBMS.ps1` with these values. The bConnect password is only asked for in the console window
  and goes straight into Windows Credential Manager. The script asks for empty fields itself.

### AutoPkg Recipe Editor

On the **Recipes** tab, **Open in Recipe Editor** (also in the context menu) opens the selected recipe or override
directly in the [AutoPkg Recipe Editor](../AutoPkgRecipeEditor). **New recipe …** starts the editor without a recipe.
The editor is found automatically in the folder `AutoPkgRecipeEditor` next to this app. If it is somewhere else,
enter the path to `AutoPkgRecipeEditor.ps1` or `Start.cmd` under **Overview → Recipe Editor**.

### Language

**Overview → Language / Sprache**: Automatic (Windows language), Deutsch or English. Applies after a restart,
including logs and notifications. Translations are in `AutoPkgWinWizard.Lang.ps1`.

### Run list

`recipe_list.txt`, one entry per line. Overrides are listed by **name** (AutoPkg looks for overrides first),
other recipes by **identifier** (unique even if several repos have recipes with the same name).
Entries that currently match no recipe (e.g. repo removed) are kept.

### Running without the GUI (schedule)

```powershell
.\AutoPkgWinWizard.ps1 -Run
```

1. optionally `autopkg repo-update all`
2. `autopkg run -v <run list> --report-plist <report> <additional arguments>`
3. evaluate the report: sections from `summary_results` (e.g. new downloads) and `failures`
4. notify when there is something new or errors occurred
5. write `last-run.json` and the log `logs\run-<date>.log` (old logs are deleted after n days)

More parameters: `-Recipes "A.download;B.build"`, `-NoRepoUpdate`, `-NoNotify`, `-DataDir <folder>`.
A second run started while one is running exits with code 3 (`run.lock`).

### Schedule

The task `AutoPkg Win Wizard (<user>)` runs under your account **while you are logged on**; no password is stored.
A task `AutoPkgr (<user>)` from the app's former name is created again under the new name and removed the first time
the GUI starts. The old data folder `%LOCALAPPDATA%\AutoPkgr` is taken over on the first start.
To run without being logged on (servers), change the task in Task Scheduler to "Run whether user is logged on or not".
Windows then asks for the password once. Network shares need an account with access to them.

### Notifications

Step-by-step guides (also available from the buttons on the **Notifications** tab):

* **Teams**: [docs/Teams-Webhook.en.md](docs/Teams-Webhook.en.md) – workflow "Post to a channel when a webhook request is received"
* **Slack**: [docs/Slack-Webhook.en.md](docs/Slack-Webhook.en.md) – your own Slack app with an incoming webhook

Notes:

* The SMTP password and webhook URLs are encrypted with DPAPI (`settings.json`), readable only by your account on this PC.
  Empty field on save = the stored value is kept.
* E-mail: `System.Net.Mail` with STARTTLS (port 587/25). Implicit TLS on port 465 is not supported.
* **Save and send test** sends a sample message to all enabled channels.

## Tests

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\Test-AutoPkgWinWizard.ps1 -Gui
```

The tests use `tests\fake-autopkg.cmd` instead of AutoPkg (recipe scanner, repo list, language, headless run with report,
run lock, config.json, setup, Recipe Editor call, taking over the old data, GUI smoke test in German and English
including search and a run from the GUI).

## Files

| File | Contents |
|---|---|
| `Start.cmd` | Starts the GUI |
| `AutoPkgWinWizard.ps1` | Entry point: GUI or `-Run` |
| `AutoPkgWinWizard.Core.ps1` | Settings, calling AutoPkg, repos, recipes, report, notifications, schedule |
| `AutoPkgWinWizard.Lang.ps1` | Translations (German → English) |
| `AutoPkgWinWizardTools.cs` | Process runner with live output, recipe scanner, plist reader (compiled with `Add-Type`) |
| `MainWindow.xaml` | Window |
| `docs\` | Teams/Slack guides (de/en) |
| `setup\Initialize-AutoPkgBMS.ps1` | BMS connection (bConnect module, config.json, password, connection test) |
