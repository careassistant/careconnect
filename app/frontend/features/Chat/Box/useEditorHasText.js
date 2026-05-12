import { useEffect, useState } from "react";
import { $getRoot } from "lexical";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";

export function useEditorHasText() {
  const [editor] = useLexicalComposerContext();
  const [hasText, setHasText] = useState(false);

  useEffect(() => {
    return editor.registerUpdateListener(({ editorState }) => {
      editorState.read(() => {
        setHasText($getRoot().getTextContent().trim().length > 0);
      });
    });
  }, [editor]);

  return hasText;
}
