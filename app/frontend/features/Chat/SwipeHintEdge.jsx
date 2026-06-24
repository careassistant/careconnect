import clsx from "clsx";

// Decorative resting hint that advertises a horizontal swipe gesture on a row.
// A thin color-coded bar pinned to one edge — faint at rest, brighter on row
// hover/focus. Lives at the extreme edge so it never collides with the row's
// text. The colour signals the action (red = remove/cancel, teal = qty/start/
// finish, blue = transfer); the one-time nudge teaches the swipe direction.
export function SwipeHintEdge({ edge, colorClass, testId }) {
  return (
    <span
      aria-hidden="true"
      data-testid={testId}
      className={clsx(
        "pointer-events-none absolute inset-y-2.5 z-10 w-1 rounded-full",
        "opacity-30 transition-opacity duration-200",
        "group-hover:opacity-80 group-focus-within:opacity-80",
        edge === "left" ? "left-0" : "right-0",
        colorClass,
      )}
    />
  );
}
