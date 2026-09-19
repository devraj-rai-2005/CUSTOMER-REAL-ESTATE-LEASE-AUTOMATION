-- 1. Ensure pgvector extension exists
CREATE EXTENSION IF NOT EXISTS vector;

-- 2. Client Routing Table
CREATE TABLE IF NOT EXISTS client_routing (
  routing_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  slack_team_id TEXT NOT NULL UNIQUE,
  client_id VARCHAR(255) NOT NULL REFERENCES clients(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

-- Seed mapping for your Slack workspace
INSERT INTO client_routing (slack_team_id, client_id)
VALUES ('T0C0VKJK9L0', '00000000-0000-0000-0000-000000000001')
ON CONFLICT (slack_team_id) DO NOTHING;

-- 3. Ensure lease_clauses table supports 1024-dim Voyage embeddings
CREATE TABLE IF NOT EXISTS lease_clauses (
  clause_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  lease_id UUID NOT NULL REFERENCES leases(lease_id) ON DELETE CASCADE,
  client_id VARCHAR(255) NOT NULL REFERENCES clients(id) ON DELETE CASCADE,
  clause_type TEXT NOT NULL,
  clause_text TEXT NOT NULL,
  page_number INTEGER DEFAULT 1,
  embedding vector(1024),
  created_at TIMESTAMPTZ DEFAULT NOW()
);

-- Create performance indexes
CREATE INDEX IF NOT EXISTS idx_lease_clauses_client_id ON lease_clauses(client_id);
CREATE INDEX IF NOT EXISTS idx_lease_clauses_lease_id ON lease_clauses(lease_id);

-- 4. Optional: HNSW Vector index for fast similarity lookups
CREATE INDEX IF NOT EXISTS idx_lease_clauses_embedding 
ON lease_clauses 
USING hnsw (embedding vector_cosine_ops);