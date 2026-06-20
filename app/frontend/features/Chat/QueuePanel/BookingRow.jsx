import { useRef, useState } from "react";
// import { useDraggable } from "@dnd-kit/core";
import clsx from "clsx";
import { formatTime, formatDuration } from "../Box/timeUtils";

const WARN_MINUTES = 15;
const URGENT_MINUTES = 30;
const SWIPE_THRESHOLD_PX = 72;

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

  const [dragX, setDragX] = useState(0);
  const [settling, setSettling] = useState(false);
  const swipeRef = useRef({ startX: null });

  // const {
  //   attributes,
  //   listeners,
  //   setNodeRef: setDragRef,
  //   isDragging,
  // } = useDraggable({
  //   id: booking.queue_id,
  //   data: { booking },
  //   disabled: isInSession || busy,
  // });

  function onBodyPointerDown(e) {
    if (!actionable || settling) return;
    swipeRef.current.startX = e.clientX;
    e.currentTarget.setPointerCapture(e.pointerId);
  }

  function onBodyPointerMove(e) {
    if (swipeRef.current.startX == null) return;
    const dx = e.clientX - swipeRef.current.startX;
    if (dx < 0 && !canStart) return;
    setDragX(dx);
  }

  function onBodyPointerUp(e) {
    if (swipeRef.current.startX == null) return;
    const dx = e.clientX - swipeRef.current.startX;
    swipeRef.current.startX = null;
    setSettling(true);

    if (dx <= -SWIPE_THRESHOLD_PX && canStart) {
      setDragX(-window.innerWidth);
      setTimeout(() => {
        onStart?.(booking);
        setDragX(0);
        setSettling(false);
      }, 220);
    } else if (dx >= SWIPE_THRESHOLD_PX) {
      setDragX(window.innerWidth);
      setTimeout(() => {
        onCancel?.(booking);
        setDragX(0);
        setSettling(false);
      }, 220);
    } else {
      setDragX(0);
      setTimeout(() => setSettling(false), 180);
    }
  }

  function onBodyPointerCancel() {
    if (swipeRef.current.startX == null) return;
    swipeRef.current.startX = null;
    setSettling(true);
    setDragX(0);
    setTimeout(() => setSettling(false), 180);
  }

  const atStartThreshold = dragX <= -SWIPE_THRESHOLD_PX;
  const atCancelThreshold = dragX >= SWIPE_THRESHOLD_PX;

  return (
    <div
      className="relative overflow-hidden border-b last:border-0"
      style={{ borderColor: "var(--cc-panel-divider)" }}
    >
      {/* Cancel affordance revealed when swiping right */}
      {!isInSession && (
        <div
          className={clsx(
            "absolute inset-0 flex items-center px-5",
            atCancelThreshold ? "bg-red-500" : "bg-red-400",
          )}
        >
          <span
            className={clsx(
              "text-lg font-bold text-white transition-transform duration-100",
              atCancelThreshold ? "scale-125" : "scale-100",
            )}
          >
            ✕
          </span>
        </div>
      )}

      {/* Start affordance revealed when swiping left */}
      {!isInSession && canStart && (
        <div
          className={clsx(
            "absolute inset-0 flex items-center justify-end px-5",
            atStartThreshold ? "bg-teal-500" : "bg-teal-400",
          )}
        >
          <span
            className={clsx(
              "text-lg font-bold text-white transition-transform duration-100",
              atStartThreshold ? "scale-125" : "scale-100",
            )}
          >
            ▶
          </span>
        </div>
      )}

      {/* Sliding row body */}
      <div
        className={clsx(
          "relative",
          busy && "opacity-50",
          isDragging && "opacity-40",
        )}
        style={{
          transform: `translateX(${dragX}px)`,
          transition: settling ? "transform 0.22s ease" : "none",
          backgroundColor: "var(--cc-panel-bg)",
          touchAction: "pan-y",
          willChange: "transform",
        }}
      >
        <div
          className={clsx(
            "relative flex items-start gap-3 px-4 py-2.5",
            isUrgent && "bg-red-50/60 dark:bg-red-900/10",
            isWarning && "bg-amber-50/50 dark:bg-amber-900/10",
          )}
          onPointerDown={onBodyPointerDown}
          onPointerMove={onBodyPointerMove}
          onPointerUp={onBodyPointerUp}
          onPointerCancel={onBodyPointerCancel}
        >
          <span
            className={clsx(
              "mt-[7px] size-2 flex-shrink-0 rounded-full",
              isInSession
                ? "bg-teal-500"
                : isUrgent
                  ? "bg-red-400"
                  : isWarning
                    ? "bg-amber-400"
                    : "bg-zinc-300 dark:bg-zinc-600",
            )}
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
                  className={clsx(
                    "flex-shrink-0 rounded-full px-1.5 py-0.5 text-[10px] font-bold",
                    isUrgent
                      ? "bg-red-100 text-red-600 dark:bg-red-900/40 dark:text-red-400"
                      : "bg-amber-100 text-amber-600 dark:bg-amber-900/40 dark:text-amber-400",
                  )}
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
                className={clsx(
                  "text-[11px]",
                  isInSession
                    ? "text-teal-500 dark:text-teal-400"
                    : isUrgent
                      ? "font-medium text-red-500 dark:text-red-400"
                      : isWarning
                        ? "font-medium text-amber-500 dark:text-amber-400"
                        : "text-zinc-400 dark:text-zinc-500",
                )}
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

          <span className="mt-0.5 flex-shrink-0 text-xs text-zinc-300 dark:text-zinc-600">
            {/* {!isInSession && ( */}
            {/*   <button */}
            {/*     ref={setDragRef} */}
            {/*     type="button" */}
            {/*     aria-label="Drag to transfer" */}
            {/*     className="mt-0.5 flex-shrink-0 cursor-grab touch-none leading-none text-zinc-300 dark:text-zinc-600 mr-1" */}
            {/*     {...listeners} */}
            {/*     {...attributes} */}
            {/*   > */}
            {/*     #{booking.position} */}
            {/*   </button> */}
            {/* )} */}
            #{booking.position}
          </span>
        </div>
      </div>
    </div>
  );
}
