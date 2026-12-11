-- Hand-set order of the Get Inspired gallery (admin page "Order Inspire Gallery").
-- Lowest number shows first. NULL = not placed yet: those cards show before the
-- numbered ones, newest first (the app sorts nulls first, then added_to_marketing_at desc).
-- RUN BEFORE the web page is deployed or the app build that reads it is released.

alter table marketing_cards add column if not exists inspire_sort_order integer;
