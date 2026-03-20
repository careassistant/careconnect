import { ChatBox } from "./Box"
import { Conversation } from "./Conversation"
import { useEffect, useRef, useState } from "react"
import { Header } from "./Header"
import consumer from "@/channels/consumer"
import { List } from 'immutable'

const dumpmessages = [
  {
    id: 1,
    role: "assistant",
    text: "Hello! I'm your Care Connect assistant. How can I help you today?",
    time: "9:00 AM",
  },
  {
    id: 2,
    role: "user",
    text: "Hi! I'd like to schedule an appointment with Dr. Santos.",
    time: "9:01 AM",
  },
  {
    id: 3,
    role: "assistant",
    text: "Sure! Dr. Santos has availability this week. Do you prefer a morning or afternoon slot?",
    time: "9:01 AM",
  },
  {
    id: 4,
    role: "user",
    text: "Morning would be great, preferably before 10 AM.",
    time: "9:02 AM",
  },
  {
    id: 5,
    role: "assistant",
    text: "I found a slot on Wednesday, March 4th at 8:30 AM. Does that work for you?",
    time: "9:02 AM",
  },
  {
    id: 6,
    role: "user",
    text: "Wednesday works perfectly. Please book it.",
    time: "9:03 AM",
  },
  {
    id: 7,
    role: "assistant",
    text: "Done! Your appointment with Dr. Santos is confirmed for Wednesday, March 4th at 8:30 AM. You'll receive a reminder the day before.",
    time: "9:03 AM",
  },
  {
    id: 8,
    role: "user",
    text: "Great, thank you. Can I also get my latest lab results?",
    time: "9:04 AM",
  },
  {
    id: 9,
    role: "assistant",
    text: "Your CBC results from February 24th are available. All values are within normal range. Would you like me to send a detailed summary to your email?",
    time: "9:04 AM",
  },
  {
    id: 10,
    role: "user",
    text: "Yes please, send it to my registered email.",
    time: "9:05 AM",
  },
  {
    id: 11,
    role: "assistant",
    text: "Done! The summary has been sent to juan@example.com. Is there anything else I can help you with?",
    time: "9:05 AM",
  },
  {
    id: 12,
    role: "user",
    text: "That's all for now. Thanks!",
    time: "9:06 AM",
  },
  {
    id: 13,
    role: "assistant",
    text: "You're welcome! Take care and see you on Wednesday. Have a great day!",
    time: "9:06 AM",
  },
]

export function Chat() {
  const subscriptionRef = useRef(null)
  const [thinking, setThinking] = useState(false)
  const [sending, setSending] = useState(null)
  const [messages, setMessages] = useState(new List(dumpmessages))
  // const messages = dumpmessages

  useEffect(() => {
    subscriptionRef.current = consumer.subscriptions.create("Assistant::ChatChannel",
      {
        received(data) {
          if ('thinking' in data) setThinking(!!data.thinking)
          if ('reply' in data) {
            if (data.reply.role == 'user') setSending(null)
            setMessages(messages.concat(data.reply))
          }
          console.log("received", data)
        },
        connected() {
          console.log("connected")
        },
        disconnected() {
          console.log("disconnected")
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
    <div className="flex flex-col justify-center min-h-[400px]">
      { messages.size == 0 && <Header /> }
      <Conversation messages={messages} thinking={thinking} sending={sending} />
      <ChatBox className="pb-[40px]" minHeight={100} onSubmit={onSubmit} />
    </div>
  )
}
