import { useEffect, useRef } from "react";
import { AIMessage } from "./AIMessage"
import { UserMessage } from "./UserMessage"

export function Conversation({ messages }) {
  const bottomRef = useRef(null)

  useEffect(() => {
    window.scrollTo({ top: document.body.scrollHeight, behavior: "smooth" })
  }, [messages])

  return (
    <div className="px-4 py-6">
      <div className="space-y-4">
        {messages.map((msg) =>
          msg.role === "ai" ? (
            <AIMessage key={msg.id} text={msg.text} time={msg.time} />
          ) : (
            <UserMessage key={msg.id} text={msg.text} time={msg.time} />
          ),
        )}
        <div ref={bottomRef} />
      </div>
    </div>
  )
}
