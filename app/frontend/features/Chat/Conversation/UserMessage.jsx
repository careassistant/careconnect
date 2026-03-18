import { UserAvatar } from "./UserAvatar"

export function UserMessage({ text, time, avatar = false }) {
  return (
    <div>
      <div className="flex items-end justify-end gap-2">
        <div className="max-w-[70%] rounded-2xl rounded-br-sm bg-emerald-500 px-4 py-2.5 text-sm text-white shadow-sm">
          {text}
        </div>
        { avatar && <UserAvatar /> }
      </div>
      <p className={ `mt-1 ${avatar && 'pr-10'} text-right text-xs text-zinc-400` }>{time}</p>
    </div>
  )
}
