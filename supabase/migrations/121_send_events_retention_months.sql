-- send_events used to be swept after a fixed 2 days. It now keeps the current
-- month plus the previous send_events_months full months (UTC), so the admin
-- page can show daily send detail. The sweeper deletes rows from before the first
-- day of (current month - send_events_months). The send-rate cap only looks back
-- 24 hours, so the sweeper never uses fewer than 1 month.
insert into zz_config (key, value, description) values
  ('send_events_months', '3', 'Full past months of per-send log rows (send_events) kept, plus the current month, before the sweeper deletes them')
on conflict (key) do nothing;
