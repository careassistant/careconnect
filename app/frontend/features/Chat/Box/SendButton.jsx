import { useCallback, useEffect } from "react";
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
      className={`flex shrink-0 items-center justify-center rounded-full transition size-11 ${isHolding ? "scale-95 opacity-80" : ""}`}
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
      <svg viewBox="0 0 20 20" fill="currentColor" className="size-4 rotate-90">
        <path d="M10.894 2.553a1 1 0 0 0-1.788 0l-7 14a1 1 0 0 0 1.169 1.409l5-1.429A1 1 0 0 0 9 15.571V11a1 1 0 1 1 2 0v4.571a1 1 0 0 0 .725.962l5 1.428a1 1 0 0 0 1.17-1.408l-7-14Z" />
      </svg>
    </button>
  );
}
