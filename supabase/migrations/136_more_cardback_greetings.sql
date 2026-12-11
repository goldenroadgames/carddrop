-- More standard salutation/closing combos for the card-back greeting picker.
-- Appended after the existing rows (sort_order continues from the current max, so
-- it is safe even if rows were added or changed in the dashboard).
-- Placeholders: {recipient}, {sender}. Empty salutation = closing only.

insert into zz_cardback_greetings (salutation_template, closing_template, sort_order)
select v.sal, v.clo, (select coalesce(max(sort_order), 0) from zz_cardback_greetings) + v.ord
from (values
  ( 1, 'Hi {recipient},',            'Love, {sender}'),
  ( 2, 'Hello {recipient},',         'Warmly, {sender}'),
  ( 3, 'Dear {recipient},',          'Sincerely, {sender}'),
  ( 4, 'Dear {recipient},',          'With gratitude, {sender}'),
  ( 5, '{recipient},',               'Thinking of you, {sender}'),
  ( 6, 'Dear {recipient},',          'Hugs, {sender}'),
  ( 7, 'Hi {recipient}!',            'Cheers, {sender}'),
  ( 8, '',                           '— {sender}'),
  ( 9, 'To {recipient},',            'Your friend, {sender}'),
  (10, '{recipient},',               'Big hugs, {sender}'),
  (11, 'Hi {recipient},',            'Thank you! {sender}'),
  (12, 'Happy holidays, {recipient},', 'Warm wishes, {sender}'),
  (13, 'Dear {recipient},',          'Congratulations! {sender}')
) as v(ord, sal, clo);
