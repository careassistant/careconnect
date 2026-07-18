import dayjs from "dayjs";
import { getRange, formatRangeLabel, shiftDate, isBookingVisible } from "../dateRange";

describe("getRange", () => {
  it("returns a 7-day rolling window starting on currentDate for week view", () => {
    const [start, end] = getRange("week", new Date("2026-07-18T00:00:00"));
    expect(start.format("YYYY-MM-DD")).toBe("2026-07-18");
    expect(end.format("YYYY-MM-DD")).toBe("2026-07-24");
  });

  it("returns just the current day for day view", () => {
    const [start, end] = getRange("day", new Date("2026-07-18T00:00:00"));
    expect(start.format("YYYY-MM-DD")).toBe("2026-07-18");
    expect(end.format("YYYY-MM-DD")).toBe("2026-07-18");
  });

  it("returns the full calendar month for month view", () => {
    const [start, end] = getRange("month", new Date("2026-07-18T00:00:00"));
    expect(start.format("YYYY-MM-DD")).toBe("2026-07-01");
    expect(end.format("YYYY-MM-DD")).toBe("2026-07-31");
  });
});

describe("formatRangeLabel", () => {
  it("formats a week range as a date span", () => {
    expect(formatRangeLabel("week", new Date("2026-07-18T00:00:00"))).toBe("Jul 18 – Jul 24");
  });

  it("formats a day range as a full weekday date", () => {
    expect(formatRangeLabel("day", new Date("2026-07-18T00:00:00"))).toBe("Saturday, Jul 18");
  });

  it("formats a month range as month and year", () => {
    expect(formatRangeLabel("month", new Date("2026-07-18T00:00:00"))).toBe("July 2026");
  });
});

describe("shiftDate", () => {
  it("moves forward one day in day view", () => {
    const next = shiftDate(new Date("2026-07-18T00:00:00"), "day", 1);
    expect(dayjs(next).format("YYYY-MM-DD")).toBe("2026-07-19");
  });

  it("moves back one day in day view", () => {
    const prev = shiftDate(new Date("2026-07-18T00:00:00"), "day", -1);
    expect(dayjs(prev).format("YYYY-MM-DD")).toBe("2026-07-17");
  });

  it("moves forward 7 days in week view", () => {
    const next = shiftDate(new Date("2026-07-18T00:00:00"), "week", 1);
    expect(dayjs(next).format("YYYY-MM-DD")).toBe("2026-07-25");
  });

  it("moves forward one month in month view", () => {
    const next = shiftDate(new Date("2026-07-18T00:00:00"), "month", 1);
    expect(dayjs(next).format("YYYY-MM")).toBe("2026-08");
  });
});

describe("isBookingVisible", () => {
  it("is true for a tentative booking", () => {
    expect(isBookingVisible({ status: "tentative" })).toBe(true);
  });

  it("is true for an upcoming booking with checkin_at", () => {
    expect(isBookingVisible({ status: "upcoming", checkin_at: "2026-07-18T09:00:00Z" })).toBe(true);
  });

  it("is false for a plain upcoming booking with no checkin_at", () => {
    expect(isBookingVisible({ status: "upcoming" })).toBe(false);
  });

  it("is false for a cancelled booking", () => {
    expect(isBookingVisible({ status: "cancelled" })).toBe(false);
  });
});
