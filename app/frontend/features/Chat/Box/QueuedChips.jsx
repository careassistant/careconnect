export function QueuedChips({ lines, onRemove }) {
  if (!lines.length) return null;

  return (
    <div className="mb-1.5 flex flex-col gap-1">
      {lines.map((line, index) => (
        <div
          key={index}
          className="flex items-center gap-2 rounded-lg bg-black/5 px-2.5 py-1.5 text-sm dark:bg-white/5"
          style={{ color: "var(--cc-input-text)" }}
        >
          <span className="flex size-4 shrink-0 items-center justify-center rounded-full bg-black/10 text-[9px] text-zinc-500 dark:bg-white/10 dark:text-zinc-400">
            {index + 1}
          </span>
          <span className="min-w-0 flex-1 truncate">{line}</span>
          <button
            type="button"
            aria-label={`Remove queued line ${index + 1}`}
            onClick={() => onRemove(index)}
            className="shrink-0 text-zinc-400 transition hover:text-[var(--cc-danger)]"
          >
            ✕
          </button>
        </div>
      ))}
    </div>
  );
}
