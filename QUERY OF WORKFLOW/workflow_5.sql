CREATE TABLE IF NOT EXISTS error_logs (
  error_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  workflow_name TEXT,
  execution_id TEXT,
  node_name TEXT,
  error_message TEXT,
  error_stack JSONB,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_error_logs_wf ON error_logs(workflow_name);