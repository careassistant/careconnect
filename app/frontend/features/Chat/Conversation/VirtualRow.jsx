import { forwardRef } from "react";
import { AIMessage } from "./AIMessage"
import { UserMessage } from "./UserMessage"

export const VirtualRow = forwardRef(function VirtualRow({ item, msg, scrollMargin }, ref) {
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
        {msg.role === "assistant" ? (
          <AIMessage text={msg.text} time={msg.time} />
        ) : (
          <UserMessage text={msg.text} time={msg.time} />
        )}
      </div>
    </div>
  );
});
