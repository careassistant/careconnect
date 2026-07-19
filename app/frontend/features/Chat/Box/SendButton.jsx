import { useCallback, useEffect } from "react";
import { ArrowUpIcon } from "@heroicons/react/20/solid";
import { $getRoot, $createParagraphNode } from "lexical";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";
import { useEditorHasText } from "./useEditorHasText";
import { useHoldGesture } from "./useHoldGesture";
import { useHoldState } from "./HoldStateContext";
import { useCareApp } from "@/features/Chat/CareAppContext";

export function SendButton({
  onSubmit = () => {},
  isTouch,
  committedLines = [],
  onSubmitted = () => {},
}) {
  const [editor] = useLexicalComposerContext();
  const hasText = useEditorHasText() || committedLines.length > 0;
  const { setHoldState, active } = useHoldState();
  const { cableConnected } = useCareApp();

  const onComplete = useCallback(() => {
    editor.update(() => {
      const activeText = $getRoot().getTextContent().trim();
      const lines = activeText
        ? [...committedLines, activeText]
        : committedLines;
      if (lines.length === 0) return;

      $getRoot().clear();
      $getRoot().append($createParagraphNode());

      onSubmit(lines.join("\n"));
      onSubmitted();
    });
  }, [editor, onSubmit, committedLines, onSubmitted]);

  const { progress, action, handlers } = useHoldGesture({
    duration: 500,
    onComplete,
    disabled:
      !hasText || !cableConnected || (active !== "idle" && active !== "submit"),
  });

  useEffect(() => {
    if (action === "holding") setHoldState({ active: "submit", progress });
    else if (active === "submit") setHoldState({ active: "idle", progress: 0 });
  }, [action, progress, active, setHoldState]);

  const isHolding = action === "holding";
  const disabled = !hasText || !cableConnected;

  const eventProps = isTouch
    ? handlers
    : {
        onClick: () => {
          if (!disabled) onComplete();
        },
      };

  return (
    <button
      type="button"
      aria-label={isTouch ? "Hold to send (half a second)" : "Send"}
      title={isTouch ? "Hold to send" : "Send"}
      disabled={disabled}
      className={`flex shrink-0 items-center justify-center rounded transition size-8 ${isHolding ? "scale-95 opacity-80" : ""}`}
      style={{
        background: !cableConnected
          ? "var(--cc-danger)"
          : disabled
            ? "var(--cc-accent-disabled)"
            : "var(--cc-accent)",
        color: "var(--cc-accent-text)",
      }}
      onMouseEnter={(e) => {
        if (!disabled && !isHolding)
          e.currentTarget.style.background = "var(--cc-accent-hover)";
      }}
      onMouseLeave={(e) => {
        if (!disabled) e.currentTarget.style.background = "var(--cc-accent)";
      }}
      {...eventProps}
    >
      <ArrowUpIcon className="size-5" />
    </button>
  );
}
