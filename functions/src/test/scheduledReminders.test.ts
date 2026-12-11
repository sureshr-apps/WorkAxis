import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  deliverReminders,
  reminderKey,
  shiftReminderDateRanges,
  shiftStartsDue,
  type ReminderDelivery,
  type ScheduledEmployee,
  type ScheduledReminder,
} from "../attendance/scheduledReminders";
import type { PushMessage } from "../notifications/messages";
import type { ScheduleSpan } from "../attendance/shiftWindow";

// Times are Asia/Kolkata (+05:30). 23 Nov 2026 is a Monday.
const ist = (local: string) => new Date(`${local}+05:30`);
const span = (shiftHours: string, extra: Partial<ScheduleSpan> = {}): ScheduleSpan => ({
  effectiveFrom: "2026-01-01",
  shiftHours,
  dailyWorkHours: 8,
  weeklyDaysOff: [0],
  ...extra,
});
const employee = (uid: string, shiftHours: string, extra: Partial<ScheduleSpan> = {}): ScheduledEmployee => ({
  uid,
  spans: [span(shiftHours, extra)],
});

describe("shift start reminders", () => {
  it("limits indexed schedule reads to local minutes across midnight", () => {
    assert.deepEqual(shiftReminderDateRanges(ist("2026-11-24T00:05:00")), [
      { day: "2026-11-23", first: 1430, last: 1439 },
      { day: "2026-11-24", first: 0, last: 5 },
    ]);
  });
  it("finds shifts that started in the last 15 minutes", () => {
    const due = shiftStartsDue(
      [employee("a", "06:00 AM - 02:00 PM"), employee("b", "09:00 AM - 05:00 PM")],
      ist("2026-11-23T06:03:00"),
    );
    assert.deepEqual(due.map((d) => d.employeeUid), ["a"]);
    assert.equal(due[0].startAt.getTime(), ist("2026-11-23T06:00:00").getTime());
  });

  it("is quiet before the start and after the lookback", () => {
    const staff = [employee("a", "06:00 AM - 02:00 PM")];
    assert.equal(shiftStartsDue(staff, ist("2026-11-23T05:59:00")).length, 0);
    assert.equal(shiftStartsDue(staff, ist("2026-11-23T06:16:00")).length, 0);
  });

  it("finds a night shift that started just before midnight, after midnight", () => {
    const due = shiftStartsDue([employee("n", "11:55 PM - 07:55 AM")], ist("2026-11-24T00:05:00"));
    assert.equal(due.length, 1);
    assert.equal((due[0] as { shiftDate: string }).shiftDate, "2026-11-23");
  });

  it("skips a weekly day off", () => {
    // 22 Nov 2026 is a Sunday.
    assert.equal(shiftStartsDue([employee("a", "06:00 AM - 02:00 PM")], ist("2026-11-22T06:01:00")).length, 0);
  });

  it("names each reminder so it is only sent once", () => {
    const [shift] = shiftStartsDue([employee("a", "06:00 AM - 02:00 PM")], ist("2026-11-23T06:01:00"));
    assert.equal(reminderKey(shift), "shiftStart_a_2026-11-23");
    assert.equal(
      reminderKey({
        kind: "overtimeStart",
        employeeUid: "a",
        startAt: ist("2026-11-23T16:00:00"),
        endAt: ist("2026-11-23T18:00:00"),
        requestId: "r1",
      }),
      "overtimeStart_a_r1",
    );
  });
});

describe("delivering reminders", () => {
  const shiftStart: ScheduledReminder = {
    kind: "shiftStart",
    employeeUid: "a",
    startAt: ist("2026-11-23T06:00:00"),
    shiftDate: "2026-11-23",
  };
  const overtimeStart: ScheduledReminder = {
    kind: "overtimeStart",
    employeeUid: "a",
    startAt: ist("2026-11-23T16:00:00"),
    endAt: ist("2026-11-23T18:00:00"),
    requestId: "r1",
  };

  function rig(options: { checkedIn?: boolean; onLeave?: boolean } = {}) {
    const sent: { uids: string[]; message: PushMessage }[] = [];
    const claimed = new Set<string>();
    const delivery: ReminderDelivery = {
      checks: {
        alreadyCheckedIn: async () => options.checkedIn === true,
        onLeave: async () => options.onLeave === true,
      },
      async submit(id, recipients, message) {
        if (claimed.has(id)) return false;
        sent.push({ uids: recipients.map((r) => r.uid), message });
        claimed.add(id);
        return true;
      },
      recipients: async (uid) => [{ uid, role: "employee" }],
    };
    return { sent, delivery };
  }

  it("tells an employee their shift has started and, later, their overtime has", async () => {
    const { sent, delivery } = rig();

    const count = await deliverReminders([shiftStart, overtimeStart], delivery);

    assert.equal(count, 2);
    assert.deepEqual(sent.map((s) => s.message.type), ["shiftStart", "overtimeStart"]);
    assert.match(sent[0].message.body, /6:00 am/i);
    assert.match(sent[1].message.body, /4:00 pm to 6:00 pm/i);
    assert.deepEqual(sent[0].uids, ["a"]);
  });

  it("sends each reminder once however many sweeps see it", async () => {
    const { sent, delivery } = rig();
    await deliverReminders([shiftStart], delivery);
    await deliverReminders([shiftStart], delivery);
    assert.equal(sent.length, 1);
  });

  it("says nothing to someone already checked in", async () => {
    const { sent, delivery } = rig({ checkedIn: true });
    assert.equal(await deliverReminders([shiftStart, overtimeStart], delivery), 0);
    assert.equal(sent.length, 0);
  });

  it("says nothing about a shift on approved leave, but still reminds about overtime", async () => {
    const { sent, delivery } = rig({ onLeave: true });
    await deliverReminders([shiftStart, overtimeStart], delivery);
    assert.deepEqual(sent.map((s) => s.message.type), ["overtimeStart"]);
  });

  it("keeps going when one reminder fails", async () => {
    const { sent, delivery } = rig();
    let first = true;
    delivery.recipients = async (uid) => {
      if (first) {
        first = false;
        throw new Error("lookup failed");
      }
      return [{ uid, role: "employee" }];
    };
    await deliverReminders([shiftStart, overtimeStart], delivery);
    assert.deepEqual(sent.map((s) => s.message.type), ["overtimeStart"]);
    await deliverReminders([shiftStart], delivery);
    assert.deepEqual(sent.map((s) => s.message.type), ["overtimeStart", "shiftStart"]);
  });
});
