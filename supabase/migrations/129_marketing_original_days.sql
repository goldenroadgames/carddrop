-- The print-size originals kept for possible marketing use ({cardId}_full.jpg and
-- {cardId}_before_full.jpg in the private card-private bucket) are the biggest files per
-- card. The sweeper removes them marketing_original_days after the card was sent. A card
-- that was already picked for marketing was copied to marketing-cards at pick time, and
-- that copy is never touched. Cards that are reported or on legal hold are skipped.
-- card_original_purges marks the cards already done (no foreign key on purpose, so it
-- never cascades); a card sent again after its mark counts as new.
insert into zz_config (key, value, description) values
  ('marketing_original_days', '90', 'Days after a card was sent before the sweeper removes its print-size originals (_full and _before_full in card-private) used for marketing print. Web-size images are kept. Cards already picked for marketing keep their own copies.')
on conflict (key) do nothing;

create table if not exists card_original_purges (
  card_id   uuid primary key,
  purged_at timestamptz not null default now()
);
alter table card_original_purges enable row level security;   -- service role only

create or replace function cards_needing_original_purge(p_cutoff timestamptz, p_limit int)
returns table (id uuid, sender_id uuid)
language sql stable
as $$
  select c.id, c.sender_id
  from cards c
  where c.sent_at < p_cutoff
    and c.reported_at is null
    and not c.legal_hold
    and c.deleted_at is null
    and not exists (
      select 1 from card_original_purges p
      where p.card_id = c.id and p.purged_at > c.sent_at
    )
  order by c.sent_at asc
  limit p_limit;
$$;

revoke execute on function cards_needing_original_purge(timestamptz, int) from public, anon, authenticated;
grant execute on function cards_needing_original_purge(timestamptz, int) to service_role;
