-- Performance indexes identified during backend audit.

-- Supports scheduledReminders.ts loadOvertimeStarts (runs every 5 minutes).
CREATE INDEX IF NOT EXISTS idx_overtime_request_accepted_start
  ON overtime_request (start_at)
  WHERE status = 'accepted';
