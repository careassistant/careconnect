import { useCallback, useEffect, useMemo, useState } from "react";
import clsx from "clsx";
import {
  $getRoot,
  BLUR_COMMAND,
  COMMAND_PRIORITY_LOW,
  FOCUS_COMMAND,
} from "lexical";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";
import { useCareApp } from "@/features/Chat/CareAppContext";
import { useCommandTemplates } from "./useCommandTemplates";
import { useTemplateMatches } from "./useTemplateMatches";
import { SIMPLE_SUGGESTIONS, selectSuggestion } from "./suggestionUtils";
import { useHoldState } from "./HoldStateContext";
import { useAutocompleteSuggestions } from "../AutocompleteContext";
import { create_console_log } from "@/console_log";
import { useHoldGesture } from "./useHoldGesture";

const console_log = create_console_log(false, "suggestion-cards");

function highlightSlots(label) {
  return label.split(/(\[[^\]]+\])/).map((part, i) =>
    /^\[/.test(part) ? (
      <span
        key={i}
        className="rounded bg-zinc-200 px-1 text-xs text-zinc-600 dark:bg-zinc-700 dark:text-zinc-400"
      >
        {part}
      </span>
    ) : (
      part
    ),
  );
}

function SuggestionButton({ rawText, lastLine, match, onPointerDown, isTouch, committedLines }) {
  const isSlotted = match.slots?.length > 1;

  const { perform, setSending, thinking, sending, cableConnected } = useCareApp();

  const idle = !thinking && !sending;

  const onHoldComplete = useCallback(() => {
    if (!cableConnected) return;
    setSending(match.label);
    requestAnimationFrame(() => perform("ask", { message: match.label }));
  }, [perform, setSending, cableConnected]);

  const canDirectSend =
    cableConnected && idle && !isSlotted && rawText == '' && committedLines.length === 0;

  const { progress, action, handlers: holdHanlders } = useHoldGesture({
    duration: 500,
    onComplete: onHoldComplete,
    disabled: cableConnected && idle && (isSlotted || rawText != '' || committedLines.length > 0),
  });

  const isHolding = action === "holding";

  const desktopClickProps = { onClick: () => { if (canDirectSend) onHoldComplete(); } };

  return (
    <button
      key={match.label}
      type="button"
      onPointerDown={cableConnected && idle && (isSlotted || rawText != '') ? onPointerDown : null}
      className={clsx(
        // NOTE: base layout & shape — width hugs the label, capped so long
        // slotted templates wrap into line-clamp instead of stretching
        "max-h-[85px] min-h-[44px] max-w-[280px] shrink-0",
        "overflow-hidden rounded-xl",
        "px-3 py-2",
        "text-left text-sm font-medium",
        // NOTE: base surface — gradient fills in when connected+idle
        "from-white/60 to-white/40",
        "dark:from-zinc-700/60 dark:to-zinc-800/60",
        // NOTE: base shadow & backdrop
        "shadow-sm shadow-black/10 backdrop-blur-md",
        "dark:shadow-black/30",
        // NOTE: disconnected / busy: dim card
        "opacity-50",
        // NOTE: connected + idle: show gradient, full opacity, accent text
        cableConnected && idle && "bg-gradient-to-b opacity-100",
        cableConnected && idle && "text-[var(--cc-suggestion-text)]",
        // NOTE: non-slotted empty card: hold-to-send affordance + spin border
        canDirectSend && "cursor-pointer select-none touch-none animate-spin-border-5s",
        // NOTE: hold feedback
        cableConnected && idle && isHolding && "opacity-75 scale-[0.99]",
      )}
      style={{ border: "1px solid var(--cc-suggestion-border)" }}
      data-isslotted={isSlotted}
      {...(!isSlotted ? (canDirectSend && !isTouch ? desktopClickProps : holdHanlders) : {})}
    >
      <div className="line-clamp-3">
        {lastLine ? (
          <>
            <span>
              {match.label.slice(0, lastLine.length)}
            </span>
            <span className="text-zinc-300 dark:text-zinc-300">
              {highlightSlots(match.label.slice(lastLine.length))}
            </span>
          </>
        ) : (
          <span>
            {highlightSlots(match.label)}
          </span>
        )}
        {isTouch && canDirectSend && isHolding && (
          <div
            className="absolute bottom-0 left-0 h-0.5 rounded-full bg-emerald-400"
            style={{ width: `${progress * 100}%`, transition: "none" }}
          />
        )}
      </div>
    </button>
  )
}

export function SuggestionCards({ isTouch, committedLines = [] }) {
  const [editor] = useLexicalComposerContext();
  const { cableConnected } = useCareApp();
  const { active: holdActive } = useHoldState();
  const [isFocused, setIsFocused] = useState(false);
  const [rawText, setRawText] = useState("");

  const { commandTemplates } = useCommandTemplates();
  const { suggestions: contextSuggestions } = useAutocompleteSuggestions();

  // Only the line the cursor is completing should drive matching — earlier
  // lines are messages the user already finished typing.
  const lastNewlineIdx = rawText.lastIndexOf("\n");
  const lastLine =
    lastNewlineIdx === -1 ? rawText : rawText.slice(lastNewlineIdx + 1);
  const precedingText =
    lastNewlineIdx === -1 ? "" : rawText.slice(0, lastNewlineIdx + 1);

  const matches = useTemplateMatches(
    lastLine,
    (contextSuggestions?.length >= 1) ? contextSuggestions : SIMPLE_SUGGESTIONS,
    (contextSuggestions?.length >= 1) ? [] : commandTemplates,
  )

  useEffect(() => {
    return editor.registerUpdateListener(({ editorState }) => {
      editorState.read(() => {
        setRawText($getRoot().getTextContent());
      });
    });
  }, [editor]);

  useEffect(() => {
    const unregisterFocus = editor.registerCommand(
      FOCUS_COMMAND,
      () => { setIsFocused(true); return false; },
      COMMAND_PRIORITY_LOW,
    );
    const unregisterBlur = editor.registerCommand(
      BLUR_COMMAND,
      () => { setIsFocused(false); return false; },
      COMMAND_PRIORITY_LOW,
    );
    return () => {
      unregisterFocus();
      unregisterBlur();
    };
  }, [editor]);

  console_log({ matches, size: contextSuggestions.length });

  return (
    <div
      className={`absolute top-full mx-2 left-0 right-0 pt-4 pb-24 flex gap-2 overflow-x-auto px-4 py-2 [scrollbar-width:none]`}
    >
      {matches.map((match) => (
        <SuggestionButton
          key={match.label}
          rawText={rawText}
          lastLine={lastLine}
          match={match}
          isTouch={isTouch}
          committedLines={committedLines}
          onPointerDown={(e) => {
            e.preventDefault();
            selectSuggestion(editor, precedingText + match.value);
          }}
          />
      ))}
    </div>
  );
}
