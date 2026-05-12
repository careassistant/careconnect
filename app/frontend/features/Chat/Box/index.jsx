import { useCallback, useRef } from "react";
import { LexicalComposer } from "@lexical/react/LexicalComposer";
import { PlainTextPlugin } from "@lexical/react/LexicalPlainTextPlugin";
import { ContentEditable } from "@lexical/react/LexicalContentEditable";
import { HistoryPlugin } from "@lexical/react/LexicalHistoryPlugin";
import { LexicalErrorBoundary } from "@lexical/react/LexicalErrorBoundary";
import { SubmitPlugin } from "./SubmitPlugin";
import { FocusPlugin } from "./FocusPlugin";
import { SendButton } from "./SendButton";
import { ClearButton } from "./ClearButton";
import { HoldStateProvider } from "./HoldStateContext";
import { HoldProgressBar } from "./HoldProgressBar";
import { AutocompletePlugin } from "./AutocompletePlugin";
import { CyclingPlaceholder } from "./CyclingPlaceholder";

const initialConfig = {
  namespace: "ChatBox",
  onError: (error) => {
    throw error;
  },
};

export function ChatBox({ onSubmit = () => {}, className = "", minHeight }) {
  const focusRef = useRef(null);
  const placeholderRef = useRef(null);

  const handleSubmit = useCallback(
    (text) => {
      onSubmit(text);
    },
    [onSubmit],
  );

  return (
    <div
      className={`sticky bottom-0 px-4 pb-3 ${className}`}
      style={{ background: "var(--cc-app-bg)" }}
    >
      <LexicalComposer initialConfig={initialConfig}>
        <HoldStateProvider>
          <div
            className="cc-input-pill relative flex items-end gap-2 rounded-2xl px-4 py-2"
            onClick={() => focusRef.current?.()}
          >
            <HoldProgressBar />
            <div
              className="relative flex-1 overflow-y-auto text-sm"
              style={{
                color: "var(--cc-input-text)",
                maxHeight: "240px",
                minHeight,
              }}
            >
              <AutocompletePlugin
                onActiveChange={(active) => {
                  if (placeholderRef.current)
                    placeholderRef.current.style.display = active ? "none" : "";
                }}
              />
              <PlainTextPlugin
                contentEditable={
                  <ContentEditable
                    className="outline-none [&>p]:m-0"
                    aria-placeholder="Type a message..."
                    placeholder={
                      <CyclingPlaceholder placeholderRef={placeholderRef} />
                    }
                  />
                }
                ErrorBoundary={LexicalErrorBoundary}
              />
            </div>
            <HistoryPlugin />
            <FocusPlugin focusRef={focusRef} />
            <SubmitPlugin onSubmit={handleSubmit} />
            <ClearButton />
            <SendButton onSubmit={handleSubmit} />
          </div>
        </HoldStateProvider>
      </LexicalComposer>
    </div>
  );
}
