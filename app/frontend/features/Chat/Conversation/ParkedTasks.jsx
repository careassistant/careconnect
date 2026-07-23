import { useCallback } from "react";
import { ClockIcon } from "@heroicons/react/24/outline";
import { useCareApp } from "@/features/Chat/CareAppContext";

// Surfaces the parked tasks the host attaches to a completion reply
// (message.content.tasks) plus a single Resume action. "resume" rides the
// same send seam as the hold-to-confirm gesture (perform("ask", {message})),
// and the host resumes the oldest parked task. Renders nothing unless at
// least one task is parked. AIMessage gates it to the last reply; the host
// persists tasks/reminder onto that reply (ReAct::ChatJob#persist_reply_extras!),
// so the card is restored on reload too — like content.charts.
export function ParkedTasks({ tasks, reminder }) {
  const { perform, setSending, cableConnected } = useCareApp();

  const onResume = useCallback(() => {
    if (!cableConnected) return;
    setSending("resume");
    perform("ask", { message: "resume" });
  }, [perform, setSending, cableConnected]);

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
      <ul className="mt-1 space-y-0.5 text-zinc-600 dark:text-zinc-300">
        {parked.map((task) => (
          <li key={task.id} className="flex gap-1.5">
            <span aria-hidden="true" className="text-amber-500">
              •
            </span>
            <span>{task.label}</span>
          </li>
        ))}
      </ul>
      <div className="mt-2">
        <button
          type="button"
          onClick={onResume}
          disabled={!cableConnected}
          className="rounded-md bg-amber-600 px-3 py-1 text-xs font-semibold text-white hover:bg-amber-700 disabled:opacity-50 dark:bg-amber-500 dark:hover:bg-amber-400"
        >
          Resume
        </button>
      </div>
    </div>
  );
}
