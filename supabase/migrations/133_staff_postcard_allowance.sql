-- Staff free-postcard allowance, kept separate from zz_account_allowances.
--
-- zz_account_allowances stays capped at 5 per month (friends & family), so a
-- bad insert there can never grant a large number. Staff who need more get it
-- here instead: a nullable limit on their zz_internal_users row. Null = no
-- staff override (the person falls back to zz_account_allowances, if any).
--
-- Already run by hand in the SQL editor on 5Dec26; `if not exists` makes this
-- file a harmless no-op on that database and keeps the repo in step.
--
-- To grant (SQL editor):
--   update zz_internal_users set free_postcards_per_month = 50
--   where email = '<staff email, lowercase>';
--
-- Usage is still counted from physical_orders (funded_by_allowance), same as
-- migration 048. The edge functions read this column (get-postcard-allowance,
-- create-postcard-payment-intent); deploy them after this column exists.

alter table zz_internal_users
  add column if not exists free_postcards_per_month integer
    check (free_postcards_per_month is null or free_postcards_per_month between 1 and 100);
