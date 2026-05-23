export function EphemeralMessage({ message }) {
  return (
    <div className="flex items-end gap-2">
      <div className="overflow-hidden rounded-2xl rounded-bl-sm xbg-white/60 px-4 py-2.5 shadow-sm ring-1 ring-dashed ring-zinc-300 xdark:bg-zinc-800/60 dark:ring-zinc-600 min-w-[30%] max-w-[50%]">
        <p className="animate-shimmer-text animate-pulse text-sm italic text-zinc-500 dark:text-zinc-400 not-prose">
          {message.text}
        </p>
      </div>
    </div>
  );
}
