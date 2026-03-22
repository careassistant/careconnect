import { useCallback, useEffect, useState } from "react"
import {
  $getRoot,
  $createTextNode,
  $createParagraphNode,
  KEY_TAB_COMMAND,
  KEY_ARROW_DOWN_COMMAND,
  KEY_ARROW_UP_COMMAND,
  KEY_ENTER_COMMAND,
  COMMAND_PRIORITY_HIGH,
} from "lexical"
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext"

const SUGGESTIONS = [
  "show me a list of professionals",
  "show customers",
  "queue new customer",
  "start haircut session",
]

export function AutocompletePlugin() {
  const [editor] = useLexicalComposerContext()
  const [query, setQuery] = useState("")
  const [matches, setMatches] = useState([])
  const [selectedIndex, setSelectedIndex] = useState(-1)

  useEffect(() => {
    return editor.registerUpdateListener(({ editorState }) => {
      editorState.read(() => {
        const text = $getRoot().getTextContent().trim()
        setQuery(text)
      })
    })
  }, [editor])

  useEffect(() => {
    if (!query) {
      setMatches([])
      setSelectedIndex(-1)
      return
    }
    const lower = query.toLowerCase()
    const filtered = SUGGESTIONS.filter((s) => s.startsWith(lower) && s !== lower)
    setMatches(filtered)
    setSelectedIndex(-1)
  }, [query])

  const selectSuggestion = useCallback(
    (text) => {
      editor.update(() => {
        $getRoot().clear()
        const paragraph = $createParagraphNode()
        const textNode = $createTextNode(text)
        paragraph.append(textNode)
        $getRoot().append(paragraph)
        textNode.selectEnd()
      })
      editor.focus()
    },
    [editor],
  )

  useEffect(() => {
    if (matches.length === 0) return

    const unregisterTab = editor.registerCommand(
      KEY_TAB_COMMAND,
      (event) => {
        event?.preventDefault()
        setSelectedIndex((prev) => (prev + 1) % matches.length)
        return true
      },
      COMMAND_PRIORITY_HIGH,
    )

    const unregisterDown = editor.registerCommand(
      KEY_ARROW_DOWN_COMMAND,
      (event) => {
        event?.preventDefault()
        setSelectedIndex((prev) => (prev + 1) % matches.length)
        return true
      },
      COMMAND_PRIORITY_HIGH,
    )

    const unregisterUp = editor.registerCommand(
      KEY_ARROW_UP_COMMAND,
      (event) => {
        event?.preventDefault()
        setSelectedIndex((prev) => (prev <= 0 ? matches.length - 1 : prev - 1))
        return true
      },
      COMMAND_PRIORITY_HIGH,
    )

    const unregisterEnter = editor.registerCommand(
      KEY_ENTER_COMMAND,
      (event) => {
        if (selectedIndex < 0) return false
        event?.preventDefault()
        selectSuggestion(matches[selectedIndex])
        return true
      },
      COMMAND_PRIORITY_HIGH,
    )

    return () => {
      unregisterTab()
      unregisterDown()
      unregisterUp()
      unregisterEnter()
    }
  }, [editor, matches, selectedIndex, selectSuggestion])

  if (matches.length === 0) return null

  return (
    <ul
      role="listbox"
      className="absolute bottom-full left-0 right-0 mb-1 rounded-lg border border-zinc-200 bg-white py-1 shadow-lg dark:border-zinc-700 dark:bg-zinc-800"
    >
      {matches.map((suggestion, index) => (
        <li
          key={suggestion}
          role="option"
          aria-selected={index === selectedIndex}
          className={`cursor-pointer px-4 py-2 text-sm ${
            index === selectedIndex
              ? "bg-zinc-200 text-zinc-900 dark:bg-zinc-600 dark:text-white"
              : "text-zinc-700 hover:bg-zinc-100 dark:text-zinc-200 dark:hover:bg-zinc-700"
          }`}
          onMouseDown={(e) => {
            e.preventDefault()
            selectSuggestion(suggestion)
          }}
        >
          <span className="font-medium">{suggestion.slice(0, query.length)}</span>
          {suggestion.slice(query.length)}
        </li>
      ))}
    </ul>
  )
}
