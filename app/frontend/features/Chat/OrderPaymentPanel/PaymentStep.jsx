import { useState, useEffect, useRef } from "react"
import { formatMoney } from "../moneyUtils"

const PAYMENT_METHODS = [
  { id: "cash",  label: "Cash",  available: true },
  { id: "gcash", label: "GCash", available: false },
  { id: "card",  label: "Card",  available: false },
]

function quickAmounts(totalCents) {
  const amounts = new Set([totalCents])

  const snap = (mult) => Math.ceil(totalCents / mult) * mult
  const s500  = snap(50000)
  const s1000 = snap(100000)
  const s2000 = snap(200000)

  if (s500  > totalCents) amounts.add(s500)
  if (s1000 > totalCents) amounts.add(s1000)
  if (s2000 > totalCents && s2000 !== s1000) amounts.add(s2000)

  return [...amounts].sort((a, b) => a - b).slice(0, 4)
}

export function PaymentStep({ totalCents, currencyIso, isMultiOrder = false, autoRecipient = null, isSubmitting = false, error = null, onBack, onConfirm }) {
  const [method, setMethod] = useState("cash")
  const [tendered, setTendered] = useState("")
  const [recipient, setRecipient] = useState("")
  const [touched, setTouched] = useState(false)
  const inputRef = useRef(null)

  useEffect(() => {
    inputRef.current?.focus()
  }, [])

  const tenderedCents    = Math.round(parseFloat(tendered.replace(/,/g, "") || "0") * 100)
  const changeCents      = tenderedCents - totalCents
  const hasInput         = tendered.trim() !== "" && tenderedCents > 0
  const isInsufficient   = hasInput && tenderedCents < totalCents
  const paymentReady     = hasInput && tenderedCents >= totalCents && (!isMultiOrder || recipient.trim() !== "")
  const recipientInvalid = isMultiOrder && touched && recipient.trim() === ""

  const quick = quickAmounts(totalCents)

  function handleTenderedChange(e) {
    setTendered(e.target.value.replace(/[^\d.]/g, ""))
  }

  function applyQuickAmount(cents) {
    setTendered((cents / 100).toFixed(2))
  }

  function handleConfirm() {
    if (isMultiOrder && recipient.trim() === "") {
      setTouched(true)
      return
    }
    onConfirm({
      method,
      tenderedCents,
      changeCents,
      recipient: isMultiOrder ? recipient : (autoRecipient ?? null),
    })
  }

  return (
    <div className="flex flex-col h-full">
      <div className="flex flex-col flex-1 min-h-0 rounded-2xl bg-white/95 dark:bg-zinc-800/95 backdrop-blur-xl border border-white/20 dark:border-zinc-600/30 overflow-hidden">

        {/* Header */}
        <div className="px-4 py-2.5 border-b border-zinc-200/60 dark:border-zinc-700/60 flex items-center justify-between flex-shrink-0">
          <button
            type="button"
            onClick={onBack}
            className="flex items-center gap-1 text-xs text-zinc-400 hover:text-zinc-600 dark:hover:text-zinc-200 transition"
          >
            ← Checkout
          </button>
          <div className="w-20" />
          <span className="text-xs font-semibold uppercase tracking-wider text-zinc-500 dark:text-zinc-400">
            Payment
          </span>
        </div>

        <div className="flex-1 overflow-y-auto px-4 py-4 space-y-4">

          {/* Amount due */}
          <div className="rounded-xl bg-zinc-50 dark:bg-zinc-700/40 px-4 py-3 border border-zinc-100 dark:border-zinc-600/30">
            <p className="text-[10px] font-semibold uppercase tracking-widest text-zinc-400 dark:text-zinc-500 mb-1">
              Amount due
            </p>
            <p className="text-2xl font-bold tabular-nums font-mono text-zinc-800 dark:text-zinc-50 text-right">
              {formatMoney({ cents: totalCents, currency_iso: currencyIso })}
            </p>
          </div>

          {/* Payment method */}
          <div>
            <p className="text-[10px] font-semibold uppercase tracking-widest text-zinc-400 dark:text-zinc-500 mb-2">
              Pay with
            </p>
            <div className="flex gap-2">
              {PAYMENT_METHODS.map(m => (
                <button
                  key={m.id}
                  type="button"
                  disabled={!m.available}
                  onClick={() => m.available && setMethod(m.id)}
                  className={`relative flex-1 rounded-xl px-3 py-2 text-xs font-semibold transition border ${
                    method === m.id && m.available
                      ? "bg-teal-500 text-white border-teal-500"
                      : m.available
                      ? "bg-zinc-100 dark:bg-zinc-700/60 text-zinc-600 dark:text-zinc-300 border-transparent hover:border-teal-300"
                      : "bg-zinc-50 dark:bg-zinc-800/40 text-zinc-300 dark:text-zinc-600 border-transparent cursor-not-allowed"
                  }`}
                >
                  {m.label}
                  {!m.available && (
                    <span className="block text-[9px] font-normal opacity-60 mt-0.5">soon</span>
                  )}
                </button>
              ))}
            </div>
          </div>

          {/* Cash tendered */}
          <div>
            <p className="text-[10px] font-semibold uppercase tracking-widest text-zinc-400 dark:text-zinc-500 mb-2">
              Cash tendered
            </p>
            <div className={`flex items-center gap-2 rounded-xl px-3 py-2.5 border transition ${
              isInsufficient
                ? "border-red-400 dark:border-red-500 bg-red-50/50 dark:bg-red-900/10"
                : "border-zinc-200 dark:border-zinc-600 bg-zinc-50 dark:bg-zinc-700/40 focus-within:border-teal-400 dark:focus-within:border-teal-500"
            }`}>
              <span className="text-sm font-semibold text-zinc-400 dark:text-zinc-500 select-none">₱</span>
              <input
                ref={inputRef}
                type="text"
                inputMode="decimal"
                value={tendered}
                onChange={handleTenderedChange}
                placeholder="0.00"
                className="flex-1 bg-transparent text-lg font-bold tabular-nums text-zinc-800 dark:text-zinc-100 placeholder-zinc-300 dark:placeholder-zinc-600 outline-none text-right"
              />
            </div>
            {isInsufficient && (
              <p className="mt-1 text-xs text-red-400">Insufficient amount</p>
            )}
          </div>

          {/* Quick amounts */}
          <div className="flex gap-2 flex-wrap">
            {quick.map(cents => (
              <button
                key={cents}
                type="button"
                onClick={() => applyQuickAmount(cents)}
                className={`rounded-lg px-3 py-1.5 text-xs font-semibold transition border ${
                  cents === totalCents
                    ? "border-zinc-300 dark:border-zinc-500 text-zinc-500 dark:text-zinc-400 bg-transparent hover:bg-zinc-100 dark:hover:bg-zinc-700/40"
                    : "border-zinc-200 dark:border-zinc-600/40 text-zinc-600 dark:text-zinc-300 bg-zinc-50 dark:bg-zinc-700/30 hover:border-teal-400 dark:hover:border-teal-500"
                }`}
              >
                {cents === totalCents
                  ? "Exact"
                  : formatMoney({ cents, currency_iso: currencyIso })}
              </button>
            ))}
          </div>

          {/* Change / shortfall */}
          {hasInput && (
            <div className={`rounded-xl px-4 py-3 border ${
              isInsufficient
                ? "bg-red-50/50 dark:bg-red-900/10 border-red-200 dark:border-red-800/40"
                : "bg-teal-50/60 dark:bg-teal-900/20 border-teal-200/60 dark:border-teal-700/30"
            }`}>
              <div className="flex items-center justify-between">
                <p className="text-[10px] font-semibold uppercase tracking-widest text-zinc-400 dark:text-zinc-500">
                  {isInsufficient ? "Short" : "Change"}
                </p>
                <p className={`text-lg font-bold tabular-nums font-mono ${
                  isInsufficient
                    ? "text-red-500 dark:text-red-400"
                    : "text-teal-600 dark:text-teal-400"
                }`}>
                  {formatMoney({
                    cents: isInsufficient ? totalCents - tenderedCents : changeCents,
                    currency_iso: currencyIso,
                  })}
                </p>
              </div>
            </div>
          )}

        </div>

        {/* Bill to — pinned footer inside the card, mirrors checkout panel placement */}
        <div className="px-4 py-3 border-t border-zinc-200/60 dark:border-zinc-700/60 flex-shrink-0">
          <p className="text-xs text-zinc-400 dark:text-zinc-500 mb-1.5">Bill to</p>
          {isMultiOrder ? (
            <>
              <input
                type="text"
                value={recipient}
                onChange={e => setRecipient(e.target.value)}
                onBlur={() => setTouched(true)}
                placeholder="Recipient name"
                className={`w-full rounded-lg px-3 py-1.5 text-sm bg-zinc-100 dark:bg-zinc-700/60 text-zinc-800 dark:text-zinc-100 placeholder-zinc-400 outline-none transition border ${
                  recipientInvalid
                    ? "border-red-400 dark:border-red-500"
                    : "border-transparent focus:border-teal-400 dark:focus:border-teal-500"
                }`}
              />
              {recipientInvalid && (
                <p className="mt-1 text-xs text-red-400">Recipient name is required</p>
              )}
            </>
          ) : (
            <span className="inline-flex items-center gap-1.5 rounded-lg bg-zinc-100 dark:bg-zinc-700/60 px-3 py-1.5 text-sm text-zinc-600 dark:text-zinc-300">
              {autoRecipient ?? "—"}
            </span>
          )}
        </div>

      </div>

      {/* Confirm button — outside the card, mirrors Pay button placement */}
      <div className="pt-3 space-y-2">
        {error && (
          <p className="text-xs text-red-500 dark:text-red-400 text-right">{error}</p>
        )}
        <div className="flex justify-end">
          <button
            type="button"
            onClick={handleConfirm}
            disabled={!paymentReady || isSubmitting}
            className="px-5 py-1.5 rounded-xl text-sm font-semibold bg-teal-500 text-white hover:bg-teal-600 disabled:opacity-40 disabled:cursor-not-allowed transition"
          >
            {isSubmitting ? "Processing…" : "Confirm Payment"}
          </button>
        </div>
      </div>
    </div>
  )
}
