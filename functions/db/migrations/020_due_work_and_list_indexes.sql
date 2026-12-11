-- Match the shift parser's admitted start format and keep invalid legacy text
-- out of the indexed reminder lookup.
CREATE FUNCTION workaxis_shift_start_minute(value text) RETURNS smallint
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $$
  SELECT CASE WHEN part[1]::int BETWEEN 1 AND 12 AND part[2]::int BETWEEN 0 AND 59
                AND part[4]::int BETWEEN 1 AND 12 AND part[5]::int BETWEEN 0 AND 59
              THEN (((part[1]::int % 12) + CASE WHEN upper(part[3]) = 'PM' THEN 12 ELSE 0 END)
                * 60 + part[2]::int)::smallint END
    FROM regexp_match(value, '^[[:space:]]*([0-9]{1,2}):([0-9]{2})[[:space:]]*(AM|PM)[[:space:]]*-[[:space:]]*([0-9]{1,2}):([0-9]{2})[[:space:]]*(AM|PM)[[:space:]]*$', 'i') AS part
$$;

CREATE INDEX employee_schedule_due_minute_idx
  ON employee_schedule_history (workaxis_shift_start_minute(shift_hours), effective_from, member_id);

CREATE INDEX return_record_org_effective_date_idx
  ON return_record (organization_id, (COALESCE(return_date, (created_at AT TIME ZONE 'Asia/Kolkata')::date)) DESC, created_at DESC, id DESC);
CREATE INDEX return_record_branch_effective_date_idx
  ON return_record (branch_id, (COALESCE(return_date, (created_at AT TIME ZONE 'Asia/Kolkata')::date)) DESC, created_at DESC, id DESC);
CREATE INDEX organization_member_org_name_idx
  ON organization_member (organization_id, full_name, id);

-- Migrations 004 and 005 created equivalent unique indexes. Keep existing
-- foreign-key dependencies intact on both fresh and upgraded databases.
DO $$
BEGIN
  IF to_regclass('uq_branch_id_organization') IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conindid = to_regclass('uq_branch_id_organization')) THEN
    DROP INDEX IF EXISTS uq_branch_id_organization;
  END IF;
  IF to_regclass('uq_member_id_organization') IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conindid = to_regclass('uq_member_id_organization')) THEN
    DROP INDEX IF EXISTS uq_member_id_organization;
  END IF;
END;
$$;

ALTER TABLE off_site_work_assignment
  ADD COLUMN attendance_retry_at timestamptz,
  ADD COLUMN attendance_retry_count integer NOT NULL DEFAULT 0;

CREATE INDEX off_site_attendance_retry_idx
  ON off_site_work_assignment (attendance_retry_at, latest_milestone_at, id)
  WHERE finish_without_return AND attendance_entry_id IS NULL
    AND status IN ('completed', 'unable_to_complete');
