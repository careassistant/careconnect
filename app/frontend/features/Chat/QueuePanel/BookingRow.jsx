import { useRef, useState } from "react";
import { useDraggable } from "@dnd-kit/core";
import { formatTime, formatDuration } from "../Box/timeUtils";
import { useHoldGesture } from "../Box/useHoldGesture";

const WARN_MINUTES = 15;
const URGENT_MINUTES = 30;
const SWIPE_REVEAL_PX = 64;
const SWIPE_INTENT_PX = 8;

function waitingMinutes(isoString) {
  if (!isoString) return 0;
  return Math.floor((Date.now() - new Date(isoString).getTime()) / 60000);
}

export function BookingRow({
  booking,
  canStart = false,
  onStart,
  onCancel,
  busy = false,
}) {
  const isInSession = booking.queue_status === "In session";
  const actionable = !isInSession && !busy;
  const waitingSince = booking.waiting_since;
  const inSessionSince = booking.in_session_since;
  const proName = booking.pro_full_name;
  const mins = isInSession ? 0 : waitingMinutes(waitingSince);
  const isWarning =
    !isInSession && mins >= WARN_MINUTES && mins < URGENT_MINUTES;
  const isUrgent = !isInSession && mins >= URGENT_MINUTES;

  const [revealed, setRevealed] = useState(false);
  const swipeRef = useRef({ startX: null });

  const startHold = useHoldGesture({
    duration: 1000,
    onComplete: () => onStart?.(booking),
    disabled: !canStart || !actionable || revealed,
  });

  const cancelHold = useHoldGesture({
    duration: 800,
    onComplete: () => {
      setRevealed(false);
      onCancel?.(booking);
    },
  });

  const {
    attributes,
    listeners,
    setNodeRef: setDragRef,
    isDragging,
  } = useDraggable({
    id: booking.queue_id,
    data: { booking },
    disabled: isInSession || busy,
  });

  // Swipe-left detection on the row body. A still press feeds the start hold;
  // a horizontal drag cancels the hold and reveals the cancel affordance.
  function onBodyPointerDown(e) {
    if (!actionable) return;
    swipeRef.current.startX = e.clientX;
    if (canStart) startHold.handlers.onPointerDown(e);
  }
  function onBodyPointerMove(e) {
    if (swipeRef.current.startX == null) return;
    const dx = e.clientX - swipeRef.current.startX;
    if (dx < -SWIPE_INTENT_PX) startHold.cancel();
    if (dx <= -SWIPE_REVEAL_PX) setRevealed(true);
    else if (dx > SWIPE_INTENT_PX) setRevealed(false);
  }
  function onBodyPointerEnd(e) {
    swipeRef.current.startX = null;
    if (canStart) startHold.handlers.onPointerUp(e);
  }

  return (
    <div
      className="relative overflow-hidden border-b last:border-0"
      style={{ borderColor: "var(--cc-panel-divider)" }}
    >
      {!isInSession && (
        <div className="absolute inset-y-0 right-0 flex items-stretch">
          <button
            type="button"
            aria-label="Hold to cancel booking"
            {...cancelHold.handlers}
            className="relative flex w-16 select-none touch-none items-center justify-center bg-red-500 text-[10px] font-bold uppercase tracking-wide text-white"
          >
            Cancel
            <span
              className="absolute bottom-0 left-0 h-0.5 bg-white"
              style={{
                width: `${cancelHold.progress * 100}%`,
                transition: "none",
              }}
            />
          </button>
        </div>
      )}

      <div
        className={`relative ${busy ? "opacity-50" : ""} ${isDragging ? "opacity-40" : ""}`}
        style={{
          transform: revealed
            ? `translateX(-${SWIPE_REVEAL_PX}px)`
            : "translateX(0)",
          transition: "transform 0.18s ease",
          backgroundColor: "var(--cc-panel-bg)",
          touchAction: "pan-y",
        }}
      >
        <div
          className={`relative flex items-start gap-3 px-4 py-2.5 ${isUrgent ? "bg-red-50/60 dark:bg-red-900/10" : isWarning ? "bg-amber-50/50 dark:bg-amber-900/10" : ""}`}
          onPointerDown={onBodyPointerDown}
          onPointerMove={onBodyPointerMove}
          onPointerUp={onBodyPointerEnd}
          onPointerLeave={onBodyPointerEnd}
          onPointerCancel={onBodyPointerEnd}
        >
          <span
            className={`mt-[7px] size-2 flex-shrink-0 rounded-full ${isInSession ? "bg-teal-500" : isUrgent ? "bg-red-400" : isWarning ? "bg-amber-400" : "bg-zinc-300 dark:bg-zinc-600"}`}
          />

          <div className="min-w-0 flex-1">
            <div className="flex items-center gap-2">
              <span className="truncate text-sm font-medium text-zinc-800 dark:text-zinc-100">
                {booking.customer_full_name}
              </span>
              <span className="flex-shrink-0 text-xs text-zinc-400 dark:text-zinc-500">
                #{booking.customer_code}
              </span>
              {(isWarning || isUrgent) && (
                <span
                  className={`flex-shrink-0 rounded-full px-1.5 py-0.5 text-[10px] font-bold ${isUrgent ? "bg-red-100 text-red-600 dark:bg-red-900/40 dark:text-red-400" : "bg-amber-100 text-amber-600 dark:bg-amber-900/40 dark:text-amber-400"}`}
                >
                  {formatDuration(mins)}
                </span>
              )}
            </div>

            <span className="mt-0.5 block truncate text-xs text-zinc-500 dark:text-zinc-400">
              {booking.service}
              <span className="ml-1 flex-shrink-0 text-xs text-zinc-400 dark:text-zinc-500">
                #{booking.queue_id}
              </span>
            </span>

            <div className="mt-0.5 flex items-center gap-1.5">
              {proName && (
                <>
                  <span className="truncate text-xs text-zinc-400 dark:text-zinc-500">
                    {proName}
                  </span>
                  <span className="text-zinc-300 dark:text-zinc-600">·</span>
                </>
              )}
              <span
                className={`text-[11px] ${isInSession ? "text-teal-500 dark:text-teal-400" : isUrgent ? "font-medium text-red-500 dark:text-red-400" : isWarning ? "font-medium text-amber-500 dark:text-amber-400" : "text-zinc-400 dark:text-zinc-500"}`}
              >
                {isInSession
                  ? inSessionSince
                    ? `Since ${formatTime(inSessionSince)}`
                    : "In session"
                  : waitingSince
                    ? `Waiting since ${formatTime(waitingSince)}`
                    : "Upcoming"}
              </span>
            </div>
          </div>

          {!isInSession && (
            <button
              ref={setDragRef}
              type="button"
              aria-label="Drag to transfer"
              className="mt-0.5 flex-shrink-0 cursor-grab touch-none leading-none text-zinc-300 dark:text-zinc-600"
              {...listeners}
              {...attributes}
            >
              ⠿
            </button>
          )}

          <span className="mt-0.5 flex-shrink-0 text-xs text-zinc-300 dark:text-zinc-600">
            #{booking.position}
          </span>

          {canStart && startHold.action === "holding" && (
            <span
              className="absolute bottom-0 left-0 h-0.5 bg-teal-400"
              style={{
                width: `${startHold.progress * 100}%`,
                transition: "none",
              }}
            />
          )}
        </div>
      </div>
    </div>
  );
}
