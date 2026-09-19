# WORKFLOW 1 EXECUATION

# WEBHOOK TESTING IN POWERSHELL

```
curl.exe -X POST "https://frostily-science-degrading.ngrok-free.dev/webhook-test/17ebeaba-b8a7-4fcc-b869-a3fc24ceaa14/lease-intake/acme-corp" -H "x-signature: 1bd7706dcfbd1bbdfa1494ea4eef13a96837ca7cb0065be79cb7f58d975fb949" -F "lease_file=@D:\AUTOMATION\N8N PROJECTS\PROJECT 004\test.pdf;type=application/pdf"
```

### Quick Deployment Checklist for Any New Client

| **Step** | **Action**                                                                               | **Verification**                           |
| -------------- | ---------------------------------------------------------------------------------------------- | ------------------------------------------------ |
| **1**    | Run the script from the "Query Workflow" folder workflow_1.sq  in the new Supabase SQL Editor | All 4 tables created;`vector`extension enabled |
| **2**    | Copy the new Supabase Postgres Connection String                                               | Paste credentials into n8n`Postgres account`   |
| **3**    | Add Voyage AI & Gemini API Keys in n8n                                                         | Ready to run workflows 1                         |

# WORKFLOW 2 EXECUTION

## For Invoking the workflow testing paste this in the terminal.

```
$timestamp = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds().ToString()

$payloadJson = @{
    type = "block_actions"
    user = @{
        id = "U0BVDFB8QT0"
        username = "test_reviewer"
        name = "test_reviewer"
    }
    channel = @{
        id = "C0C1NUXNASG"
    }
    message = @{
        ts = "1789360397.227829"
    }
    response_url = "https://hooks.slack.com/actions/test"
    actions = @(
        @{
            action_id = "approve"
            value = "5ffd9bca-461b-43ab-a536-502ebc0bdb67"
            type = "button"
        }
    )
} | ConvertTo-Json -Compress -Depth 10

$headers = @{
    "Content-Type" = "application/x-www-form-urlencoded"
    "x-slack-request-timestamp" = $timestamp
    "x-slack-signature" = "test"
}

$body = "payload=" + [System.Uri]::EscapeDataString($payloadJson)

Invoke-RestMethod -Uri "https://frostily-science-degrading.ngrok-free.dev/webhook-test/slack/interactions" -Method Post -Headers $headers -Body $body
```

# Workflow 3 is Running at 7:00 AM

# WORKFLOW 4 EXECUTION For Testing in the Terminal

```
# --- CONFIGURATION ---
$WebhookUrl = "https://frostily-science-degrading.ngrok-free.dev/webhook-test/slack/commands"
$SlackSigningSecret = "e42e861270daeb2c8daddb53780662f8"

# --- SIMULATE SLACK SLASH COMMAND BODY ---
$Body = "team_id=T0C0VKJK9L0&user_id=U0BVDFB8QT0&command=%2Flease-qa&text=What+is+the+renewal+notice+window+for+Acme+Corp%3F&response_url=https%3A%2F%2Fhttpbin.org%2Fpost"

# --- COMPUTE HMAC-SHA256 SIGNATURE ---
$Timestamp = [int][double]::Parse((Get-Date -UFormat %s))
$SigBase = "v0:$Timestamp`:$Body"

$Hmac = New-Object System.Security.Cryptography.HMACSHA256
$Hmac.Key = [System.Text.Encoding]::UTF8.GetBytes($SlackSigningSecret)
$HashBytes = $Hmac.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($SigBase))
$Signature = "v0=" + [BitConverter]::ToString($HashBytes).Replace("-", "").ToLower()

# --- HEADERS ---
$Headers = @{
    "Content-Type"              = "application/x-www-form-urlencoded"
    "x-slack-request-timestamp" = "$Timestamp"
    "x-slack-signature"         = $Signature
}

# --- SEND REQUEST ---
Invoke-RestMethod -Uri $WebhookUrl -Method Post -Headers $Headers -Body $Body
```

# IN THE SLACK CHANNEL FOR ASKING ANY QUESTION

```
/lease-qa What is the renewal notice window for Acme Corp?
```
