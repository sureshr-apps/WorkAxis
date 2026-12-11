import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { createRequire } from "node:module";
import { after, beforeEach, it } from "node:test";
import { deleteApp, initializeApp } from "firebase-admin/app";
import { getFirestore } from "firebase-admin/firestore";

const require = createRequire(import.meta.url);
const { FakeDb } = require("../lib/test/fakeDb.js");
const { setDbForTests } = require("../lib/db/index.js");
const { recordAttendancePunch } = require("../lib/handlers/recordAttendancePunch.js");
const { recordGroupAttendance } = require("../lib/handlers/recordGroupAttendance.js");
const { dataOp } = require("../lib/handlers/dataOp.js");
const { workDateString } = require("../lib/time/workDate.js");

const project = "workaxis-punch-receipt-test";
const app = initializeApp({ projectId: project });
const firestore = getFirestore(app);
const member = (uid, role) => ({
  id: `member-${uid}`, authUid: uid, fullName: uid, role, status: "active",
  organizationId: "o1", organizationStatus: "active", licenseUsable: true,
  licensePlanStatus: "active", licenseStartDate: "2000-01-01",
  licenseExpiryDate: "2999-01-01", licenseToday: workDateString(new Date()),
});
const database = () => new FakeDb()
  .whenCall(({ sql, params }) => {
    if (sql.includes("m.auth_uid = $1")) return [member(params[0], params[0] === "manager" ? "branchManager" : "employee")];
    if (sql.includes("m.auth_uid = ANY($1")) return params[0].map((uid) => member(uid, "employee"));
    if (sql.includes('a.member_id AS "memberId"')) {
      return params[0].map((memberId) => ({ memberId, branchId: "b1", branchStatus: "active" }));
    }
    if (sql.includes("window.starts_at")) return [];
    if (sql.includes("employee_schedule_history") && sql.includes("DISTINCT ON")) {
      return params[0].map((memberId) => ({ memberId, weeklyDaysOff: [], shiftHours: "09:00 AM - 06:00 PM", dailyWorkHours: 8 }));
    }
    if (sql.includes("employee_schedule_history")) {
      return [{ effectiveFrom: "2000-01-01", weeklyDaysOff: [], shiftHours: "09:00 AM - 06:00 PM", dailyWorkHours: 8 }];
    }
    return undefined;
  })
  .when("from branch where id = any", [{ id: "b1", organizationId: "o1", status: "active" }]);

beforeEach(async () => {
  const host = process.env.FIRESTORE_EMULATOR_HOST;
  assert.ok(host);
  await fetch(`http://${host}/emulator/v1/projects/${project}/databases/(default)/documents`, { method: "DELETE" });
  await firestore.doc("organization_settings/o1").set({
    requireGeolocation: false, requireAttendanceSelfie: false,
  });
});
after(async () => {
  setDbForTests(undefined);
  await deleteApp(app);
});

it("replays committed check-in and check-out with server times and no duplicate session", async () => {
  const db = database();
  setDbForTests(db);
  const punch = (kind, requestId) => recordAttendancePunch.run({
    auth: { uid: "emp" }, data: { branchId: "b1", kind, requestId },
  });
  const inId = randomUUID();
  const opened = await punch("checkIn", inId);
  assert.equal(opened.entry.open, true);
  assert.equal(opened.entry.checkInAt, opened.recordedAt);
  assert.deepEqual(await punch("checkIn", inId), opened);
  const outId = randomUUID();
  const closed = await punch("checkOut", outId);
  assert.equal(closed.entry.open, false);
  assert.equal(closed.entry.checkOutAt, closed.recordedAt);
  assert.deepEqual(await punch("checkOut", outId), closed);
  assert.equal((await firestore.collection("attendance_entries").get()).size, 1);
  assert.equal(db.calls.filter((call) => call.sql.includes("pg_advisory_xact_lock")).length, 1);
});

it("takes the attendance lock before checking active off-site hours", async () => {
  const db = database().when("from off_site_work_assignment", [{ employeeUid: "emp" }]);
  setDbForTests(db);
  await assert.rejects(recordAttendancePunch.run({
    auth: { uid: "emp" },
    data: { branchId: "b1", kind: "checkIn", requestId: randomUUID() },
  }), (error) => error.code === "failed-precondition");
  const lock = db.calls.findIndex((call) => call.sql.includes("pg_advisory_xact_lock"));
  const checked = db.calls.findIndex((call) => call.sql.includes("FROM off_site_work_assignment"));
  assert.ok(lock >= 0 && checked > lock);
  assert.equal((await firestore.collection("attendance_entries").get()).size, 0);
});

it("returns scoped group entries and loads all attendees together", async () => {
  const db = database();
  setDbForTests(db);
  const now = new Date(Date.now() - 1000);
  const requestId = randomUUID();
  const workDate = workDateString(now);
  const request = {
    auth: { uid: "manager" },
    data: {
      branchId: "b1", requestId, workDate, checkInAt: now.toISOString(),
      employeeIds: ["e1", "e2"], status: "present", shiftName: "Morning",
    },
  };
  const result = await recordGroupAttendance.run(request);
  assert.equal(result.entries.length, 2);
  assert.deepEqual(result.entryIds, result.entries.map(({ id }) => id));
  assert.equal(result.entries[0].checkInAt, now.toISOString());
  const loads = db.calls.filter((call) => call.sql.includes("m.auth_uid = ANY"));
  assert.equal(loads.length, 1);
  assert.deepEqual(loads[0].params, [["e1", "e2"]]);
  const replay = await recordGroupAttendance.run(request);
  assert.deepEqual(replay, result);
  assert.equal((await firestore.collection("attendance_entries").get()).size, 2);
});

it("returns only scoped directory display fields in one profile batch", async () => {
  const db = database()
    .when("from branch where id = $1", [{ id: "b1", organizationId: "o1", status: "active" }])
    .when("m.auth_uid = ANY($2", [{ uid: "e1" }, { uid: "stale-projection" }]);
  setDbForTests(db);
  await Promise.all([
    firestore.doc("users/e1").set({
      organizationId: "o1", designation: "Stock Clerk", profilePhotoUrl: "photo.jpg", privateField: "hidden",
    }),
    firestore.doc("users/not-assigned").set({ organizationId: "o1", designation: "Other branch" }),
    firestore.doc("users/stale-projection").set({ organizationId: "o2", designation: "Other tenant" }),
  ]);
  const vars = { orgId: "o1", branchId: "b1", uids: ["e1", "not-assigned", "stale-projection"] };
  const result = await dataOp.run({
    auth: { uid: "manager" },
    data: { op: "GetDirectoryProfiles", vars },
  });
  assert.deepEqual(result.data.profiles, [{ uid: "e1", designation: "Stock Clerk", profilePhotoUrl: "photo.jpg" }]);
  assert.deepEqual(db.calls.find((call) => call.sql.includes("m.auth_uid = ANY($2")).params,
    ["o1", vars.uids, "b1", true]);
});
