import { useEffect } from "react"
import { COMMAND_PRIORITY_LOW, FOCUS_COMMAND, BLUR_COMMAND } from "lexical"
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext"

export function FocusTrackerPlugin({ onFocusChange }) {
  const [editor] = useLexicalComposerContext()

  useEffect(() => {
    const unregisterFocus = editor.registerCommand(
      FOCUS_COMMAND,
      () => { onFocusChange(true); return false },
      COMMAND_PRIORITY_LOW,
    )
    const unregisterBlur = editor.registerCommand(
      BLUR_COMMAND,
      () => { onFocusChange(false); return false },
      COMMAND_PRIORITY_LOW,
    )
    return () => { unregisterFocus(); unregisterBlur() }
  }, [editor, onFocusChange])

  return null
}
