-- Optional price per unit entered on the submit-return form (INR). Nullable:
-- rows created before this migration never captured it, and the line total is
-- derived (quantity x unit_price) rather than stored.
ALTER TABLE return_record
  ADD COLUMN IF NOT EXISTS unit_price double precision;

ALTER TABLE return_record
  DROP CONSTRAINT IF EXISTS return_record_unit_price_nonnegative;
ALTER TABLE return_record
  ADD CONSTRAINT return_record_unit_price_nonnegative
  CHECK (unit_price IS NULL OR unit_price >= 0);
