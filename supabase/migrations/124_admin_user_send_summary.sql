-- Per-user send summary for the admin Usage Stats page (Top senders tab).
-- Read-only. One row per user (identified by user_id only; no email is returned)
-- from users + user_send_stats (UTC months). p_search matches part of an email or
-- the start of a user id on the server, without returning either:
--   this_month      digital_sends + mail_orders for the current month
--   last12          the same total over the 12 full months before this one
--   lifetime        users.sends_lifetime (digital sends, all time)
--   cap_hits_month  rate_cap_hits this month; cap_hits_12 over the last 12 full months
--   mail_12         mail_orders over the last 12 full months
--   suspended       an account_bans row not yet reinstated
-- p_sort is one of the whitelisted columns below (anything else sorts by
-- this_month); p_filter is '', 'cap' (hit the cap this month) or 'suspended'.
-- The return columns changed (email removed), so drop any earlier version first.
drop function if exists admin_user_send_summary(text, boolean, text, text, int, int);

create function admin_user_send_summary(
  p_sort   text,
  p_desc   boolean,
  p_search text,
  p_filter text,
  p_limit  int,
  p_offset int
)
returns table (
  user_id        uuid,
  this_month     int,
  last12         int,
  lifetime       int,
  cap_hits_month int,
  cap_hits_12    int,
  mail_12        int,
  suspended      boolean,
  total_count    bigint
)
language plpgsql
stable
set search_path = public
as $$
declare
  v_cur   text := to_char(now() at time zone 'utc', 'YYYY-MM');
  v_from  text := to_char((date_trunc('month', now() at time zone 'utc') - interval '12 months'), 'YYYY-MM');
  v_sort  text := case when p_sort in ('user_id', 'this_month', 'last12', 'lifetime', 'cap_hits_month', 'cap_hits_12', 'mail_12', 'suspended')
                       then p_sort else 'this_month' end;
begin
  return query execute format($q$
    with agg as (
      select u.id as user_id,
             coalesce(sum(s.digital_sends + s.mail_orders) filter (where s.month_key = $1), 0)::int as this_month,
             coalesce(sum(s.digital_sends + s.mail_orders) filter (where s.month_key >= $2 and s.month_key < $1), 0)::int as last12,
             u.sends_lifetime::int as lifetime,
             coalesce(sum(s.rate_cap_hits) filter (where s.month_key = $1), 0)::int as cap_hits_month,
             coalesce(sum(s.rate_cap_hits) filter (where s.month_key >= $2 and s.month_key < $1), 0)::int as cap_hits_12,
             coalesce(sum(s.mail_orders) filter (where s.month_key >= $2 and s.month_key < $1), 0)::int as mail_12,
             exists (select 1 from account_bans b where b.user_id = u.id and b.reinstated_at is null) as suspended
      from users u
      left join user_send_stats s on s.user_id = u.id
      where ($3 = '' or u.email ilike '%%' || $3 || '%%' or u.id::text ilike $3 || '%%')
      group by u.id, u.sends_lifetime
    )
    select a.*, count(*) over () as total_count
    from agg a
    where ($4 <> 'cap' or a.cap_hits_month > 0)
      and ($4 <> 'suspended' or a.suspended)
    order by %I %s nulls last, a.user_id
    limit $5 offset $6
  $q$, v_sort, case when p_desc then 'desc' else 'asc' end)
  using v_cur, v_from, coalesce(p_search, ''), coalesce(p_filter, ''), p_limit, p_offset;
end;
$$;

revoke all on function admin_user_send_summary(text, boolean, text, text, int, int) from public, anon, authenticated;
grant execute on function admin_user_send_summary(text, boolean, text, text, int, int) to service_role;
