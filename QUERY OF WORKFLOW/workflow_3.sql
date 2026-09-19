-- =========================================================
-- 1. NOTIFICATION TRACKING COLUMNS ON CRITICAL_DATES
-- Used by: 'Query Upcoming Critical Dates' & 'Mark Notified'
-- =========================================================


ALTER TABLE critical_dates
ADD COLUMN IF NOT EXISTS notified_90 BOOLEAN DEFAULT FALSE,
ADD COLUMN IF NOT EXISTS notified_60 BOOLEAN DEFAULT FALSE,
ADD COLUMN IF NOT EXISTS notified_30 BOOLEAN DEFAULT FALSE,
ADD COLUMN IF NOT EXISTS notified_7 BOOLEAN DEFAULT FALSE;



-- =========================================================
-- 2. TENANTS TABLE & LEASE RELATION
-- Used by: 'Query Upcoming Critical Dates'
-- =========================================================


CREATE TABLE IF NOT EXISTS tenants (
  tenant_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  legal_name TEXT NOT NULL,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

ALTER TABLE leases 
ADD COLUMN IF NOT EXISTS tenant_id UUID REFERENCES tenants(tenant_id),
ADD COLUMN IF NOT EXISTS pm_mobile_number TEXT;




-- =========================================================
-- 3. WORKFLOW LOGS TABLE
-- Used by: 'Log Run'
-- =========================================================



CREATE TABLE IF NOT EXISTS workflow_logs (
  log_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  workflow_name TEXT NOT NULL,
  execution_id TEXT,
  step TEXT NOT NULL,
  status TEXT NOT NULL,
  created_at TIMESTAMPTZ DEFAULT NOW()
);




-- FOR RESETTING A DATA APPLY THIS COMMAND IN A SUPABASE -- 

UPDATE critical_dates
SET due_date = '2028-08-04',
    notified_90 = FALSE,
    notified_60 = FALSE,
    notified_30 = FALSE,
    notified_7 = FALSE
WHERE date_type = 'renewal_notice';