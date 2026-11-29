import { decideRescueActions, RescueState } from "../../src/responsibilities/rescueRules";
import { computeReliability, OccurrenceStat } from "../../src/reports/reliability";
import { evaluateSlots, rankSlots, suggestTimes, withinWeekly, MemberInput } from "../../src/availability/algorithm";
import { confirmationDeadline, initialStatus } from "../../src/events/model";
import { generateInviteCode } from "../../src/groups/groups";

const H = 3600000;
const now = Date.parse("2026-12-01T12:00:00Z");

function state(p: Partial<RescueState>): RescueState {
  return {
    status: "upcoming",
    responsibilityStatus: "awaiting_confirmation",
    startAt: now + 48 * H,
    confirmationDeadline: now + 24 * H,
    primaryId: "lead",
    backupId: "backup",
    rescue: { requestSent: false, reminderSent: false, escalated: false, replacementNeededNotified: false },
    reminderMinutes: [],
    remindersSent: [],
    ...p,
  };
}
const kinds = (s: RescueState, t = now) => decideRescueActions(s, t).map((a) => a.kind);

describe("automatic responsibility rescue rules", () => {
  it("sends a confirmation request once", () => {
    expect(kinds(state({}))).toEqual(["send_confirmation_request"]);
    expect(kinds(state({ rescue: { requestSent: true, reminderSent: false, escalated: false, replacementNeededNotified: false } }))).toEqual([]);
  });
  it("sends a reminder 6h before the deadline", () => {
    const s = state({ rescue: { requestSent: true, reminderSent: false, escalated: false, replacementNeededNotified: false } });
    expect(kinds(s, now + 19 * H)).toEqual(["send_confirmation_reminder"]);
  });
  it("marks at-risk and escalates after a missed deadline", () => {
    const s = state({ rescue: { requestSent: true, reminderSent: true, escalated: false, replacementNeededNotified: false } });
    expect(kinds(s, now + 25 * H)).toEqual(["mark_at_risk", "escalate"]);
  });
  it("needs a replacement when no backup exists", () => {
    const s = state({ backupId: null, rescue: { requestSent: true, reminderSent: true, escalated: false, replacementNeededNotified: false } });
    expect(kinds(s, now + 25 * H)).toEqual(["mark_at_risk", "escalate", "mark_replacement_needed", "notify_replacement_needed"]);
  });
  it("escalates at-risk to replacement-needed close to the start", () => {
    const s = state({ responsibilityStatus: "at_risk", rescue: { requestSent: true, reminderSent: true, escalated: true, replacementNeededNotified: false } });
    expect(kinds(s, now + 43 * H)).toEqual(["mark_replacement_needed", "notify_replacement_needed"]);
  });
  it("does nothing for confirmed, cancelled or past events (no duplicates)", () => {
    expect(kinds(state({ responsibilityStatus: "confirmed" }))).toEqual([]);
    expect(kinds(state({ status: "cancelled" }))).toEqual([]);
    expect(kinds(state({}), now + 49 * H)).toEqual([]);
    const notified = state({ responsibilityStatus: "replacement_needed", rescue: { requestSent: true, reminderSent: true, escalated: true, replacementNeededNotified: true } });
    expect(kinds(notified)).toEqual([]);
  });
  it("emits each event reminder once", () => {
    const s = state({ responsibilityStatus: "confirmed", reminderMinutes: [60, 1440], remindersSent: [1440] });
    expect(decideRescueActions(s, now + 47.5 * H)).toEqual([{ kind: "event_reminder", minutes: 60 }]);
  });
});

describe("event model helpers", () => {
  it("auto-confirms self-assignment and requires a lead otherwise", () => {
    expect(initialStatus("me", "me")).toBe("confirmed");
    expect(initialStatus("other", "me")).toBe("awaiting_confirmation");
    expect(initialStatus(null, "me")).toBe("replacement_needed");
  });
  it("computes a sensible confirmation deadline", () => {
    const start = new Date(now + 72 * H);
    expect(confirmationDeadline(start, 24, now).getTime()).toBe(now + 48 * H);
    const soon = new Date(now + 3 * H);
    const dl = confirmationDeadline(soon, 24, now).getTime();
    expect(dl).toBeGreaterThanOrEqual(now);
    expect(dl).toBeLessThan(soon.getTime());
  });
  it("generates unambiguous invite codes", () => {
    const c = generateInviteCode();
    expect(c).toMatch(/^[A-HJ-NP-Z2-9]{8}$/);
  });
});

describe("reliability dashboard aggregation", () => {
  const occ = (p: Partial<OccurrenceStat>): OccurrenceStat => ({
    startAt: now - 2 * 86400000,
    status: "completed",
    hadPrimary: true,
    confirmedOnTime: true,
    confirmedAt: now - 3 * 86400000,
    goingCount: 10,
    attendedCount: 8,
    lastMinuteReplacements: 0,
    ...p,
  });
  it("returns nulls (not fake numbers) for an empty group", () => {
    const r = computeReliability([], { outstanding: 0, overdue: 0 }, 30, now);
    expect(r.totalEvents).toBe(0);
    expect(r.reliabilityScore).toBeNull();
    expect(r.confirmationRate).toBeNull();
  });
  it("computes rates from real records", () => {
    const r = computeReliability(
      [occ({}), occ({ status: "missed", confirmedAt: null, goingCount: 5, attendedCount: 0 }), occ({ status: "cancelled" }), occ({ lastMinuteReplacements: 1 }), occ({ startAt: now + 86400000, status: "upcoming" })],
      { outstanding: 4, overdue: 1 },
      30,
      now,
    );
    expect(r.totalEvents).toBe(4);
    expect(r.completed).toBe(2);
    expect(r.missed).toBe(1);
    expect(r.cancelled).toBe(1);
    expect(r.completionRate).toBeCloseTo(66.7, 1);
    expect(r.confirmationRate).toBeCloseTo(66.7, 1);
    expect(r.attendanceRate).toBe(80);
    expect(r.lastMinuteReplacements).toBe(1);
    expect(r.outstandingTasks).toBe(4);
    expect(r.trend).toHaveLength(8);
    expect(r.reliabilityScore).not.toBeNull();
  });
});

describe("availability finder", () => {
  const slot = (iso: string, hours = 2) => ({ start: new Date(iso), end: new Date(new Date(iso).getTime() + hours * H) });
  const weekdays9to17 = { timezone: "UTC", windows: { "1": [{ start: "09:00", end: "17:00" }], "2": [{ start: "09:00", end: "17:00" }], "3": [{ start: "09:00", end: "17:00" }], "4": [{ start: "09:00", end: "17:00" }], "5": [{ start: "09:00", end: "17:00" }] } };

  it("uses weekly windows when there is no explicit answer", () => {
    expect(withinWeekly(weekdays9to17, slot("2026-12-02T10:00:00Z"))).toBe(true); // Wed
    expect(withinWeekly(weekdays9to17, slot("2026-12-02T16:00:00Z"))).toBe(false);
    expect(withinWeekly(weekdays9to17, slot("2026-12-05T10:00:00Z"))).toBe(false); // Sat
    expect(withinWeekly(null, slot("2026-12-05T10:00:00Z"))).toBeNull();
  });

  it("scores slots and lets existing commitments override answers", () => {
    const slots = [slot("2026-12-02T10:00:00Z"), slot("2026-12-02T18:00:00Z")];
    const members: MemberInput[] = [
      { userId: "a", name: "A", answers: { "0": "yes", "1": "yes" }, busy: [] },
      { userId: "b", name: "B", answers: { "0": "yes", "1": "no" }, busy: [] },
      { userId: "c", name: "C", answers: { "1": "yes" }, busy: [slot("2026-12-02T09:00:00Z", 3)] },
      { userId: "d", name: "D", weekly: weekdays9to17, busy: [] },
    ];
    const res = evaluateSlots(slots, members);
    expect(res[0].available).toBe(2);
    expect(res[0].conflicts).toBe(1);
    expect(res[0].likely).toBe(1);
    expect(res[1].available).toBe(2);
    expect(res[1].unavailable).toBe(1);
    expect(rankSlots(res)[0].index).toBe(0);
  });

  it("suggests the best overlapping free windows", () => {
    const members: MemberInput[] = [
      { userId: "a", name: "A", weekly: weekdays9to17, busy: [] },
      { userId: "b", name: "B", weekly: weekdays9to17, busy: [slot("2026-12-02T09:00:00Z", 4)] },
      { userId: "c", name: "C", busy: [] },
    ];
    const s = suggestTimes(new Date("2026-12-02T00:00:00Z"), new Date("2026-12-03T00:00:00Z"), 120, "UTC", members, { max: 3 });
    expect(s[0].available).toBe(3);
    expect(new Date(s[0].start).toISOString()).toBe("2026-12-02T13:00:00.000Z");
    // non-overlapping suggestions
    for (let i = 1; i < s.length; i++) for (let j = 0; j < i; j++) expect(s[i].start >= s[j].end || s[j].start >= s[i].end).toBe(true);
  });
});
