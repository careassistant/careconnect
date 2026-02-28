import { useEffect, useRef } from "react";

const messages = [
  {
    id: 1,
    role: "ai",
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
    role: "ai",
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
    role: "ai",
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
    role: "ai",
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
    role: "ai",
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
    role: "ai",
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
    role: "ai",
    text: "You're welcome! Take care and see you on Wednesday. Have a great day!",
    time: "9:06 AM",
  },
]

function AIAvatar() {
  return (
    <div className="flex size-8 shrink-0 items-center justify-center rounded-full bg-emerald-500 text-xs font-bold text-white">
      AI
    </div>
  )
}

function UserAvatar() {
  return (
    <div className="flex size-8 shrink-0 items-center justify-center rounded-full bg-zinc-600 text-xs font-bold text-white">
      JD
    </div>
  )
}

function AIMessage({ text, time }) {
  return (
    <div>
      <div className="flex items-end gap-2">
        <AIAvatar />
        <div className="max-w-[70%] rounded-2xl rounded-bl-sm bg-white px-4 py-2.5 text-sm text-zinc-800 shadow-sm ring-1 ring-zinc-200 dark:bg-zinc-800 dark:text-zinc-100 dark:ring-zinc-700">
          {text}
        </div>
      </div>
      <p className="mt-1 pl-10 text-xs text-zinc-400">{time}</p>
    </div>
  )
}

function UserMessage({ text, time }) {
  return (
    <div>
      <div className="flex items-end justify-end gap-2">
        <div className="max-w-[70%] rounded-2xl rounded-br-sm bg-emerald-500 px-4 py-2.5 text-sm text-white shadow-sm">
          {text}
        </div>
        <UserAvatar />
      </div>
      <p className="mt-1 pr-10 text-right text-xs text-zinc-400">{time}</p>
    </div>
  )
}

export function Conversation() {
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
