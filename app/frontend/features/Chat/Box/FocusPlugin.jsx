import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext"

export function FocusPlugin({ focusRef, blurRef }) {
  const [editor] = useLexicalComposerContext()
  focusRef.current = () => editor.focus()
  blurRef.current = () => editor.getRootElement()?.blur()
  return null
}
