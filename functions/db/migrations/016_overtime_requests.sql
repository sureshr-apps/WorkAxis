-- Overtime is agreed before it is worked: a manager or admin asks an employee
-- to work a window (or the employee asks a manager), the other side accepts or
-- declines before the window starts, and only worked time inside an accepted
-- window counts as paid overtime. Attendance lives in Firestore; it reads the
-- accepted windows when a session is closed.
--
-- status holds what was decided; a pending request whose window has started is
-- shown as "expired" (derived when read, never stored).
CREATE TABLE IF NOT EXISTS overtime_request (
  id                 text PRIMARY KEY DEFAULT gen_random_uuid()::text,
  organization_id    text NOT NULL REFERENCES organization (id) ON DELETE CASCADE,
  branch_id          text NOT NULL,
  branch_name        text NOT NULL,
  employee_member_id text NOT NULL,
  employee_uid       text NOT NULL,
  employee_name      text NOT NULL,
  start_at           timestamptz NOT NULL,
  end_at             timestamptz NOT NULL,
  reason             text NOT NULL CHECK (length(reason) BETWEEN 1 AND 500),
  status             text NOT NULL DEFAULT 'pending'
                       CHECK (status IN ('pending', 'accepted', 'declined', 'cancelled')),
  -- Who asked: the employee (a manager decides) or a manager (the employee decides).
  initiated_by       text NOT NULL CHECK (initiated_by IN ('employee', 'manager')),
  requested_by_uid   text NOT NULL,
  requested_by_name  text NOT NULL,
  requested_by_role  text NOT NULL CHECK (requested_by_role IN ('employee', 'branchManager', 'orgAdmin')),
  -- Who accepted, declined or cancelled it.
  responded_by_uid   text,
  responded_by_name  text,
  responded_at       timestamptz,
  response_note      text,
  creation_request_key  text UNIQUE,
  creation_fingerprint  text,
  created_at         timestamptz NOT NULL DEFAULT now(),
  updated_at         timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT overtime_request_window_valid CHECK (end_at > start_at),
  CONSTRAINT overtime_request_branch_org_fk
    FOREIGN KEY (branch_id, organization_id)
    REFERENCES branch (id, organization_id) ON DELETE RESTRICT,
  CONSTRAINT overtime_request_employee_org_fk
    FOREIGN KEY (employee_member_id, organization_id)
    REFERENCES organization_member (id, organization_id) ON DELETE RESTRICT
);

CREATE INDEX IF NOT EXISTS idx_overtime_request_employee_start
  ON overtime_request (employee_uid, start_at DESC, id DESC);
CREATE INDEX IF NOT EXISTS idx_overtime_request_branch_created
  ON overtime_request (branch_id, created_at DESC, id DESC);
CREATE INDEX IF NOT EXISTS idx_overtime_request_org_created
  ON overtime_request (organization_id, created_at DESC, id DESC);
-- Accepted windows an employee's attendance is measured against.
CREATE INDEX IF NOT EXISTS idx_overtime_request_accepted
  ON overtime_request (employee_uid, start_at, end_at)
  WHERE status = 'accepted';
