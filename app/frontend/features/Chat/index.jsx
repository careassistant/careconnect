import { ChatBox } from "./Box"
import { Conversation } from "./Conversation"
import { AutocompleteProvider } from "./AutocompleteContext"
import { useEffect, useRef, useState } from "react"
import consumer from "@/channels/consumer"

export function Chat() {
  const subscriptionRef = useRef(null)
  const conversationRef = useRef(null)
  const [thinking, setThinking] = useState(false)
  const [sending, setSending] = useState(null)

  useEffect(() => {
    subscriptionRef.current = consumer.subscriptions.create("Assistant::ChatChannel",
      {
        received(data) {
          if ('thinking' in data) setThinking(!!data.thinking)
          if ('reply' in data) {
            if (data.reply.role == 'user') setSending(null)
            conversationRef.current?.addMessage(data.reply)
          }
          console.log("assistant-chat-channel-received", data)
        },
        connected() {
          console.log("assistant-chat-channel-connected")
        },
        disconnected() {
          console.log("assistant-chat-channel-disconnected")
        },
      }
    )

    return () => {
      subscriptionRef.current?.unsubscribe()
    }
  }, [])

  function onSubmit(text) {
    setSending(text)
    requestAnimationFrame(() => {
      subscriptionRef.current?.perform("ask", { message: text })
    })
  }

  return (
    <AutocompleteProvider>
      <div className="flex flex-col justify-center min-h-[400px]">
        <Conversation ref={conversationRef} thinking={thinking} sending={sending} />
        <ChatBox className="pb-[40px]" minHeight={100} onSubmit={onSubmit} />
      </div>
    </AutocompleteProvider>
  )
}
