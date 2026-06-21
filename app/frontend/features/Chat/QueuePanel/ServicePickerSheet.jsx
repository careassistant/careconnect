import { useState } from "react";
import { Dialog } from "@/components/catalyst/dialog";
import { formatMoney } from "@/features/Chat/moneyUtils";

// Shown after the hold-to-start gesture completes. A queued booking has no real
// catalog service attached, so the operator picks one (or more) before the
// session can be opened.
export function ServicePickerSheet({
  services,
  customerName,
  onConfirm,
  onDismiss,
}) {
  const [selected, setSelected] = useState(() => new Set());

  const toggle = (code) =>
    setSelected((prev) => {
      const next = new Set(prev);
      if (next.has(code)) next.delete(code);
      else next.add(code);
      return next;
    });

  const codes = [...selected];
  const valid = codes.length > 0;

  return (
    <Dialog open onClose={onDismiss} size="sm">
      <div className="px-2 py-4">
        <div className="mb-6">
          <p className="font-mono text-xs tracking-[0.25em] uppercase text-[var(--cc-rail-icon)] mb-3">
            Start session
          </p>
          <h1 className="text-2xl font-semibold tracking-tight text-[var(--cc-input-text)]">
            {customerName}
          </h1>
          <p className="mt-1.5 text-sm text-[var(--cc-panel-header-text)]">
            Choose the service(s) for this session.
          </p>
        </div>

        <div className="mb-6 max-h-72 space-y-1.5 overflow-y-auto">
          {services.map((s) => {
            const active = selected.has(s.id);
            return (
              <button
                key={s.id}
                type="button"
                aria-pressed={active}
                onClick={() => toggle(s.id)}
                className={`flex w-full items-center justify-between rounded-lg border px-4 py-3 text-left transition-colors ${active ? "border-[var(--cc-accent)] bg-[var(--cc-accent)]/10" : "border-[var(--cc-panel-border)]"}`}
              >
                <span className="text-sm font-medium text-[var(--cc-input-text)]">
                  {s.name}
                </span>
                {s.price && (
                  <span className="font-mono text-xs text-[var(--cc-panel-header-text)]">
                    {formatMoney(s.price)}
                  </span>
                )}
              </button>
            );
          })}
          {services.length === 0 && (
            <p className="text-sm text-[var(--cc-panel-header-text)]">
              No services available.
            </p>
          )}
        </div>

        <div className="flex gap-3">
          <button
            onClick={onDismiss}
            className="flex-1 rounded-lg border border-[var(--cc-panel-border)] py-3.5 font-mono text-sm font-medium uppercase tracking-widest text-[var(--cc-panel-header-text)] transition-all duration-150 hover:text-[var(--cc-input-text)] active:scale-[0.98]"
          >
            Cancel
          </button>
          <button
            disabled={!valid}
            onClick={() => onConfirm(codes)}
            className="flex-1 rounded-lg bg-[var(--cc-accent)] py-3.5 font-mono text-sm font-medium uppercase tracking-widest text-[var(--cc-accent-text)] transition-all duration-150 hover:bg-[var(--cc-accent-hover)] active:scale-[0.98] disabled:cursor-not-allowed disabled:opacity-30"
          >
            Start
          </button>
        </div>
      </div>
    </Dialog>
  );
}
