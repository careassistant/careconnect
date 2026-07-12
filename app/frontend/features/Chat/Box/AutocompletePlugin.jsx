import {
  useEffect,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
} from "react";
import {
  $getRoot,
  KEY_TAB_COMMAND,
  KEY_ARROW_DOWN_COMMAND,
  KEY_ARROW_UP_COMMAND,
  KEY_ENTER_COMMAND,
  KEY_ARROW_RIGHT_COMMAND,
  COMMAND_PRIORITY_HIGH,
  COMMAND_PRIORITY_CRITICAL,
} from "lexical";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";
import { useAutocompleteSuggestions } from "../AutocompleteContext";
import { useTemplateMatches } from "./useTemplateMatches";
import { useCommandTemplates } from "./useCommandTemplates";
import { SIMPLE_SUGGESTIONS, selectSuggestion } from "./suggestionUtils";

export function AutocompletePlugin({ onActiveChange, isTouch }) {
  const [editor] = useLexicalComposerContext();
  const onActiveChangeRef = useRef(onActiveChange);
  onActiveChangeRef.current = onActiveChange;
  const { suggestions: contextSuggestions } = useAutocompleteSuggestions();
  const { commandTemplates } = useCommandTemplates();
  const [rawText, setRawText] = useState("");
  const [selectedIndex, setSelectedIndex] = useState(-1);
  const selectedIndexRef = useRef(selectedIndex);
  selectedIndexRef.current = selectedIndex;

  const allSimpleSuggestions = useMemo(
    () => [...SIMPLE_SUGGESTIONS, ...contextSuggestions],
    [contextSuggestions],
  );

  // Only the line the cursor is completing should drive autocomplete —
  // earlier lines are messages the user already finished typing.
  const lastNewlineIdx = rawText.lastIndexOf("\n");
  const lastLine =
    lastNewlineIdx === -1 ? rawText : rawText.slice(lastNewlineIdx + 1);
  const precedingText =
    lastNewlineIdx === -1 ? "" : rawText.slice(0, lastNewlineIdx + 1);

  const matches = useTemplateMatches(
    lastLine,
    allSimpleSuggestions,
    commandTemplates,
  );

  useEffect(() => {
    return editor.registerUpdateListener(({ editorState }) => {
      editorState.read(() => {
        setRawText($getRoot().getTextContent());
      });
    });
  }, [editor]);

  useEffect(() => {
    setSelectedIndex(rawText.trim() ? (matches.length > 0 ? 0 : -1) : -1);
  }, [rawText, matches]);


  useEffect(() => {
    if (isTouch || matches.length === 0) return;

    const unregisterTab = editor.registerCommand(
      KEY_TAB_COMMAND,
      (event) => {
        event?.preventDefault();
        if (selectedIndex >= 0 && matches.length === 1) {
          selectSuggestion(editor, precedingText + matches[0].value);
        } else {
          setSelectedIndex((prev) => (prev + 1) % matches.length);
        }
        return true;
      },
      COMMAND_PRIORITY_HIGH,
    );

    const unregisterDown = editor.registerCommand(
      KEY_ARROW_DOWN_COMMAND,
      (event) => {
        event?.preventDefault();
        setSelectedIndex((prev) => (prev + 1) % matches.length);
        return true;
      },
      COMMAND_PRIORITY_HIGH,
    );

    const unregisterUp = editor.registerCommand(
      KEY_ARROW_UP_COMMAND,
      (event) => {
        event?.preventDefault();
        setSelectedIndex((prev) => (prev <= 0 ? matches.length - 1 : prev - 1));
        return true;
      },
      COMMAND_PRIORITY_HIGH,
    );

    // CRITICAL (not HIGH): SubmitPlugin's Enter listener is registered
    // unconditionally at mount, while this one only registers once matches
    // appear. Lexical runs same-priority listeners in registration order, so
    // at equal priority SubmitPlugin's older listener would win the race
    // regardless of which plugin renders first. A higher priority bucket
    // sidesteps that ordering entirely.
    const unregisterEnter = editor.registerCommand(
      KEY_ENTER_COMMAND,
      (event) => {
        if (selectedIndexRef.current < 0) return false;
        event?.preventDefault();
        selectSuggestion(
          editor,
          precedingText + matches[selectedIndexRef.current].value,
        );
        return true;
      },
      COMMAND_PRIORITY_CRITICAL,
    );

    const unregisterRight = editor.registerCommand(
      KEY_ARROW_RIGHT_COMMAND,
      (event) => {
        if (selectedIndexRef.current < 0) return false;
        event?.preventDefault();
        selectSuggestion(
          editor,
          precedingText + matches[selectedIndexRef.current].value,
        );
        return true;
      },
      COMMAND_PRIORITY_HIGH,
    );

    return () => {
      unregisterTab();
      unregisterDown();
      unregisterUp();
      unregisterEnter();
      unregisterRight();
    };
  }, [isTouch, editor, matches, selectedIndex, precedingText]);

  const isActive = matches.length > 0 && selectedIndex >= 0;

  useLayoutEffect(() => {
    onActiveChangeRef.current?.(isTouch ? false : isActive);
  }, [isActive, isTouch]);

  if (isTouch || !isActive || !matches[selectedIndex]) return null;

  const suggestion = matches[selectedIndex];

  // No flex here: the invisible spacer must flow as normal inline text so
  // the ghost span that follows lands right after its last rendered line —
  // a flex container would lay both spans out side-by-side instead, which
  // misplaces the ghost whenever rawText spans multiple lines.
  return (
    <div
      aria-label="autocomplete"
      className="pointer-events-none absolute top-0 left-0 right-0"
    >
      <span className="invisible whitespace-pre">{rawText}</span>
      <span className="whitespace-pre text-zinc-400">
        {suggestion.label.slice(lastLine.length)}
      </span>
      {matches.length > 1 && (
        <span className="ml-2 shrink-0 rounded bg-zinc-200 px-1.5 py-0.5 text-[10px] leading-none text-zinc-500 dark:bg-zinc-700 dark:text-zinc-400">
          {selectedIndex + 1}/{matches.length}
        </span>
      )}
    </div>
  );
}
