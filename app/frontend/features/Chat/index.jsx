import { ChatBox } from "./Box"
import { Conversation } from "./Conversation"
import { AutocompleteProvider } from "./AutocompleteContext"
import { useCallback, useEffect, useRef, useState } from "react"
import consumer from "@/channels/consumer"
import { useCommandTemplates } from "./Box/useCommandTemplates"
import { List } from 'immutable'
import { create_console_log } from '@/console_log'

const console_log = create_console_log(true, 'assistant-chat')

export function Chat() {
  const chatChannelRef = useRef(null)
  const conversationRef = useRef(null)
  const [thinking, setThinking] = useState(false)
  const [sending, setSending] = useState(null)
  const { commandTemplates, setServices, setCustomers, setProviders } = useCommandTemplates()

  useEffect(() => {
    chatChannelRef.current = consumer.subscriptions.create("Assistant::ChatChannel",
      {
        received(data) {
          console_log(data)

          if ('thinking' in data) setThinking(!!data.thinking)

          if ('reply' in data) {
            if (data.reply.role == 'user') setSending(null)
            conversationRef.current?.addMessage(data.reply)
          }

          if ('catalog_services' in data) {
            setServices(new List(data.catalog_services))
          }

          if ('providers' in data) {
            setProviders(new List(data.providers))
          }

          if ('customers' in data) {
            setCustomers(existing => {
              const incomingById = Object.fromEntries(data.customers.map(c => [c.id, c]))
              const updated = existing.map(c => incomingById[c.id] ?? c)
              const existingIds = new Set(existing.map(c => c.id).toArray())
              const brandNew = data.customers.filter(c => !existingIds.has(c.id))
              return updated.concat(brandNew)
            })
          }
        },
        connected() {
          console_log("channel-connected")
        },
        disconnected() {
          console_log("channel-disconnected")
        },
      }
    )

    return () => {
      chatChannelRef.current?.unsubscribe()
    }
  }, [])

  const onSubmit = useCallback((text) => {
    setSending(text)
    requestAnimationFrame(() => {
      chatChannelRef.current?.perform("ask", { message: text })
    })
  }, [])

  return (
    <AutocompleteProvider>
      <div className="flex flex-col justify-center min-h-[400px]">
        <Conversation ref={conversationRef} thinking={thinking} sending={sending} />
        <ChatBox className="pb-[40px]" minHeight={100} onSubmit={onSubmit} commandTemplates={commandTemplates} />
      </div>
    </AutocompleteProvider>
  )
}
