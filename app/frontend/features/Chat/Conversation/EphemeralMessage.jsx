import { useEffect, useState } from "react";

const STEP_INTERVAL_MS = 3000;

function TraceStep({ step }) {
  if (step.type === "thought")
    return (
      <li className="not-prose">
        <span aria-hidden="true">💭 </span>
        <span className="sr-only">Thinking: </span>
        {step.text}
      </li>
    );
  if (step.type === "action")
    return (
      <li className="not-prose">
        <span aria-hidden="true">🔧 </span>
        <span className="sr-only">Action: </span>
        {step.arguments.goal}
      </li>
    );
  if (step.type === "observation")
    return (
      <li className="not-prose">
        <span aria-hidden="true">{step.success ? "✓" : "✗"} </span>
        <span className="sr-only">
          {step.success ? "Observation succeeded: " : "Observation failed: "}
        </span>
        {step.content}
      </li>
    );
  return null;
}

export function EphemeralMessage({ message }) {
  const steps = message.content?.steps;
  // Steps arrive cumulatively as the turn's broadcasts land, but display one
  // at a time: hold each for STEP_INTERVAL_MS, then advance. At the end of
  // the array, stay put — the timer resumes if a later broadcast grows it.
  const [index, setIndex] = useState(0);
  const lastIndex = (steps?.length ?? 0) - 1;
  const current = Math.min(index, Math.max(lastIndex, 0));

  useEffect(() => {
    if (current >= lastIndex) return undefined;
    const timer = setTimeout(() => setIndex((i) => i + 1), STEP_INTERVAL_MS);
    return () => clearTimeout(timer);
  }, [current, lastIndex]);

  return (
    <div className="flex items-end gap-2">
      <div className="overflow-hidden rounded-2xl rounded-bl-sm xbg-white/60 px-4 py-2.5 shadow-sm ring-1 ring-dashed ring-zinc-300 xdark:bg-zinc-800/60 dark:ring-zinc-600 min-w-[30%] max-w-[50%]">
        {steps?.length ? (
          <ul className="animate-shimmer-text animate-pulse space-y-0.5 text-sm italic text-zinc-500 dark:text-zinc-400 not-prose">
            <TraceStep key={current} step={steps[current]} />
          </ul>
        ) : (
          <p className="animate-shimmer-text animate-pulse text-sm italic text-zinc-500 dark:text-zinc-400 not-prose">
            {message.text}
          </p>
        )}
      </div>
    </div>
  );
}
