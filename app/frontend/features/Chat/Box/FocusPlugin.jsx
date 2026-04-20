import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";

export function FocusPlugin({ focusRef, blurRef }) {
  const [editor] = useLexicalComposerContext();
  if (focusRef) focusRef.current = () => editor.focus();
  if (blurRef) blurRef.current = () => editor.getRootElement()?.blur();
  return null;
}
