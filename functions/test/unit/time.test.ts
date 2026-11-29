import { expandOccurrences, findOverlaps, occurrenceIdFor, overlaps } from "../../src/scheduling/time";
import { selfOverlaps, formatConflictMessage } from "../../src/scheduling/conflicts";

const d = (iso: string) => new Date(iso);

describe("overlaps", () => {
  it("detects the spec example (family 10-12 vs choir 11-13)", () => {
    expect(overlaps({ start: d("2026-12-06T10:00:00Z"), end: d("2026-12-06T12:00:00Z") }, { start: d("2026-12-06T11:00:00Z"), end: d("2026-12-06T13:00:00Z") })).toBe(true);
  });
  it("treats back-to-back as no conflict", () => {
    expect(overlaps({ start: d("2026-12-06T10:00:00Z"), end: d("2026-12-06T12:00:00Z") }, { start: d("2026-12-06T12:00:00Z"), end: d("2026-12-06T13:00:00Z") })).toBe(false);
  });
  it("handles events crossing midnight", () => {
    const party = { start: d("2026-12-31T22:00:00Z"), end: d("2027-01-01T02:00:00Z") };
    const early = { start: d("2027-01-01T01:00:00Z"), end: d("2027-01-01T03:00:00Z") };
    const later = { start: d("2027-01-01T02:30:00Z"), end: d("2027-01-01T04:00:00Z") };
    expect(overlaps(party, early)).toBe(true);
    expect(overlaps(party, later)).toBe(false);
  });
  it("handles containment", () => {
    expect(overlaps({ start: d("2026-12-06T09:00:00Z"), end: d("2026-12-06T18:00:00Z") }, { start: d("2026-12-06T11:00:00Z"), end: d("2026-12-06T12:00:00Z") })).toBe(true);
  });
  it("compares absolute instants across timezones", () => {
    // 10:00 in Kigali (UTC+2) == 08:00Z ; 09:30 in London (UTC+0 in Dec) == 09:30Z
    const kigali = { start: d("2026-12-06T10:00:00+02:00"), end: d("2026-12-06T12:00:00+02:00") };
    const london = { start: d("2026-12-06T09:30:00+00:00"), end: d("2026-12-06T10:30:00+00:00") };
    expect(overlaps(kigali, london)).toBe(true);
  });
});

describe("expandOccurrences", () => {
  const from = d("2026-01-01T00:00:00Z");
  const to = d("2027-12-31T00:00:00Z");

  it("returns the single occurrence for non-recurring events", () => {
    const r = expandOccurrences(d("2026-12-06T10:00:00Z"), d("2026-12-06T12:00:00Z"), "UTC", { freq: "none" }, from, to);
    expect(r).toHaveLength(1);
  });

  it("expands daily with interval and count", () => {
    const r = expandOccurrences(d("2026-12-01T08:00:00Z"), d("2026-12-01T09:00:00Z"), "UTC", { freq: "daily", interval: 2, count: 4 }, from, to);
    expect(r.map((x) => x.start.toISOString())).toEqual([
      "2026-12-01T08:00:00.000Z",
      "2026-12-03T08:00:00.000Z",
      "2026-12-05T08:00:00.000Z",
      "2026-12-07T08:00:00.000Z",
    ]);
  });

  it("expands weekly on multiple weekdays and respects until", () => {
    // 2026-12-01 is a Tuesday
    const r = expandOccurrences(d("2026-12-01T18:00:00Z"), d("2026-12-01T19:00:00Z"), "UTC", { freq: "weekly", byWeekday: [2, 4], until: d("2026-12-15T23:59:00Z") }, from, to);
    expect(r.map((x) => x.start.toISOString().slice(0, 10))).toEqual(["2026-12-01", "2026-12-03", "2026-12-08", "2026-12-10", "2026-12-15"]);
  });

  it("keeps wall-clock time across DST changes", () => {
    // New York: weekly 10:00 local, spanning the March 2027 DST switch (Mar 14)
    const start = d("2027-03-07T15:00:00Z"); // 10:00 EST
    const r = expandOccurrences(start, new Date(start.getTime() + 3600000), "America/New_York", { freq: "weekly", count: 2 }, from, to);
    expect(r[0].start.toISOString()).toBe("2027-03-07T15:00:00.000Z");
    expect(r[1].start.toISOString()).toBe("2027-03-14T14:00:00.000Z"); // 10:00 EDT
  });

  it("clamps monthly day-31 events to the month end", () => {
    const r = expandOccurrences(d("2027-01-31T12:00:00Z"), d("2027-01-31T13:00:00Z"), "UTC", { freq: "monthly", count: 3 }, from, to);
    expect(r.map((x) => x.start.toISOString().slice(0, 10))).toEqual(["2027-01-31", "2027-02-28", "2027-03-31"]);
  });

  it("filters to the window but counts from the series start", () => {
    const r = expandOccurrences(d("2026-12-01T08:00:00Z"), d("2026-12-01T09:00:00Z"), "UTC", { freq: "daily", count: 5 }, d("2026-12-03T00:00:00Z"), to);
    expect(r).toHaveLength(3);
  });

  it("produces stable occurrence ids from the original start", () => {
    const r = expandOccurrences(d("2026-12-01T08:00:00Z"), d("2026-12-01T09:00:00Z"), "UTC", { freq: "daily", count: 2 }, from, to);
    expect(occurrenceIdFor("ev1", r[1].originalStart)).toBe(`ev1_${d("2026-12-02T08:00:00Z").getTime()}`);
  });

  it("rejects zero-length events", () => {
    expect(() => expandOccurrences(d("2026-12-01T08:00:00Z"), d("2026-12-01T08:00:00Z"), "UTC", { freq: "none" }, from, to)).toThrow();
  });

  it("detects conflicts between recurring occurrences and an existing commitment", () => {
    const series = expandOccurrences(d("2026-12-06T10:00:00Z"), d("2026-12-06T12:00:00Z"), "UTC", { freq: "weekly", count: 4 }, from, to);
    const choir = [{ start: d("2026-12-20T11:00:00Z"), end: d("2026-12-20T13:00:00Z") }];
    const hits = findOverlaps(series, choir);
    expect(hits).toHaveLength(1);
    expect(hits[0].candidate.start.toISOString()).toBe("2026-12-20T10:00:00.000Z");
  });
});

describe("conflict helpers", () => {
  it("selfOverlaps catches overlapping candidates", () => {
    expect(selfOverlaps([
      { occurrenceId: "a", start: d("2026-12-06T10:00:00Z"), end: d("2026-12-06T12:00:00Z") },
      { occurrenceId: "b", start: d("2026-12-06T11:00:00Z"), end: d("2026-12-06T13:00:00Z") },
    ])).toBe(true);
  });
  it("builds a message naming the event and group", () => {
    const msg = formatConflictMessage(
      [{ userId: "u", occurrenceId: "o", title: "Choir rehearsal", groupName: "Sunday Choir", groupId: "g", role: "primary", startAt: d("2026-12-06T11:00:00Z").getTime(), endAt: d("2026-12-06T13:00:00Z").getTime(), candidateStart: 0 }],
      "Elena",
    );
    expect(msg).toContain("Choir rehearsal");
    expect(msg).toContain("Sunday Choir");
    expect(msg).toContain("Elena");
  });
});
