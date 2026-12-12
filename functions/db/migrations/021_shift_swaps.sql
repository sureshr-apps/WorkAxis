-- Shift swap requests allow two active members of the same role in an
-- organization (even across different branches) to exchange shifts for a
-- specific work date. When approved, the swap acts as a date-scoped schedule
-- override without mutating permanent employee_schedule_history.
--
-- status holds the workflow state; pending requests whose work_date has passed
-- are shown as "expired" when read.
CREATE TABLE IF NOT EXISTS shift_swap_request (
  id                     text PRIMARY KEY DEFAULT gen_random_uuid()::text,
  organization_id        text NOT NULL REFERENCES organization (id) ON DELETE CASCADE,
  work_date              date NOT NULL,

  requester_member_id    text NOT NULL,
  requester_uid          text NOT NULL,
  requester_name         text NOT NULL,
  requester_role         text NOT NULL CHECK (requester_role IN ('employee', 'branchManager')),
  requester_branch_id    text NOT NULL,
  requester_branch_name  text NOT NULL,
  requester_shift_hours  text NOT NULL,
  requester_daily_hours  numeric(4,2) NOT NULL,

  peer_member_id         text NOT NULL,
  peer_uid               text NOT NULL,
  peer_name              text NOT NULL,
  peer_role              text NOT NULL CHECK (peer_role IN ('employee', 'branchManager')),
  peer_branch_id         text NOT NULL,
  peer_branch_name       text NOT NULL,
  peer_shift_hours       text NOT NULL,
  peer_daily_hours       numeric(4,2) NOT NULL,

  reason                 text NOT NULL CHECK (length(reason) BETWEEN 1 AND 500),
  status                 text NOT NULL DEFAULT 'pending_peer'
                           CHECK (status IN (
                             'pending_peer',
                             'pending_manager',
                             'approved',
                             'declined_peer',
                             'rejected_manager',
                             'cancelled'
                           )),

  peer_responded_at      timestamptz,
  peer_response_note     text,
  manager_uid            text,
  manager_name           text,
  manager_responded_at   timestamptz,
  manager_response_note  text,
  cancelled_by_uid       text,
  cancelled_at           timestamptz,

  creation_request_key   text UNIQUE,
  creation_fingerprint   text,
  created_at             timestamptz NOT NULL DEFAULT now(),
  updated_at             timestamptz NOT NULL DEFAULT now(),

  CONSTRAINT shift_swap_different_members CHECK (requester_member_id <> peer_member_id),
  CONSTRAINT shift_swap_same_role CHECK (requester_role = peer_role),
  CONSTRAINT shift_swap_requester_branch_fk
    FOREIGN KEY (requester_branch_id, organization_id)
    REFERENCES branch (id, organization_id) ON DELETE RESTRICT,
  CONSTRAINT shift_swap_peer_branch_fk
    FOREIGN KEY (peer_branch_id, organization_id)
    REFERENCES branch (id, organization_id) ON DELETE RESTRICT,
  CONSTRAINT shift_swap_requester_member_fk
    FOREIGN KEY (requester_member_id, organization_id)
    REFERENCES organization_member (id, organization_id) ON DELETE RESTRICT,
  CONSTRAINT shift_swap_peer_member_fk
    FOREIGN KEY (peer_member_id, organization_id)
    REFERENCES organization_member (id, organization_id) ON DELETE RESTRICT
);

CREATE INDEX IF NOT EXISTS idx_shift_swap_org_created
  ON shift_swap_request (organization_id, created_at DESC, id DESC);
CREATE INDEX IF NOT EXISTS idx_shift_swap_requester_date
  ON shift_swap_request (requester_uid, work_date DESC, id DESC);
CREATE INDEX IF NOT EXISTS idx_shift_swap_peer_date
  ON shift_swap_request (peer_uid, work_date DESC, id DESC);
CREATE INDEX IF NOT EXISTS idx_shift_swap_approved_date
  ON shift_swap_request (organization_id, work_date)
  WHERE status = 'approved';
