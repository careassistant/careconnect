import { useCallback } from "react"
import { $getRoot, $createParagraphNode, COMMAND_PRIORITY_HIGH, KEY_ENTER_COMMAND } from "lexical"
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext"

export function SubmitPlugin({ onSubmit }) {
  const [editor] = useLexicalComposerContext()

  const handleSubmit = useCallback(() => {
    editor.update(() => {
      const text = $getRoot().getTextContent().trim()
      if (!text) return

      onSubmit(text)

      $getRoot().clear()
      $getRoot().append($createParagraphNode())
    })
  }, [editor, onSubmit])

  editor.registerCommand(
    KEY_ENTER_COMMAND,
    (event) => {
      if (!event?.ctrlKey) return false
      event?.preventDefault()
      handleSubmit()
      return true
    },
    COMMAND_PRIORITY_HIGH,
  )

  return null
}
