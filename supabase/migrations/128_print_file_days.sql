-- The LOB print files ({cardId}_front_forLOB_<size>.jpg / _back_forLOB_<size>.jpg in
-- card-images) are only needed while LOB fetches them, so they get their own, shorter
-- expiry than the rest of the card's files. The sweeper removes them print_file_days after
-- the card's NEWEST order (a re-mail of the same card and size overwrites the same files).
-- print_files_purged_at marks the orders whose files were already removed, so the sweeper
-- does not look at them again.
insert into zz_config (key, value, description) values
  ('print_file_days', '30', 'Days after a card''s newest postcard order before the sweeper removes the LOB print files (the _forLOB front and back images) from storage. The rest of the card''s files keep following the normal link expiry. Never used below 1.')
on conflict (key) do nothing;

alter table physical_orders add column if not exists print_files_purged_at timestamptz;
