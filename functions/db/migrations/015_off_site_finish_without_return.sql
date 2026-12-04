-- An off-site assignment can be flagged "finish without returning": the
-- employee checks out at the workplace first, then does the work, and the time
-- from starting to finishing it is added to their attendance as working hours.
-- Attendance lives in Firestore, so the hours entry is written after the
-- milestone commits; attendance_entry_id records that it was written (a sweep
-- retries any that are missing).
ALTER TABLE off_site_work_assignment
  ADD COLUMN IF NOT EXISTS finish_without_return boolean NOT NULL DEFAULT false,
  -- The attendance entry the employee checked out of before starting.
  ADD COLUMN IF NOT EXISTS attendance_source_entry_id text,
  -- The attendance entry that holds the off-site working hours.
  ADD COLUMN IF NOT EXISTS attendance_entry_id text;

-- Finished flagged assignments whose hours entry is still to be written.
CREATE INDEX IF NOT EXISTS idx_off_site_work_hours_pending
  ON off_site_work_assignment (latest_milestone_at)
  WHERE finish_without_return AND attendance_entry_id IS NULL
    AND status IN ('completed', 'unable_to_complete');

-- Flagged assignments an employee is working on (they cannot check in).
CREATE INDEX IF NOT EXISTS idx_off_site_work_flagged_active
  ON off_site_work_assignment (employee_uid)
  WHERE finish_without_return AND status IN ('in_progress', 'arrived');
