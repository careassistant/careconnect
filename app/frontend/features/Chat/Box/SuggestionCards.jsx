// app/frontend/features/Chat/Box/SuggestionCards.jsx
import { useEffect, useMemo, useState } from "react";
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

export function SuggestionCards() {
  const [editor] = useLexicalComposerContext();
  const { cableConnected } = useCareApp();
  const { active: holdActive } = useHoldState();
  const [isFocused, setIsFocused] = useState(false);
  const [rawText, setRawText] = useState("");

  const { commandTemplates } = useCommandTemplates();
  const { suggestions: contextSuggestions } = useAutocompleteSuggestions();
  const allSimpleSuggestions = useMemo(
    () => [...SIMPLE_SUGGESTIONS, ...contextSuggestions],
    [contextSuggestions],
  );
  const matches = useTemplateMatches(rawText, allSimpleSuggestions, commandTemplates);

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

  const visible = isFocused && holdActive === "idle" && cableConnected;
  if (!visible || matches.length === 0) return null;

  return (
    <div
      className="grid grid-rows-2 grid-flow-col gap-2 overflow-x-auto bg-white/40 px-4 pb-2 backdrop-blur-md dark:bg-zinc-900/40 [scrollbar-width:none]"
      style={{ gridAutoColumns: "minmax(180px, auto)" }}
    >
      {matches.map((match) => (
        <button
          key={match.label}
          type="button"
          onPointerDown={(e) => {
            e.preventDefault();
            selectSuggestion(editor, match.value);
          }}
          className="min-h-[44px] rounded-xl bg-zinc-100 px-3 py-2 text-left text-sm text-zinc-700 dark:bg-zinc-800 dark:text-zinc-300"
        >
          {highlightSlots(match.label)}
        </button>
      ))}
    </div>
  );
}
