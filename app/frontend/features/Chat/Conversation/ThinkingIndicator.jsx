export function ThinkingIndicator() {
  return (
    <div className="flex items-center gap-1 w-fit rounded-2xl rounded-bl-sm bg-white px-4 py-3 shadow-sm ring-1 ring-zinc-200 dark:bg-zinc-800 dark:ring-zinc-700">
      <span className="size-2 rounded-full bg-zinc-400 animate-bounce [animation-delay:-0.3s]" />
      <span className="size-2 rounded-full bg-zinc-400 animate-bounce [animation-delay:-0.15s]" />
      <span className="size-2 rounded-full bg-zinc-400 animate-bounce" />
    </div>
  );
}
