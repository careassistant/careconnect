import { useEffect, useLayoutEffect, useRef, forwardRef } from "react";
import { useWindowVirtualizer } from "@tanstack/react-virtual";
import { AIMessage } from "./AIMessage"
import { UserMessage } from "./UserMessage"

const VirtualRowRef = forwardRef(function VirtualRow({ item, msg, scrollMargin }, ref) {
  return (
    <div
      ref={ref}
      data-index={item.index}
      style={{
        position: "absolute",
        top: 0,
        left: 0,
        width: "100%",
        transform: `translateY(${item.start - scrollMargin}px)`,
      }}
    >
      <div className="px-4 py-2">
        {msg.role === "ai" ? (
          <AIMessage text={msg.text} time={msg.time} />
        ) : (
          <UserMessage text={msg.text} time={msg.time} />
        )}
      </div>
    </div>
  );
});

export function Conversation({ messages, thinking }) {
  const listRef = useRef(null);
  const scrollMarginRef = useRef(0);

  useLayoutEffect(() => {
    scrollMarginRef.current = listRef.current?.offsetTop ?? 0;
  }, []);

  const virtualizer = useWindowVirtualizer({
    count: messages.length,
    estimateSize: () => 80,
    overscan: 5,
    scrollMargin: scrollMarginRef.current,
  });

  useEffect(() => {
    if (messages.length > 0) {
      virtualizer.scrollToIndex(messages.length - 1, { align: "end", behavior: "smooth" });
    }
  }, [messages.length, thinking]);

  return (
    <>
      <div ref={listRef}>
        <div
          style={{
            height: `${virtualizer.getTotalSize()}px`,
            width: "100%",
            position: "relative",
          }}
        >
          {virtualizer.getVirtualItems().map((item) => (
            <VirtualRowRef
              key={item.key}
              ref={virtualizer.measureElement}
              item={item}
              msg={messages[item.index]}
              scrollMargin={virtualizer.options.scrollMargin}
            />
          ))}
        </div>
      </div>

      {thinking && (
        <div className="sticky bottom-20 px-4 py-2">
          <div className="flex items-center gap-1 w-fit rounded-2xl rounded-bl-sm bg-white px-4 py-3 shadow-sm ring-1 ring-zinc-200 dark:bg-zinc-800 dark:ring-zinc-700">
            <span className="size-2 rounded-full bg-zinc-400 animate-bounce [animation-delay:-0.3s]" />
            <span className="size-2 rounded-full bg-zinc-400 animate-bounce [animation-delay:-0.15s]" />
            <span className="size-2 rounded-full bg-zinc-400 animate-bounce" />
          </div>
        </div>
      )}
    </>
  );
}
