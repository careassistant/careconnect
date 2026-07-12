import { useCallback, useEffect } from "react";
import {
  $getRoot,
  $createParagraphNode,
  COMMAND_PRIORITY_HIGH,
  KEY_ENTER_COMMAND,
} from "lexical";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";

export function CommitLinePlugin({ onCommitLine }) {
  const [editor] = useLexicalComposerContext();

  const handleShiftEnter = useCallback(() => {
    editor.update(() => {
      const text = $getRoot().getTextContent().trim();
      if (!text) return;
      onCommitLine(text);
      $getRoot().clear();
      $getRoot().append($createParagraphNode());
    });
  }, [editor, onCommitLine]);

  useEffect(() => {
    return editor.registerCommand(
      KEY_ENTER_COMMAND,
      (event) => {
        if (!event?.shiftKey) return false;
        event?.preventDefault();
        handleShiftEnter();
        return true;
      },
      COMMAND_PRIORITY_HIGH,
    );
  }, [editor, handleShiftEnter]);

  return null;
}
