import { useState } from "react";
import clsx from "clsx";
import { Dialog } from "@/components/catalyst/dialog";
import { formatMoney } from "@/features/Chat/moneyUtils";

export function StartSessionSheet({
  booking,
  services,
  providers,
  canStart = true,
  onTransfer,
  onConfirm,
  onDismiss,
}) {
  const needsProPicker = !booking.pro_code;
  const [step, setStep] = useState(needsProPicker ? "pro" : "services");
  const [selectedProCode, setSelectedProCode] = useState(null);
  const [selected, setSelected] = useState(() => new Set());

  const toggleService = (id) =>
    setSelected((prev) => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });

  const handleProSelect = (pro) => {
    setSelectedProCode(pro.code);
    onTransfer(pro.id);
    if (canStart) {
      setStep("services");
    } else {
      onDismiss();
    }
  };

  const handleConfirm = () => {
    onConfirm([...selected], selectedProCode ?? booking.pro_code);
  };

  const servicesList = services?.toArray ? services.toArray() : (services ?? []);
  const providersList = (providers?.toArray ? providers.toArray() : (providers ?? []))
    .filter((p) => p.availability === "available");

  return (
    <Dialog open onClose={onDismiss} size="sm">
      <div className="px-2 py-4">
        {step === "pro" ? (
          <ProStep
            customerName={booking.customer_full_name}
            providers={providersList}
            title={canStart ? "Start session" : "Transfer"}
            onSelect={handleProSelect}
            onDismiss={onDismiss}
          />
        ) : (
          <ServicesStep
            customerName={booking.customer_full_name}
            services={servicesList}
            selected={selected}
            onToggle={toggleService}
            onBack={needsProPicker ? () => setStep("pro") : null}
            onConfirm={handleConfirm}
            onDismiss={onDismiss}
          />
        )}
      </div>
    </Dialog>
  );
}

function ProStep({ customerName, providers, title, onSelect, onDismiss }) {
  return (
    <>
      <div className="mb-6">
        <p className="mb-3 font-mono text-xs uppercase tracking-[0.25em] text-[var(--cc-rail-icon)]">
          {title}
        </p>
        <h1 className="text-2xl font-semibold tracking-tight text-[var(--cc-input-text)]">
          {customerName}
        </h1>
        <p className="mt-1.5 text-sm text-[var(--cc-panel-header-text)]">
          {title === "Transfer" ? "Transfer to a different provider." : "Assign a provider for this session."}
        </p>
      </div>

      <div className="mb-6 max-h-72 space-y-1.5 overflow-y-auto">
        {providers.map((p) => (
          <button
            key={p.code}
            type="button"
            onClick={() => onSelect(p)}
            className="flex w-full items-center justify-between rounded-lg border border-[var(--cc-panel-border)] px-4 py-3 text-left transition-colors hover:border-[var(--cc-accent)] hover:bg-[var(--cc-accent)]/5"
          >
            <span className="text-sm font-medium text-[var(--cc-input-text)]">
              {p.name}
            </span>
          </button>
        ))}
        {providers.length === 0 && (
          <p className="text-sm text-[var(--cc-panel-header-text)]">
            No providers available.
          </p>
        )}
      </div>

      <button
        onClick={onDismiss}
        className="w-full rounded-lg border border-[var(--cc-panel-border)] py-3.5 font-mono text-sm font-medium uppercase tracking-widest text-[var(--cc-panel-header-text)] transition-all duration-150 hover:text-[var(--cc-input-text)] active:scale-[0.98]"
      >
        Cancel
      </button>
    </>
  );
}

function ServicesStep({
  customerName,
  services,
  selected,
  onToggle,
  onBack,
  onConfirm,
  onDismiss,
}) {
  return (
    <>
      <div className="mb-6">
        {onBack && (
          <button
            onClick={onBack}
            className="mb-3 font-mono text-xs text-[var(--cc-rail-icon)] hover:text-[var(--cc-input-text)]"
          >
            ← Back
          </button>
        )}
        <p className="mb-3 font-mono text-xs uppercase tracking-[0.25em] text-[var(--cc-rail-icon)]">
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
              onClick={() => onToggle(s.id)}
              className={clsx(
                "flex w-full items-center justify-between rounded-lg border px-4 py-3 text-left transition-colors",
                active
                  ? "border-[var(--cc-accent)] bg-[var(--cc-accent)]/10"
                  : "border-[var(--cc-panel-border)]",
              )}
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
          disabled={selected.size === 0}
          onClick={onConfirm}
          className="flex-1 rounded-lg bg-[var(--cc-accent)] py-3.5 font-mono text-sm font-medium uppercase tracking-widest text-[var(--cc-accent-text)] transition-all duration-150 hover:bg-[var(--cc-accent-hover)] active:scale-[0.98] disabled:cursor-not-allowed disabled:opacity-30"
        >
          Start
        </button>
      </div>
    </>
  );
}
