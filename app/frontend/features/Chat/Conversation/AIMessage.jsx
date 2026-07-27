import { useCallback, useEffect, useMemo, useState } from "react";
import clsx from "clsx";
import Markdown from "react-markdown";
import remarkGfm from "remark-gfm";
import remarkBreaks from "remark-breaks";
import { remarkAlert } from "remark-github-blockquote-alert";
import { decode } from "@toon-format/toon";
import {
  ChatBubbleOvalLeftIcon,
  QuestionMarkCircleIcon,
  ClockIcon,
  ExclamationCircleIcon,
  CheckCircleIcon,
  HandRaisedIcon,
} from "@heroicons/react/24/outline";
import { AIAvatar } from "./AIAvatar";
import { DataTable } from "./DataTable";
import { AnalyticsChart } from "./AnalyticsChart";
import { ParkedTasks } from "./ParkedTasks";
import { RelativeTime } from "../RelativeTime";
import { useAutocompleteSuggestions } from "@/features/Chat/AutocompleteContext.jsx";
import { useCareApp } from "@/features/Chat/CareAppContext";
import { useHoldGesture } from "../Box/useHoldGesture";
import { create_console_log } from "@/console_log";

const console_log = create_console_log(false, "ai-message");

const STATUS_CONFIG = {
  idle: {
    icon: ChatBubbleOvalLeftIcon,
    color: "text-zinc-400 dark:text-zinc-500",
  },
  confirmation: {
    icon: QuestionMarkCircleIcon,
    color: "text-amber-500 dark:text-amber-400",
  },
  invalid: {
    icon: QuestionMarkCircleIcon,
    color: "text-red-500 dark:text-red-400",
  },
  "waiting confirmation": {
    icon: ClockIcon,
    color: "text-sky-500 dark:text-sky-400",
  },
  in_progress: {
    icon: ClockIcon,
    color: "text-sky-500 dark:text-sky-400",
  },
  abort: {
    icon: ExclamationCircleIcon,
    color: "text-amber-500 dark:text-amber-400",
  },
  failure: {
    icon: ExclamationCircleIcon,
    color: "text-red-500 dark:text-red-400",
  },
  done: {
    icon: CheckCircleIcon,
    color: "text-emerald-500 dark:text-emerald-400",
  },
};

const minutes = (value) => value * 60 * 1000;

export function AIMessage({ message, isLast, avatar = false }) {
  const isStale = useCallback(
    (ms = minutes(1)) => Date.now() - message.time > ms,
    [message.time],
  );

  const status = message.content?.status || "idle";
  const statusConfig = STATUS_CONFIG[status];

  const { setSuggestions } = useAutocompleteSuggestions();

  const [, forceUpdate] = useState(0);

  const { perform, setSending, cableConnected } = useCareApp();

  useEffect(() => {
    const remaining = minutes(1) - (Date.now() - message.time);
    if (remaining <= 0) return;
    const id = setTimeout(() => forceUpdate((n) => n + 1), remaining);
    return () => clearTimeout(id);
  }, [message.time]);

  const isYesNo = useMemo(() => {
    const opts = message.content?.options;
    return (
      Array.isArray(opts) &&
      opts.length === 2 &&
      opts.some((o) => o.value === "yes") &&
      opts.some((o) => o.value === "no")
    );
  }, [message.content?.options]);

  useEffect(() => {
    const opts = message.content?.options;
    if (!isLast) return;

    if (Array.isArray(opts) && !isYesNo && opts.length >= 1) {
      setSuggestions([
        ...opts,
        // ...opts.map(o => ({ label: `${o.value}. ${o.label}`, value: `${o.value}. ${o.label}` })),
        // ...[{label: 'Cancel', value: 'Cancel'}]
      ]);
    } else {
      setSuggestions([]);
    }
  }, [message.content?.options, isLast, setSuggestions, isYesNo]);

  const onHoldComplete = useCallback(() => {
    if (!cableConnected) return;
    setSending("yes");
    requestAnimationFrame(() => perform("ask", { message: "yes" }));
  }, [perform, setSending, cableConnected]);

  const { progress, action, handlers } = useHoldGesture({
    duration: 1000,
    onComplete: onHoldComplete,
    disabled: cableConnected && (!isYesNo || !isLast),
  });

  const isHolding = action === "holding";

  console_log({ message });

  return (
    <div>
      <div className="flex items-end gap-2">
        {avatar && <AIAvatar />}
        {/* Shared-width column so the ParkedTasks card matches the bubble's
            width exactly (both stretch to this column, sized to the wider of
            the two, floored at 50% and capped at full). */}
        <div className="flex min-w-[50%] max-w-full flex-col">
          <div
            className={clsx(
              "relative overflow-hidden rounded-2xl rounded-bl-sm shadow-sm px-4 py-2.5 text-sm text-zinc-800",
              "dark:text-zinc-100",
              "prose prose-sm dark:prose-invert max-w-none prose-p:my-0 prose-headings:my-1 prose-ul:my-1 prose-ol:my-1",
              isLast && (!isStale || isYesNo)
                ? "animate-spin-border"
                : "bg-white ring-1 ring-zinc-200 dark:bg-zinc-800 dark:ring-zinc-700",
              isYesNo && isLast && "cursor-pointer select-none touch-none",
              isHolding && "opacity-75 scale-[0.99]",
            )}
            {...(isYesNo && isLast ? handlers : {})}
          >
            <Markdown remarkPlugins={[remarkGfm, remarkAlert, remarkBreaks]}>
              {message.text}
            </Markdown>
            {isYesNo && isLast && (
              <div className="mt-2 flex justify-end">
                <span className="inline-flex items-center gap-1 rounded-full bg-zinc-100 px-2.5 py-0.5 text-xs text-zinc-500 dark:bg-zinc-700 dark:text-zinc-400">
                  <HandRaisedIcon className="size-3" />
                  Hold to confirm
                </span>
              </div>
            )}
            {isYesNo && isHolding && (
              <div
                className="absolute bottom-0 left-0 h-0.5 rounded-full bg-emerald-400"
                style={{ width: `${progress * 100}%`, transition: "none" }}
              />
            )}
          </div>
          {isLast && Array.isArray(message.content?.tasks) && (
            <ParkedTasks
              tasks={message.content.tasks}
              reminder={message.content?.reminder}
            />
          )}
        </div>
      </div>

      {Array.isArray(message.content?.charts) &&
        message.content.charts.map((chart, i) => (
          <AnalyticsChart key={i} chart={chart} />
        ))}
      <RelativeTime time={message.time} className={avatar ? "pl-10" : ""}>
        {statusConfig && (
          <>
            <statusConfig.icon
              className={`inline size-3.5 ${statusConfig.color}`}
            />
            <span className="mx-2 text-zinc-300 dark:text-zinc-600">|</span>
          </>
        )}
      </RelativeTime>
    </div>
  );
}
