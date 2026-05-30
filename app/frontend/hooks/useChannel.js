import { useEffect, useRef, useState } from "react";
import consumer from "@/channels/consumer";

// channelName: string e.g. "Assistant::ChatChannel"
// params: object merged into the subscription identifier e.g. { conversation_id: 42 }
// handlers: { received, connected, disconnected }
//
// Returns { ref, connected } where ref.current holds the live subscription.
export function useChannel(channelName, params = {}, handlers = {}) {
  const handlersRef = useRef(handlers);
  handlersRef.current = handlers;

  const subscriptionRef = useRef(null);
  const [connected, setConnected] = useState(false);

  const paramsKey = JSON.stringify({ channel: channelName, ...params });

  useEffect(() => {
    subscriptionRef.current = consumer.subscriptions.create(
      { channel: channelName, ...params },
      {
        received(data) {
          handlersRef.current.received?.(data);
        },
        connected() {
          setConnected(true);
          handlersRef.current.connected?.();
        },
        disconnected() {
          setConnected(false);
          handlersRef.current.disconnected?.();
        },
      },
    );

    return () => {
      subscriptionRef.current?.unsubscribe();
      subscriptionRef.current = null;
      setConnected(false);
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [paramsKey]);

  return { ref: subscriptionRef, connected };
}
