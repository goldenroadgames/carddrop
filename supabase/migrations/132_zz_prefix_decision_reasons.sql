-- decision_reasons is standing reference data edited in the table viewer, so it
-- gets the zz_ prefix like the other reference tables (see 029, 110). Migration
-- 079 created it without. Rows, constraints and the unique label index follow
-- the rename automatically.
--
-- Run this, then push web/ straight away: the admin reason dropdowns
-- (app/lib/decisionReasons.ts, reported-cards/reviewActions.ts) read the new name.
alter table decision_reasons rename to zz_decision_reasons;
