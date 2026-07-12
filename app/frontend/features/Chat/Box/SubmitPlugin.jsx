import { useCallback, useEffect } from "react";
import {
  $getRoot,
  $createParagraphNode,
  COMMAND_PRIORITY_HIGH,
  KEY_ENTER_COMMAND,
} from "lexical";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";

export function SubmitPlugin({ onSubmit, committedLines = [], onSubmitted = () => {} }) {
  const [editor] = useLexicalComposerContext();

  const handleSubmit = useCallback(() => {
    editor.update(() => {
      const activeText = $getRoot().getTextContent().trim();
      const lines = activeText ? [...committedLines, activeText] : committedLines;
      if (lines.length === 0) return;

      $getRoot().clear();
      $getRoot().append($createParagraphNode());

      onSubmit(lines.join("\n"));
      onSubmitted();
    });
  }, [editor, onSubmit, committedLines, onSubmitted]);

  useEffect(() => {
    return editor.registerCommand(
      KEY_ENTER_COMMAND,
      (event) => {
        if (event?.shiftKey) return false;
        event?.preventDefault();
        handleSubmit();
        return true;
      },
      COMMAND_PRIORITY_HIGH,
    );
  }, [editor, handleSubmit]);

  return null;
}
