# Microsoft Teams: Webhook für AutoPkg Win Wizard einrichten

AutoPkg Win Wizard schickt das Ergebnis eines Laufs als **Adaptive Card** an einen Teams-Kanal.
Dafür brauchst du eine **Webhook-URL aus einem Workflow** (Power Automate). Die alten
»Office 365 Connectors / Incoming Webhook« werden von Microsoft abgeschaltet und sind nicht mehr nötig.

## Voraussetzungen

* Du bist Mitglied des Teams und darfst im Kanal posten.
* In deiner Organisation ist die App **Workflows** in Teams erlaubt (bei Fehlermeldungen: IT fragen).

## Schritt für Schritt

1. **Teams öffnen** und zum gewünschten Kanal gehen (z. B. *IT → Softwarepakete*).
2. Neben dem Kanalnamen auf **••• (Weitere Optionen)** klicken → **Workflows**.
3. Im Suchfeld nach der Vorlage suchen:
   **»Bei Empfang einer Webhookanforderung in einem Kanal posten«**
   (englisch: *Post to a channel when a webhook request is received*) und anklicken.
4. Namen vergeben, z. B. `AutoPkg Win Wizard`. Prüfen, dass bei der Verbindung dein Konto mit grünem Haken steht → **Weiter**.
5. **Team** und **Kanal** auswählen → **Workflow hinzufügen**.
6. Teams zeigt jetzt die **Webhook-URL** an (beginnt meist mit `https://prod-…logic.azure.com/…` oder
   `https://…environment.api.powerplatform.com/…`). Mit dem Kopier-Symbol **die ganze URL kopieren** → **Fertig**.
7. In **AutoPkg Win Wizard → Benachrichtigungen**:
   * Haken bei **An Teams senden (Adaptive Card)**
   * URL in das Feld **Webhook-URL** einfügen
   * **Speichern und Test senden** klicken

Nach wenigen Sekunden erscheint im Kanal eine Karte »AutoPkg Win Wizard (PC-Name): 1 neue(s) Ergebnis(se), 1 Fehler«
mit einem Beispiel-Download und einem Beispiel-Fehler. Das ist die Testnachricht.

> Die Nachricht erscheint im Namen des Kontos, dem der Workflow gehört (»Name über Workflows«).
> Verlässt diese Person die Firma, funktioniert der Workflow nicht mehr. Für den Dauerbetrieb einen
> Workflow mit einem Team- oder Dienstkonto anlegen bzw. weitere Besitzer hinzufügen
> (Teams → Apps → Workflows → Workflow → Bearbeiten → Besitzer).

## Sicherheit

* Die URL enthält eine Signatur (`sig=…`). **Wer die URL kennt, kann in den Kanal posten.**
  Nicht in Tickets, Chats oder Git-Repos kopieren.
* AutoPkg Win Wizard speichert die URL mit DPAPI verschlüsselt in `settings.json` (nur für dein Windows-Konto auf diesem PC lesbar).
  Das Feld bleibt nach dem Speichern leer. Leer lassen = gespeicherte URL bleibt.
* URL kompromittiert? Workflow in Teams löschen und neu anlegen.

## Selbst testen (ohne AutoPkg Win Wizard)

In PowerShell (URL einsetzen):

```powershell
$url = 'https://…'   # Webhook-URL aus Schritt 6
$card = @{
    type        = 'message'
    attachments = @(@{
        contentType = 'application/vnd.microsoft.card.adaptive'
        content     = @{
            '$schema' = 'http://adaptivecards.io/schemas/adaptive-card.json'
            type      = 'AdaptiveCard'
            version   = '1.4'
            body      = @(
                @{ type = 'TextBlock'; text = 'Hallo von AutoPkg Win Wizard'; weight = 'Bolder'; size = 'Medium' }
                @{ type = 'FactSet'; facts = @(@{ title = 'download_path'; value = 'C:\AutoPkg\Cache\Firefox.msi' }) }
            )
        }
    })
} | ConvertTo-Json -Depth 20
Invoke-WebRequest -Uri $url -Method Post -ContentType 'application/json; charset=utf-8' `
    -Body ([Text.Encoding]::UTF8.GetBytes($card)) -UseBasicParsing | Select-Object StatusCode
```

Erwartet: `StatusCode 202` (angenommen). Die Karte erscheint einige Sekunden später.

## Was AutoPkg Win Wizard sendet

* Titel: `AutoPkg Win Wizard (<PC>): <n> neue(s) Ergebnis(se), <n> Fehler`
* je Abschnitt aus dem AutoPkg-Report (z. B. *The following new items were downloaded*) eine Überschrift
  und pro Eintrag eine FactSet-Tabelle (z. B. `download_path`, `version`)
* Fehler rot mit Rezeptname und Meldung

Gesendet wird nur, wenn unter **Wann** die passende Bedingung zutrifft (neue Ergebnisse bzw. Fehler).

## Fehlersuche

| Meldung / Verhalten | Ursache / Lösung |
|---|---|
| `401` / `DirectApiAuthorizationRequired` | URL unvollständig kopiert (Teil mit `sig=` fehlt). Neu kopieren. |
| `404` | Workflow gelöscht oder deaktiviert. Neu anlegen. |
| `202`, aber keine Nachricht im Kanal | In Teams → **Workflows** → Workflow öffnen → **Ausführungsverlauf** prüfen. Häufig: keine Berechtigung im Kanal oder die Verbindung des Kontos ist abgelaufen. |
| Vorlage nicht vorhanden | Workflows-App in der Organisation gesperrt – IT/Teams-Admin fragen. |
| Fehler bei Proxy/Firewall | Der PC muss `*.logic.azure.com` bzw. `*.api.powerplatform.com` per HTTPS erreichen. |
