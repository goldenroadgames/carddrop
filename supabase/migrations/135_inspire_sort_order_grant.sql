-- Migration 114 limited anonymous and signed-in reads of marketing_cards to a fixed list of
-- columns. The Get Inspired gallery now sorts by inspire_sort_order (migration 134), and
-- sorting by a column needs SELECT on it, so without this grant the gallery query fails with
-- "permission denied for table marketing_cards". Only the order number is exposed.
-- RUN NOW: the app build that sorts by it is already written.
grant select (inspire_sort_order) on marketing_cards to anon, authenticated;
