import dayjs from "dayjs";

export function getRange(viewMode, currentDate) {
  const d = dayjs(currentDate);
  if (viewMode === "day") return [d.startOf("day"), d.endOf("day")];
  if (viewMode === "month") return [d.startOf("month"), d.endOf("month")];
  return [d.startOf("day"), d.add(6, "day").endOf("day")];
}

export function formatRangeLabel(viewMode, currentDate) {
  const [start, end] = getRange(viewMode, currentDate);
  if (viewMode === "day") return start.format("dddd, MMM D");
  if (viewMode === "month") return start.format("MMMM YYYY");
  return `${start.format("MMM D")} – ${end.format("MMM D")}`;
}

export function shiftDate(currentDate, viewMode, direction) {
  const d = dayjs(currentDate);
  if (viewMode === "day") return d.add(direction, "day").toDate();
  if (viewMode === "month") return d.add(direction, "month").toDate();
  return d.add(direction * 7, "day").toDate();
}

export function isBookingVisible(booking) {
  return booking.status === "tentative" || (booking.status === "upcoming" && !!booking.checkin_at);
}
