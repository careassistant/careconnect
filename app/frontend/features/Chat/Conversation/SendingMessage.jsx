export function SendingMessage({ text }) {
  return (
    <>
      <div className="flex items-end justify-end gap-2">
        <div className="max-w-[70%] rounded-2xl rounded-br-sm bg-emerald-500/70 px-4 py-2.5 text-sm shadow-sm">
          <span className="animate-shimmer-text">{text}</span>
        </div>
      </div>
      <div className="mt-1 flex justify-end gap-1">
        <span className="size-1.5 rounded-full bg-zinc-400 animate-bounce [animation-delay:-0.3s]" />
        <span className="size-1.5 rounded-full bg-zinc-400 animate-bounce [animation-delay:-0.15s]" />
        <span className="size-1.5 rounded-full bg-zinc-400 animate-bounce" />
      </div>
    </>
  );
}
