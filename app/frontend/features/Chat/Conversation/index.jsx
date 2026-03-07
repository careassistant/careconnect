import { useEffect, useRef, useMemo, memo, useState } from "react";
import { List, useDynamicRowHeight, useListRef } from "react-window";
import { AIMessage } from "./AIMessage"
import { UserMessage } from "./UserMessage"

const Row = memo(function Row({ index, style, messages, dynamicHeight }) {
  const msg = messages[index];
  const rowRef = useRef(null);

  useEffect(() => {
    if (!rowRef.current) return;
    const observer = new ResizeObserver(([entry]) => {
      dynamicHeight.setRowHeight(index, entry.contentRect.height);
    });
    observer.observe(rowRef.current);
    return () => observer.disconnect();
  }, [index, dynamicHeight]);

  return (
    <div style={style}>
      <div ref={rowRef} className="px-4 py-2">
        {msg.role === "ai" ? (
          <AIMessage text={msg.text} time={msg.time} />
        ) : (
          <UserMessage text={msg.text} time={msg.time} />
        )}
      </div>
    </div>
  );
});

export function Conversation({ messages }) {
  const containerRef = useRef(null);
  const [size, setSize] = useState({ width: 0, height: 0 });
  const listRef = useListRef();
  const dynamicHeight = useDynamicRowHeight({ defaultRowHeight: 80 });

  const rowProps = useMemo(() => ({ messages, dynamicHeight }), [messages, dynamicHeight]);

  useEffect(() => {
    if (!containerRef.current) return;
    const observer = new ResizeObserver(([entry]) => {
      setSize({ width: entry.contentRect.width, height: entry.contentRect.height });
    });
    observer.observe(containerRef.current);
    return () => observer.disconnect();
  }, []);

  useEffect(() => {
    if (messages.length > 0) {
      listRef.current?.scrollToRow({ index: messages.length - 1, align: "end", behavior: "smooth" });
    }
  }, [messages.length]);

  return (
    <div ref={containerRef} style={{ width: "100%", height: "100%" }}>
      {size.height > 0 && (
        <List
          listRef={listRef}
          rowComponent={Row}
          rowCount={messages.length}
          rowHeight={dynamicHeight}
          rowProps={rowProps}
          style={{ height: size.height, width: size.width }}
        />
      )}
    </div>
  );
}
