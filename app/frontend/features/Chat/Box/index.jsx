import { useCallback, useEffect, useRef, useState } from "react"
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
import { AutocompletePlugin } from "./AutocompletePlugin"

const initialConfig = {
  namespace: "ChatBox",
  onError: (error) => { throw error },
}

export function ChatBox({ onSubmit = () => {}, className = "", minHeight }) {
  const focusRef = useRef(null)
  const blurRef = useRef(null)
  const containerRef = useRef(null)
  const justSubmittedRef = useRef(false)
  const [showToolbar, setShowToolbar] = useState(false)
  const placeholderRef = useRef(null)

  const handleFocusChange = useCallback((isFocused) => {
    if (isFocused && !justSubmittedRef.current) setShowToolbar(true)
  }, [])

  const handleSubmit = useCallback((text) => {
    justSubmittedRef.current = true
    setShowToolbar(false)
    onSubmit(text)
    requestAnimationFrame(() => {
      blurRef.current?.()
      justSubmittedRef.current = false
    })
  }, [onSubmit])

  useEffect(() => {
    if (!showToolbar) return

    const handleClickOutside = (e) => {
      if (containerRef.current && !containerRef.current.contains(e.target)) {
        setShowToolbar(false)
      }
    }

    document.addEventListener('mousedown', handleClickOutside)
    return () => document.removeEventListener('mousedown', handleClickOutside)
  }, [showToolbar])

  return (
    <div ref={containerRef} className={`sticky bottom-0 px-4 pb-3 bg-zinc-50 dark:bg-zinc-900 ${className}`}>
      <LexicalComposer initialConfig={initialConfig}>
        <div className="relative">
          {showToolbar && <Toolbar />}
          <div
            className="flex items-end gap-2 rounded-2xl bg-zinc-100 px-4 py-2 dark:bg-zinc-800 border border-zinc-700 dark:border-zinc-700"
            onClick={() => focusRef.current?.()}
          >
            <div className="relative flex-1 overflow-y-auto text-sm text-zinc-900 dark:text-white" style={{ maxHeight: "240px", minHeight }}>
              <AutocompletePlugin onActiveChange={(active) => {
                if (placeholderRef.current) placeholderRef.current.style.display = active ? 'none' : ''
              }} />
              <PlainTextPlugin
                contentEditable={
                  <ContentEditable
                    className="outline-none [&>p]:m-0"
                    aria-placeholder="Type a message..."
                    placeholder={
                      <div ref={placeholderRef} className="pointer-events-none absolute top-[-1px] left-0 text-zinc-400">
                        Type a message...
                      </div>
                    }
                  />
                }
                ErrorBoundary={LexicalErrorBoundary}
              />
            </div>
            <HistoryPlugin />
            <FocusPlugin focusRef={focusRef} blurRef={blurRef} />
            <FocusTrackerPlugin onFocusChange={handleFocusChange} />
            <SubmitPlugin onSubmit={handleSubmit} />
            <SendButton onSubmit={handleSubmit} />
          </div>
        </div>
      </LexicalComposer>
    </div>
  )
}
