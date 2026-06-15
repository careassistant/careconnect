import { useCallback, useEffect } from "react";
import { $getRoot, $createParagraphNode } from "lexical";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";
import { ClearChatIcon } from "./ClearChatIcon";
import { useEditorHasText } from "./useEditorHasText";
import { useHoldGesture } from "./useHoldGesture";
import { useHoldState } from "./HoldStateContext";

export function ClearButton({ isTouch }) {
  const [editor] = useLexicalComposerContext();
  const hasText = useEditorHasText();
  const { setHoldState, active } = useHoldState();

  const onComplete = useCallback(() => {
    editor.update(() => {
      $getRoot().clear();
      $getRoot().append($createParagraphNode());
    });
    editor.focus();
  }, [editor]);

  const { progress, action, handlers } = useHoldGesture({
    duration: 500,
    onComplete,
    disabled: !hasText || (active !== "idle" && active !== "clear"),
  });

  useEffect(() => {
    if (action === "holding") setHoldState({ active: "clear", progress });
    else if (active === "clear") setHoldState({ active: "idle", progress: 0 });
  }, [action, progress, active, setHoldState]);

  if (!hasText) return null;

  const isHolding = action === "holding";

  return (
    <button
      type="button"
      aria-label="Hold to clear (0.5 seconds)"
      title="Hold to clear"
      className={`flex items-center justify-center rounded-lg transition duration-300 ${isTouch ? "size-11" : "size-8"} ${isHolding ? "scale-95 opacity-80" : ""}`}
      style={{
        color: "var(--cc-input-icon-muted)",
        background: isHolding ? "var(--cc-input-icon-hover-bg)" : undefined,
      }}
      onMouseEnter={(e) => (e.currentTarget.style.color = "var(--cc-danger)")}
      onMouseLeave={(e) =>
        (e.currentTarget.style.color = "var(--cc-input-icon-muted)")
      }
      {...handlers}
    >
      <ClearChatIcon className="size-5" />
    </button>
  );
}
