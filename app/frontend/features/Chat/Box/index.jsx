import { useCallback, useEffect, useRef } from "react";
import clsx from "clsx";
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
import { SuggestionCards } from "./SuggestionCards";
import { useTouchDevice } from "./useTouchDevice";
import { useCareApp } from "@/features/Chat/CareAppContext";
import { selectSuggestion } from "./suggestionUtils";

function EditablePlugin({ enabled }) {
  const [editor] = useLexicalComposerContext();
  useEffect(() => {
    editor.setEditable(enabled);
  }, [editor, enabled]);
  return null;
}

function RegisterEditorPlugin() {
  const [editor] = useLexicalComposerContext();
  const { registerChatEditor } = useCareApp();
  useEffect(() => {
    registerChatEditor((text) => selectSuggestion(editor, text));
    return () => registerChatEditor(null);
  }, [editor, registerChatEditor]);
  return null;
}

function DisconnectedBanner() {
  return (
    <div className="mx-4 mb-1 flex items-center gap-2 rounded-lg bg-red-50 px-3 py-2 text-sm text-red-600 dark:bg-red-950 dark:text-red-400">
      <span aria-hidden="true">⚠</span>
      Connection lost — messages will resume when reconnected
    </div>
  );
}

const initialConfig = {
  namespace: "ChatBox",
  onError: (error) => {
    throw error;
  },
};

function Pill({ focusRef, placeholderRef, onSubmit, minHeight, isTouch }) {
  const { active } = useHoldState();
  const { cableConnected } = useCareApp();

  return (
    <div
      className={clsx(
        "relative flex items-center gap-2 rounded-2xl px-4 py-2",
        !cableConnected ? "animate-spin-border-red-shimmering"
        : active === "submit" ? "animate-spin-border-success"
        : active === "clear" ? "animate-spin-border-red"
        : "cc-input-pill",
      )}
      onClick={() => focusRef.current?.()}
    >
      <div
        className="flex-1 overflow-y-auto text-sm"
        style={{
          color: "var(--cc-input-text)",
          maxHeight: "240px",
        }}
      >
        <div className="flex flex-col justify-center" style={{ minHeight }}>
          <div className="relative">
            <AutocompletePlugin
              isTouch={isTouch}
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
                    <CyclingPlaceholder
                      placeholderRef={placeholderRef}
                      isTouch={isTouch}
                    />
                  }
                />
              }
              ErrorBoundary={LexicalErrorBoundary}
            />
          </div>
        </div>
      </div>
      <HistoryPlugin />
      <FocusPlugin focusRef={focusRef} />
      <SubmitPlugin onSubmit={onSubmit} />
      <RegisterEditorPlugin />
      <EditablePlugin enabled={cableConnected} />
      <ClearButton isTouch={isTouch} />
      <SendButton onSubmit={onSubmit} isTouch={isTouch} />
    </div>
  );
}

export function ChatBox({ onSubmit = () => {}, className = "", minHeight }) {
  const focusRef = useRef(null);
  const placeholderRef = useRef(null);
  const isTouch = useTouchDevice();
  const { cableConnected } = useCareApp();

  const handleSubmit = useCallback(
    (text) => {
      onSubmit(text);
    },
    [onSubmit],
  );

  return (
    <div
      className={clsx("sticky bottom-0 px-4 pb-3", className)}
      style={{ background: "var(--cc-app-bg)" }}
    >
      <LexicalComposer initialConfig={initialConfig}>
        <HoldStateProvider>
          {isTouch && !cableConnected && <DisconnectedBanner />}
          <div className="relative mb-45">
            <Pill
              focusRef={focusRef}
              placeholderRef={placeholderRef}
              onSubmit={handleSubmit}
              minHeight={minHeight}
              isTouch={isTouch}
            />
            <SuggestionCards />
          </div>
        </HoldStateProvider>
      </LexicalComposer>
    </div>
  );
}
