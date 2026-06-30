import { ChatBox } from "./Box";
import { Conversation } from "./Conversation";
import { AutocompleteProvider } from "./AutocompleteContext";
import { useCareApp } from "./CareAppContext";
import { classifyTurn, warmUp } from "./classifier";
import { useCallback, useEffect, useRef } from "react";
import clsx from "clsx";

export function Chat({ outlet }) {
  const conversationRef = useRef(null);
  const previousUserMessageRef = useRef("");
  const { perform, addBroadcastListener, setSending } = useCareApp();

  useEffect(() => {
    return addBroadcastListener((data) => {
      if ("reply" in data) conversationRef.current?.addMessage(data.reply);
    });
  }, [addBroadcastListener]);

  // Warm the in-browser classifier in the background so later turns can be
  // predicted locally; turns sent before it is ready fall back to the server.
  useEffect(() => {
    warmUp();
  }, []);

  const onSubmit = useCallback(
    async (text) => {
      setSending(text);

      // The prior user turn anchors topic-shift detection; advance it now.
      const previousUserMessage = previousUserMessageRef.current;
      previousUserMessageRef.current = text;

      let classifier = null;
      try {
        classifier = await classifyTurn({ message: text, previousUserMessage });
      } catch {
        classifier = null;
      }

      perform(
        "ask",
        classifier ? { message: text, classifier } : { message: text },
      );
    },
    [perform, setSending],
  );

  return (
    <div
      className={clsx(
        "prose dark:prose-invert min-w-0 print:hidden",
        outlet ? "flex-1 min-w-0" : "mx-auto w-full max-w-5xl flex-auto",
      )}
    >
      <AutocompleteProvider>
        <div className="flex flex-col justify-center min-h-[90vh]">
          <Conversation ref={conversationRef} />
          <ChatBox className="mt-[40px]" minHeight={35} onSubmit={onSubmit} />
        </div>
      </AutocompleteProvider>
    </div>
  );
}
