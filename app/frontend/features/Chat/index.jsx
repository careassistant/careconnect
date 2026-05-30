import { ChatBox } from "./Box";
import { Conversation } from "./Conversation";
import { AutocompleteProvider } from "./AutocompleteContext";
import { useCareApp } from "./CareAppContext";
import { useCallback, useEffect, useRef, useState } from "react";

export function Chat() {
  const conversationRef = useRef(null);
  const [thinking, setThinking] = useState(false);
  const [sending, setSending] = useState(null);
  const { perform, addBroadcastListener } = useCareApp();

  useEffect(() => {
    return addBroadcastListener((data) => {
      if ("thinking" in data) setThinking(!!data.thinking);

      if ("reply" in data) {
        if (data.reply.role === "user") setSending(null);
        conversationRef.current?.addMessage(data.reply);
      }
    });
  }, [addBroadcastListener]);

  const onSubmit = useCallback((text) => {
    setSending(text);
    requestAnimationFrame(() => {
      perform("ask", { message: text });
    });
  }, [perform]);

  return (
    <AutocompleteProvider>
      <div className="flex flex-col justify-center min-h-[800px]">
        <Conversation
          ref={conversationRef}
          thinking={thinking}
          sending={sending}
        />
        <ChatBox className="mt-[40px]" minHeight={100} onSubmit={onSubmit} />
      </div>
    </AutocompleteProvider>
  );
}
