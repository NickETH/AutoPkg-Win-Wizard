# Microsoft Teams: setting up a webhook for AutoPkg Win Wizard

AutoPkg Win Wizard posts the result of a run to a Teams channel as an **Adaptive Card**.
For that you need a **webhook URL from a workflow** (Power Automate). The old
"Office 365 Connectors / Incoming Webhook" are being retired by Microsoft and are not needed.

## Requirements

* You are a member of the team and may post in the channel.
* Your organisation allows the **Workflows** app in Teams (if you get errors, ask IT).

## Step by step

1. **Open Teams** and go to the channel you want (e.g. *IT → Software packages*).
2. Next to the channel name click **••• (More options)** → **Workflows**.
3. Search for the template
   **"Post to a channel when a webhook request is received"** and click it.
4. Enter a name, e.g. `AutoPkg Win Wizard`. Check that your account shows a green tick under the connection → **Next**.
5. Choose the **team** and **channel** → **Add workflow**.
6. Teams now shows the **webhook URL** (usually starts with `https://prod-…logic.azure.com/…` or
   `https://…environment.api.powerplatform.com/…`). Use the copy icon to **copy the whole URL** → **Done**.
7. In **AutoPkg Win Wizard → Notifications**:
   * tick **Send to Teams (Adaptive Card)**
   * paste the URL into the **Webhook-URL** field
   * click **Save and send test**

A few seconds later a card "AutoPkg Win Wizard (PC name): 1 new result(s), 1 error(s)" with a sample download
and a sample error appears in the channel. That is the test message.

> The message is posted on behalf of the account that owns the workflow ("Name via Workflows").
> If that person leaves the company, the workflow stops working. For production use, create the workflow
> with a team or service account or add more owners
> (Teams → Apps → Workflows → workflow → Edit → Owners).

## Security

* The URL contains a signature (`sig=…`). **Anyone who knows the URL can post to the channel.**
  Don't paste it into tickets, chats or Git repos.
* AutoPkg Win Wizard stores the URL encrypted with DPAPI in `settings.json` (readable only by your Windows account on this PC).
  The field stays empty after saving. Leave it empty = the stored URL is kept.
* URL compromised? Delete the workflow in Teams and create a new one.

## Testing it yourself (without AutoPkg Win Wizard)

In PowerShell (insert your URL):

```powershell
$url = 'https://…'   # webhook URL from step 6
$card = @{
    type        = 'message'
    attachments = @(@{
        contentType = 'application/vnd.microsoft.card.adaptive'
        content     = @{
            '$schema' = 'http://adaptivecards.io/schemas/adaptive-card.json'
            type      = 'AdaptiveCard'
            version   = '1.4'
            body      = @(
                @{ type = 'TextBlock'; text = 'Hello from AutoPkg Win Wizard'; weight = 'Bolder'; size = 'Medium' }
                @{ type = 'FactSet'; facts = @(@{ title = 'download_path'; value = 'C:\AutoPkg\Cache\Firefox.msi' }) }
            )
        }
    })
} | ConvertTo-Json -Depth 20
Invoke-WebRequest -Uri $url -Method Post -ContentType 'application/json; charset=utf-8' `
    -Body ([Text.Encoding]::UTF8.GetBytes($card)) -UseBasicParsing | Select-Object StatusCode
```

Expected: `StatusCode 202` (accepted). The card appears a few seconds later.

## What AutoPkg Win Wizard sends

* Title: `AutoPkg Win Wizard (<PC>): <n> new result(s), <n> error(s)`
* for each section of the AutoPkg report (e.g. *The following new items were downloaded*) a heading
  and one FactSet table per entry (e.g. `download_path`, `version`)
* errors in red with recipe name and message

A message is only sent when the matching condition under **When** is met (new results or errors).

## Troubleshooting

| Message / behaviour | Cause / fix |
|---|---|
| `401` / `DirectApiAuthorizationRequired` | URL copied incompletely (the `sig=` part is missing). Copy it again. |
| `404` | Workflow deleted or turned off. Create a new one. |
| `202`, but no message in the channel | In Teams → **Workflows** → open the workflow → check the **run history**. Common causes: no permission in the channel, or the account's connection has expired. |
| Template not available | The Workflows app is blocked in your organisation – ask IT / the Teams admin. |
| Proxy / firewall errors | The PC must reach `*.logic.azure.com` or `*.api.powerplatform.com` via HTTPS. |
