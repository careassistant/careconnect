import { ChatBox } from "./Box";
import { Conversation } from "./Conversation";
import { useEffect, useRef } from "react"
// import { Header } from "./Header";
// import consumer from "@/channels/consumer";
import { createConsumer } from "@rails/actioncable"

export function Chat() {
  const consumerRef = useRef(null)
  const subscriptionRef = useRef(null)

  useEffect(() => {
    consumerRef.current = createConsumer("/ws")

    subscriptionRef.current = consumerRef.current.subscriptions.create(
      { channel: "ChatChannel" },
      {
        received(data) {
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
      consumerRef.current?.disconnect()
    }
  }, []);

  return (
    <div className="flex flex-col">
      {/* <Header /> */}
      <Conversation />
      <ChatBox />
    </div>
  )
}
