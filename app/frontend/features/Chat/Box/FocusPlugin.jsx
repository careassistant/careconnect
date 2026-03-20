import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext"

export function FocusPlugin({ focusRef }) {
  const [editor] = useLexicalComposerContext()
  focusRef.current = () => editor.focus()
  return null
}
