-- More 'Basic' phrases for the card-back phrase picker.
-- The Basic list is alphabetical (see migration 012), so after inserting, the Basic
-- rows are renumbered 1..n in alphabetical order (plain byte order, ignoring case)
-- to keep it that way. Other categories are not touched.

insert into zz_cardback_phrases (category, text, sort_order) values
  ('Basic', 'Thank you.',            0),
  ('Basic', 'Thanks for everything.', 0),
  ('Basic', 'Call me.',              0),
  ('Basic', 'Hang in there.',        0),
  ('Basic', 'I''m proud of you.',    0),
  ('Basic', 'Congratulations!',      0),
  ('Basic', 'Happy birthday!',       0),
  ('Basic', 'Get well soon.',        0),
  ('Basic', 'Love you to the moon and back.', 0),
  ('Basic', 'Remember this?',        0),
  ('Basic', 'Look where I am!',      0);

update zz_cardback_phrases p
set sort_order = r.n
from (
  select id, row_number() over (order by lower(text) collate "C") as n
  from zz_cardback_phrases
  where category = 'Basic'
) r
where p.id = r.id;
