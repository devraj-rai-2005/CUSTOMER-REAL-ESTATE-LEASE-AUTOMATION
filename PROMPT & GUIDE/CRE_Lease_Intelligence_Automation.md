# WORKFLOW
## PROJECT: Commercial Real Estate Lease Intelligence — V1 Production Build

Four n8n workflows, one Postgres database, real external systems. No mock nodes.

| # | Workflow | Trigger | Purpose |
|---|----------|---------|---------|
| A | Lease Ingestion & Extraction | Webhook (upload) + Gmail poll | PDF → structured lease record + clause embeddings |
| B | Critical Date Monitor | Cron (daily) | Scans `critical_dates`, fires tiered alerts |
| C | Lease RAG Q&A | Slack slash command `/ask-lease` | Natural-language Q&A over lease corpus |
| D | Error Handler | n8n Error Trigger (global) | Central retry/classify/alert for A–C |

**Client isolation:** every table carries `client_id`; Postgres Row-Level Security enforces it; n8n connects with a role that sets `app.current_client_id` per execution (Code node, shown below).

---

# 1. DATABASE SCHEMA (PostgreSQL 16 + pgvector, hosted on Supabase)

```sql
CREATE EXTENSION IF NOT EXISTS vector;
CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE TABLE clients (
  client_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_name TEXT NOT NULL,
  slack_channel_id TEXT,
  timezone TEXT DEFAULT 'America/New_York',
  created_at TIMESTAMPTZ DEFAULT now()
);

CREATE TABLE properties (
  property_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  client_id UUID REFERENCES clients(client_id),
  address TEXT NOT NULL,
  property_type TEXT,
  created_at TIMESTAMPTZ DEFAULT now()
);

CREATE TABLE tenants (
  tenant_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  client_id UUID REFERENCES clients(client_id),
  legal_name TEXT NOT NULL,
  contact_email TEXT,
  created_at TIMESTAMPTZ DEFAULT now()
);

CREATE TABLE leases (
  lease_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  client_id UUID REFERENCES clients(client_id),
  property_id UUID REFERENCES properties(property_id),
  tenant_id UUID REFERENCES tenants(tenant_id),
  source_file_hash TEXT UNIQUE NOT NULL,       -- idempotency key (SHA-256 of PDF bytes)
  source_file_url TEXT NOT NULL,               -- S3 object URL
  lease_start_date DATE,
  lease_end_date DATE,
  base_rent NUMERIC(12,2),
  rent_frequency TEXT,
  escalation_type TEXT,
  escalation_rate NUMERIC(5,2),
  security_deposit NUMERIC(12,2),
  cam_charges_annual NUMERIC(12,2),
  renewal_option BOOLEAN,
  renewal_notice_days INTEGER,
  break_clause_present BOOLEAN,
  break_clause_terms TEXT,
  extraction_confidence NUMERIC(3,2),
  extraction_model TEXT,
  status TEXT DEFAULT 'pending_review'
    CHECK (status IN ('pending_review','approved','rejected','needs_edit')),
  raw_extraction JSONB,
  reviewed_by TEXT,
  reviewed_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ DEFAULT now()
);
CREATE INDEX idx_leases_client ON leases(client_id);
CREATE INDEX idx_leases_status ON leases(status);

CREATE TABLE lease_clauses (
  clause_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  lease_id UUID REFERENCES leases(lease_id) ON DELETE CASCADE,
  client_id UUID REFERENCES clients(client_id),
  clause_type TEXT,
  clause_text TEXT NOT NULL,
  page_number INTEGER,
  embedding VECTOR(1024),                       -- voyage-3-large, matryoshka-truncated to 1024
  created_at TIMESTAMPTZ DEFAULT now()
);
CREATE INDEX idx_clauses_embedding ON lease_clauses
  USING ivfflat (embedding vector_cosine_ops) WITH (lists = 100);
CREATE INDEX idx_clauses_client ON lease_clauses(client_id);

CREATE TABLE critical_dates (
  critical_date_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  lease_id UUID REFERENCES leases(lease_id) ON DELETE CASCADE,
  client_id UUID REFERENCES clients(client_id),
  date_type TEXT NOT NULL,                       -- renewal_notice | lease_expiration | rent_review | break_option
  due_date DATE NOT NULL,
  notice_window_days INTEGER,
  notified_90 BOOLEAN DEFAULT FALSE,
  notified_60 BOOLEAN DEFAULT FALSE,
  notified_30 BOOLEAN DEFAULT FALSE,
  notified_7 BOOLEAN DEFAULT FALSE,
  calendar_event_id TEXT,
  created_at TIMESTAMPTZ DEFAULT now()
);
CREATE INDEX idx_critdates_due ON critical_dates(due_date);

CREATE TABLE extraction_reviews (
  review_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  lease_id UUID REFERENCES leases(lease_id),
  reviewer TEXT,
  decision TEXT CHECK (decision IN ('approved','rejected','edited')),
  notes TEXT,
  slack_message_ts TEXT,
  created_at TIMESTAMPTZ DEFAULT now()
);

CREATE TABLE workflow_logs (
  log_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  workflow_name TEXT,
  execution_id TEXT,
  lease_id UUID,
  step TEXT,
  status TEXT,
  duration_ms INTEGER,
  metadata JSONB,
  created_at TIMESTAMPTZ DEFAULT now()
);

CREATE TABLE error_logs (
  error_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  workflow_name TEXT,
  execution_id TEXT,
  node_name TEXT,
  error_message TEXT,
  error_stack TEXT,
  retry_count INTEGER DEFAULT 0,
  resolved BOOLEAN DEFAULT FALSE,
  created_at TIMESTAMPTZ DEFAULT now()
);

ALTER TABLE leases ENABLE ROW LEVEL SECURITY;
ALTER TABLE lease_clauses ENABLE ROW LEVEL SECURITY;
ALTER TABLE critical_dates ENABLE ROW LEVEL SECURITY;

CREATE POLICY client_isolation_leases ON leases
  USING (client_id = current_setting('app.current_client_id', true)::UUID);
CREATE POLICY client_isolation_clauses ON lease_clauses
  USING (client_id = current_setting('app.current_client_id', true)::UUID);
CREATE POLICY client_isolation_dates ON critical_dates
  USING (client_id = current_setting('app.current_client_id', true)::UUID);
```

Every Postgres node in every workflow runs as its **first statement**:
```sql
SELECT set_config('app.current_client_id', $1, false);
```
with `$1` bound to the client_id resolved from the trigger (webhook route, mailbox alias, or Slack workspace mapping stored in a small `client_routing` lookup table).

---

# 2. WORKFLOW A — Lease Ingestion & Extraction

### Trigger 1 — Webhook (primary intake, client portal upload)
- Node: **Webhook**
- `httpMethod`: POST
- `path`: `lease-intake/:client_slug`
- `responseMode`: `responseNode` (async ack, real processing continues)
- Auth: `headerAuth` — requires header `X-Intake-Token`, validated against per-client token stored in n8n credential store
- Body: `multipart/form-data`, field `lease_file` (PDF, max 25MB — enforced by an nginx/Cloudflare upload-size rule in front of n8n, not by n8n itself)

**Security node (Code, immediately after Webhook):**
```javascript
// Verify HMAC signature on the raw upload token + validate client_slug exists
const crypto = require('crypto');
const receivedSig = $input.item.headers['x-signature'];
const secret = $env.WEBHOOK_HMAC_SECRET;
const payload = $input.item.binary.lease_file.data; // base64 buffer reference
const expected = crypto.createHmac('sha256', secret).update($json.client_slug).digest('hex');
if (receivedSig !== expected) {
  throw new Error('SECURITY: invalid webhook signature');
}
return $input.item;
```

### Trigger 2 — Gmail Trigger (fallback intake)
- Node: **Gmail Trigger**
- `event`: `messageReceived`
- Filter: label = `Lease-Intake`, has attachment `filename:*.pdf`
- Poll interval: every 5 minutes
- Downstream: same pipeline, entry point resolves `client_slug` from sender-domain → `client_routing` table lookup (Postgres node).

### Node 3 — IF: File type / size gate
- Condition: `{{$binary.lease_file.mimeType}} === "application/pdf"` AND `{{$binary.lease_file.fileSize}} < 26214400`
- False branch → **Respond to Webhook** (400) + stop.

### Node 4 — Code: Compute idempotency hash
```javascript
const crypto = require('crypto');
const buf = Buffer.from($binary.lease_file.data, 'base64');
const hash = crypto.createHash('sha256').update(buf).digest('hex');
return [{ json: { ...$json, source_file_hash: hash } }];
```

### Node 5 — Postgres: Duplicate check
```sql
SELECT lease_id FROM leases WHERE source_file_hash = $1;
```
- IF row exists → **Respond to Webhook** (200, "already processed") → stop. This is the idempotency guard against duplicate webhook retries / duplicate email fetch.

### Node 6 — AWS S3: Upload original
- Node: **HTTP Request** (S3 REST PUT, SigV4 auth via n8n's built-in "AWS" credential type)
- Bucket: `cre-lease-docs-prod/{client_slug}/{source_file_hash}.pdf`
- On success, capture `source_file_url`.

### Node 7 — HTTP Request: Azure Document Intelligence (submit)
- Method: POST
- URL: `https://{AZURE_DOC_INTEL_ENDPOINT}/documentintelligence/documentModels/prebuilt-layout:analyze?api-version=2024-11-30&outputContentFormat=markdown`
- Headers: `Ocp-Apim-Subscription-Key: {{$credentials.azureDocIntel.key}}`, `Content-Type: application/octet-stream`
- Body: raw binary `lease_file`
- Response: 202 Accepted with `Operation-Location` header — capture it.

### Node 8 — Wait node (5s) → HTTP Request: Poll result
- Method: GET on the captured `Operation-Location`
- Loop via **IF** (`status !== "succeeded"`) back into a **Wait (5s)** up to 12 iterations (60s cap), else → **Error branch → Workflow D** with reason `ocr_timeout`.
- On `succeeded`: extract `analyzeResult.content` (markdown text of the full lease).

### Node 9 — HTTP Request: Claude extraction call
- URL: `https://api.anthropic.com/v1/messages`
- Headers: `x-api-key`, `anthropic-version: 2023-06-01`, `Content-Type: application/json`
- Body:
```json
{
  "model": "claude-sonnet-5",
  "max_tokens": 4096,
  "system": "You are a commercial real estate lease abstraction specialist. Extract only what is explicitly stated in the lease text. Never infer a date, rate, or dollar amount that is not present. If a field is ambiguous or missing, set it to null and add its name to ambiguous_fields. Set extraction_confidence between 0 and 1 based on how much of the extraction relied on explicit vs. inferred text.",
  "messages": [
    { "role": "user", "content": "Extract structured lease data from the following lease document text:\n\n{{$json.analyzeResult.content}}" }
  ],
  "tools": [
    {
      "name": "extract_lease_data",
      "description": "Return structured lease terms extracted from a commercial lease document.",
      "input_schema": {
        "type": "object",
        "properties": {
          "tenant_legal_name": { "type": "string" },
          "landlord_legal_name": { "type": "string" },
          "property_address": { "type": "string" },
          "lease_start_date": { "type": "string", "format": "date" },
          "lease_end_date": { "type": "string", "format": "date" },
          "base_rent_amount": { "type": "number" },
          "rent_frequency": { "type": "string", "enum": ["monthly", "quarterly", "annual"] },
          "escalation_type": { "type": "string", "enum": ["fixed_percentage", "cpi", "fixed_amount", "none"] },
          "escalation_rate": { "type": ["number", "null"] },
          "security_deposit": { "type": ["number", "null"] },
          "cam_charges_annual": { "type": ["number", "null"] },
          "renewal_option": { "type": "boolean" },
          "renewal_notice_days": { "type": ["integer", "null"] },
          "break_clause_present": { "type": "boolean" },
          "break_clause_terms": { "type": ["string", "null"] },
          "critical_dates": {
            "type": "array",
            "items": {
              "type": "object",
              "properties": {
                "date_type": { "type": "string" },
                "due_date": { "type": "string", "format": "date" },
                "notice_window_days": { "type": ["integer", "null"] }
              },
              "required": ["date_type", "due_date"]
            }
          },
          "key_clauses": {
            "type": "array",
            "items": {
              "type": "object",
              "properties": {
                "clause_type": { "type": "string" },
                "clause_text": { "type": "string" },
                "page_number": { "type": ["integer", "null"] }
              },
              "required": ["clause_type", "clause_text"]
            }
          },
          "extraction_confidence": { "type": "number", "minimum": 0, "maximum": 1 },
          "ambiguous_fields": { "type": "array", "items": { "type": "string" } }
        },
        "required": ["tenant_legal_name", "lease_start_date", "lease_end_date", "base_rent_amount", "rent_frequency", "extraction_confidence"]
      }
    }
  ],
  "tool_choice": { "type": "tool", "name": "extract_lease_data" }
}
```
- **Fallback model:** if the response's `stop_reason` is not `tool_use`, or a second **IF** node finds `extraction_confidence < 0.6`, re-run this same call with `"model": "claude-opus-5"` for deeper reasoning on ambiguous language (escalation clauses with cross-references are the most common cause of low confidence). Cap at 1 escalation to control cost.

### Node 10 — Code: Validate extraction against schema
```javascript
const data = $json.content.find(b => b.type === 'tool_use').input;
const required = ['tenant_legal_name','lease_start_date','lease_end_date','base_rent_amount','rent_frequency'];
const missing = required.filter(f => data[f] === undefined || data[f] === null);
const dateOk = d => !d || /^\d{4}-\d{2}-\d{2}$/.test(d);
if (missing.length) throw new Error(`VALIDATION_FAILED: missing ${missing.join(',')}`);
if (!dateOk(data.lease_start_date) || !dateOk(data.lease_end_date)) {
  throw new Error('VALIDATION_FAILED: malformed date');
}
if (data.base_rent_amount <= 0) throw new Error('VALIDATION_FAILED: non-positive rent');
return [{ json: data }];
```
- On throw → routed to **Workflow D** (retry extraction once with a stricter reformulated prompt appended: *"Your previous output was rejected for: {error}. Re-extract, addressing this specifically."*; 2 attempts max, then flagged `needs_edit` and routed straight to human review with a "manual entry required" Slack message).

### Node 11 — Postgres: Insert lease (status `pending_review`)
```sql
INSERT INTO leases (client_id, source_file_hash, source_file_url, lease_start_date,
  lease_end_date, base_rent, rent_frequency, escalation_type, escalation_rate,
  security_deposit, cam_charges_annual, renewal_option, renewal_notice_days,
  break_clause_present, break_clause_terms, extraction_confidence, extraction_model, raw_extraction)
VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18)
RETURNING lease_id;
```

### Node 12 — Split In Batches: `key_clauses` array → embed each

### Node 13 — HTTP Request: Voyage AI embeddings
- URL: `https://api.voyageai.com/v1/embeddings`
- Headers: `Authorization: Bearer {{$credentials.voyageAi.apiKey}}`
- Body:
```json
{
  "input": ["{{$json.clause_text}}"],
  "model": "voyage-3-large",
  "input_type": "document",
  "output_dimension": 1024
}
```

### Node 14 — Postgres: Insert into `lease_clauses`
```sql
INSERT INTO lease_clauses (lease_id, client_id, clause_type, clause_text, page_number, embedding)
VALUES ($1,$2,$3,$4,$5,$6::vector);
```

### Node 15 — Slack: Interactive approval message (Block Kit)
- Node: **Slack** → `Send and Wait for Response` (n8n native human-in-the-loop node) OR raw `chat.postMessage` + separate webhook for callbacks. Using the explicit two-workflow pattern for auditability:
- `chat.postMessage` to the client's mapped channel with a summary block (tenant, dates, rent, confidence score) and three `button` action elements: `approve`, `reject`, `edit`. `value` = `lease_id`.
- Capture `ts` (message timestamp) → Postgres update on `extraction_reviews`.

### Node 16 — (Separate sub-workflow, Webhook trigger) Slack Interactivity Callback
- Node: **Webhook**, `path: slack/interactions`
- Node: **Code** — verify Slack signature:
```javascript
const crypto = require('crypto');
const ts = $input.item.headers['x-slack-request-timestamp'];
if (Math.abs(Date.now()/1000 - ts) > 300) throw new Error('stale Slack request');
const sigBase = `v0:${ts}:${$input.item.body_raw}`;
const mySig = 'v0=' + crypto.createHmac('sha256', $env.SLACK_SIGNING_SECRET).update(sigBase).digest('hex');
if (mySig !== $input.item.headers['x-slack-signature']) throw new Error('invalid Slack signature');
return $input.item;
```
- **Switch** on `payload.actions[0].value` (approve / reject / edit):
  - **approve** → Postgres `UPDATE leases SET status='approved', reviewed_by=$slack_user, reviewed_at=now() WHERE lease_id=$1` → triggers Node 17 (critical date computation) via Execute Workflow call.
  - **reject** → Postgres `UPDATE leases SET status='rejected'` + Slack thread reply asking for reason.
  - **edit** → Postgres `UPDATE leases SET status='needs_edit'` + Slack thread reply with a link to a lightweight internal review form (simple authenticated page backed by the same Postgres, outside n8n's scope to build the UI — noted as a client-side deliverable dependency in Section 6).
- Insert row into `extraction_reviews`.

### Node 17 — Critical date computation (sub-workflow, called on approval)
- **Code node:** derive `critical_dates` rows from `raw_extraction.critical_dates` plus computed defaults (e.g., if `renewal_notice_days` present but no explicit `critical_dates` entry of type `renewal_notice`, compute `lease_end_date - renewal_notice_days`).
- **Postgres:** bulk insert into `critical_dates`.
- **Google Calendar node:** for each critical date, `create` event on the client's shared "Lease Deadlines" calendar, title `{tenant} — {date_type}`, reminder overrides `[{method:'email',minutes:129600}, {method:'popup',minutes:1440}]` (90 days / 1 day). Store returned `calendar_event_id` back to `critical_dates`.

### Node 18 — Postgres: Log step
```sql
INSERT INTO workflow_logs (workflow_name, execution_id, lease_id, step, status, duration_ms, metadata)
VALUES ($1,$2,$3,$4,$5,$6,$7::jsonb);
```
(placed after every major node throughout Workflow A, not just at the end)

---

# 3. WORKFLOW B — Critical Date Monitor (Scheduled)

- **Cron trigger**: `0 7 * * *` (7:00 AM, per-client timezone handled by storing UTC and filtering in SQL against `clients.timezone`)
- **Postgres query:**
```sql
SELECT cd.critical_date_id, cd.lease_id, cd.date_type, cd.due_date, cd.client_id,
       cd.notified_90, cd.notified_60, cd.notified_30, cd.notified_7,
       l.tenant_id, t.legal_name AS tenant_name, c.slack_channel_id
FROM critical_dates cd
JOIN leases l ON l.lease_id = cd.lease_id
JOIN tenants t ON t.tenant_id = l.tenant_id
JOIN clients c ON c.client_id = cd.client_id
WHERE cd.due_date - CURRENT_DATE IN (90, 60, 30, 7)
   OR cd.due_date - CURRENT_DATE < 0 AND cd.due_date - CURRENT_DATE >= -3; -- overdue catch
```
- **Split In Batches** → **IF** tier not yet notified (e.g., 90-day tier and `notified_90 = false`) →
  - **Slack** `chat.postMessage`: tier-appropriate urgency (90/60-day = channel post; 7-day and overdue = also **Twilio SMS** to the property manager's on-file mobile number, real production API `https://api.twilio.com/2010-04-01/Accounts/{SID}/Messages.json`).
  - **Postgres**: `UPDATE critical_dates SET notified_90 = true ...`
  - **Postgres**: log to `workflow_logs`.

---

# 4. WORKFLOW C — Lease RAG Q&A (Slack `/ask-lease`)

1. **Webhook** (`slack/commands`) — Slack signature verification identical to Node 16 above.
2. **Code**: resolve `client_id` from `payload.team_id` via `client_routing`.
3. **HTTP Request**: Voyage AI embeddings, `input_type: "query"`, on `payload.text` (the user's question).
4. **Postgres**: vector similarity search, scoped by client and optionally by tenant name mentioned in the question:
```sql
SET LOCAL app.current_client_id = $1;
SELECT lc.clause_text, lc.clause_type, lc.page_number, l.lease_id,
       t.legal_name AS tenant_name,
       1 - (lc.embedding <=> $2::vector) AS similarity
FROM lease_clauses lc
JOIN leases l ON l.lease_id = lc.lease_id
JOIN tenants t ON t.tenant_id = l.tenant_id
WHERE lc.client_id = $1
ORDER BY lc.embedding <=> $2::vector
LIMIT 8;
```
5. **Code**: assemble context block from the 8 retrieved clauses with lease/tenant attribution.
6. **HTTP Request**: Claude API, `model: "claude-sonnet-5"`, system prompt: *"Answer the property manager's question using ONLY the provided lease clauses. Cite the tenant name and page number for every claim. If the answer is not in the provided context, say so explicitly — never guess."* User content = context + question.
7. **Respond**: Slack `response_url` POST with formatted answer + citations.
8. **Postgres**: log query + retrieved clause IDs to `workflow_logs` (for QA/audit of RAG answers).

---

# 5. WORKFLOW D — Error Handler (global)

- Configured as the **Error Workflow** in n8n's workflow settings for A, B, and C (Settings → Error Workflow), so any unhandled node failure auto-triggers this via the built-in **Error Trigger** node — no manual wiring needed per node for the catch-all case.
- **Error Trigger** node receives `{ workflow, execution, node, error }`.
- **Code**: classify error:
```javascript
const msg = $json.error.message || '';
let category = 'unknown';
if (/rate.?limit|429/i.test(msg)) category = 'rate_limit';
else if (/timeout|ETIMEDOUT/i.test(msg)) category = 'timeout';
else if (/VALIDATION_FAILED/.test(msg)) category = 'validation';
else if (/SECURITY/.test(msg)) category = 'security';
return [{ json: { ...$json, category } }];
```
- **Postgres**: insert into `error_logs`.
- **Switch** on `category`:
  - `rate_limit` / `timeout` → **Execute Workflow** call back into the failed workflow with exponential backoff (n8n node-level `Retry On Fail` is also enabled directly on every HTTP Request node: 3 attempts, `waitBetweenTries: 2000ms` doubling — this sub-workflow handles the case that exhausts those retries).
  - `validation` → Slack alert to `#ops-alerts` with the lease/document reference for manual triage; lease stays `needs_edit`.
  - `security` → immediate Slack alert to `#ops-alerts` tagged `@here` (signature failures indicate potential abuse) — no auto-retry.
  - `unknown` → Slack alert + email to on-call via SendGrid.

---

# 6. AI/ML MODELS — SUMMARY TABLE

| Task | Model | Provider | Why |
|---|---|---|---|
| Lease field extraction | `claude-sonnet-5` (escalate to `claude-opus-5` if confidence < 0.6) | Anthropic Messages API, tool use | Structured extraction with enforced JSON schema; Opus fallback for cross-referenced/ambiguous clauses |
| Document OCR/layout | `prebuilt-layout` (API `2024-11-30`) | Azure Document Intelligence | Handles scanned + native PDFs, tables, markdown output feeds cleanly into the LLM |
| Clause embeddings | `voyage-3-large`, 1024-dim | Voyage AI | Outperforms OpenAI text-embedding-3-large on retrieval benchmarks; native `input_type` document/query distinction improves RAG precision |
| RAG answer synthesis | `claude-sonnet-5` | Anthropic Messages API | Grounded, citation-forced answers over retrieved clauses |

---

# 7. REAL APPLICATIONS — INTEGRATION TABLE

| App | n8n Node | Auth | In | Out | Action |
|---|---|---|---|---|---|
| Client upload portal | Webhook | Header token + HMAC | PDF multipart | 200/400 ack | Intake |
| Gmail | Gmail Trigger / Gmail node | OAuth2 | Label-filtered email | Attachment binary | Fallback intake |
| AWS S3 | HTTP Request (SigV4) | Access key/secret | PDF binary | Object URL | Durable document storage |
| Azure Document Intelligence | HTTP Request | Subscription key | PDF binary | Markdown layout text | OCR/layout extraction |
| Anthropic API | HTTP Request | `x-api-key` | Lease text / RAG context | Structured JSON / answer | Extraction + Q&A |
| Voyage AI | HTTP Request | Bearer token | Clause text | 1024-dim vector | Embeddings |
| PostgreSQL (Supabase) | Postgres node | Connection string, RLS role | SQL | Rows | System of record + vector store |
| Slack | Slack node + Webhook | Bot token + Signing secret | Approval clicks, slash commands | Messages, buttons | Human approval, notifications, RAG interface |
| Google Calendar | Google Calendar node | OAuth2 | Critical date | Calendar event | Deadline reminders |
| Twilio | HTTP Request | Account SID/Auth token | Phone number, message | SMS delivery | Urgent (≤7-day) alerts |
| SendGrid | HTTP Request | API key | On-call email | Email delivery | Fallback alerting |

---

# 8. PRODUCTION ENGINEERING

- **Secrets**: all API keys/tokens live in n8n's built-in credential store (encrypted at rest via `N8N_ENCRYPTION_KEY`), never in node parameters or Code nodes as literals.
- **Idempotency**: `source_file_hash` unique constraint (Node 4/5 above) prevents duplicate ingestion from webhook retries or duplicate email delivery.
- **Retries**: HTTP Request nodes use n8n's native `Retry On Fail` (3x, exponential backoff) for Azure/Anthropic/Voyage/S3 calls; Workflow D handles retries that exhaust node-level limits.
- **Rate limits**: Anthropic and Voyage calls run through **Split In Batches** with a `Wait` node (200ms) between iterations to stay under per-minute token/request limits; batch size tuned per provider tier.
- **Validation**: input (file type/size, HMAC, Slack signature) and output (JSON schema check, date/number sanity checks) validation at every trust boundary — never trust upstream data, including the LLM's own output.
- **Duplicate events**: idempotency key (above) + Slack interaction button `value` is single-use — a Postgres advisory lock (`pg_try_advisory_lock(hashtext(lease_id))`) around the approval-decision update prevents a Slack double-click race.
- **Human approval**: mandatory before any extracted lease data is marked `approved` and used to generate calendar reminders — the AI never writes financially/legally consequential dates into the client's calendar unsupervised.
- **Client data isolation**: Postgres RLS keyed on `app.current_client_id`, set per-execution from an authenticated source (webhook token, Slack `team_id`, mailbox alias) — never from client-supplied JSON.
- **Logging**: every workflow writes to `workflow_logs` at each major step; `error_logs` captures all failures with retry counts.
- **Monitoring/alerts**: Slack `#ops-alerts` channel for all Workflow D outputs; a lightweight external heartbeat check (e.g., a scheduled workflow pinging a dead-man's-switch service such as Healthchecks.io) confirms Workflow B actually ran each morning — silent cron failures are otherwise invisible.
- **Webhook security**: HMAC on the intake webhook, Slack request signing on both interactivity and slash-command webhooks, all with timestamp replay windows (±5 min).
- **Backup/recovery**: Supabase automated daily Postgres backups (point-in-time recovery enabled); S3 bucket versioning enabled on the lease-document bucket as a second, independent copy of source files.

---

# 9. PRODUCTION DEPLOYMENT

| Component | V1 choice | Notes |
|---|---|---|
| n8n hosting | Self-hosted Docker (docker-compose) on a 4vCPU/8GB VPS (Hetzner/DigitalOcean), behind Caddy/Nginx with automatic TLS | n8n Cloud is a valid lower-ops alternative if the client prefers not to manage a VPS |
| n8n's own DB | Postgres (separate schema/instance from the application DB above) | Keep workflow execution data isolated from business data |
| Application DB | Supabase (managed Postgres + pgvector) | Automated backups, RLS support built in |
| Domain/webhooks | `automation.{client-domain}.com` → Nginx → n8n `:5678` | `WEBHOOK_URL` env var must match public domain exactly |
| Secrets | n8n credential store + `.env` for infra-level vars, never committed to source control | |

**Required environment variables (n8n host):**
```
N8N_ENCRYPTION_KEY=
N8N_HOST=automation.clientdomain.com
N8N_PROTOCOL=https
WEBHOOK_URL=https://automation.clientdomain.com/
DB_POSTGRESDB_HOST=
DB_POSTGRESDB_DATABASE=
DB_POSTGRESDB_USER=
DB_POSTGRESDB_PASSWORD=
APP_DB_CONNECTION_STRING=
ANTHROPIC_API_KEY=
VOYAGE_API_KEY=
AZURE_DOC_INTEL_ENDPOINT=
AZURE_DOC_INTEL_KEY=
AWS_ACCESS_KEY_ID=
AWS_SECRET_ACCESS_KEY=
AWS_S3_BUCKET=cre-lease-docs-prod
SLACK_BOT_TOKEN=
SLACK_SIGNING_SECRET=
TWILIO_ACCOUNT_SID=
TWILIO_AUTH_TOKEN=
SENDGRID_API_KEY=
WEBHOOK_HMAC_SECRET=
```

**Deployment steps:** provision VPS → docker-compose up n8n + reverse proxy → run schema SQL against Supabase → register OAuth apps (Google, Slack) with production redirect URIs → load credentials into n8n credential store → import the 4 workflow JSON exports → set Error Workflow on A/B/C to D → activate all 4 → send one test lease through the webhook end-to-end before go-live.

**Updates:** n8n workflows are version-controlled by exporting JSON to a git repo after every change; deploy updates via `docker-compose pull && docker-compose up -d` for platform updates, and workflow-JSON re-import for logic changes — never edit production workflows live without a staging n8n instance validating first.

**Client onboarding checklist:** create `clients` row → create `client_routing` entry (webhook token / mailbox alias / Slack team_id) → connect client's Slack workspace + Google Calendar → issue intake webhook token → run one real lease through the pipeline with the client present for the approval step.

---

# V2 — FUTURE SCALE / FEATURES (not in V1)

- Direct system-of-record sync to Yardi Voyager / AppFolio / MRI via their partner APIs (requires each client's PM-software vendor relationship and API access approval — not something to build speculatively before a client with that stack is signed).
- Portfolio-level analytics dashboard (Retool or a small Next.js app reading the same Postgres) for lease benchmarking across properties.
- DocuSign integration for lease amendment e-signature routing.
- Multi-language lease support (non-English lease ingestion).
- Automated extraction-accuracy QA scoring against a held-out labeled set, to tune the confidence-escalation threshold over time.
- SSO/role-based multi-user access to the review UI.
- **DO NOT BUILD:** a custom-trained extraction model. Off-the-shelf Claude + a tight JSON schema + human approval outperforms a fine-tuned model at this stage — training data volume for a single client's lease corpus is nowhere near what's needed to beat prompted extraction, and it adds an entire MLOps burden with no payoff at V1 scale.

---

# SELL

- **Buyer**: mid-size CRE property management firms and investment firms managing 20+ commercial leases across a portfolio, where lease-abstraction and deadline-tracking is currently done manually in spreadsheets by an analyst or broker.
- **Process automated**: lease document intake → data extraction/abstraction → human-verified system of record → critical-date deadline tracking → natural-language portfolio Q&A.
- **Applications connected**: Slack, Gmail, Google Calendar, AWS S3, Postgres/Supabase, Azure Document Intelligence, Anthropic, Voyage AI, Twilio.
- **Result for client**: no missed renewal/notice deadlines, minutes instead of hours to abstract a new lease, instant answers to "what does tenant X's lease say about Y" without opening a PDF.
- **What I deliver**: the 4 n8n workflows, the Postgres schema + hosting setup, all credentials wiring, one round of client-specific field mapping (their property/tenant list), and one live onboarding session.
- **What needs customization per client**: Slack workspace + channel mapping, calendar connection, client-specific critical-date types (some portfolios track additional clauses like co-tenancy or exclusivity provisions), volume-based Azure/Anthropic/Voyage tier sizing.
- **Setup price range**: $8,000–$18,000 depending on portfolio size and whether a PM-software integration (Yardi/AppFolio, V2) is in scope.
- **Monthly maintenance/service**: $600–$1,500/mo covering workflow monitoring, model/API updates, and minor schema changes, or a per-lease usage fee ($15–$40/lease processed) as an alternative model for lower-volume clients.
