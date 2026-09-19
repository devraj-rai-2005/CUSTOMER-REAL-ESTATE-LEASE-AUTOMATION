
# 🏢 Commercial Real Estate Lease Intelligence Platform

An **AI-powered commercial real estate lease automation platform built with n8n** that automates lease document ingestion, lease-term extraction, human review, critical-date monitoring, semantic search, and Slack-based Q&A.

The platform combines **n8n, Supabase/PostgreSQL, pgvector, Voyage AI, Google Gemini, and Slack** to create an automated workflow for managing and querying commercial lease information.

---

## 🎯 Problem

Commercial real estate teams often manage large numbers of lease agreements containing important information such as:

* Lease commencement and expiration dates
* Renewal options
* Notice periods
* Tenant information
* Property and unit details
* Critical contractual dates
* Operational clauses

Manually extracting and monitoring these details can lead to:

* Missed lease deadlines
* Time-consuming document review
* Difficult document searching
* Repetitive administrative work
* Lack of centralized audit information
* Delayed access to lease information

This project automates these processes using **n8n as the workflow orchestration layer**.

---

# 💡 Solution

The platform provides an automated pipeline:

```text
                 ┌─────────────────────┐
                 │   Lease PDF Upload   │
                 └──────────┬──────────┘
                            │
                            ▼
                 ┌─────────────────────┐
                 │   n8n Ingestion     │
                 │      Workflow       │
                 └──────────┬──────────┘
                            │
                ┌───────────┴───────────┐
                │                       │
                ▼                       ▼
        Document Extraction       Metadata Extraction
                │                       │
                └───────────┬───────────┘
                            │
                            ▼
                  ┌──────────────────┐
                  │  Google Gemini   │
                  │  Structured Data │
                  └────────┬─────────┘
                           │
                           ▼
                  ┌──────────────────┐
                  │   Voyage AI      │
                  │   Embeddings     │
                  └────────┬─────────┘
                           │
                           ▼
                  ┌──────────────────┐
                  │ Supabase +       │
                  │ PostgreSQL       │
                  │ + pgvector       │
                  └────────┬─────────┘
                           │
             ┌─────────────┼─────────────┐
             │             │             │
             ▼             ▼             ▼
        Slack Review   Date Monitor   RAG Q&A
             │             │             │
             └─────────────┼─────────────┘
                           ▼
                     Slack Interface
```

---

# 🏗️ Architecture

### Core Technologies

| Component           | Technology                      | Purpose                                  |
| ------------------- | ------------------------------- | ---------------------------------------- |
| Workflow Automation | **n8n**                   | Workflow orchestration                   |
| Database            | **Supabase / PostgreSQL** | Structured lease data                    |
| Vector Database     | **pgvector**              | Semantic clause search                   |
| Embeddings          | **Voyage AI**             | Lease clause embeddings                  |
| LLM                 | **Google Gemini**         | Information extraction and RAG responses |
| Communication       | **Slack**                 | Human review and Q&A                     |
| API Integration     | **REST APIs / Webhooks**  | External service communication           |

---

# 🔄 Automation Workflows

The system is divided into five n8n workflows.

## 1. Lease Ingestion

**Workflow:** `1_Lease_Ingestion`

**Trigger:** Webhook / file upload

The workflow processes incoming lease documents and extracts relevant information.

### Pipeline

```text
Lease PDF
   ↓
n8n Webhook
   ↓
Document Processing
   ↓
Gemini Extraction
   ↓
Structured Lease Data
   ↓
Voyage AI Embeddings
   ↓
Supabase
```

### Extracted information can include:

* Client
* Tenant
* Property
* Unit
* Lease commencement date
* Lease expiration date
* Critical dates
* Clause information

Lease clauses are converted into vector embeddings and stored in PostgreSQL using `pgvector`.

---

# 2. Slack Interactive Approval

**Workflow:** `2_Slack_Interactive_Approval`

**Trigger:** Slack interactive webhook

After lease information is processed, property managers can review the extracted information directly through Slack.

Example workflow:

```text
Lease Extraction
       ↓
Slack Review
       ↓
┌───────────────┐
│ Approve       │
│ Flag Review   │
└───────┬───────┘
        ↓
Supabase Update
```

The workflow records review information such as:

* Review status
* Reviewer
* Review timestamp

This creates a human-in-the-loop step before lease information is treated as reviewed.

---

# 3. Daily Lease Expiry Monitor

**Workflow:** `3_Daily_Lease_Expiry_Monitor`

**Trigger:** Cron

The workflow periodically checks upcoming critical lease dates.

Configured monitoring windows:

```text
180 days
   ↓
90 days
   ↓
60 days
   ↓
30 days
```

When a relevant milestone is detected, n8n sends an alert to the configured Slack channel.

Example:

```text
🚨 Lease Milestone Alert

Tenant: Acme Corp
Property: Acme Retail Center

Event:
Lease Expiration

Date:
2027-03-15

Days Remaining:
180

Action:
Review upcoming lease requirements.
```

Notification tracking columns prevent the same milestone from being repeatedly processed.

---

# 4. Lease RAG Q&A

**Workflow:** `4_Lease_RAG_Q&A`

**Trigger:** Slack Slash Command

Users can query lease information directly from Slack:

```text
/lease-qa What is the renewal notice period for Acme Corp?
```

### RAG Pipeline

```text
Slack Question
      ↓
n8n Webhook
      ↓
Identify Client / Tenant
      ↓
Voyage AI Embedding
      ↓
pgvector Similarity Search
      ↓
Relevant Lease Clauses
      ↓
Google Gemini
      ↓
Grounded Answer
      ↓
Slack Response
```

The response includes the relevant lease page where available.

Example:

```text
Acme Corp Retail must provide written notice
to the Landlord not less than 180 days prior
to the Lease Expiration Date.

Source:
Acme Corp Retail Lease — Page 4
```

The objective is to keep answers grounded in the stored lease content rather than relying only on the LLM's general knowledge.

---

# 5. Centralized Error Handler

**Workflow:** `5_Centralized_Error_Handler`

**Trigger:** n8n Error Trigger

Instead of handling failures independently inside every workflow, the project uses a centralized error workflow.

```text
Workflow 1 ─┐
Workflow 2 ─┤
Workflow 3 ─┼──► Centralized Error Handler
Workflow 4 ─┘
                     │
                     ├──► Error Classification
                     │
                     ├──► Supabase error_logs
                     │
                     └──► Slack Alert
```

The system can categorize operational failures such as:

* `rate_limit`
* `timeout`
* `validation`
* `security`
* `unknown`

This provides a central location for monitoring workflow failures.

---

# 🗄️ Database Architecture

The project uses **Supabase PostgreSQL** with the `pgvector` extension.

## Database Tables

### `clients`

Stores client information.

```text
id
name
created_at
```

---

### `tenants`

Stores tenant information associated with clients.

```text
tenant_id
client_id
legal_name
created_at
```

---

### `leases`

Stores structured lease metadata.

```text
lease_id
client_id
tenant_id
property_name
unit_number
commencement_date
expiration_date
status
reviewed_by
reviewed_at
created_at
```

---

### `critical_dates`

Stores important lease milestones.

```text
date_id
lease_id
client_id
event_type
event_date
notice_days_required
notified_180
notified_90
notified_60
notified_30
created_at
```

---

### `lease_clauses`

Stores searchable lease clauses and their embeddings.

```text
clause_id
lease_id
client_id
clause_type
clause_text
page_number
embedding
created_at
```

The `embedding` column uses:

```text
vector(1024)
```

and an HNSW index is used for vector similarity search.

---

### `client_routing`

Maps Slack workspaces to clients.

```text
routing_id
slack_team_id
client_id
created_at
```

This provides tenant/client routing for Slack-based interactions.

---

### `workflow_logs`

Stores workflow execution information.

```text
log_id
workflow_name
execution_id
step
status
metadata
created_at
```

---

### `error_logs`

Stores centralized workflow errors.

```text
error_id
workflow_name
execution_id
node_name
error_message
error_stack
created_at
```

---

# 🔐 Slack Configuration

Create a Slack application from:

[Slack API Apps](https://api.slack.com/apps?utm_source=chatgpt.com)

## Slash Command

Create:

```text
/lease-qa
```

Request URL:

```text
https://<YOUR_N8N_DOMAIN>/webhook/slack/commands
```

## Interactivity

Enable Slack Interactivity.

Request URL:

```text
https://<YOUR_N8N_DOMAIN>/webhook/slack/interactive
```

## Required Bot Scopes

```text
commands
chat:write
channels:history
channels:read
```

Install the Slack application into the workspace and invite the bot to the required channels.

---

# 🔑 n8n Credentials

Configure the required credentials inside n8n.

### Supabase / PostgreSQL

Provide the PostgreSQL connection details for the Supabase project.

### Slack

Configure the Slack Bot OAuth Token:

```text
xoxb-...
```

### Voyage AI

Configure the Voyage AI API key.

Embedding endpoint:

```text
https://api.voyageai.com/v1/embeddings
```

Configured embedding model:

```text
voyage-3-large
```

Embedding dimension:

```text
1024
```

### Google Gemini

Configure the Google Gemini API key used by the extraction and RAG workflows.

---

# 🗃️ Database Installation

Run the SQL scripts in the Supabase SQL Editor in this order:

```text
workflow_1.sql
workflow_2.sql
workflow_3.sql
workflow_4.sql
workflow_5.sql
```

### Installation order

```text
workflow_1.sql
      ↓
workflow_2.sql
      ↓
workflow_3.sql
      ↓
workflow_4.sql
      ↓
workflow_5.sql
```

This order creates the base schema before adding the workflow-specific columns and tables.

---

# ⚙️ n8n Installation

## 1. Import Workflows

Import:

```text
1_Lease_Ingestion.json
2_Slack_Interactive_Approval.json
3_Daily_Lease_Expiry_Monitor.json
4_Lease_RAG_Q&A.json
5_Centralized_Error_Handler.json
```

into your n8n instance.

## 2. Configure Credentials

Connect the required:

* PostgreSQL/Supabase credential
* Slack credential
* Voyage AI API
* Google Gemini API

## 3. Configure Error Workflow

For Workflows 1–4:

```text
Workflow Settings
       ↓
Error Workflow
       ↓
5_Centralized_Error_Handler
```

Save the configuration.

## 4. Activate

Activate the required workflows after validating the credentials, webhook URLs, database configuration, and Slack integration.

---

# 🚀 Usage

## Lease Ingestion

Submit a lease document through the configured ingestion endpoint.

The workflow processes the document and stores:

```text
Lease Metadata
+
Critical Dates
+
Lease Clauses
+
Vector Embeddings
```

in Supabase.

---

## Slack Q&A

Inside a Slack channel where the bot is available:

```text
/lease-qa What is the renewal notice period for Acme Corp?
```

The system performs semantic retrieval against the stored lease clauses and generates a response using the retrieved context.

---

## Lease Monitoring

The daily monitoring workflow checks configured critical dates and sends relevant notifications to Slack.

---

## Human Review

Property managers can review extracted lease information through Slack interactive components and update the review status.

---

# 🔎 RAG Architecture

The RAG implementation follows:

```text
             USER QUESTION
                   │
                   ▼
             Slack Webhook
                   │
                   ▼
            Client Routing
                   │
                   ▼
          Voyage AI Embedding
                   │
                   ▼
        PostgreSQL + pgvector
                   │
          Similarity Search
                   │
                   ▼
          Relevant Clauses
                   │
                   ▼
             Gemini LLM
                   │
                   ▼
          Grounded Response
                   │
                   ▼
                Slack
```

### Vector Search

Lease clauses are stored with:

```text
1024-dimensional embeddings
```

and indexed using:

```text
HNSW
```

with cosine distance operations.

---

# 📊 Observability

Workflow activity can be inspected through the `workflow_logs` table.

### Recent RAG interactions

```sql
SELECT *
FROM workflow_logs
WHERE workflow_name = 'lease-rag-qa'
ORDER BY created_at DESC
LIMIT 10;
```

### Recent errors

```sql
SELECT *
FROM error_logs
ORDER BY created_at DESC
LIMIT 10;
```

This provides a basic operational audit trail for workflow executions and failures.

---

# 🔒 Security Considerations

The project should be deployed with appropriate security controls before handling real lease documents.

Recommended controls include:

* Store API keys inside n8n credentials
* Never commit secrets to Git
* Use HTTPS for public webhooks
* Restrict Supabase database access
* Apply appropriate PostgreSQL/Supabase Row Level Security policies
* Validate incoming Slack requests
* Restrict Slack bot permissions to required scopes
* Separate development and production credentials
* Avoid logging sensitive lease content unnecessarily
* Implement access controls for multi-client environments
* Rotate API credentials periodically

> The included workflows provide the automation architecture; production deployment should add security policies appropriate to the organization's environment and data requirements.

---

# 🧪 Example End-to-End Flow

```text
1. Property manager uploads lease
                ↓
2. n8n receives document
                ↓
3. Lease information is extracted
                ↓
4. Critical dates are identified
                ↓
5. Lease clauses are generated
                ↓
6. Voyage AI generates embeddings
                ↓
7. Data is stored in Supabase
                ↓
8. Manager reviews extraction in Slack
                ↓
9. Lease becomes available for semantic Q&A
                ↓
10. Daily monitor checks critical dates
                ↓
11. Slack alerts are generated
                ↓
12. Users ask lease questions through /lease-qa
                ↓
13. pgvector retrieves relevant clauses
                ↓
14. Gemini generates grounded response
                ↓
15. Errors are captured by centralized handler
```

---

# 📁 Project Structure

```text
commercial-real-estate-lease-intelligence/
│
├── workflows/
│   ├── 1_Lease_Ingestion.json
│   ├── 2_Slack_Interactive_Approval.json
│   ├── 3_Daily_Lease_Expiry_Monitor.json
│   ├── 4_Lease_RAG_Q&A.json
│   └── 5_Centralized_Error_Handler.json
│
├── database/
│   ├── workflow_1.sql
│   ├── workflow_2.sql
│   ├── workflow_3.sql
│   ├── workflow_4.sql
│   └── workflow_5.sql
│
├── docs/
│   └── architecture.md
│
├── .env.example
├── .gitignore
└── README.md
```

---

# 🛠️ Tech Stack

```text
n8n
│
├── PostgreSQL / Supabase
│   └── pgvector
│
├── Google Gemini
│
├── Voyage AI
│
└── Slack
```

### Technologies

* **n8n** — Workflow automation and orchestration
* **Supabase** — Database and backend infrastructure
* **PostgreSQL** — Relational data storage
* **pgvector** — Vector similarity search
* **Voyage AI** — Embedding generation
* **Google Gemini** — LLM processing
* **Slack** — User interface and human-in-the-loop interaction
* **REST APIs** — External service integration
* **Webhooks** — Event-driven workflow triggers
* **Cron** — Scheduled lease monitoring

---

# 🎯 Key Capabilities

### Document Automation

Automates the processing of commercial lease information.

### AI Extraction

Uses an LLM to transform lease information into structured data.

### Semantic Search

Uses vector embeddings and pgvector to retrieve relevant lease clauses.

### Human-in-the-Loop

Allows managers to review extracted information through Slack.

### Automated Monitoring

Checks upcoming lease milestones on a scheduled basis.

### Slack-Based Q&A

Allows users to query lease information without manually searching documents.

### Centralized Error Handling

Provides a dedicated n8n workflow for workflow failure handling and operational logging.

### Auditability

Stores workflow and review information in PostgreSQL.

---

# 📌 Project Scope

This project demonstrates how **n8n can be used as an enterprise automation and AI orchestration layer** for a document-heavy business process.

It combines:

```text
Workflow Automation
        +
LLM
        +
RAG
        +
Vector Search
        +
Human-in-the-Loop
        +
Scheduled Automation
        +
Observability
```

into a single commercial real estate lease intelligence workflow.

---

# ⚠️ Important Notes

This repository contains an automation architecture and implementation intended for demonstration and development.

Before using it with real commercial lease data, validate:

* Document extraction accuracy
* LLM output quality
* Page citation accuracy
* Slack request authentication
* Database permissions
* Multi-tenant isolation
* Data retention requirements
* Error and retry behavior
* API rate limits
* Security and compliance requirements

AI-generated lease information should be reviewed by an appropriate human before being relied upon for contractual or legal decisions.

---

# 👨‍💻 Author

Built as an **AI + n8n automation project** demonstrating the integration of:

**n8n × RAG × LLM × Vector Search × Supabase × Slack**

---

## ⭐ Project Highlights

```text
📄 Lease Document Automation
🤖 LLM-Powered Information Extraction
🔎 RAG-Based Lease Search
🧠 Vector Search with pgvector
💬 Slack AI Interface
👤 Human-in-the-Loop Approval
⏰ Automated Critical-Date Monitoring
🚨 Centralized Error Handling
📊 Workflow Auditing
🔐 Enterprise-Oriented Architecture
```

---

## 📜 License

Add the appropriate license for your repository, such as MIT, Apache-2.0, or a proprietary license.
