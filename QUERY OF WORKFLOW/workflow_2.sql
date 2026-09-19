-- =========================================================
-- 1. AUDIT COLUMNS ON LEASES
-- Used by: Node 5 ('Update Lease Approved')
-- =========================================================
ALTER TABLE leases 
ADD COLUMN IF NOT EXISTS reviewed_by TEXT,
ADD COLUMN IF NOT EXISTS reviewed_at TIMESTAMPTZ;


-- =========================================================
-- 2. CLIENTS TABLE SEED DATA
-- Required foreign key target for critical_dates (client_id -> clients.id)
-- Note: 'id' in clients is defined as VARCHAR
-- =========================================================
INSERT INTO clients (id, name, slack_channel)
VALUES (
  '00000000-0000-0000-0000-000000000001',
  'Default Demo Organization',
  'C0C1NUXNASG'
)
ON CONFLICT (id) DO NOTHING;


-- =========================================================
-- 3. CRITICAL DATES TABLE
-- Used by: Node 7 ('Insert Critical Dates') & Node 10 ('Save Calendar Event ID')
-- Stores computed deadlines and links to Google Calendar event IDs
-- =========================================================
CREATE TABLE IF NOT EXISTS critical_dates (
  critical_date_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  lease_id UUID NOT NULL REFERENCES leases(lease_id) ON DELETE CASCADE,
  client_id VARCHAR(255) NOT NULL REFERENCES clients(id) ON DELETE CASCADE,
  date_type TEXT NOT NULL,
  due_date DATE NOT NULL,
  notice_window_days INTEGER,
  calendar_event_id TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_critical_dates_lease_id ON critical_dates(lease_id);
CREATE INDEX IF NOT EXISTS idx_critical_dates_client_id ON critical_dates(client_id);
CREATE INDEX IF NOT EXISTS idx_critical_dates_due_date ON critical_dates(due_date);


-- =========================================================
-- 4. EXTRACTION REVIEWS TABLE
-- Used by: Node 11 ('Log Review Decision')
-- Logs reviewer actions, timestamps, and decision outcomes
-- =========================================================
CREATE TABLE IF NOT EXISTS extraction_reviews (
  review_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  lease_id UUID NOT NULL REFERENCES leases(lease_id) ON DELETE CASCADE,
  reviewer TEXT NOT NULL,
  decision TEXT NOT NULL,
  slack_message_ts TEXT,
  review_notes TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_extraction_reviews_lease_id ON extraction_reviews(lease_id);