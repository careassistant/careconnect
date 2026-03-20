import { useCallback, useRef, useState } from "react"
import { LexicalComposer } from "@lexical/react/LexicalComposer"
import { PlainTextPlugin } from "@lexical/react/LexicalPlainTextPlugin"
import { ContentEditable } from "@lexical/react/LexicalContentEditable"
import { HistoryPlugin } from "@lexical/react/LexicalHistoryPlugin"
import { LexicalErrorBoundary } from "@lexical/react/LexicalErrorBoundary"
import { SubmitPlugin } from "./SubmitPlugin"
import { FocusPlugin } from "./FocusPlugin"
import { FocusTrackerPlugin } from "./FocusTrackerPlugin"
import { Toolbar } from "./Toolbar"
import { SendButton } from "./SendButton"

const initialConfig = {
  namespace: "ChatBox",
  onError: (error) => { throw error },
}

export function ChatBox({ onSubmit = () => {}, className = "", minHeight }) {
  const focusRef = useRef(null)
  const [focused, setFocused] = useState(false)

  const handleFocusChange = useCallback((isFocused) => {
    setFocused(isFocused)
  }, [])

  return (
    <div className={`sticky bottom-0 px-4 pb-3 bg-white dark:bg-[#121212] ${className}`}>
      <LexicalComposer initialConfig={initialConfig}>
        <div className="relative">
          {focused && <Toolbar />}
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
            <FocusTrackerPlugin onFocusChange={handleFocusChange} />
            <SubmitPlugin onSubmit={onSubmit} />
            <SendButton />
          </div>
        </div>
      </LexicalComposer>
    </div>
  )
}
