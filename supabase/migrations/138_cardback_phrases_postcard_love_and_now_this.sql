-- Two more card-back phrases:
--   Basic:  'Postcard love.', 'From me to you.', 'Here''s the latest.', 'This just in.' (the default, sort_order 0)
--   Quirky: 'And now this…' (single ellipsis character), 'Breaking news: hi.'
-- Basic and Quirky are kept alphabetical (see 012/137), so both categories are
-- renumbered 1..n after the insert. Rows with sort_order 0 (the default phrase,
-- if one is set) are left alone, so this is safe to run before or after picking the default.

insert into zz_cardback_phrases (category, text, sort_order) values
  ('Basic',  'Postcard love.',  1),
  ('Basic',  'From me to you.', 1),
  ('Basic',  'Here''s the latest.', 1),
  ('Basic',  'This just in.',   0),   -- the default phrase (sort_order 0, see MessageStepView)
  ('Quirky', 'And now this…',   1),
  ('Quirky', 'Breaking news: hi.', 1);

update zz_cardback_phrases p
set sort_order = r.n
from (
  select id, row_number() over (partition by category order by lower(text) collate "C") as n
  from zz_cardback_phrases
  where category in ('Basic', 'Quirky') and sort_order > 0
) r
where p.id = r.id;
