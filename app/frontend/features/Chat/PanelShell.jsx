export function PanelShell({ title, count, footer, children }) {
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
        {count != null && (
          <span
            className="text-xs font-bold"
            style={{ color: "var(--cc-accent)" }}
          >
            {count}
          </span>
        )}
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
