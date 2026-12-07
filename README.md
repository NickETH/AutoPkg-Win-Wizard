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

| AutoPkgr (macOS) | AutoPkg Win Wizard |
|---|---|
| Install-Tab | **Übersicht**: Python/autopkg.py/config.json (leer = Standardpfad, grau angezeigt), Recipe Editor, Sprache, »Installation prüfen«, letzter Lauf, Ordner |
| – | **Setup**: [AutoPkg-PreReq-Installer.ps1](https://github.com/NickETH/autopkg-win-scripts/blob/main/AutoPkg-PreReq-Installer.ps1) herunterladen und starten, Status aller Komponenten, optional BMS-Anbindung mit `setup\Initialize-AutoPkgBMS.ps1` |
| Repos & Recipes | **Repos**: alle `*-recipes`-Repos der GitHub-Organisation [autopkg](https://github.com/autopkg) plus die Standard-Repos, Hinzufügen/Entfernen, eigenes Repo per URL, `repo-update all` |
| Recipe-Liste mit Checkboxen | **Rezepte**: alle Rezepte aus Repos, Overrides und `RECIPE_SEARCH_DIRS` (YAML und Plist). Spalten **Run** (= Run-Liste), **Typ**, **Override**, **Hat Override**. Filter nach Text, Typ und Override. Override erstellen, Info, Trust-Info, Öffnen, **Im Recipe Editor öffnen**, `autopkg search` |
| Schedule | **Zeitplan**: Windows-Aufgabenplanung (täglich, wöchentlich, alle n Stunden), Lauf-Optionen |
| Notifications | **Benachrichtigungen**: E-Mail (SMTP), Microsoft Teams (Workflows-Webhook, Adaptive Card), Slack (Incoming Webhook) |
| Folders & Integrations | **config.json**: Schlüssel/Werte von AutoPkg bearbeiten (mit Backup) |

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
* **BMS (baramundi)**: Die Felder werden aus der config.json vorbelegt. **Einrichten** ruft
  `setup\Initialize-AutoPkgBMS.ps1` mit diesen Werten auf. Das bConnect-Kennwort wird nur im Konsolenfenster abgefragt
  und landet direkt in der Windows-Anmeldeinformationsverwaltung. Leere Felder fragt das Skript selbst ab.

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

### Lauf ohne GUI (Zeitplan)

```powershell
.\AutoPkgWinWizard.ps1 -Run
```

1. optional `autopkg repo-update all`
2. `autopkg run -v <Run-Liste> --report-plist <Report> <zusätzliche Argumente>`
3. Report auswerten: Abschnitte aus `summary_results` (z. B. neue Downloads) und `failures`
4. Benachrichtigen, wenn es Neues gibt bzw. Fehler auftraten
5. `last-run.json` und Protokoll `logs\run-<Datum>.log` schreiben (alte Protokolle nach n Tagen löschen)

Weitere Parameter: `-Recipes "A.download;B.build"`, `-NoRepoUpdate`, `-NoNotify`, `-DataDir <Ordner>`.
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
