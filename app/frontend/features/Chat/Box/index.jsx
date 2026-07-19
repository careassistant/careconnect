import { useCallback, useEffect, useRef, useState } from "react";
import clsx from "clsx";
import { LexicalComposer } from "@lexical/react/LexicalComposer";
import { PlainTextPlugin } from "@lexical/react/LexicalPlainTextPlugin";
import { ContentEditable } from "@lexical/react/LexicalContentEditable";
import { HistoryPlugin } from "@lexical/react/LexicalHistoryPlugin";
import { LexicalErrorBoundary } from "@lexical/react/LexicalErrorBoundary";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";
import { SubmitPlugin } from "./SubmitPlugin";
import { CommitLinePlugin } from "./CommitLinePlugin";
import { FocusPlugin } from "./FocusPlugin";
import { ClearButton } from "./ClearButton";
import { Toolbar } from "./Toolbar";
import { MicErrorBanner } from "./MicErrorBanner";
import { QueuedChips } from "./QueuedChips";
import { HoldStateProvider, useHoldState } from "./HoldStateContext";
import { AutocompletePlugin } from "./AutocompletePlugin";
import { DateTimePickerPlugin } from "./DateTimePickerPlugin";
import { CyclingPlaceholder } from "./CyclingPlaceholder";
import { SuggestionCards } from "./SuggestionCards";
import { useTouchDevice } from "./useTouchDevice";
import { useDictation } from "./useDictation";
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

function Pill({
  focusRef,
  placeholderRef,
  onSubmit,
  minHeight,
  isTouch,
  committedLines,
  onCommitLine,
  onRemoveLine,
  onResetLines,
  onMicError,
}) {
  const { active } = useHoldState();
  const { cableConnected } = useCareApp();
  const dictation = useDictation({ onError: onMicError });

  return (
    <div
      className={clsx(
        "relative flex flex-col gap-1 rounded-2xl px-4 py-2",
        !cableConnected
          ? "animate-spin-border-red-shimmering"
          : active === "submit"
            ? "animate-spin-border-success"
            : active === "clear"
              ? "animate-spin-border-red"
              : "cc-input-pill",
      )}
      onClick={() => focusRef.current?.()}
    >
      <div
        className="overflow-y-auto text-sm"
        style={{
          color: "var(--cc-input-text)",
          maxHeight: "240px",
        }}
      >
        <QueuedChips lines={committedLines} onRemove={onRemoveLine} />
        {/* Clear sits in this row (not beside the whole editable area) so it
            always aligns with the active input line, below any queued chips. */}
        <div className="flex items-center gap-2">
          <div
            className="flex flex-1 flex-col justify-center"
            style={{ minHeight }}
          >
            <div className="relative">
              <AutocompletePlugin
                isTouch={isTouch}
                onActiveChange={(active) => {
                  if (placeholderRef.current)
                    placeholderRef.current.style.display = active ? "none" : "";
                }}
              />
              <DateTimePickerPlugin />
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
          <ClearButton
            isTouch={isTouch}
            committedLines={committedLines}
            onClearLines={onResetLines}
            onCancelRecording={dictation.cancel}
          />
        </div>
      </div>
      <HistoryPlugin />
      <FocusPlugin focusRef={focusRef} />
      <CommitLinePlugin onCommitLine={onCommitLine} />
      <SubmitPlugin
        onSubmit={onSubmit}
        committedLines={committedLines}
        onSubmitted={onResetLines}
      />
      <RegisterEditorPlugin />
      <EditablePlugin enabled={cableConnected} />
      <Toolbar
        dictation={dictation}
        isTouch={isTouch}
        committedLines={committedLines}
        onSubmit={onSubmit}
        onSubmitted={onResetLines}
      />
    </div>
  );
}

export function ChatBox({ onSubmit = () => {}, className = "", minHeight }) {
  const focusRef = useRef(null);
  const placeholderRef = useRef(null);
  const isTouch = useTouchDevice();
  const { cableConnected } = useCareApp();

  const [micError, setMicError] = useState(null);

  const [committedLines, setCommittedLines] = useState([]);
  const commitLine = useCallback(
    (text) => setCommittedLines((prev) => [...prev, text]),
    [],
  );
  const removeLine = useCallback(
    (index) => setCommittedLines((prev) => prev.filter((_, i) => i !== index)),
    [],
  );
  const resetLines = useCallback(() => setCommittedLines([]), []);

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
          {!cableConnected && <DisconnectedBanner />}
          <MicErrorBanner
            message={micError}
            onDismiss={() => setMicError(null)}
          />
          <div className="relative mb-45">
            <Pill
              focusRef={focusRef}
              placeholderRef={placeholderRef}
              onSubmit={handleSubmit}
              minHeight={minHeight}
              isTouch={isTouch}
              committedLines={committedLines}
              onCommitLine={commitLine}
              onRemoveLine={removeLine}
              onResetLines={resetLines}
              onMicError={setMicError}
            />
            <SuggestionCards
              isTouch={isTouch}
              committedLines={committedLines}
            />
          </div>
        </HoldStateProvider>
      </LexicalComposer>
    </div>
  );
}
