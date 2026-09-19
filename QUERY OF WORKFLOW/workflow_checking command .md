# After Pasting all the commands in the supabase sql editor



# Cross check that the database is complete or not




```
SELECT table_name 
FROM information_schema.tables 
WHERE table_schema = 'public' 
  AND table_name IN ('clients', 'tenants', 'leases', 'critical_dates', 'lease_clauses', 'client_routing', 'workflow_logs');
```
