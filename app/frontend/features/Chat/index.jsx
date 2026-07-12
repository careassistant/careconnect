import { ChatBox } from "./Box";
import { Conversation } from "./Conversation";
import { AutocompleteProvider } from "./AutocompleteContext";
import { useCareApp } from "./CareAppContext";
import { classifyTurn, warmUp } from "./classifier";
import { warmUp as warmUpWhisper } from "./Box/whisperTranscriber";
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

  // Warm the in-browser classifier and the Whisper mic-dictation model in
  // the background so both are ready before they're first needed; turns
  // sent before the classifier is warm fall back to the server, and a mic
  // tap before Whisper is warm just waits on the in-flight promise.
  useEffect(() => {
    warmUp();
    warmUpWhisper();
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
