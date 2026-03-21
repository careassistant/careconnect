import { useMemo, useState } from "react"
import Markdown from "react-markdown"
import remarkGfm from "remark-gfm"
import { decode } from '@toon-format/toon'
import { AIAvatar } from "./AIAvatar"
import { DataTable } from "./DataTable"
import { MessageTime } from "./MessageTime"

export function AIMessage({ message, isLast, avatar = false }) {
  const data = useMemo(() => {
    if (!message.content?.data?.toon) return null

    return decode(message.content.data.toon, {
      indent: 2,
      strict: false,
      expandPaths: 'on'
    })
  }, [message.content?.data?.toon])

  const [expanded, setExpanded] = useState(data && isLast)

  const bubbleClass = [
    'overflow-hidden rounded-2xl rounded-bl-sm bg-white px-4 py-2.5 text-sm text-zinc-800 shadow-sm ring-1 ring-zinc-200',
    'dark:bg-zinc-800 dark:text-zinc-100 dark:ring-zinc-700',
    'prose prose-sm dark:prose-invert prose-p:my-0 prose-headings:my-1 prose-ul:my-1 prose-ol:my-1',
    'transition-all duration-200',
    expanded ? 'max-w-full' : 'max-w-[70%]'
  ].join(' ')

  return (
    <div onMouseLeave={data ? () => setExpanded(data && isLast) : undefined} >
      <div className="flex items-end gap-2">
        { avatar && <AIAvatar /> }
        <div
          className={bubbleClass}
          onClick={data ? () => setExpanded(prev => !prev) : undefined}
        >
          <Markdown remarkPlugins={[remarkGfm]}>{message.text}</Markdown>
          {data && <DataTable data={data} />}
        </div>
      </div>
      <MessageTime time={message.time} className={avatar ? 'pl-10' : ''} />
    </div>
  )
}
