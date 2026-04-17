import { useParams, useNavigate } from "react-router-dom"
import Barcode from "react-barcode"
import { formatMoney } from "@/features/Chat/moneyUtils"

// Invoice item kinds that render as deductions (credit, shown after a dashed rule)
const DEDUCTION_KINDS = new Set(["deduction"])

const STATUS_STYLES = {
  paid:           { label: "Paid",        icon: "✓", bg: "bg-teal-50  dark:bg-teal-900/20",  text: "text-teal-600  dark:text-teal-400",  border: "border-teal-200  dark:border-teal-700/40" },
  issued:         { label: "Issued",      icon: "·", bg: "bg-blue-50  dark:bg-blue-900/20",  text: "text-blue-600  dark:text-blue-400",  border: "border-blue-200  dark:border-blue-700/40" },
  partially_paid: { label: "Partial",     icon: "~", bg: "bg-amber-50 dark:bg-amber-900/20", text: "text-amber-600 dark:text-amber-400", border: "border-amber-200 dark:border-amber-700/40" },
  void:           { label: "Void",        icon: "×", bg: "bg-zinc-100 dark:bg-zinc-800/60",  text: "text-zinc-500  dark:text-zinc-400",  border: "border-zinc-200  dark:border-zinc-700/40" },
  disputed:       { label: "Disputed",    icon: "!", bg: "bg-red-50   dark:bg-red-900/20",   text: "text-red-600   dark:text-red-400",   border: "border-red-200   dark:border-red-700/40"  },
  written_off:    { label: "Written off", icon: "−", bg: "bg-zinc-100 dark:bg-zinc-800/60",  text: "text-zinc-500  dark:text-zinc-400",  border: "border-zinc-200  dark:border-zinc-700/40" },
  draft:          { label: "Draft",       icon: "·", bg: "bg-zinc-100 dark:bg-zinc-800/60",  text: "text-zinc-500  dark:text-zinc-400",  border: "border-zinc-200  dark:border-zinc-700/40" },
}

function groupItems(items = []) {
  const core       = []
  const charges    = []
  const deductions = []

  for (const item of items) {
    if (DEDUCTION_KINDS.has(item.kind)) deductions.push(item)
    else if (item.kind === "commission") continue // not shown on customer receipt
    else core.push(item)
  }

  return { core, deductions }
}

function Divider({ dashed = false }) {
  return dashed
    ? <div className="border-t border-dashed border-zinc-200 dark:border-zinc-700/50 my-2" />
    : <div className="border-t border-zinc-200 dark:border-zinc-700/50 my-2" />
}

function ItemRow({ item }) {
  const isCredit = item.direction === "credit"
  return (
    <div className="flex items-baseline justify-between gap-2 py-0.5">
      <span className={`text-xs truncate ${isCredit ? "text-zinc-400 dark:text-zinc-500" : "text-zinc-600 dark:text-zinc-300"}`}>
        {item.description}
        {item.quantity > 1 && <span className="ml-1 text-zinc-400">× {item.quantity}</span>}
      </span>
      <span className={`text-xs font-medium tabular-nums flex-shrink-0 ${isCredit ? "text-green-600 dark:text-green-400" : "text-zinc-700 dark:text-zinc-200"}`}>
        {isCredit ? "−" : ""}{formatMoney(item.amount)}
      </span>
    </div>
  )
}

export function InvoicePage() {
  const { invoiceId } = useParams()
  const navigate = useNavigate()

  // TODO: fetch from GET /invoices/:id using invoiceId
  const invoice = null
  const isLoading = true

  if (isLoading || !invoice) {
    return (
      <div className="flex flex-col h-full">
        <div className="flex flex-col flex-1 min-h-0 rounded-2xl bg-white/95 dark:bg-zinc-800/95 backdrop-blur-xl border border-white/20 dark:border-zinc-600/30 overflow-hidden">
          <div className="px-4 py-2.5 border-b border-zinc-200/60 dark:border-zinc-700/60 flex items-center justify-between flex-shrink-0">
            <span className="text-xs font-semibold uppercase tracking-wider text-zinc-500 dark:text-zinc-400">Invoice</span>
            <button
              type="button"
              onClick={() => navigate("/")}
              className="text-zinc-400 hover:text-zinc-600 dark:hover:text-zinc-200 transition text-base leading-none"
              aria-label="Close invoice"
            >
              ×
            </button>
          </div>
          <div className="flex-1 flex items-center justify-center">
            <p className="text-xs text-zinc-400 dark:text-zinc-500">Loading invoice…</p>
          </div>
        </div>
      </div>
    )
  }

  const status = STATUS_STYLES[invoice.status] ?? STATUS_STYLES.issued
  const { core, deductions } = groupItems(invoice.invoice_items)
  const hasDeductions = deductions.length > 0
  const payment = invoice.payments?.[0]

  const formattedDate = invoice.issued_at
    ? new Intl.DateTimeFormat("en-PH", { dateStyle: "long", timeStyle: "short" }).format(new Date(invoice.issued_at))
    : null

  return (
    <div className="flex flex-col h-full">
      <div className="flex flex-col flex-1 min-h-0 rounded-2xl bg-white/95 dark:bg-zinc-800/95 backdrop-blur-xl border border-white/20 dark:border-zinc-600/30 overflow-hidden">

        {/* Header */}
        <div className="px-4 py-2.5 border-b border-zinc-200/60 dark:border-zinc-700/60 flex items-center justify-between flex-shrink-0">
          <span className="text-xs font-semibold uppercase tracking-wider text-zinc-500 dark:text-zinc-400">
            Invoice
          </span>
          <button
            type="button"
            onClick={() => navigate("/")}
            className="text-zinc-400 hover:text-zinc-600 dark:hover:text-zinc-200 transition text-base leading-none"
            aria-label="Close invoice"
          >
            ×
          </button>
        </div>

        {/* Body */}
        <div className="flex-1 overflow-y-auto px-4 py-4 space-y-0">

          {/* Status pill */}
          <div className="flex justify-center mb-3">
            <span className={`inline-flex items-center gap-1.5 rounded-full px-3 py-1 text-xs font-semibold border ${status.bg} ${status.text} ${status.border}`}>
              <span>{status.icon}</span>
              {status.label}
            </span>
          </div>

          {/* Invoice number + date */}
          <p className="text-sm font-bold tabular-nums text-zinc-800 dark:text-zinc-100 font-mono">
            {invoice.receipt_number}
          </p>
          {formattedDate && (
            <p className="text-xs text-zinc-400 dark:text-zinc-500 mt-0.5">{formattedDate}</p>
          )}

          <Divider />

          {/* Recipient + cashier */}
          <div className="space-y-0.5">
            <p className="text-xs font-medium text-zinc-700 dark:text-zinc-200">
              {invoice.recipient?.name ?? "—"}
            </p>
            {invoice.cashier && (
              <p className="text-xs text-zinc-400 dark:text-zinc-500">
                Cashier: {invoice.cashier.name}
              </p>
            )}
          </div>

          <Divider />

          {/* Core line items */}
          <div className="space-y-0">
            {core.map((item, i) => <ItemRow key={item.id ?? i} item={item} />)}
          </div>

          {/* Deductions (discounts, vouchers) */}
          {hasDeductions && (
            <>
              <Divider dashed />
              <div className="space-y-0">
                {deductions.map((item, i) => <ItemRow key={item.id ?? i} item={item} />)}
              </div>
            </>
          )}

          <Divider />

          {/* Subtotal / Total */}
          <div className="space-y-0.5">
            {invoice.subtotal_cents !== invoice.total_cents && (
              <div className="flex justify-between">
                <span className="text-xs text-zinc-400 dark:text-zinc-500">Subtotal</span>
                <span className="text-xs tabular-nums text-zinc-500 dark:text-zinc-400">
                  {formatMoney({ cents: invoice.subtotal_cents, currency_iso: invoice.currency_iso ?? "PHP" })}
                </span>
              </div>
            )}
            <div className="flex justify-between">
              <span className="text-xs font-semibold text-zinc-700 dark:text-zinc-200">Total</span>
              <span className="text-sm font-bold tabular-nums text-zinc-800 dark:text-zinc-100">
                {formatMoney({ cents: invoice.total_cents, currency_iso: invoice.currency_iso ?? "PHP" })}
              </span>
            </div>
          </div>

          {/* Payment summary */}
          {payment && (
            <>
              <Divider />
              <div className="space-y-0.5">
                <div className="flex justify-between">
                  <span className="text-xs text-zinc-400 dark:text-zinc-500">Cash tendered</span>
                  <span className="text-xs tabular-nums text-zinc-500 dark:text-zinc-400">
                    {formatMoney({ cents: payment.tendered_cents, currency_iso: invoice.currency_iso ?? "PHP" })}
                  </span>
                </div>
                <div className="flex justify-between">
                  <span className="text-xs text-zinc-400 dark:text-zinc-500">Change</span>
                  <span className="text-xs tabular-nums text-zinc-500 dark:text-zinc-400">
                    {formatMoney({ cents: payment.change_cents, currency_iso: invoice.currency_iso ?? "PHP" })}
                  </span>
                </div>
              </div>
            </>
          )}

          {/* Barcode */}
          <Divider />
          <div className="flex justify-center py-2">
            <div className="bg-white rounded-lg px-3 py-2">
              <Barcode
                value={invoice.receipt_number}
                format="CODE128"
                width={1.5}
                height={48}
                displayValue={true}
                fontSize={9}
                background="white"
                lineColor="#18181b"
                margin={0}
                textMargin={4}
              />
            </div>
          </div>

        </div>
      </div>

      {/* Actions — outside the card */}
      <div className="flex items-center justify-between pt-3">
        <button
          type="button"
          onClick={() => window.print()}
          className="px-4 py-1.5 rounded-xl text-sm font-semibold border border-zinc-200 dark:border-zinc-600 text-zinc-600 dark:text-zinc-300 hover:bg-zinc-100 dark:hover:bg-zinc-700/40 transition"
        >
          Print
        </button>
        <button
          type="button"
          onClick={() => navigate("/")}
          className="px-5 py-1.5 rounded-xl text-sm font-semibold bg-teal-500 text-white hover:bg-teal-600 transition"
        >
          Done
        </button>
      </div>
    </div>
  )
}
