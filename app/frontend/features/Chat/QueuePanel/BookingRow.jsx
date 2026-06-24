import { useState } from "react";
import { useDrag } from "@use-gesture/react";
import clsx from "clsx";
import { formatTime, formatDuration } from "../Box/timeUtils";
import { SwipeHintEdge } from "../SwipeHintEdge";

const WARN_MINUTES = 15;
const URGENT_MINUTES = 30;
const SWIPE_THRESHOLD_PX = 150;
// Velocity (px/ms) at which a fast flick triggers the action even under threshold
const SWIPE_VELOCITY = 0.3;

function waitingMinutes(isoString) {
  if (!isoString) return 0;
  return Math.floor((Date.now() - new Date(isoString).getTime()) / 60000);
}

export function BookingRow({
  booking,
  canStart = false,
  onStart,
  onCancel,
  onTransfer,
  onFinish,
  busy = false,
}) {
  const isInSession = booking.queue_status === "In session";
  const actionable = !isInSession && !busy;
  const canFinish = isInSession && !!onFinish && !busy;
  const waitingSince = booking.waiting_since;
  const inSessionSince = booking.in_session_since;
  const proName = booking.pro_full_name;
  const mins = isInSession ? 0 : waitingMinutes(waitingSince);
  const isWarning =
    !isInSession && mins >= WARN_MINUTES && mins < URGENT_MINUTES;
  const isUrgent = !isInSession && mins >= URGENT_MINUTES;

  const [dragX, setDragX] = useState(0);
  const [settling, setSettling] = useState(false);

  const bind = useDrag(
    ({ active, movement: [mx], velocity: [vx], cancel }) => {
      if (!actionable && !canFinish) return;

      if (canFinish) {
        // In-session rows: only left swipe to finish
        if (mx > 0) {
          cancel();
          return;
        }
        if (active) {
          setDragX(mx);
          return;
        }
      } else {
        // Block left swipe when neither start nor transfer is available
        if (mx < 0 && !canStart && !onTransfer) {
          cancel();
          return;
        }
        if (active) {
          setDragX(mx);
          return;
        }
      }

      // On release: check distance OR velocity flick
      const pastThreshold =
        mx <= -SWIPE_THRESHOLD_PX || mx >= SWIPE_THRESHOLD_PX;
      const fastFlick = vx > SWIPE_VELOCITY;
      const shouldAct = pastThreshold || fastFlick;

      setSettling(true);

      if (shouldAct && mx < 0 && canFinish) {
        setDragX(-window.innerWidth);
        setTimeout(() => {
          onFinish?.(booking);
          setDragX(0);
          setSettling(false);
        }, 220);
      } else if (shouldAct && mx < 0 && canStart) {
        setDragX(-window.innerWidth);
        setTimeout(() => {
          onStart?.(booking);
          setDragX(0);
          setSettling(false);
        }, 220);
      } else if (shouldAct && mx < 0 && onTransfer) {
        setDragX(-window.innerWidth);
        setTimeout(() => {
          onTransfer?.(booking);
          setDragX(0);
          setSettling(false);
        }, 220);
      } else if (shouldAct && mx > 0) {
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
    },
    {
      axis: "x",
      filterTaps: true,
      enabled: (actionable || canFinish) && !settling,
      from: () => [dragX, 0],
    },
  );

  const atLeftThreshold = dragX <= -SWIPE_THRESHOLD_PX;
  const atCancelThreshold = dragX >= SWIPE_THRESHOLD_PX;
  const swipeRight = dragX > 0;
  const swipeLeft = dragX < 0;

  // Resting swipe affordances: left edge = swipe-right cancel; right edge =
  // swipe-left action (finish / start / transfer), colour-matched to the action.
  const hasStart = actionable && canStart;
  const hasTransfer = actionable && !canStart && !!onTransfer;
  const hasLeftAction = canFinish || hasStart || hasTransfer;
  const leftActionColor = canFinish || hasStart ? "bg-teal-400" : "bg-blue-400";
  const showCancelHint = actionable && !!onCancel;
  const atRest = dragX === 0;

  return (
    <div
      className="group relative overflow-hidden border-b last:border-0"
      style={{ borderColor: "var(--cc-panel-divider)" }}
    >
      {atRest && showCancelHint && (
        <SwipeHintEdge
          edge="left"
          colorClass="bg-red-400"
          testId="swipe-hint-cancel"
        />
      )}
      {atRest && hasLeftAction && (
        <SwipeHintEdge
          edge="right"
          colorClass={leftActionColor}
          testId="swipe-hint-action"
        />
      )}

      {/* Finish affordance revealed when swiping left on in-session rows */}
      {isInSession && canFinish && swipeLeft && (
        <div
          className={clsx(
            "absolute inset-0 flex items-center justify-end px-5",
            atLeftThreshold ? "bg-teal-500" : "bg-teal-400",
          )}
        >
          <span
            className={clsx(
              "text-lg font-bold text-white transition-transform duration-100",
              atLeftThreshold ? "scale-125" : "scale-100",
            )}
          >
            ✓
          </span>
        </div>
      )}

      {/* Cancel affordance revealed when swiping right */}
      {!isInSession && swipeRight && (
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

      {/* Start affordance revealed when swiping left (canStart) */}
      {!isInSession && canStart && swipeLeft && (
        <div
          className={clsx(
            "absolute inset-0 flex items-center justify-end px-5",
            atLeftThreshold ? "bg-teal-500" : "bg-teal-400",
          )}
        >
          <span
            className={clsx(
              "text-lg font-bold text-white transition-transform duration-100",
              atLeftThreshold ? "scale-125" : "scale-100",
            )}
          >
            ▶
          </span>
        </div>
      )}

      {/* Transfer affordance revealed when swiping left (!canStart) */}
      {!isInSession && !canStart && onTransfer && swipeLeft && (
        <div
          className={clsx(
            "absolute inset-0 flex items-center justify-end px-5",
            atLeftThreshold ? "bg-blue-500" : "bg-blue-400",
          )}
        >
          <span
            className={clsx(
              "text-lg font-bold text-white transition-transform duration-100",
              atLeftThreshold ? "scale-125" : "scale-100",
            )}
          >
            ⇄
          </span>
        </div>
      )}

      {/* Sliding row body */}
      <div
        className={clsx("relative", busy && "opacity-50")}
        style={{
          transform: `translateX(${dragX}px)`,
          transition: settling ? "transform 0.22s ease" : "none",
          backgroundColor: "var(--cc-panel-bg)",
          touchAction: "pan-y",
          willChange: "transform",
        }}
      >
        <div
          {...bind()}
          className={clsx(
            "relative flex items-start gap-3 px-4 py-2.5",
            isUrgent && "bg-red-50/60 dark:bg-red-900/10",
            isWarning && "bg-amber-50/50 dark:bg-amber-900/10",
          )}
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
            #{booking.position}
          </span>
        </div>
      </div>
    </div>
  );
}
