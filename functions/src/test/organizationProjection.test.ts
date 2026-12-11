import assert from "node:assert/strict";
import { test } from "node:test";
import { queueOrganizationProjection, reconcileOrganizationProjections } from "../accounts/organizationProjection";
import { FakeDb } from "./fakeDb";

const job = { organizationId: "o1", kind: "change", cursor: "", leaseId: "lease", attempts: 2 };

test("license changes queue current and business-date boundary projections", async () => {
  const db = new FakeDb();
  await queueOrganizationProjection(db, "o1", { startDate: "2026-12-01", expiryDate: "2027-12-01" });
  assert.deepEqual(db.calls[0].params, ["o1", "2026-12-01", "2027-12-01"]);
  assert.match(db.calls[0].sql, /'license_start'.*Asia\/Kolkata/);
  assert.match(db.calls[0].sql, /'license_expiry'.*\+ 1/);
  assert.match(db.calls[0].sql, /ON CONFLICT/);
});

test("a failed member moves to its own durable retry without holding the organization page", async () => {
  const db = new FakeDb()
    .when("RETURNING j.organization_id", [job])
    .when("FROM organization_member", [{ id: "a", uid: "u1" }]);
  const first = await reconcileOrganizationProjections(db, "o1", async () => { throw new Error("offline"); });
  assert.deepEqual(first, { updated: 0, failed: 1 });
  const queued = db.calls.find((call) => call.sql.includes("FROM unnest"));
  assert.deepEqual(queued?.params, ["o1", "member:", ["u1"]]);
  assert.match(db.calls.at(-1)!.sql, /DELETE.*lease_id = \$3/);
});

test("a failed member retry backs off and only its lease can acknowledge it", async () => {
  const db = new FakeDb().when("RETURNING j.organization_id", [{ ...job, kind: "member:u1" }]);
  const first = await reconcileOrganizationProjections(db, undefined, async (uid) => {
    assert.equal(uid, "u1");
    throw new Error("offline");
  });
  assert.deepEqual(first, { updated: 0, failed: 1 });
  assert.match(db.calls.at(-1)!.sql, /due_at = now\(\) \+/);
  assert.deepEqual(db.calls.at(-1)!.params, ["o1", "member:u1", "lease", 2]);
  const second = await reconcileOrganizationProjections(db, undefined, async () => undefined);
  assert.deepEqual(second, { updated: 1, failed: 0 });
  assert.match(db.calls.at(-1)!.sql, /DELETE.*lease_id = \$3/);
});

test("a full projection page resumes after its last member", async () => {
  const members = Array.from({ length: 30 }, (_, index) => ({ id: `m-${index}`, uid: `u-${index}` }));
  const db = new FakeDb()
    .when("RETURNING j.organization_id", [job])
    .when("FROM organization_member", members);
  const result = await reconcileOrganizationProjections(db, undefined, async (uid) => {
    if (uid === "u-2") throw new Error("offline");
  });
  assert.deepEqual(result, { updated: 29, failed: 1 });
  assert.match(db.calls.at(-1)!.sql, /after_member_id = \$4/);
  assert.deepEqual(db.calls.at(-1)!.params, ["o1", "change", "lease", "m-29"]);
});
