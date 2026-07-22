import { useCallback, useEffect } from "react";
import clsx from "clsx";
import {
  $getRoot,
  $createParagraphNode,
  $getSelection,
  $isRangeSelection,
} from "lexical";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";
import { ClearChatIcon } from "./ClearChatIcon";
import { useEditorHasText } from "./useEditorHasText";
import { useHoldGesture } from "./useHoldGesture";
import { useHoldState } from "./HoldStateContext";

export function ClearButton({
  isTouch,
  committedLines = [],
  onClearLines = () => {},
  onCancelRecording = () => {},
}) {
  const [editor] = useLexicalComposerContext();
  const hasText = useEditorHasText() || committedLines.length > 0;
  const { setHoldState, active } = useHoldState();

  const onComplete = useCallback(() => {
    editor.update(() => {
      $getRoot().clear();
      $getRoot().append($createParagraphNode());
    });
    onClearLines();
    onCancelRecording();
    editor.focus();
  }, [editor, onClearLines, onCancelRecording]);

  const { progress, action, cancel, handlers } = useHoldGesture({
    duration: 3000,
    onComplete,
    disabled: !hasText || (active !== "idle" && active !== "clear"),
  });

  const isHolding = action === "holding";

  // Press-and-hold (hold-to-clear) is feature-flagged (default off). When
  // disabled, only the click-to-delete-word interaction remains.
  const pressHold = document.body.dataset.chatPressHold === "true";

  // Reset to idle when the hold ends OR when the component unmounts (no text left).
  // This effect must NOT include progress in deps — adding it would cause the cleanup
  // to fire on every tick, removing and re-adding the animation class and restarting it.
  useEffect(() => {
    if (action !== "holding") return;
    return () => setHoldState({ active: "idle", progress: 0 });
  }, [action, setHoldState]);

  // Sync progress separately, without a cleanup, so the animation class is never removed mid-hold.
  useEffect(() => {
    if (action !== "holding") return;
    setHoldState({ active: "clear", progress });
  }, [action, progress, setHoldState]);

  useEffect(() => {
    if (action !== "holding") return;

    const id = setInterval(() => {
      editor.update(() => {
        $getRoot().selectEnd();
        const selection = $getSelection();
        if ($isRangeSelection(selection)) selection.deleteWord(true);
      });
    }, 250);

    return () => clearInterval(id);
  }, [action, editor]);

  useEffect(() => {
    if (!isHolding || hasText) return;
    cancel();
    setHoldState({ active: "idle", progress: 0 });
  }, [isHolding, hasText, cancel, setHoldState]);

  const onClickDeleteWord = useCallback(() => {
    editor.update(() => {
      $getRoot().selectEnd();
      const selection = $getSelection();
      if ($isRangeSelection(selection)) selection.deleteWord(true);
    });
  }, [editor]);

  if (!hasText && !isHolding) { return null; }

  return (
    <button
      type="button"
      aria-label={pressHold ? "Hold to clear (3 seconds)" : "Delete last word"}
      title={pressHold ? "Hold to clear" : "Delete last word"}
      onClick={ onClickDeleteWord }
      className={clsx(
        "flex items-center justify-center rounded-lg transition duration-300",
        "text-[var(--cc-input-icon-muted)] hover:text-[var(--cc-danger)]",
        isTouch ? "size-11" : "size-8",
        isHolding && "scale-95 opacity-80 bg-[var(--cc-input-icon-hover-bg)]",
      )}
      {...(pressHold ? handlers : {})}
    >
      <ClearChatIcon className="size-5" />
    </button>
  );
}
