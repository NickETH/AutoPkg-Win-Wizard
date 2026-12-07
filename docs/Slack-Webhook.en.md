# Slack: setting up an incoming webhook for AutoPkg Win Wizard

AutoPkg Win Wizard posts the result of a run as a text message to a Slack channel.
For that you need an **incoming webhook URL** of a (small, private) Slack app.

## Requirements

* You may create or install apps in the workspace. In many companies a Slack admin has to approve
  the installation – then step 4 shows "Request to Install".

## Step by step

1. Open **https://api.slack.com/apps** in your browser and sign in with your Slack account.
2. **Create New App** → **From scratch**.
   * App Name: e.g. `AutoPkg Win Wizard`
   * Workspace: choose your workspace → **Create App**
3. On the left under *Features* click **Incoming Webhooks** and switch
   **Activate Incoming Webhooks** to **On**.
4. At the bottom of the page click **Add New Webhook to Workspace** (or *Add New Webhook*).
5. Choose the **channel** AutoPkg Win Wizard should post to → **Allow**.
6. Back on the *Incoming Webhooks* page, *Webhook URL* shows an address like
   `https://hooks.slack.com/services/T0000/B0000/XXXXXXXX` → **Copy**.
7. In **AutoPkg Win Wizard → Notifications**:
   * tick **Send to Slack**
   * paste the URL into the **Webhook-URL** field
   * click **Save and send test**

The test message appears in the channel right away (bold: "AutoPkg Win Wizard (PC name): 1 new result(s), 1 error(s)").

Optional: set the app's name, icon and colour under **Basic Information → Display Information**.
For more channels just add more webhooks (each webhook belongs to exactly one channel).

## Security

* **Anyone who knows the URL can post to the channel.** Don't paste it into tickets, chats or Git repos.
  Slack automatically revokes webhook URLs that show up publicly (e.g. on GitHub).
* AutoPkg Win Wizard stores the URL encrypted with DPAPI in `settings.json`. Leave the field empty = the stored URL is kept.
* URL compromised? Remove the webhook under *Incoming Webhooks* (**Remove**) and create a new one.

## Testing it yourself (without AutoPkg Win Wizard)

```powershell
$url  = 'https://hooks.slack.com/services/…'
$body = @{ text = "*Hello from AutoPkg Win Wizard*`nThe following new items were downloaded:`n  - download_path: C:\AutoPkg\Cache\Firefox.msi" } |
        ConvertTo-Json
Invoke-RestMethod -Uri $url -Method Post -ContentType 'application/json; charset=utf-8' `
    -Body ([Text.Encoding]::UTF8.GetBytes($body)) -UseBasicParsing
```

Expected: the response `ok`.

## What AutoPkg Win Wizard sends

```json
{ "text": "*AutoPkg Win Wizard (PC01): 1 new result(s)*\nThe following new items were downloaded:\n  - download_path: C:\\AutoPkg\\Cache\\…\\Firefox Setup 130.0.msi" }
```

A message is only sent when the matching condition under **When** is met (new results or errors).

## Troubleshooting

| Slack's response | Cause / fix |
|---|---|
| `invalid_token` / `403` | URL wrong or copied incompletely. |
| `no_service` / `404` | Webhook removed or app uninstalled. Create a new webhook. |
| `channel_is_archived` | Channel archived. Create a new webhook for an active channel. |
| `action_prohibited` | An admin has restricted posting – ask your Slack admin. |
| `invalid_payload` | Should not happen with AutoPkg Win Wizard; check the JSON of your own test. |
| Timeout | The PC must reach `hooks.slack.com` via HTTPS (proxy / firewall). |
