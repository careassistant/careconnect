import { useEffect, useLayoutEffect, useRef, forwardRef } from "react";
import { useWindowVirtualizer } from "@tanstack/react-virtual";
import { AIMessage } from "./AIMessage"
import { UserMessage } from "./UserMessage"
import { SendingMessage } from "./SendingMessage"
import { ThinkingIndicator } from "./ThinkingIndicator"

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

export function Conversation({ messages, thinking, sending }) {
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
          className="relative w-[95%] mx-auto"
          style={{ height: `${virtualizer.getTotalSize()}px` }}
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

      <div className="px-4 py-2 relative w-[95%] mx-auto">
        {sending && <SendingMessage text={sending} />}
        {thinking && <ThinkingIndicator />}
      </div>
    </>
  );
}
