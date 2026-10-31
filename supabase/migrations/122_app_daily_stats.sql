-- App-level daily stats: one row per UTC day, no user ids, kept indefinitely.
-- Filled by record_app_daily_stats(day), run by pg_cron at 00:10 UTC for the
-- previous day (idempotent: rerunning a day just rewrites its row).
--
-- Per-day columns come from timestamps on existing tables. send_events keeps
-- only the current month plus 3 full past months (121), so digital_sends and
-- active_senders are null for days before its oldest row.
-- The *_total columns are snapshots taken when the function runs, so they are
-- only recorded for the previous day (a run for an older day leaves them null).
--   deleted_accounts_total is APPROXIMATE: user_devices rows with no user and
--   no ban (a device later claimed by a new account no longer counts).
-- RLS on with no policies: only the service role / admin pages read it.

create table if not exists app_daily_stats (
  day                    date primary key,
  new_users              int,
  total_users            int,
  active_senders         int,
  digital_sends          int,
  mail_orders            int,
  new_cards              int,
  banned_accounts_new    int,
  banned_accounts_total  int,
  banned_devices_total   int,
  deleted_accounts_total int,
  recorded_at            timestamptz not null default now()
);

alter table app_daily_stats enable row level security;

create or replace function record_app_daily_stats(p_day date)
returns void
language plpgsql
set search_path = public
as $$
declare
  v_from     timestamptz := p_day::timestamp at time zone 'utc';
  v_to       timestamptz := (p_day + 1)::timestamp at time zone 'utc';
  v_first_ev timestamptz;
  v_snapshot boolean := (p_day = (now() at time zone 'utc')::date - 1);
  v_active   int;
  v_sends    int;
begin
  select min(created_at) into v_first_ev from send_events;
  if v_first_ev is not null and v_first_ev <= v_from then
    select count(distinct user_id), count(*) into v_active, v_sends
    from send_events where created_at >= v_from and created_at < v_to;
  end if;

  insert into app_daily_stats as s (
    day, new_users, total_users, active_senders, digital_sends, mail_orders, new_cards,
    banned_accounts_new, banned_accounts_total, banned_devices_total, deleted_accounts_total, recorded_at
  )
  values (
    p_day,
    (select count(*) from users where created_at >= v_from and created_at < v_to),
    case when v_snapshot then (select count(*) from users) end,
    v_active,
    v_sends,
    (select count(*) from physical_orders
       where created_at >= v_from and created_at < v_to
         and status in ('submitted_to_lob', 'printed', 'mailed', 'delivered')),
    (select count(*) from cards where sent_at >= v_from and sent_at < v_to),
    (select count(*) from account_bans where created_at >= v_from and created_at < v_to),
    case when v_snapshot then (select count(*) from account_bans where reinstated_at is null) end,
    case when v_snapshot then (select count(*) from user_devices where banned) end,
    case when v_snapshot then (select count(*) from user_devices where user_id is null and not banned) end,
    now()
  )
  on conflict (day) do update set
    new_users              = excluded.new_users,
    total_users            = coalesce(excluded.total_users, s.total_users),
    active_senders         = coalesce(excluded.active_senders, s.active_senders),
    digital_sends          = coalesce(excluded.digital_sends, s.digital_sends),
    mail_orders            = excluded.mail_orders,
    new_cards              = excluded.new_cards,
    banned_accounts_new    = excluded.banned_accounts_new,
    banned_accounts_total  = coalesce(excluded.banned_accounts_total, s.banned_accounts_total),
    banned_devices_total   = coalesce(excluded.banned_devices_total, s.banned_devices_total),
    deleted_accounts_total = coalesce(excluded.deleted_accounts_total, s.deleted_accounts_total),
    recorded_at            = now();
end;
$$;

revoke all on function record_app_daily_stats(date) from public, anon, authenticated;
grant execute on function record_app_daily_stats(date) to service_role;

-- Backfill every past day from the first signup to yesterday. Per-day columns
-- fill where the data still exists; totals stay null except yesterday's.
do $$
declare
  d date;
  v_start date := (select min(created_at)::date from users);
begin
  if v_start is not null then
    for d in select generate_series(v_start, (now() at time zone 'utc')::date - 1, interval '1 day')::date loop
      perform record_app_daily_stats(d);
    end loop;
  end if;
end;
$$;

-- Daily at 00:10 UTC, for the day that just ended.
select cron.unschedule(jobname) from cron.job where jobname = 'record-app-daily-stats';
select cron.schedule(
  'record-app-daily-stats',
  '10 0 * * *',
  $$ select record_app_daily_stats(((now() at time zone 'utc')::date - 1)); $$
);
