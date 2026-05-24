import { useCallback, useEffect, useMemo, useState } from "react";
import Markdown from "react-markdown";
import remarkGfm from "remark-gfm";
import { remarkAlert } from "remark-github-blockquote-alert";
import { decode } from "@toon-format/toon";
import {
  ChatBubbleOvalLeftIcon,
  QuestionMarkCircleIcon,
  ClockIcon,
  ExclamationCircleIcon,
  CheckCircleIcon,
} from "@heroicons/react/24/outline";
import { AIAvatar } from "./AIAvatar";
import { DataTable } from "./DataTable";
import { MessageTime } from "./MessageTime";
import { useAutocompleteSuggestions } from "@/features/Chat/AutocompleteContext.jsx";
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
  // const { setSuggestions } = useAutocompleteSuggestions()
  const data = useMemo(() => {
    if (!message.content?.data?.toon) return null;

    return decode(message.content.data.toon, {
      indent: 2,
      strict: false,
      expandPaths: "on",
    });
  }, [message.content?.data?.toon]);

  const isStale = useCallback(
    (ms = minutes(1)) => Date.now() - message.time > ms,
    [message.time],
  );

  const status = message.content?.status || "idle";
  const statusConfig = STATUS_CONFIG[status];

  const [, forceUpdate] = useState(0);

  useEffect(() => {
    const remaining = minutes(1) - (Date.now() - message.time);
    if (remaining <= 0) return;
    const id = setTimeout(() => forceUpdate((n) => n + 1), remaining);
    return () => clearTimeout(id);
  }, [message.time]);

  console_log({ message, data, stale: isStale() });
  const stale = isStale();
  const bubbleClass = [
    "overflow-hidden rounded-2xl rounded-bl-sm shadow-sm px-4 py-2.5 text-sm text-zinc-800",
    isLast && !stale ? "animate-spin-border" : "bg-white ring-1 ring-zinc-200 dark:bg-zinc-800 dark:ring-zinc-700",
    "dark:text-zinc-100",
    "prose prose-sm dark:prose-invert prose-p:my-0 prose-headings:my-1 prose-ul:my-1 prose-ol:my-1",
    "min-w-[50%] ",
    data ? "max-w-full" : "max-w-[50%]",
  ].join(" ");

  return (
    <div>
      <div className="flex items-end gap-2">
        {avatar && <AIAvatar />}
        <div className={bubbleClass}>
          <Markdown remarkPlugins={[remarkGfm, remarkAlert]}>{message.text}</Markdown>
          {/* {data && <DataTable data={data} />} */}
        </div>
      </div>
      <MessageTime time={message.time} className={avatar ? "pl-10" : ""}>
        {statusConfig && (
          <>
            <statusConfig.icon
              className={`inline size-3.5 ${statusConfig.color}`}
            />
            <span className="mx-2 text-zinc-300 dark:text-zinc-600">|</span>
          </>
        )}
      </MessageTime>
    </div>
  );
}
