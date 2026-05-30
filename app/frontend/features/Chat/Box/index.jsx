import { useCallback, useEffect, useRef } from "react";
import { LexicalComposer } from "@lexical/react/LexicalComposer";
import { PlainTextPlugin } from "@lexical/react/LexicalPlainTextPlugin";
import { ContentEditable } from "@lexical/react/LexicalContentEditable";
import { HistoryPlugin } from "@lexical/react/LexicalHistoryPlugin";
import { LexicalErrorBoundary } from "@lexical/react/LexicalErrorBoundary";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";
import { SubmitPlugin } from "./SubmitPlugin";
import { FocusPlugin } from "./FocusPlugin";
import { SendButton } from "./SendButton";
import { ClearButton } from "./ClearButton";
import { HoldStateProvider, useHoldState } from "./HoldStateContext";
import { AutocompletePlugin } from "./AutocompletePlugin";
import { CyclingPlaceholder } from "./CyclingPlaceholder";
import { useCareApp } from "@/features/Chat/CareAppContext";

function EditablePlugin({ enabled }) {
  const [editor] = useLexicalComposerContext();
  useEffect(() => {
    editor.setEditable(enabled);
  }, [editor, enabled]);
  return null;
}

const initialConfig = {
  namespace: "ChatBox",
  onError: (error) => {
    throw error;
  },
};

function Pill({ focusRef, placeholderRef, onSubmit, minHeight }) {
  const { active } = useHoldState();
  const { cableConnected } = useCareApp();

  const pillClass =
    !cableConnected ? "animate-spin-border-red-shimmering"
    : active === "submit" ? "animate-spin-border-success"
    : active === "clear" ? "animate-spin-border-red"
    : "cc-input-pill";

  return (
    <div
      className={`relative flex items-end gap-2 rounded-2xl px-4 py-2 ${pillClass}`}
      onClick={() => focusRef.current?.()}
    >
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
      <SubmitPlugin onSubmit={onSubmit} />
      <EditablePlugin enabled={cableConnected} />
      <ClearButton />
      <SendButton onSubmit={onSubmit} />
    </div>
  );
}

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
          <Pill
            focusRef={focusRef}
            placeholderRef={placeholderRef}
            onSubmit={handleSubmit}
            minHeight={minHeight}
          />
        </HoldStateProvider>
      </LexicalComposer>
    </div>
  );
}
