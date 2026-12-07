# Slack: Incoming Webhook für AutoPkg Win Wizard einrichten

AutoPkg Win Wizard schickt das Ergebnis eines Laufs als Textnachricht an einen Slack-Kanal.
Dafür brauchst du eine **Incoming-Webhook-URL** einer (eigenen, kleinen) Slack-App.

## Voraussetzungen

* Du darfst im Workspace Apps anlegen bzw. installieren. In vielen Firmen muss ein Slack-Admin
  die Installation freigeben – dann erscheint in Schritt 4 »Request to Install«.

## Schritt für Schritt

1. Im Browser **https://api.slack.com/apps** öffnen und mit deinem Slack-Konto anmelden.
2. **Create New App** → **From scratch**.
   * App Name: z. B. `AutoPkg Win Wizard`
   * Workspace: deinen Workspace wählen → **Create App**
3. Links unter *Features* auf **Incoming Webhooks** klicken und den Schalter
   **Activate Incoming Webhooks** auf **On** stellen.
4. Unten auf der Seite **Add New Webhook to Workspace** (bzw. *Add New Webhook*) klicken.
5. Den **Kanal** wählen, in den AutoPkg Win Wizard posten soll → **Allow** (Zulassen).
6. Zurück auf der Seite *Incoming Webhooks* steht unter *Webhook URL* eine Adresse wie
   `https://hooks.slack.com/services/T0000/B0000/XXXXXXXX` → **Copy**.
7. In **AutoPkg Win Wizard → Benachrichtigungen**:
   * Haken bei **An Slack senden**
   * URL in das Feld **Webhook-URL** einfügen
   * **Speichern und Test senden** klicken

Im Kanal erscheint sofort die Testnachricht (fett: »AutoPkg Win Wizard (PC-Name): 1 neue(s) Ergebnis(se), 1 Fehler«).

Optional: unter **Basic Information → Display Information** Name, Symbol und Farbe der App festlegen.
Für weitere Kanäle einfach weitere Webhooks hinzufügen (jeder Webhook gehört zu genau einem Kanal).

## Sicherheit

* **Wer die URL kennt, kann in den Kanal posten.** Nicht in Tickets, Chats oder Git-Repos kopieren.
  Slack sperrt Webhook-URLs, die öffentlich (z. B. auf GitHub) auftauchen, automatisch.
* AutoPkg Win Wizard speichert die URL mit DPAPI verschlüsselt in `settings.json`. Leer lassen = gespeicherte URL bleibt.
* URL kompromittiert? Unter *Incoming Webhooks* den Webhook entfernen (**Remove**) und einen neuen anlegen.

## Selbst testen (ohne AutoPkg Win Wizard)

```powershell
$url  = 'https://hooks.slack.com/services/…'
$body = @{ text = "*Hallo von AutoPkg Win Wizard*`nThe following new items were downloaded:`n  - download_path: C:\AutoPkg\Cache\Firefox.msi" } |
        ConvertTo-Json
Invoke-RestMethod -Uri $url -Method Post -ContentType 'application/json; charset=utf-8' `
    -Body ([Text.Encoding]::UTF8.GetBytes($body)) -UseBasicParsing
```

Erwartet: Antwort `ok`.

## Was AutoPkg Win Wizard sendet

```json
{ "text": "*AutoPkg Win Wizard (PC01): 1 neue(s) Ergebnis(se)*\nThe following new items were downloaded:\n  - download_path: C:\\AutoPkg\\Cache\\…\\Firefox Setup 130.0.msi" }
```

Gesendet wird nur, wenn unter **Wann** die passende Bedingung zutrifft (neue Ergebnisse bzw. Fehler).

## Fehlersuche

| Antwort von Slack | Ursache / Lösung |
|---|---|
| `invalid_token` / `403` | URL falsch oder unvollständig kopiert. |
| `no_service` / `404` | Webhook entfernt oder App deinstalliert. Neuen Webhook anlegen. |
| `channel_is_archived` | Kanal archiviert. Neuen Webhook für einen aktiven Kanal anlegen. |
| `action_prohibited` | Ein Admin hat das Posten eingeschränkt – Slack-Admin fragen. |
| `invalid_payload` | Sollte mit AutoPkg Win Wizard nicht vorkommen; bei eigenem Test JSON prüfen. |
| Zeitüberschreitung | Der PC muss `hooks.slack.com` per HTTPS erreichen (Proxy/Firewall). |
