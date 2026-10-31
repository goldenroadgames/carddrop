-- Countries a postcard may be mailed to or from (both the recipient's and the sender's
-- address). Comma-separated two-letter codes; a blank country on an address counts as US.
-- Checked before address verification, moderation and payment, and again before the Lob call.
-- Missing or empty row = US only. To open another country later, add its code here (and
-- set its price: Lob allows international mail on 4x6 only, with a US return address).
insert into zz_config (key, value, description) values
  ('mail_allowed_countries', 'US', 'Countries postcards may be mailed to or from: comma-separated two-letter codes. A blank address country counts as US. Anything else is refused before any money is spent.')
on conflict (key) do nothing;
