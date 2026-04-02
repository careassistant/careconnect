import {
  useCallback,
  useEffect,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
} from "react";
import {
  $getRoot,
  $createTextNode,
  $createParagraphNode,
  KEY_TAB_COMMAND,
  KEY_ARROW_DOWN_COMMAND,
  KEY_ARROW_UP_COMMAND,
  KEY_ENTER_COMMAND,
  KEY_ARROW_RIGHT_COMMAND,
  COMMAND_PRIORITY_HIGH,
} from "lexical";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";
import { useAutocompleteSuggestions } from "../AutocompleteContext";
import { useTemplateMatches } from "./useTemplateMatches";

const SERVICES = ["haircut", "hair color", "massage"];

const CUSTOMERS = [
  "John Smith",
  "Jane Doe",
  "Maria Garcia",
  "David Kim",
  "Sarah Johnson",
  "Emily Chen",
  "Michael Brown",
  "Lisa Wang",
];

const SIMPLE_SUGGESTIONS = [
  {
    label: "list available professionals",
    value: "list available professionals",
  },
  { label: "show customers", value: "show customers" },
  { label: "waiting customers", value: "waiting customers" },
  { label: "in-session customers", value: "in-session customers" },
];

const COMMAND_TEMPLATES = [
  {
    segments: [
      { type: "literal", text: "start " },
      { type: "slot", name: "service", options: SERVICES },
      { type: "literal", text: " session " },
      { type: "slot", name: "customer", options: CUSTOMERS },
    ],
  },
  {
    segments: [
      { type: "literal", text: "queue new customer " },
      { type: "slot", name: "customer", options: CUSTOMERS },
    ],
  },
];

export function AutocompletePlugin({ onActiveChange }) {
  const [editor] = useLexicalComposerContext();
  const onActiveChangeRef = useRef(onActiveChange);
  onActiveChangeRef.current = onActiveChange;
  const { suggestions: contextSuggestions } = useAutocompleteSuggestions();
  const [rawText, setRawText] = useState("");
  const [selectedIndex, setSelectedIndex] = useState(-1);
  const selectedIndexRef = useRef(selectedIndex);
  selectedIndexRef.current = selectedIndex;

  const allSimpleSuggestions = useMemo(
    () => [...SIMPLE_SUGGESTIONS, ...contextSuggestions],
    [contextSuggestions],
  );

  const matches = useTemplateMatches(
    rawText,
    allSimpleSuggestions,
    COMMAND_TEMPLATES,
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

  const selectSuggestion = useCallback(
    (text) => {
      editor.update(() => {
        $getRoot().clear();
        const paragraph = $createParagraphNode();
        const textNode = $createTextNode(text);
        paragraph.append(textNode);
        $getRoot().append(paragraph);
        textNode.selectEnd();
      });
      editor.focus();
    },
    [editor],
  );

  useEffect(() => {
    if (matches.length === 0) return;

    const unregisterTab = editor.registerCommand(
      KEY_TAB_COMMAND,
      (event) => {
        event?.preventDefault();
        if (selectedIndex >= 0 && matches.length === 1) {
          selectSuggestion(matches[0].value);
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

    const unregisterEnter = editor.registerCommand(
      KEY_ENTER_COMMAND,
      (event) => {
        if (selectedIndexRef.current < 0) return false;
        event?.preventDefault();
        selectSuggestion(matches[selectedIndexRef.current].value);
        return true;
      },
      COMMAND_PRIORITY_HIGH,
    );

    const unregisterRight = editor.registerCommand(
      KEY_ARROW_RIGHT_COMMAND,
      (event) => {
        if (selectedIndexRef.current < 0) return false;
        event?.preventDefault();
        selectSuggestion(matches[selectedIndexRef.current].value);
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
  }, [editor, matches, selectedIndex, selectSuggestion]);

  const isActive = matches.length > 0 && selectedIndex >= 0;

  useLayoutEffect(() => {
    onActiveChangeRef.current?.(isActive);
  }, [isActive]);

  if (!isActive || !matches[selectedIndex]) return null;

  const suggestion = matches[selectedIndex];

  return (
    <div
      aria-label="autocomplete"
      className="pointer-events-none absolute top-0 left-0 right-0 flex items-baseline"
    >
      <span className="invisible whitespace-pre">{rawText}</span>
      <span className="whitespace-pre text-zinc-400">
        {suggestion.label.slice(rawText.length)}
      </span>
      {matches.length > 1 && (
        <span className="ml-2 shrink-0 rounded bg-zinc-200 px-1.5 py-0.5 text-[10px] leading-none text-zinc-500 dark:bg-zinc-700 dark:text-zinc-400">
          {selectedIndex + 1}/{matches.length}
        </span>
      )}
    </div>
  );
}
