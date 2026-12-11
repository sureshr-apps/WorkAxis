CREATE TABLE organization_projection_job (
  organization_id text NOT NULL REFERENCES organization(id) ON DELETE CASCADE,
  kind text NOT NULL CHECK (
    kind IN ('change', 'license_start', 'license_expiry') OR kind LIKE 'member:%'
  ),
  due_at timestamptz NOT NULL,
  after_member_id text NOT NULL DEFAULT '',
  attempts integer NOT NULL DEFAULT 0,
  lease_id uuid,
  PRIMARY KEY (organization_id, kind)
);

CREATE INDEX organization_projection_due_idx
  ON organization_projection_job (due_at, organization_id, kind);

-- Reconcile existing projections, including licenses that have already expired.
INSERT INTO organization_projection_job (organization_id, kind, due_at)
  SELECT id, 'change', now() FROM organization;

INSERT INTO organization_projection_job (organization_id, kind, due_at)
  SELECT organization_id, 'license_start', start_date::timestamp AT TIME ZONE 'Asia/Kolkata'
    FROM organization_license
   WHERE start_date > (now() AT TIME ZONE 'Asia/Kolkata')::date
  UNION ALL
  SELECT organization_id, 'license_expiry', (expiry_date + 1)::timestamp AT TIME ZONE 'Asia/Kolkata'
    FROM organization_license
   WHERE expiry_date >= (now() AT TIME ZONE 'Asia/Kolkata')::date;
