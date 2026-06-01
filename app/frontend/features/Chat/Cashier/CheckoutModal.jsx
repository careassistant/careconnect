import { useState } from "react";
import { Dialog } from "@/components/catalyst/dialog";
import { formatMoney } from "@/features/Chat/moneyUtils";

export function CheckoutModal({ cashier, onCheckout, onDismiss }) {
  const [amount, setAmount] = useState("");
  const currencyIso = cashier.opening_cash.currency_iso;
  const expectedCents =
    cashier.opening_cash.cents + cashier.invoices_total.cents;
  const valid =
    amount !== "" && !Number.isNaN(Number(amount)) && Number(amount) >= 0;
  const countedCents = valid ? Math.round(Number(amount) * 100) : null;
  const varianceCents =
    countedCents === null ? null : countedCents - expectedCents;

  const money = (cents) => formatMoney({ cents, currency_iso: currencyIso });

  return (
    <Dialog open onClose={onDismiss} size="sm">
      <div className="px-2 py-4">

        <div className="mb-8">
          <p className="font-mono text-xs tracking-[0.25em] uppercase text-[var(--cc-rail-icon)] mb-3">
            Closing register
          </p>
          <h1 className="text-2xl font-semibold tracking-tight text-[var(--cc-input-text)]">
            Close your day
          </h1>
          <p className="mt-1.5 text-sm text-[var(--cc-panel-header-text)]">
            Count your closing cash float to end the session.
          </p>
        </div>

        <div className="mb-6 space-y-1.5">
          <div className="flex justify-between font-mono text-xs text-[var(--cc-panel-header-text)]">
            <span>Opening float</span>
            <span>{formatMoney(cashier.opening_cash)}</span>
          </div>
          <div className="flex justify-between font-mono text-sm font-medium text-[var(--cc-input-text)]">
            <span>Expected drawer</span>
            <span>{money(expectedCents)}</span>
          </div>
          {varianceCents !== null && (
            <div className="flex justify-between font-mono text-xs text-[var(--cc-panel-header-text)]">
              <span>Variance</span>
              <span className={varianceCents < 0 ? "text-[var(--cc-danger)]" : ""}>
                {money(varianceCents)}
              </span>
            </div>
          )}
        </div>

        <div className="mb-6">
          <label className="block font-mono text-xs tracking-widest uppercase text-[var(--cc-panel-header-text)] mb-3">
            Counted closing cash &mdash; {currencyIso}
          </label>
          <div className="relative">
            <span className="absolute left-4 top-1/2 -translate-y-1/2 font-mono text-xl text-[var(--cc-input-placeholder)] pointer-events-none select-none">
              {currencyIso}
            </span>
            <input
              autoFocus
              type="number"
              inputMode="decimal"
              min="0"
              value={amount}
              onChange={(e) => setAmount(e.target.value)}
              placeholder="0.00"
              className="cc-input-pill w-full rounded-lg pl-14 pr-4 py-4 font-mono text-2xl text-[var(--cc-input-text)] placeholder-[var(--cc-input-placeholder)] focus:outline-none transition-colors [appearance:textfield] [&::-webkit-outer-spin-button]:appearance-none [&::-webkit-inner-spin-button]:appearance-none"
            />
          </div>
        </div>

        <div className="flex gap-3">
          <button
            onClick={onDismiss}
            className="flex-1 py-3.5 rounded-lg font-mono text-sm tracking-widest uppercase font-medium transition-all duration-150 border border-[var(--cc-panel-border)] text-[var(--cc-panel-header-text)] hover:text-[var(--cc-input-text)] active:scale-[0.98]"
          >
            Cancel
          </button>
          <button
            disabled={!valid}
            onClick={() => onCheckout(countedCents)}
            className="flex-1 py-3.5 rounded-lg font-mono text-sm tracking-widest uppercase font-medium transition-all duration-150 disabled:opacity-30 disabled:cursor-not-allowed bg-[var(--cc-accent)] text-[var(--cc-accent-text)] hover:bg-[var(--cc-accent-hover)] active:scale-[0.98]"
          >
            Check Out
          </button>
        </div>

      </div>
    </Dialog>
  );
}
