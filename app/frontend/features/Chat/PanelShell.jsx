export function PanelShell({ title, count, onClose, footer, children }) {
  return (
    <div className="cc-panel flex h-full w-full flex-col overflow-hidden xrounded-2xl print:overflow-visible print:h-auto">
      <div
        className="flex items-center justify-between px-4 py-2.5 border-b print:hidden"
        style={{ borderColor: "var(--cc-panel-divider)" }}
      >
        <span
          className="text-xs font-semibold uppercase tracking-wider"
          style={{ color: "var(--cc-panel-header-text)" }}
        >
          {title}
        </span>
        <div className="flex items-center gap-2">
          {count != null && (
            <span
              className="text-xs font-bold"
              style={{ color: "var(--cc-accent)" }}
            >
              {count}
            </span>
          )}
          {onClose && (
            <button
              type="button"
              aria-label={`Close ${title.toLowerCase()}`}
              onClick={onClose}
              className="flex size-5 items-center justify-center rounded text-zinc-400 hover:text-zinc-600 dark:hover:text-zinc-200 transition"
            >
              <svg viewBox="0 0 20 20" fill="currentColor" className="size-3.5">
                <path d="M6.28 5.22a.75.75 0 0 0-1.06 1.06L8.94 10l-3.72 3.72a.75.75 0 1 0 1.06 1.06L10 11.06l3.72 3.72a.75.75 0 1 0 1.06-1.06L11.06 10l3.72-3.72a.75.75 0 0 0-1.06-1.06L10 8.94 6.28 5.22Z" />
              </svg>
            </button>
          )}
        </div>
      </div>

      <div className="flex-1 overflow-y-auto">{children}</div>

      {footer && (
        <div
          className="border-t"
          style={{ borderColor: "var(--cc-panel-divider)" }}
        >
          {footer}
        </div>
      )}
    </div>
  );
}
