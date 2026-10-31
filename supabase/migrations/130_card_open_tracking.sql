-- How and when a card's web page was opened. cards.first_opened_at already exists
-- (migration 118); this adds the last open and one counter per source. The source
-- comes from the link's ?mode= value: qr, email, messages; anything else (including
-- cards printed before this existed) counts as other. The sender's own in-app view
-- (mode=app) never reaches this function; card-opened returns before calling it.
-- Counts are page views, not unique viewers: a reload counts again.
-- RUN BEFORE deploying card-opened (it calls record_card_open).

alter table cards add column if not exists last_opened_at timestamptz;
alter table cards add column if not exists opens_qr       integer not null default 0;
alter table cards add column if not exists opens_email    integer not null default 0;
alter table cards add column if not exists opens_messages integer not null default 0;
alter table cards add column if not exists opens_other    integer not null default 0;

-- One atomic update per open: sets first_opened_at only if it is still null, sets
-- last_opened_at, bumps the matching counter. Returns the sender and whether this
-- call was the first open (only that call sends the "opened" push). Returns no row
-- if the card does not exist.
create or replace function record_card_open(p_card_id uuid, p_mode text)
returns table (out_sender_id uuid, was_first boolean)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_mode text := case when p_mode in ('qr', 'email', 'messages') then p_mode else 'other' end;
begin
  return query
  with prev as (
    select c.id, c.first_opened_at
    from cards c
    where c.id = p_card_id
    for update
  ),
  upd as (
    update cards c set
      first_opened_at = coalesce(c.first_opened_at, now()),
      last_opened_at  = now(),
      opens_qr        = c.opens_qr       + (v_mode = 'qr')::int,
      opens_email     = c.opens_email    + (v_mode = 'email')::int,
      opens_messages  = c.opens_messages + (v_mode = 'messages')::int,
      opens_other     = c.opens_other    + (v_mode = 'other')::int
    from prev
    where c.id = prev.id
    returning c.sender_id as sid, (prev.first_opened_at is null) as first_open
  )
  select sid, first_open from upd;
end;
$$;

revoke all on function record_card_open(uuid, text) from public, anon, authenticated;
grant execute on function record_card_open(uuid, text) to service_role;
