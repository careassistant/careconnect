import { AIAvatar } from "./AIAvatar"

export function AIMessage({ text, time, avatar = false }) {
  return (
    <div>
      <div className="flex items-end gap-2">
        { avatar && <AIAvatar /> }
        <div className="max-w-[70%] rounded-2xl rounded-bl-sm bg-white px-4 py-2.5 text-sm text-zinc-800 shadow-sm ring-1 ring-zinc-200 dark:bg-zinc-800 dark:text-zinc-100 dark:ring-zinc-700">
          {text}
        </div>
      </div>
      <p className={`mt-1 ${avatar && 'pl-10'} text-xs text-zinc-400`}>{time}</p>
    </div>
  )
}
