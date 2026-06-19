import {
  KEY_BACKSPACE_COMMAND,
  COMMAND_PRIORITY_HIGH,
  $getSelection,
  $isRangeSelection,
} from "lexical";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";

export function BackspaceDeleteWordPlugin() {
  const [editor] = useLexicalComposerContext();

  editor.registerCommand(
    KEY_BACKSPACE_COMMAND,
    (event) => {
      const selection = $getSelection();
      if (!$isRangeSelection(selection) || !selection.isCollapsed()) return false;

      event.preventDefault();
      selection.deleteWord(true);
      return true;
    },
    COMMAND_PRIORITY_HIGH,
  );

  return null;
}
