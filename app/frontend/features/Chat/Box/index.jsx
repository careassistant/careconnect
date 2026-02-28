export function ChatBox () {
  return (
    <div className="sticky bottom-0 border-t border-zinc-200 bg-white px-4 py-3 dark:border-zinc-800 dark:bg-zinc-900">
      <div className="flex items-center gap-2 rounded-full bg-zinc-100 px-4 py-2 dark:bg-zinc-800">
        <input
          type="text"
          placeholder="Type a message..."
          className="flex-1 bg-transparent text-sm text-zinc-900 outline-none placeholder:text-zinc-400 dark:text-white"
        />
        <button className="flex size-7 items-center justify-center rounded-full bg-emerald-500 text-white transition hover:bg-emerald-600">
          <svg
            viewBox="0 0 20 20"
            fill="currentColor"
            className="size-4 rotate-90"
          >
            <path d="M10.894 2.553a1 1 0 0 0-1.788 0l-7 14a1 1 0 0 0 1.169 1.409l5-1.429A1 1 0 0 0 9 15.571V11a1 1 0 1 1 2 0v4.571a1 1 0 0 0 .725.962l5 1.428a1 1 0 0 0 1.17-1.408l-7-14Z" />
          </svg>
        </button>
      </div>
    </div>
  )
}
