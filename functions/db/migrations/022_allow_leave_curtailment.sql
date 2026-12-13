-- Allow shortening end_date on an approved leave request (early return),
-- while keeping all other fields and any extension of end_date immutable.
CREATE OR REPLACE FUNCTION prevent_approved_leave_request_update()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF OLD.status = 'approved' THEN
    IF NEW.organization_id IS DISTINCT FROM OLD.organization_id
       OR NEW.branch_id IS DISTINCT FROM OLD.branch_id
       OR NEW.applicant_member_id IS DISTINCT FROM OLD.applicant_member_id
       OR NEW.applicant_uid IS DISTINCT FROM OLD.applicant_uid
       OR NEW.applicant_name IS DISTINCT FROM OLD.applicant_name
       OR NEW.applicant_role IS DISTINCT FROM OLD.applicant_role
       OR NEW.leave_type_id IS DISTINCT FROM OLD.leave_type_id
       OR NEW.start_date IS DISTINCT FROM OLD.start_date
       OR NEW.reason IS DISTINCT FROM OLD.reason
       OR NEW.status IS DISTINCT FROM OLD.status
       OR NEW.reviewer_uid IS DISTINCT FROM OLD.reviewer_uid
       OR NEW.reviewer_name IS DISTINCT FROM OLD.reviewer_name
       OR NEW.reviewer_notes IS DISTINCT FROM OLD.reviewer_notes
       OR NEW.reviewed_at IS DISTINCT FROM OLD.reviewed_at
       OR NEW.end_date > OLD.end_date
       OR NEW.end_date < OLD.start_date
    THEN
      RAISE EXCEPTION 'Approved leave requests are immutable'
        USING ERRCODE = '23514';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
