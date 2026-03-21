import { AIAvatar } from "./AIAvatar"
import { MessageTime } from "./MessageTime"

export function AIMessage({ message, avatar = false }) {
  return (
    <div>
      <div className="flex items-end gap-2">
        { avatar && <AIAvatar /> }
        <div className="max-w-[70%] rounded-2xl rounded-bl-sm bg-white px-4 py-2.5 text-sm text-zinc-800 shadow-sm ring-1 ring-zinc-200 dark:bg-zinc-800 dark:text-zinc-100 dark:ring-zinc-700">
          {message.text}
        </div>
      </div>
      <MessageTime time={message.time} className={avatar ? 'pl-10' : ''} />
    </div>
  )
}
