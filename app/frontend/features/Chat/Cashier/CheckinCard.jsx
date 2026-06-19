import { useState } from "react";

export function CheckinCard({ currency, onCheckin }) {
  const [amount, setAmount] = useState("");
  const valid =
    amount !== "" && !Number.isNaN(Number(amount)) && Number(amount) >= 0;

  return (
    <div className="flex items-center justify-center xmin-h-screen h-full">
      <div className="cc-panel w-full max-w-sm px-8 py-10 rounded-2xl border-0">

        <div className="mb-8">
          <p className="font-mono text-xs tracking-[0.25em] uppercase text-[var(--cc-rail-icon)] mb-3">
            Opening register
          </p>
          <h1 className="text-2xl font-semibold tracking-tight text-[var(--cc-input-text)]">
            Start your day
          </h1>
          <p className="mt-1.5 text-sm text-[var(--cc-panel-header-text)]">
            Count your opening cash float before you begin.
          </p>
        </div>

        <div className="mb-6">
          <label className="block font-mono text-xs tracking-widest uppercase text-[var(--cc-panel-header-text)] mb-3">
            Opening &mdash; {currency}
          </label>
          <div className="relative">
            <span className="absolute left-4 top-1/2 -translate-y-1/2 font-mono text-xl text-[var(--cc-input-placeholder)] pointer-events-none select-none">
              {currency}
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

        <button
          disabled={!valid}
          onClick={() => onCheckin(Math.round(Number(amount) * 100))}
          className="w-full py-3.5 rounded-lg font-mono text-sm tracking-widest uppercase font-medium transition-all duration-150 cursor-pointer disabled:opacity-30 disabled:cursor-not-allowed bg-[var(--cc-accent)] text-[var(--cc-accent-text)] hover:bg-[var(--cc-accent-hover)] active:scale-[0.98]"
        >
          Open register
        </button>

      </div>
    </div>
  );
}
