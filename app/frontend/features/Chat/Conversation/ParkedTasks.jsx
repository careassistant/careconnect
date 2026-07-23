import { useCallback } from "react";
import clsx from "clsx";
import { ClockIcon, HandRaisedIcon } from "@heroicons/react/24/outline";
import { useCareApp } from "@/features/Chat/CareAppContext";
import { useHoldGesture } from "../Box/useHoldGesture";

// A one-line pending-task nudge: the host attaches the open task list to a
// completion reply (message.content.tasks), ordered oldest-first, and only the
// FIRST row — the task `resume` picks up — is surfaced, as a sentence. The
// heading count still reflects every waiting task so staff know more are queued.
// AIMessage gates it to the last reply; the host persists tasks/reminder onto
// that reply (ReAct::ChatJob#persist_reply_extras!), so it survives a reload.
//
// Resume follows the yes/no bubble's hold-to-confirm gesture (useHoldGesture):
// press and hold, a progress bar fills, and on completion "resume" rides the
// same send seam (perform("ask", {message})). Renders nothing unless a task is
// parked.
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

  const next = parked[0];
  const lead =
    parked.length === 1 ? "1 task waiting" : `${parked.length} tasks waiting`;

  return (
    <div
      className="mt-2 flex flex-wrap items-center gap-x-2 gap-y-2 rounded-lg bg-amber-50 px-3 py-2 text-sm ring-1 ring-amber-200 dark:bg-amber-950/40 dark:ring-amber-900/60"
      aria-label={reminder || `${lead}: ${next.label}`}
    >
      <ClockIcon className="size-4 shrink-0 text-amber-600 dark:text-amber-400" />
      <span className="min-w-0 flex-1 text-zinc-700 dark:text-zinc-200">
        <span className="font-medium text-amber-700 dark:text-amber-400">
          {lead}
        </span>
        {": "}
        <span>{next.label}</span>
      </span>
      <button
        type="button"
        aria-label="Hold to resume"
        title="Hold to resume"
        disabled={!cableConnected}
        className={clsx(
          "relative shrink-0 select-none touch-none overflow-hidden rounded-md px-3 py-1 text-xs font-semibold text-white",
          "bg-amber-600 hover:bg-amber-700 disabled:opacity-50 dark:bg-amber-500 dark:hover:bg-amber-400",
          isHolding && "scale-[0.99] opacity-75",
        )}
        {...handlers}
      >
        <span className="inline-flex items-center gap-1">
          <HandRaisedIcon className="size-3" />
          Hold to Resume
        </span>
        {isHolding && (
          <span
            className="absolute bottom-0 left-0 h-0.5 rounded-full bg-white/80"
            style={{ width: `${progress * 100}%`, transition: "none" }}
          />
        )}
      </button>
    </div>
  );
}
