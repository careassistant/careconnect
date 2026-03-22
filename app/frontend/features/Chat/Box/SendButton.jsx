import { $getRoot, $createParagraphNode } from "lexical"
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext"

export function SendButton({ onSubmit = () => {} }) {
  const [editor] = useLexicalComposerContext()

  const handleClick = () => {
    editor.update(() => {
      const text = $getRoot().getTextContent().trim()
      if (!text) return

      $getRoot().clear()
      $getRoot().append($createParagraphNode())

      onSubmit(text)
    })
  }

  return (
    <button
      onClick={handleClick}
      className="flex size-7 shrink-0 items-center justify-center rounded-full bg-emerald-500 text-white transition hover:bg-emerald-600"
    >
      <svg viewBox="0 0 20 20" fill="currentColor" className="size-4 rotate-90">
        <path d="M10.894 2.553a1 1 0 0 0-1.788 0l-7 14a1 1 0 0 0 1.169 1.409l5-1.429A1 1 0 0 0 9 15.571V11a1 1 0 1 1 2 0v4.571a1 1 0 0 0 .725.962l5 1.428a1 1 0 0 0 1.17-1.408l-7-14Z" />
      </svg>
    </button>
  )
}
