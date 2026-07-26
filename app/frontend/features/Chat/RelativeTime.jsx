import { useState } from "react";
import dayjs from "dayjs";
import relativeTime from "dayjs/plugin/relativeTime";
import calendar from "dayjs/plugin/calendar";
import isToday from "dayjs/plugin/isToday";
import advancedFormat from "dayjs/plugin/advancedFormat";

dayjs.extend(relativeTime);
dayjs.extend(calendar);
dayjs.extend(isToday);
dayjs.extend(advancedFormat);

const CALENDAR_OPTIONS = {
  sameDay: "[Today at] h:mm A",
  lastDay: "[Yesterday at] h:mm A",
  lastWeek: "dddd [at] h:mm A",
  sameElse: function () {
    return this.year() === dayjs().year()
      ? this.format("MMMM Do")
      : this.format("MMMM D, YYYY");
  },
};

export function relativeDateFormat(date) {
  return date.isToday()
    ? date.fromNow()
    : date.calendar(null, CALENDAR_OPTIONS);
}

export function fullDateFormat(date) {
  return date.year() === dayjs().year()
    ? date.format("MMMM Do [at] h:mm A")
    : date.format("MMMM D, YYYY [at] h:mm A");
}

const FORMATS = [relativeDateFormat, fullDateFormat];

export function RelativeTime({
  time,
  align = "left",
  className = "",
  textColor = "text-xs text-zinc-400 ",
  children,
}) {
  const [format, setFormat] = useState(0);
  const date = dayjs(time);

  return (
    <div className={`flex mt-1 ${align === "right" ? "justify-end" : "justify-start"} ${className}`}>
      <span
        className={`inline-block ${textColor} select-none`}
        onClick={() => setFormat((format + 1) % FORMATS.length)}
        onMouseLeave={() => setFormat(0)}
      >
        {children}
        {FORMATS[format](date)}
      </span>
    </div>
  );
}
