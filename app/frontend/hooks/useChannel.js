import { useEffect, useRef } from "react";
import consumer from "@/channels/consumer";

// channelName: string e.g. "Assistant::ChatChannel"
// params: object merged into the subscription identifier e.g. { conversation_id: 42 }
// handlers: { received, connected, disconnected }
//
// Returns a ref whose .current holds the live subscription (for calling .perform()).
export function useChannel(channelName, params = {}, handlers = {}) {
  const handlersRef = useRef(handlers);
  handlersRef.current = handlers;

  const subscriptionRef = useRef(null);

  const paramsKey = JSON.stringify({ channel: channelName, ...params });

  useEffect(() => {
    subscriptionRef.current = consumer.subscriptions.create(
      { channel: channelName, ...params },
      {
        received(data) {
          handlersRef.current.received?.(data);
        },
        connected() {
          handlersRef.current.connected?.();
        },
        disconnected() {
          handlersRef.current.disconnected?.();
        },
      },
    );

    return () => {
      subscriptionRef.current?.unsubscribe();
      subscriptionRef.current = null;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [paramsKey]);

  return subscriptionRef;
}
