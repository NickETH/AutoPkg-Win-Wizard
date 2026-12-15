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

| Tab | Features |
|---|---|
| **Overview** | Python/autopkg.py/config.json (empty = default path, shown in grey), Recipe Editor, language, "Check installation", last run, folders |
| **Setup** | download and start [AutoPkg-PreReq-Installer.ps1](https://github.com/NickETH/autopkg-win-scripts/blob/main/AutoPkg-PreReq-Installer.ps1), status of all components, Python packages/Playwright for the NickETH processors, optional BMS connection with `setup\Initialize-AutoPkgBMS.ps1` and share credential, GitLab repo with API token, Sysinternals Autologon |
| **Repos** | all `*-recipes` repos of the GitHub organisation [autopkg](https://github.com/autopkg) plus the default repos, add/remove, own repo by URL, `repo-update all` |
| **Recipes** | all recipes from repos, overrides and `RECIPE_SEARCH_DIRS` (YAML and plist). Columns **Run** (= run list or the selected job list), **Type**, **Override**, **Has override**. Filter by text, type and override. Save **job lists**, make override (with support files), info, trust info, open, **Open in Recipe Editor**, `autopkg search` |
| **Schedule** | Windows Task Scheduler (daily, weekly, every n hours) for the run list or a job list, run options |
| **Notifications** | e-mail (SMTP), Microsoft Teams (Workflows webhook, Adaptive Card), Slack (incoming webhook) |
| **config.json** | edit AutoPkg's keys/values (with backup) |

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
  When it is closed, the wizard reloads PATH from the registry, checks again and offers a restart
  (**Check again** also reloads PATH).
* **AutoPkg Shell** (Overview, or `AutoPkgShell.cmd`): PowerShell window "AutoPkg Shell" with turquoise text in the
  AutoPkg folder; `autopkg <command>` calls `autopkg.py` with the configured Python.
* **BMS (baramundi)**: the fields are pre-filled from config.json. **Set up** calls
  `setup\Initialize-AutoPkgBMS.ps1` with these values. The bConnect password is only asked for in the console window
  and goes straight into Windows Credential Manager. The script asks for empty fields itself.
* The **Jump to:** bar at the top of the tab scrolls straight to the sections (e.g. **3. Connect BMS ↓**).
* **Python packages / Playwright**: installs the packages from
  [requirements-processors.txt](https://github.com/autopkg/NickETH-recipes/blob/master/requirements-processors.txt)
  and initializes Playwright, using the commands from the NickETH-recipes README:
  `py -m pip install --prefer-binary -r requirements-processors.txt` and `py -m playwright install --no-shell chromium`
  (`py` = the Python set under **Overview**). The file comes from the local NickETH-recipes repo, otherwise from
  GitHub. Each step can be deselected; the status shows missing packages and whether Chromium is present.
* **Access to the import path**: for the server in `BMS_IMPORT_PATH_TST` (`\\server\…`) a Windows credential is
  stored with `cmdkey` (password only in the console window), then the access is tested.
  Status, **Remove** and **Test access** are right on the tab.
* **GitLab repo with API token**: enter the project URL (`https://gitlab.example.com/group/project`), user name
  (anything for access tokens, default `oauth2`) and the token. **Test token** asks the GitLab API (scope `read_api`).
  **Store token and add repo** hands the token to Git Credential Manager (Windows Credential Manager) via
  `git credential approve` and calls `autopkg repo-add <URL>.git`. So the token is neither in `config.json` nor in
  the repo URL; `repo-update` uses it automatically. Cloning only needs the scope `read_repository` (role Reporter
  or higher). **Use token only for this project** also sets `credential.<url>.useHttpPath`, so several project access
  tokens on one server are possible. If Git has no credential helper, the app offers `credential.helper manager`.
* **Sysinternals Autologon**: downloads [Autologon](https://learn.microsoft.com/en-us/sysinternals/downloads/autologon)
  from Microsoft, checks the signature and starts it with admin rights. User, domain and password are entered in the
  Autologon window (also "Disable" there). Useful on a dedicated packaging machine so the scheduled task runs after a
  reboot. Only use it on protected machines.

### Overrides and support files

Many Windows recipes ship support files in the recipe folder (transforms, scripts, configs) that are referenced via
`%RECIPE_DIR%`. For an override, `%RECIPE_DIR%` is the override's folder. That is why **Make override** (can be
turned off under **Schedule → Run options**) copies the files from the parent recipe's folder into a subfolder of
the same name in the override folder and moves the new override there
(e.g. `RecipeOverrides\Firefox\Firefox.download.recipe.yaml`; AutoPkg finds overrides one level deep).
Recipe files and folders starting with `.` are not copied.
**Update override folder** (button and context menu) brings in new or changed files later, e.g. after a repo update.
Existing files are only replaced when the source is newer, so your own changes stay.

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

### Job lists

Besides the run list you can create further named lists, e.g. "Browser" (daily) and "Weekly".
On the **Recipes** tab, **"Run" column edits:** selects the list that the **Run** column shows and changes.
**Save selection as job list …** saves the ticked recipes under a name and switches to that list; from then on the
ticks change the job list directly. **▶ Run job list now** runs the selected list.
The files are in `%LOCALAPPDATA%\AutoPkgWinWizard\jobs\<name>.txt` (same format as `recipe_list.txt`).
On the **Schedule** tab, **Run:** selects the list for the scheduled task (`-Run -Job "<name>"`).

### Running without the GUI (schedule)

```powershell
.\AutoPkgWinWizard.ps1 -Run
```

1. optionally `autopkg repo-update all`
2. `autopkg run -v <run list> --report-plist <report> <additional arguments>`
3. evaluate the report: sections from `summary_results` (e.g. new downloads) and `failures`
4. notify when there is something new or errors occurred
5. write `last-run.json` and the log `logs\run-<date>.log` (old logs are deleted after n days)

More parameters: `-Job "<job list>"`, `-Recipes "A.download;B.build"`, `-NoRepoUpdate`, `-NoNotify`, `-DataDir <folder>`.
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
| `setup\Install-ProcessorRequirements.ps1` | pip packages from requirements-processors.txt, Playwright Chromium |
| `setup\Set-ShareCredential.ps1` | Windows credential for the BMS import path (cmdkey) and access test |
