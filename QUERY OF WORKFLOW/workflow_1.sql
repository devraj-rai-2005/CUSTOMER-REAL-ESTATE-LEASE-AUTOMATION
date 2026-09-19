-- ==============================================================================
-- PROJECT: Commercial Real Estate (CRE) Lease Intel Pipeline
-- DATABASE: Supabase PostgreSQL Setup Script
-- RUN IN: Supabase Dashboard -> SQL Editor (Run once per environment)
-- ==============================================================================

-- 1. EXTENSIONS
-- Required for vector similarity search (Voyage AI embeddings)
CREATE EXTENSION IF NOT EXISTS vector;
-- Required for UUID generation
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";


-- 2. CLIENTS TABLE
-- Stores multi-tenant client/organization info
CREATE TABLE IF NOT EXISTS clients (
  client_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  client_name TEXT NOT NULL,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

-- Seed default client for local/demo runs
INSERT INTO clients (client_id, client_name)
VALUES ('00000000-0000-0000-0000-000000000001', 'Default Demo Organization')
ON CONFLICT (client_id) DO NOTHING;


-- 3. LEASES TABLE
-- Stores master record for ingested commercial leases
CREATE TABLE IF NOT EXISTS leases (
  lease_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  client_id UUID NOT NULL REFERENCES clients(client_id) ON DELETE CASCADE,
  source_file_hash TEXT UNIQUE NOT NULL,
  source_file_url TEXT,
  lease_start_date DATE,
  lease_end_date DATE,
  base_rent NUMERIC(12, 2),
  rent_frequency TEXT,
  escalation_type TEXT,
  escalation_rate NUMERIC(5, 4),
  security_deposit NUMERIC(12, 2),
  cam_charges_annual NUMERIC(12, 2),
  renewal_option BOOLEAN DEFAULT FALSE,
  renewal_notice_days INTEGER,
  break_clause_present BOOLEAN DEFAULT FALSE,
  break_clause_terms TEXT,
  raw_extraction JSONB,
  status TEXT NOT NULL DEFAULT 'PENDING_APPROVAL',
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Indexes for idempotency hash checks & client queries
CREATE INDEX IF NOT EXISTS idx_leases_source_file_hash ON leases(source_file_hash);
CREATE INDEX IF NOT EXISTS idx_leases_client_id ON leases(client_id);
CREATE INDEX IF NOT EXISTS idx_leases_status ON leases(status);


-- 4. LEASE CLAUSES TABLE (PGVECTOR)
-- Stores individual extracted legal clauses with Voyage AI vector embeddings
CREATE TABLE IF NOT EXISTS lease_clauses (
  clause_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  lease_id UUID NOT NULL REFERENCES leases(lease_id) ON DELETE CASCADE,
  clause_type TEXT NOT NULL,
  clause_text TEXT NOT NULL,
  embedding vector(1024), -- 1024 dimensions matching Voyage-3 / Voyage-law-2
  created_at TIMESTAMPTZ DEFAULT NOW()
);

-- Indexes for clause queries and Cosine Vector Similarity search
CREATE INDEX IF NOT EXISTS idx_lease_clauses_lease_id ON lease_clauses(lease_id);
CREATE INDEX IF NOT EXISTS idx_lease_clauses_type ON lease_clauses(clause_type);

-- Vector index for rapid cosine similarity lookups (RAG queries)
CREATE INDEX IF NOT EXISTS lease_clauses_embedding_idx 
ON lease_clauses 
USING ivfflat (embedding vector_cosine_ops)
WITH (lists = 100);


-- 5. AUDIT LOGS TABLE
-- Tracks ingestion, approval status transitions, and step outcomes
CREATE TABLE IF NOT EXISTS audit_logs (
  log_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  lease_id UUID REFERENCES leases(lease_id) ON DELETE SET NULL,
  client_id UUID,
  step_name TEXT NOT NULL,
  status TEXT NOT NULL,
  metadata JSONB,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

-- Index for quick audit trail lookup by lease
CREATE INDEX IF NOT EXISTS idx_audit_logs_lease_id ON audit_logs(lease_id);

