export function SectionHeader({ label, count }) {
  return (
    <div
      className="px-4 py-1.5 flex items-center gap-2 border-b"
      style={{ borderColor: "var(--cc-panel-divider)" }}
    >
      <span
        className="text-[10px] font-semibold uppercase tracking-wider"
        style={{ color: "var(--cc-panel-header-text)" }}
      >
        {label}
      </span>
      <span
        className="text-[10px] font-bold"
        style={{ color: "var(--cc-panel-header-text)" }}
      >
        {count}
      </span>
    </div>
  );
}
