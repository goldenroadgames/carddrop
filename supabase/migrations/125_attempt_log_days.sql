-- The report-form and web-reply rate limits (report_attempts, reply_attempts: hashed IP +
-- time) only look back one hour, but the sweeper kept the rows a hard-coded 2 days. That
-- number now lives in zz_config. The sweeper never uses fewer than 1 day.
insert into zz_config (key, value, description) values
  ('attempt_log_days', '2', 'Days of report-form and web-reply attempt log rows (hashed IP + time, report_attempts and reply_attempts) kept before the sweeper deletes them; the per-IP limits only look back one hour')
on conflict (key) do nothing;
