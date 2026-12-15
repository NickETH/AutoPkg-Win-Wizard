# AutoPkg Win Wizard

*[English version](README.en.md)*

Grafische Oberfläche für **AutoPkg for Windows** ([NickETH/autopkg](https://github.com/NickETH/autopkg)),
nach dem Vorbild von [AutoPkgr](https://github.com/lindegroup/autopkgr) für macOS. Gedacht vor allem für Einsteiger.
WPF/PowerShell 5.1, keine Installation, kein .NET-SDK nötig. Oberfläche auf **Deutsch und Englisch**.

Voraussetzung: AutoPkg for Windows ist installiert (`py C:\Tools\AutoPkg\autopkg.py`, z. B. per MSI / PreReq-Installer).

## Start

Doppelklick auf **`Start.cmd`**. Einstellungen, Run-Liste und Protokolle liegen in `%LOCALAPPDATA%\AutoPkgWinWizard`.

Erste Schritte:

1. **Setup**: noch nichts installiert? **Herunterladen und ausführen** startet den PreReq-Installer
   (Python, Git, WiX, Windows SDK … und AutoPkg). Danach **Neu prüfen**.
   **Übersicht → Installation prüfen**: Python, autopkg.py, Git und AutoPkg-Version werden geprüft.
2. **Repos → Standard-Repos hinzufügen**: fügt die empfohlenen Windows-Repos auf einmal hinzu.
3. **Rezepte**: gewünschte Rezepte in der Spalte **Run** anhaken (am besten vorher **Override erstellen**).
4. **▶ Run-Liste jetzt ausführen** – oder unter **Zeitplan** automatisch ausführen lassen.
5. Optional: **Benachrichtigungen** per E-Mail, Teams oder Slack.

## Funktionen

| Reiter | Funktionen |
|---|---|
| **Übersicht** | Python/autopkg.py/config.json (leer = Standardpfad, grau angezeigt), Recipe Editor, Sprache, »Installation prüfen«, letzter Lauf, Ordner |
| **Setup** | [AutoPkg-PreReq-Installer.ps1](https://github.com/NickETH/autopkg-win-scripts/blob/main/AutoPkg-PreReq-Installer.ps1) herunterladen und starten, Status aller Komponenten, Python-Pakete/Playwright für die NickETH-Processors, optional BMS-Anbindung mit `setup\Initialize-AutoPkgBMS.ps1` und Share-Anmeldeinformation, GitLab-Repo mit API-Token, Sysinternals Autologon |
| **Repos** | alle `*-recipes`-Repos der GitHub-Organisation [autopkg](https://github.com/autopkg) plus die Standard-Repos, Hinzufügen/Entfernen, eigenes Repo per URL, `repo-update all` |
| **Rezepte** | alle Rezepte aus Repos, Overrides und `RECIPE_SEARCH_DIRS` (YAML und Plist). Spalten **Run** (= Run-Liste bzw. gewählte Job-Liste), **Typ**, **Override**, **Hat Override**. Filter nach Text, Typ und Override. **Job-Listen** speichern, Override erstellen (mit Zusatzdateien), Info, Trust-Info, Öffnen, **Im Recipe Editor öffnen**, `autopkg search` |
| **Zeitplan** | Windows-Aufgabenplanung (täglich, wöchentlich, alle n Stunden) für die Run-Liste oder eine Job-Liste, Lauf-Optionen |
| **Benachrichtigungen** | E-Mail (SMTP), Microsoft Teams (Workflows-Webhook, Adaptive Card), Slack (Incoming Webhook) |
| **config.json** | Schlüssel/Werte von AutoPkg bearbeiten (mit Backup) |

Unten im Fenster: **▶ Run-Liste jetzt ausführen**, **Abbrechen** und die Live-Ausgabe aller AutoPkg-Aufrufe.

### Standard-Repos

Im Tab **Repos** in der Spalte **Standard** markiert und mit einem Klick hinzufügbar:

* [autopkg/NickETH-recipes](https://github.com/autopkg/NickETH-recipes)
* [autopkg/jgstew-recipes](https://github.com/autopkg/jgstew-recipes)
* [NickETH/haircut-recipes](https://github.com/NickETH/haircut-recipes)
* [NickETH/sebtomasi-recipes](https://github.com/NickETH/sebtomasi-recipes)
* [autopkg/jazzace-recipes](https://github.com/autopkg/jazzace-recipes)
* [autopkg/n8felton-recipes](https://github.com/autopkg/n8felton-recipes)

Die übrige Liste kommt von [github.com/autopkg](https://github.com/autopkg) (alle Repos, deren Name auf `-recipes` endet,
ohne archivierte) und wird in `repo-cache.json` zwischengespeichert. **Liste von GitHub neu laden** holt sie neu.
Die Liste in `AutoPkgWinWizard.Core.ps1` (`$DefaultRepos`) lässt sich anpassen.

### Setup

* **PreReq-Installer**: AutoPkg Win Wizard lädt das Skript jeweils neu von GitHub nach `%LOCALAPPDATA%\AutoPkgWinWizard\setup\prereq`
  und startet es in einem eigenen PowerShell-Fenster (UAC-Abfrage). Das Fenster bleibt am Ende offen.
  Wird es geschlossen, lädt der Wizard PATH neu aus der Registry, prüft erneut und bietet einen Neustart an
  (auch **Neu prüfen** lädt PATH neu).
* **AutoPkg Shell** (Übersicht, oder `AutoPkgShell.cmd`): PowerShell-Fenster »AutoPkg Shell« mit türkiser Schrift
  im AutoPkg-Ordner; `autopkg <Befehl>` ruft `autopkg.py` mit dem eingestellten Python auf.
* **BMS (baramundi)**: Die Felder werden aus der config.json vorbelegt. **Einrichten** ruft
  `setup\Initialize-AutoPkgBMS.ps1` mit diesen Werten auf. Das bConnect-Kennwort wird nur im Konsolenfenster abgefragt
  und landet direkt in der Windows-Anmeldeinformationsverwaltung. Leere Felder fragt das Skript selbst ab.
* Die Leiste **Springen zu:** oben im Reiter scrollt direkt zu den Abschnitten (u. a. **3. BMS anbinden ↓**).
* **Python-Pakete / Playwright**: installiert die Pakete aus
  [requirements-processors.txt](https://github.com/autopkg/NickETH-recipes/blob/master/requirements-processors.txt)
  und initialisiert Playwright, mit den Befehlen aus dem NickETH-recipes-README:
  `py -m pip install --prefer-binary -r requirements-processors.txt` und `py -m playwright install --no-shell chromium`
  (`py` = das unter **Übersicht** eingestellte Python). Die Datei kommt aus dem lokalen NickETH-recipes-Repo, sonst
  von GitHub. Beide Schritte lassen sich einzeln abwählen; der Status zeigt fehlende Pakete und ob Chromium da ist.
* **Zugriff auf den Importpfad**: Für den Server aus `BMS_IMPORT_PATH_TST` (`\\server\…`) wird mit `cmdkey` eine
  Windows-Anmeldeinformation hinterlegt (Kennwort nur im Konsolenfenster), danach wird der Zugriff getestet.
  Status, **Entfernen** und **Zugriff testen** direkt im Reiter.
* **GitLab-Repo mit API-Token**: Projekt-URL (`https://gitlab.example.com/gruppe/projekt`), Benutzername
  (bei Access Tokens beliebig, Standard `oauth2`) und Token eingeben. **Token prüfen** fragt die GitLab-API
  (Scope `read_api`). **Token speichern und Repo hinzufügen** übergibt das Token per `git credential approve` an den
  Git Credential Manager (Windows-Anmeldeinformationsverwaltung) und ruft `autopkg repo-add <URL>.git` auf.
  Das Token steht damit weder in der `config.json` noch in der Repo-Adresse; `repo-update` verwendet es automatisch.
  Fürs Klonen genügt der Scope `read_repository` (Rolle mind. Reporter). Mit **Token nur für dieses Projekt** wird
  zusätzlich `credential.<url>.useHttpPath` gesetzt, damit mehrere Project Access Tokens auf einem Server möglich sind.
  Ist in Git kein Credential-Helper eingerichtet, bietet die App `credential.helper manager` an.
* **Sysinternals Autologon**: lädt [Autologon](https://learn.microsoft.com/en-us/sysinternals/downloads/autologon)
  von Microsoft, prüft die Signatur und startet es mit Administratorrechten. Benutzer, Domäne und Kennwort werden im
  Autologon-Fenster eingegeben (dort auch »Disable«). Sinnvoll für einen eigenen Paketier-Rechner, damit die geplante
  Aufgabe nach einem Neustart läuft. Nur auf geschützten Rechnern verwenden.

### Overrides und Zusatzdateien

Viele Windows-Rezepte bringen im Rezept-Ordner Zusatzdateien mit (Transforms, Skripte, Konfigurationen), die über
`%RECIPE_DIR%` angesprochen werden. Bei einem Override zeigt `%RECIPE_DIR%` auf den Ordner des Overrides. Deshalb
kopiert **Override erstellen** (abschaltbar unter **Zeitplan → Lauf-Optionen**) die Dateien aus dem Ordner des
Eltern-Rezepts in einen gleichnamigen Unterordner des Override-Ordners und verschiebt das neue Override dorthin
(z. B. `RecipeOverrides\Firefox\Firefox.download.recipe.yaml`; AutoPkg findet Overrides eine Ebene tief).
Rezept-Dateien und Ordner mit `.` werden nicht kopiert.
**Override-Ordner aktualisieren** (Knopf und Kontextmenü) holt später neue oder geänderte Dateien nach, z. B. nach
einem Repo-Update. Vorhandene Dateien werden nur ersetzt, wenn die Quelle neuer ist, damit eigene Änderungen bleiben.

### AutoPkg Recipe Editor

Im Tab **Rezepte** öffnet **Im Recipe Editor öffnen** (auch im Kontextmenü) das markierte Rezept bzw. den Override
direkt im [AutoPkg Recipe Editor](../AutoPkgRecipeEditor). **Neues Rezept …** startet den Editor ohne Rezept.
Der Editor wird automatisch im Ordner `AutoPkgRecipeEditor` neben dieser App gefunden. Liegt er woanders, unter
**Übersicht → Recipe Editor** den Pfad zu `AutoPkgRecipeEditor.ps1` oder `Start.cmd` angeben.

### Sprache

**Übersicht → Sprache / Language**: Automatisch (Windows-Sprache), Deutsch oder English. Wirkt nach einem Neustart,
auch für Protokolle und Benachrichtigungen. Übersetzungen stehen in `AutoPkgWinWizard.Lang.ps1`.

### Run-Liste

`recipe_list.txt`, ein Eintrag pro Zeile. Overrides stehen mit ihrem **Namen** drin (AutoPkg sucht Overrides zuerst),
andere Rezepte mit ihrem **Identifier** (eindeutig, auch wenn mehrere Repos gleich benannte Rezepte haben).
Einträge, die gerade keinem Rezept zugeordnet werden können (z. B. Repo entfernt), bleiben erhalten.

### Job-Listen

Neben der Run-Liste lassen sich weitere benannte Listen anlegen, z. B. »Browser« (täglich) und »Wöchentlich«.
Im Tab **Rezepte** wählt **Spalte »Run« bearbeitet:** die Liste, die die Spalte **Run** anzeigt und ändert.
**Auswahl als Job-Liste speichern …** speichert die angehakten Rezepte unter einem Namen und wechselt zu dieser Liste;
danach wirken die Häkchen direkt auf die Job-Liste. **▶ Job-Liste jetzt ausführen** führt die gewählte Liste aus.
Die Dateien liegen in `%LOCALAPPDATA%\AutoPkgWinWizard\jobs\<Name>.txt` (gleiches Format wie `recipe_list.txt`).
Im Tab **Zeitplan** wählt **Ausführen:** die Liste für die geplante Aufgabe (`-Run -Job "<Name>"`).

### Lauf ohne GUI (Zeitplan)

```powershell
.\AutoPkgWinWizard.ps1 -Run
```

1. optional `autopkg repo-update all`
2. `autopkg run -v <Run-Liste> --report-plist <Report> <zusätzliche Argumente>`
3. Report auswerten: Abschnitte aus `summary_results` (z. B. neue Downloads) und `failures`
4. Benachrichtigen, wenn es Neues gibt bzw. Fehler auftraten
5. `last-run.json` und Protokoll `logs\run-<Datum>.log` schreiben (alte Protokolle nach n Tagen löschen)

Weitere Parameter: `-Job "<Job-Liste>"`, `-Recipes "A.download;B.build"`, `-NoRepoUpdate`, `-NoNotify`, `-DataDir <Ordner>`.
Ein zweiter Lauf, während einer läuft, bricht mit Exit-Code 3 ab (`run.lock`).

### Zeitplan

Die Aufgabe `AutoPkg Win Wizard (<Benutzer>)` läuft unter deinem Konto, **solange du angemeldet bist**; es wird kein Kennwort gespeichert.
Eine Aufgabe `AutoPkgr (<Benutzer>)` vom früheren App-Namen wird beim ersten Start der GUI unter dem neuen Namen
neu angelegt und entfernt. Der alte Datenordner `%LOCALAPPDATA%\AutoPkgr` wird beim ersten Start übernommen.
Für Läufe ohne Anmeldung (Server) die Aufgabe in der Aufgabenplanung auf »Unabhängig von der Benutzeranmeldung
ausführen« umstellen. Dann fragt Windows einmal nach dem Kennwort. Netzwerkfreigaben brauchen ein Konto mit Zugriff darauf.

### Benachrichtigungen

Schritt-für-Schritt-Anleitungen (auch über die Knöpfe im Tab **Benachrichtigungen** erreichbar):

* **Teams**: [docs/Teams-Webhook.de.md](docs/Teams-Webhook.de.md) – Workflow »Bei Empfang einer Webhookanforderung in einem Kanal posten«
* **Slack**: [docs/Slack-Webhook.de.md](docs/Slack-Webhook.de.md) – eigene Slack-App mit Incoming Webhook

Hinweise:

* SMTP-Kennwort und Webhook-URLs werden mit DPAPI verschlüsselt (`settings.json`), nur für dein Konto auf diesem PC lesbar.
  Leeres Feld beim Speichern = gespeicherter Wert bleibt.
* E-Mail: `System.Net.Mail` mit STARTTLS (Port 587/25). Implizites TLS auf Port 465 wird nicht unterstützt.
* **Speichern und Test senden** schickt eine Beispielnachricht an alle aktivierten Kanäle.

## Tests

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\Test-AutoPkgWinWizard.ps1 -Gui
```

Die Tests nutzen `tests\fake-autopkg.cmd` statt AutoPkg (Rezept-Scanner, Repo-Liste, Sprache, Headless-Lauf mit Report,
Run-Lock, config.json, Setup, Recipe-Editor-Aufruf, Übernahme der alten Daten, GUI-Smoke-Test auf Deutsch und Englisch
inkl. Suche und Lauf aus der GUI).

## Dateien

| Datei | Inhalt |
|---|---|
| `Start.cmd` | Startet die GUI |
| `AutoPkgWinWizard.ps1` | Einstieg: GUI bzw. `-Run` |
| `AutoPkgWinWizard.Core.ps1` | Einstellungen, AutoPkg-Aufruf, Repos, Rezepte, Report, Benachrichtigungen, Zeitplan |
| `AutoPkgWinWizard.Lang.ps1` | Übersetzungen (Deutsch → Englisch) |
| `AutoPkgWinWizardTools.cs` | Prozess-Runner mit Live-Ausgabe, Rezept-Scanner, Plist-Leser (per `Add-Type` kompiliert) |
| `MainWindow.xaml` | Fenster |
| `docs\` | Anleitungen Teams/Slack (de/en) |
| `setup\Initialize-AutoPkgBMS.ps1` | BMS-Anbindung (bConnect-Modul, config.json, Kennwort, Verbindungstest) |
| `setup\Install-ProcessorRequirements.ps1` | pip-Pakete aus requirements-processors.txt, Playwright Chromium |
| `setup\Set-ShareCredential.ps1` | Windows-Anmeldeinformation für den BMS-Importpfad (cmdkey) und Zugriffstest |
