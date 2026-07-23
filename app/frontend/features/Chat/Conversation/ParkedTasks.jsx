import { useCallback } from "react";
import clsx from "clsx";
import { ClockIcon, HandRaisedIcon } from "@heroicons/react/24/outline";
import { useCareApp } from "@/features/Chat/CareAppContext";
import { useHoldGesture } from "../Box/useHoldGesture";

// Surfaces the parked tasks the host attaches to a completion reply
// (message.content.tasks) plus a single Resume action. AIMessage gates it to
// the last reply; the host persists tasks/reminder onto that reply
// (ReAct::ChatJob#persist_reply_extras!), so the card is restored on reload too.
//
// Resume follows the same hold-to-confirm gesture as the yes/no bubble
// (useHoldGesture): press and hold for a beat, a progress bar fills, and on
// completion "resume" rides the same send seam as hold-to-confirm
// (perform("ask", {message})). The host resumes the oldest parked task.
// Renders nothing unless at least one task is parked.
export function ParkedTasks({ tasks, reminder }) {
  const { perform, setSending, cableConnected } = useCareApp();

  const onResume = useCallback(() => {
    setSending("resume");
    perform("ask", { message: "resume" });
  }, [perform, setSending]);

  const { progress, action, handlers } = useHoldGesture({
    duration: 1000,
    onComplete: onResume,
    disabled: !cableConnected,
  });
  const isHolding = action === "holding";

  const parked = Array.isArray(tasks)
    ? tasks.filter((task) => task.status === "parked")
    : [];

  if (parked.length === 0) return null;

  const heading =
    parked.length === 1 ? "1 task waiting" : `${parked.length} tasks waiting`;

  return (
    <div
      className="mt-2 rounded-lg bg-amber-50 px-3 py-2 text-sm ring-1 ring-amber-200 dark:bg-amber-950/40 dark:ring-amber-900/60"
      aria-label={reminder || heading}
    >
      <div className="flex items-center gap-1.5 font-medium text-amber-700 dark:text-amber-400">
        <ClockIcon className="size-4 shrink-0" />
        <span>{heading}</span>
      </div>
      <ul className="my-1 space-y-0.5 text-zinc-600 dark:text-zinc-300">
        {/* Only the first row — the oldest parked task, which is exactly
            what Resume targets (resume_focused_parked). The heading still
            counts every waiting task, so staff know more are queued. */}
        <li className="flex gap-1.5">
          <span aria-hidden="true" className="text-amber-500">
            •
          </span>
          <span>{parked[0].label}</span>
        </li>
      </ul>
      <div className="mt-2 flex justify-end">
        <button
          type="button"
          aria-label="Hold to resume"
          title="Hold to resume"
          disabled={!cableConnected}
          className={clsx(
            "relative overflow-hidden select-none touch-none rounded-md px-3 py-1 text-xs font-semibold text-white",
            "bg-amber-600 hover:bg-amber-700 disabled:opacity-50 dark:bg-amber-500 dark:hover:bg-amber-400",
            isHolding && "scale-[0.99] opacity-75",
          )}
          {...handlers}
        >
          <span className="inline-flex items-center gap-1">
            <HandRaisedIcon className="size-3" />
            Resume
          </span>
          {isHolding && (
            <span
              className="absolute bottom-0 left-0 h-0.5 rounded-full bg-white/80"
              style={{ width: `${progress * 100}%`, transition: "none" }}
            />
          )}
        </button>
      </div>
    </div>
  );
}
