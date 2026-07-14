import clsx from "clsx";
import dayjs from "dayjs";
import { PopoverButton } from "@/components/catalyst/popover";
import { DATE_TIME_TEMPLATES } from "./useCommandTemplates";

// Finds the active date/time slot (if any) in the current line: which
// book_appointment/reschedule_booking template's literal prefix matches,
// and what trailing text (if any) follows it. Deliberately regex-based
// against each template's known literal wording (see DATE_TIME_TEMPLATES in
// useCommandTemplates.js) rather than re-deriving the general slot-matching
// engine in useTemplateMatches.js — these two templates always place the
// date/time slot last, so a simple prefix match is sufficient and this
// stays a plain, independently-testable function.
export function findActiveDateTimeSlot(lastLine) {
  for (const config of DATE_TIME_TEMPLATES) {
    const match = lastLine.match(config.prefixPattern);
    if (!match) continue;

    return { config, prefixLength: match[0].length, tail: lastLine.slice(match[0].length) };
  }
  return null;
}

// Presentational only: given the detected active slot and whether it's
// filled (isChip), renders the invisible layout-matching spacer (same
// technique AutocompletePlugin uses for ghost text) followed by either a
// styled chip or an unlabeled clickable hotspot. Must render inside a
// <Popover> (see DateTimePickerPlugin) so PopoverButton's click opens the
// picker automatically — this component owns no open/close state itself.
export function DateTimeChipOverlay({ active, isChip, pendingDelete, spacerText, buttonRef }) {
  if (!active) return null;

  // When filled, the real contentEditable text underneath is the raw ISO
  // string (e.g. "2026-07-15T13:00:00"), which is usually wider than the
  // friendly label the chip displays (e.g. "Jul 15, 1:00 PM") — rendering the
  // chip at its own natural width left the raw text's tail peeking out past
  // the chip's right edge. Reserving the tail's own width via an invisible
  // twin span, then absolutely positioning the chip to fill that exact box,
  // guarantees the chip always fully covers the real text regardless of
  // which string happens to be longer.
  const chip = isChip ? (
    <span className="relative inline-block align-baseline">
      <span className="invisible whitespace-pre">{active.tail}</span>
      <PopoverButton
        ref={buttonRef}
        as="span"
        role="button"
        aria-label="Pick a date and time"
        className={clsx(
          "pointer-events-auto absolute inset-0 flex cursor-pointer items-center justify-center whitespace-nowrap",
          "rounded-md border px-1.5 text-xs",
          pendingDelete
            ? "border-red-400 bg-red-100 dark:bg-red-950"
            : "border-blue-400 bg-blue-100 dark:bg-blue-950",
        )}
      >
        📅 {dayjs(active.tail).format("MMM D, h:mm A")}
      </PopoverButton>
    </span>
  ) : (
    <PopoverButton
      ref={buttonRef}
      as="span"
      role="button"
      aria-label="Pick a date and time"
      className="pointer-events-auto inline-block h-4 min-w-16 cursor-pointer align-baseline"
    />
  );

  return (
    <div className="pointer-events-none absolute top-0 left-0 right-0">
      <span className="invisible whitespace-pre">{spacerText}</span>
      {chip}
    </div>
  );
}
