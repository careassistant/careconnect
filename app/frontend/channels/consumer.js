// Action Cable provides the framework to deal with WebSockets in Rails.
// You can generate new channels where WebSocket features live using the `bin/rails generate channel` command.

import { createConsumer } from "@rails/actioncable"

// // Specify a different URL to connect to
// createConsumer('wss://example.com/cable')
// // Or when using websockets over HTTP
// createConsumer('https://ws.example.com/cable')
//
// // Use a function to dynamically generate the URL
// createConsumer(getWebSocketURL)
//
// function getWebSocketURL() {
//   const token = localStorage.get('auth-token')
//   return `wss://example.com/cable?token=${token}`
// }

// import { createConsumer } from "@rails/actioncable"
// import { useEffect, useRef } from "react"
//
//   const consumerRef = useRef(null)
//   const subscriptionRef = useRef(null)
//
//   useEffect(() => {
//     const consumer = createConsumer("ws://localhost:3001/ws")
//     consumerRef.current = consumer
//
//     subscriptionRef.current = consumer.subscriptions.create(
//       { channel: "Cable::ChatChannel", conversation_id: conversationId },
//       {
//         received(data) {
//           console.log("received", data)
//         },
//         connected() {
//           console.log("connected")
//         },
//         disconnected() {
//           console.log("disconnected")
//         },
//       }
//     )
//
//     return () => {
//       subscriptionRef.current?.unsubscribe()
//       consumerRef.current?.disconnect()
//     }
//   }, [conversationId])

export default createConsumer('/ws')
