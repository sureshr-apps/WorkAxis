import assert from "node:assert/strict";
import { describe, it } from "node:test";
import type { Actor } from "../auth/roles";
import { runOperation } from "../data/dispatch";
import { operations } from "../data/registry";
import * as msg from "../notifications/messages";
import { routeFor, type PushMessage } from "../notifications/messages";
import { pushTo } from "../notifications/notify";
import type { Notifier } from "../notifications/push";
import { branchManagersOf, managersOf, recipientFor, unique, type Recipient } from "../notifications/recipients";
import { FakeDb } from "./fakeDb";

const admin: Actor = { uid: "adm", role: "orgAdmin", organizationId: "o1", branchIds: [] };
const manager: Actor = { uid: "bm1", role: "branchManager", organizationId: "o1", branchIds: ["b1"] };
const employee: Actor = { uid: "emp", role: "employee", organizationId: "o1", branchIds: ["b1"] };

/** Records what would have been sent. */
function recorder() {
  const sent: { recipients: Recipient[]; message: PushMessage }[] = [];
  const notifier: Notifier = {
    async notify(recipients, message) {
      sent.push({ recipients: [...recipients], message });
    },
  };
  return { sent, notifier };
}

/** Members of org o1: bm1 and bm2 manage b1, adm is the admin. */
const staffDb = () => new FakeDb().whenCall((c) => {
  if (/role = 'orgAdmin'/.test(c.sql)) return [{ uid: "adm" }];
  if (/role = 'branchManager'/.test(c.sql)) return [{ uid: "bm1" }, { uid: "bm2" }];
  return undefined;
});

function run(db: FakeDb, notifier: Notifier | undefined, actor: Actor, op: string, vars: Record<string, unknown> = {}) {
  return runOperation(
    operations,
    { db, actor, notifier, requireEmployeeAssetAcknowledgement: async () => false },
    { op, vars },
  );
}

describe("push routes", () => {
  it("sends each role to its own area", () => {
    assert.equal(routeFor("leaves", "employee"), "/employee/leaves");
    assert.equal(routeFor("leaves", "branchManager"), "/branch-manager/leaves");
    assert.equal(routeFor("leaves", "orgAdmin"), "/organization/leaves");
    assert.equal(routeFor("returns", "orgAdmin"), "/organization/returns");
    assert.equal(routeFor("attendance", "branchManager"), "/branch-manager/attendance");
    assert.equal(routeFor("attendance", "orgAdmin"), "/organization/attendance");
    // An employee's own attendance is on their home screen, a manager's on theirs.
    assert.equal(routeFor("selfAttendance", "employee"), "/employee");
    assert.equal(routeFor("selfAttendance", "branchManager"), "/branch-manager");
    assert.equal(routeFor("offSiteWork", "employee", "a1"), "/employee/off-site-work/a1");
    assert.equal(routeFor("offSiteWork", "orgAdmin", "a/../b"), "/organization/off-site-work/a%2F..%2Fb");
  });

  it("never puts coordinates or tokens in a notification", () => {
    const all = [
      msg.checkoutReminder(), msg.checkoutOverdueForEmployee(), msg.checkoutOverdueForManagers("Eve"),
      msg.sessionLimitForEmployee(), msg.sessionLimitForManagers("Eve"), msg.correctionRequested("Eve"),
      msg.correctionDecided(true), msg.overtimeAskedOfEmployee("Meera", "Sat 6 Dec, 6:00 pm to 8:00 pm", "o1"),
      msg.overtimeAskedByEmployee("Eve", "Sat 6 Dec, 6:00 pm to 8:00 pm"),
      msg.overtimeDecided(true, "Eve", "Sat 6 Dec, 6:00 pm to 8:00 pm"), msg.overtimeCancelled("Eve", "Sat 6 Dec"),
      msg.locationAlert("Eve", "outside", 15), msg.locationAlert("Eve", "locationOff", 15),
      msg.locationAlert("Eve", "mockedLocation"), msg.locationAlert("Eve", "trackingInterrupted"),
      msg.leaveSubmitted("Eve", "2026-11-24", "2026-11-25"), msg.leaveDecided(false),
      msg.returnSubmitted("Eve"), msg.returnDecided(true), msg.offSiteAssigned("Deliver stock", "a1"),
      msg.offSiteFinished("Eve", "Deliver stock", "a1", true),
    ];
    for (const message of all) {
      assert.ok(message.title.length > 0 && message.body.length > 0, message.type);
      assert.doesNotMatch(`${message.title} ${message.body}`, /\d{1,3}\.\d{4,}/); // no coordinates
    }
    assert.match(msg.locationAlert("Eve", "outside", 15).body, /Eve .*over 15 minutes/);
    assert.match(msg.overtimeAskedByEmployee("Eve", "Sat 6 Dec, 6:00 pm to 8:00 pm").body, /Eve asked to work overtime on Sat 6 Dec/);
    assert.equal(routeFor("overtime", "employee"), "/employee/overtime");
    assert.equal(routeFor("overtime", "branchManager"), "/branch-manager/overtime");
    assert.equal(routeFor("overtime", "orgAdmin"), "/organization/overtime");
    // Without a name the wording stays natural.
    assert.match(msg.correctionRequested(null).body, /^An employee/);
  });
});

describe("push recipients", () => {
  it("finds a branch's managers and the organization's admins, without the actor", async () => {
    const db = staffDb();
    assert.deepEqual(
      (await managersOf(db, "o1", "b1", { excludeUid: "bm1" })).map((r) => [r.uid, r.role]),
      [["bm2", "branchManager"], ["adm", "orgAdmin"]],
    );
    assert.deepEqual(
      (await managersOf(db, "o1", "b1", { adminsOnly: true })).map((r) => r.uid),
      ["adm"],
    );
    assert.deepEqual((await branchManagersOf(db, "o1", "b1")).map((r) => r.uid), ["bm1", "bm2"]);
    const scoped = db.calls.find((c) => /user_branch_assignment/.test(c.sql))!;
    assert.deepEqual(scoped.params, ["o1", "b1"]);
    assert.match(scoped.sql, /m\.status = 'active'/);
  });

  it("looks up one person's role and skips inactive or unknown members", async () => {
    const active = new FakeDb().when("from organization_member", [{ role: "branchManager", fullName: "Meera", status: "active" }]);
    assert.deepEqual(await recipientFor(active, "bm1"), [{ uid: "bm1", role: "branchManager" }]);
    const suspended = new FakeDb().when("from organization_member", [{ role: "employee", fullName: "Eve", status: "suspended" }]);
    assert.deepEqual(await recipientFor(suspended, "emp"), []);
    const platform = new FakeDb().when("from organization_member", [{ role: "platformOwner", fullName: "Owner", status: "active" }]);
    assert.deepEqual(await recipientFor(platform, "own"), []);
    assert.deepEqual(await recipientFor(new FakeDb(), "ghost"), []);
  });

  it("keeps one entry per person", () => {
    assert.deepEqual(
      unique([{ uid: "a", role: "orgAdmin" }, { uid: "a", role: "orgAdmin" }, { uid: "b", role: "employee" }]).map((r) => r.uid),
      ["a", "b"],
    );
  });
});

describe("sending a push is best-effort", () => {
  it("does nothing without a notifier and never throws", async () => {
    await pushTo({ db: new FakeDb() }, async () => { throw new Error("must not even look"); }, msg.checkoutReminder());
    const failing: Notifier = { notify: async () => { throw new Error("FCM down"); } };
    await pushTo({ db: new FakeDb(), notifier: failing }, async () => [{ uid: "e", role: "employee" }], msg.checkoutReminder());
    await pushTo({ db: new FakeDb(), notifier: failing }, async () => { throw new Error("SQL down"); }, msg.checkoutReminder());
  });
});

describe("operations that notify", () => {
  const leaveVars = { branchId: "b1", leaveTypeId: "lt1", startDate: "2026-12-07", endDate: "2026-12-08", reason: "Trip" };
  const submitDb = () => staffDb()
    .when("from branch where id", [{ id: "b1", name: "Main" }])
    .when("from organization_member where auth_uid", [{ id: "m1", fullName: "Eve" }])
    .whenCall((c) => /from organization_member\s+where auth_uid/i.test(c.sql) ? [{ id: "m1", fullName: "Eve" }] : undefined)
    .when("from leave_type", [{ id: "lt1" }])
    .when("insert into leave_request", [{ id: "lr1" }])
    .when("from leave_request r join branch", [{ id: "lr1", status: "pending", applicantName: "Eve", startDate: "2026-12-07", endDate: "2026-12-08" }]);

  it("tells a branch's managers and admins about a new leave request", async () => {
    const { sent, notifier } = recorder();
    await run(submitDb(), notifier, employee, "SubmitLeaveRequest", leaveVars);
    assert.equal(sent.length, 1);
    assert.equal(sent[0].message.type, "leaveSubmitted");
    assert.deepEqual(sent[0].recipients.map((r) => r.uid), ["bm1", "bm2", "adm"]);
    assert.match(sent[0].message.body, /Eve/);
  });

  it("sends a Branch Manager's own leave request to Org Admins only", async () => {
    const { sent, notifier } = recorder();
    await run(submitDb(), notifier, manager, "SubmitLeaveRequest", { ...leaveVars, activeBranchId: "b1" });
    assert.deepEqual(sent[0].recipients.map((r) => r.uid), ["adm"]);
  });

  it("does not notify when the request fails or no notifier is wired", async () => {
    const { sent, notifier } = recorder();
    await assert.rejects(run(submitDb(), notifier, employee, "SubmitLeaveRequest", { ...leaveVars, leaveTypeId: undefined }));
    assert.equal(sent.length, 0);
    await run(submitDb(), undefined, employee, "SubmitLeaveRequest", leaveVars); // no throw
  });

  it("tells the submitter their return was decided", async () => {
    const db = new FakeDb()
      .whenCall((c) => /from organization_member\s+where auth_uid/i.test(c.sql) && c.params[0] === "adm"
        ? [{ id: "adm-m", authUid: "adm", fullName: "Ann" }] : undefined)
      .when("from return_record where id", [{
        status: "pending", organizationId: "o1", branchId: "b1", employeeId: "m1", submitterUid: "emp",
      }])
      .when("update return_record", [{ id: "r1" }])
      .when("from organization_member", [{ role: "employee", fullName: "Eve", status: "active" }]);
    const { sent, notifier } = recorder();
    await run(db, notifier, admin, "UpdateReturnRecordReview", { id: "r1", status: "approved" });
    assert.equal(sent.length, 1);
    assert.equal(sent[0].message.type, "returnDecided");
    assert.equal(sent[0].message.title, "Return approved");
    assert.deepEqual(sent[0].recipients, [{ uid: "emp", role: "employee" }]);
  });
});
