import { ChatBox } from "./Box";
import { Conversation } from "./Conversation";
import { useEffect, useRef } from "react"
// import { Header } from "./Header";
import consumer from "@/channels/consumer";

export function Chat() {
  const subscriptionRef = useRef(null)

  useEffect(() => {
    subscriptionRef.current = consumer.subscriptions.create({ channel: "ChatChannel" },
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
