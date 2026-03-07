import { useCallback, useRef } from "react"
import { $getRoot, $createParagraphNode, COMMAND_PRIORITY_HIGH, KEY_ENTER_COMMAND } from "lexical"
import { LexicalComposer } from "@lexical/react/LexicalComposer"
import { PlainTextPlugin } from "@lexical/react/LexicalPlainTextPlugin"
import { ContentEditable } from "@lexical/react/LexicalContentEditable"
import { HistoryPlugin } from "@lexical/react/LexicalHistoryPlugin"
import { LexicalErrorBoundary } from "@lexical/react/LexicalErrorBoundary"
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext"

function SubmitPlugin({ onSubmit }) {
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

const initialConfig = {
  namespace: "ChatBox",
  onError: (error) => { throw error },
}

function FocusPlugin({ focusRef }) {
  const [editor] = useLexicalComposerContext()
  focusRef.current = () => editor.focus()
  return null
}

export function ChatBox({ onSubmit = () => {}, className = "", minHeight }) {
  const focusRef = useRef(null)

  return (
    <div className={`sticky bottom-0 bg-white dark:bg-[#121212] px-4 pb-3 ${className}`}>
      <LexicalComposer initialConfig={initialConfig}>
        <div
          className="flex items-end gap-2 rounded-2xl bg-zinc-100 px-4 py-2 dark:bg-zinc-800 border border-zinc-700 dark:border-zinc-700"
          onClick={() => focusRef.current?.()}
        >
          <div className="relative flex-1 overflow-y-auto text-sm text-zinc-900 dark:text-white" style={{ maxHeight: "240px", minHeight }}>
            <PlainTextPlugin
              contentEditable={
                <ContentEditable
                  className="outline-none [&>p]:m-0"
                  aria-placeholder="Type a message..."
                  placeholder={
                    <div className="pointer-events-none absolute top-[-1px] left-0 text-zinc-400">
                      Type a message...
                    </div>
                  }
                />
              }
              ErrorBoundary={LexicalErrorBoundary}
            />
          </div>
          <HistoryPlugin />
          <FocusPlugin focusRef={focusRef} />
          <SubmitPlugin onSubmit={onSubmit} />
          <SendButton />
        </div>
      </LexicalComposer>
    </div>
  )
}

function SendButton() {
  const [editor] = useLexicalComposerContext()

  const handleClick = () => {
    editor.update(() => {
      const text = $getRoot().getTextContent().trim()
      if (!text) return
      $getRoot().clear()
      $getRoot().append($createParagraphNode())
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
