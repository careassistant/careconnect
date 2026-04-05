import { useState, useEffect, useRef } from "react"
import { useParams, useNavigate } from "react-router-dom"
import { useCareApp } from "./CareAppContext"
import { formatMoney } from "./moneyUtils"

function LineItem({ item }) {
  const isCredit = item.direction === "credit"
  return (
    <div className="flex items-baseline justify-between gap-2 py-0.5">
      <span className={`text-xs truncate ${isCredit ? "text-green-600 dark:text-green-400" : "text-zinc-500 dark:text-zinc-400"}`}>
        {item.description}
        {item.unit_qty > 1 && <span className="ml-1 text-zinc-400">× {item.unit_qty}</span>}
        {item.percentage_display && <span className="ml-1 text-zinc-400">({item.percentage_display})</span>}
      </span>
      <span className={`text-xs flex-shrink-0 font-medium tabular-nums ${isCredit ? "text-green-600 dark:text-green-400" : "text-zinc-600 dark:text-zinc-300"}`}>
        {isCredit ? "−" : ""}{formatMoney(item.amount)}
      </span>
    </div>
  )
}

function ProductPicker({ items, active, onAdd, onClose }) {
  const inputRef = useRef(null)
  const [query, setQuery] = useState("")

  useEffect(() => {
    if (active) {
      const t = setTimeout(() => inputRef.current?.focus(), 150)
      return () => clearTimeout(t)
    } else {
      setQuery("")
    }
  }, [active])

  const filtered = items.filter(p => p.name.toLowerCase().includes(query.toLowerCase()))

  return (
    <div className={`absolute inset-0 flex flex-col bg-white dark:bg-zinc-800 transition-transform duration-300 ease-in-out ${active ? "translate-y-0" : "translate-y-full"}`}>
      <div className="px-4 py-2.5 border-b border-zinc-100 dark:border-zinc-700/60 flex items-center gap-2 flex-shrink-0">
        <input
          ref={inputRef}
          type="text"
          value={query}
          onChange={e => setQuery(e.target.value)}
          placeholder="Search products & services..."
          className="flex-1 text-sm bg-transparent outline-none text-zinc-700 dark:text-zinc-300 placeholder-zinc-400"
        />
        <button
          type="button"
          onClick={onClose}
          className="text-zinc-400 hover:text-zinc-600 dark:hover:text-zinc-200 transition text-base leading-none flex-shrink-0"
          aria-label="Close picker"
        >
          ×
        </button>
      </div>
      <div className="flex-1 overflow-y-auto">
        {filtered.length === 0 ? (
          <p className="px-4 py-4 text-xs text-zinc-400 italic text-center">No results</p>
        ) : filtered.map(item => (
          <button
            key={item.id}
            type="button"
            onClick={() => onAdd(item)}
            className="w-full flex items-center justify-between gap-2 px-4 py-2.5 text-left hover:bg-zinc-50 dark:hover:bg-zinc-700/40 transition border-b border-zinc-50 dark:border-zinc-700/30 last:border-0"
          >
            <span className="text-sm text-zinc-700 dark:text-zinc-300 truncate">{item.name}</span>
            <span className="text-sm font-medium tabular-nums text-teal-600 dark:text-teal-400 flex-shrink-0">
              {formatMoney(item.price)}
            </span>
          </button>
        ))}
      </div>
    </div>
  )
}

function OrderRow({ order, onRequestPicker }) {
  return (
    <div className="px-4 py-3 border-b border-zinc-100 dark:border-zinc-700/60 last:border-0">
      <div className="flex items-center justify-between gap-2 mb-1.5">
        <span className="text-sm font-medium text-zinc-800 dark:text-zinc-100 truncate">
          {order.customer?.["Name"] ?? "—"}
        </span>
        <span className="text-xs text-zinc-400 dark:text-zinc-500 flex-shrink-0">
          {order.receipt_number}
        </span>
      </div>
      {order.line_items?.length > 0
        ? order.line_items.map(item => <LineItem key={item.id} item={item} />)
        : <span className="text-xs text-zinc-400 italic">No line items</span>
      }
      <button
        type="button"
        onClick={() => onRequestPicker(order.id)}
        className="mt-2 flex items-center gap-1 text-xs text-teal-500 hover:text-teal-600 dark:hover:text-teal-400 transition"
      >
        <span className="text-sm leading-none">+</span>
        Add product
      </button>
    </div>
  )
}

export function OrderCheckoutPanel() {
  const { orderIds } = useParams()
  const navigate = useNavigate()
  const { orders, products, services } = useCareApp()
  const [recipient, setRecipient] = useState("")
  const [touched, setTouched] = useState(false)
  const [activeOrderId, setActiveOrderId] = useState(null)

  const ids = new Set(orderIds ? orderIds.split(',').map(String) : [])
  const checkoutOrders = orders.filter(o => ids.has(o.id)).toArray()
  const grandTotalCents = checkoutOrders.reduce((sum, o) => sum + o.total.cents, 0)
  const currencyIso = checkoutOrders[0]?.total?.currency_iso ?? "PHP"

  const catalogItems = [
    ...products.toArray(),
    ...services.toArray(),
  ]

  const isMultiOrder = checkoutOrders.length > 1
  const autoRecipient = checkoutOrders[0]?.customer?.["Name"] ?? null
  const payDisabled = isMultiOrder && recipient.trim() === ""

  function handlePay() {
    if (payDisabled) {
      setTouched(true)
      return
    }
    // TODO: payment implementation
  }

  function handleAdd(_item) {
    // TODO: POST /orders/:id/line_items
    setActiveOrderId(null)
  }

  const recipientInvalid = isMultiOrder && touched && recipient.trim() === ""

  return (
    <div className="flex flex-col h-full">
      <div className="flex flex-col flex-1 min-h-0 rounded-2xl bg-white/95 dark:bg-zinc-800/95 backdrop-blur-xl border border-white/20 dark:border-zinc-600/30 shadow-xl overflow-hidden">

        {/* Header */}
        <div className="px-4 py-2.5 border-b border-zinc-200/60 dark:border-zinc-700/60 flex items-center justify-between flex-shrink-0">
          <div className="flex items-center gap-1.5">
            <span className="text-xs font-semibold uppercase tracking-wider text-zinc-500 dark:text-zinc-400">
              Checkout
            </span>
            <span className="inline-flex items-center justify-center size-4 rounded-full bg-teal-500 text-white text-[10px] font-bold leading-none">
              {checkoutOrders.length}
            </span>
          </div>
          <button
            type="button"
            onClick={() => navigate('/')}
            className="text-zinc-400 hover:text-zinc-600 dark:hover:text-zinc-200 transition text-base leading-none"
            aria-label="Close checkout"
          >
            ×
          </button>
        </div>

        {/* Order list + slide-up picker */}
        <div className="flex-1 relative overflow-hidden">
          <div className="absolute inset-0 overflow-y-auto">
            {checkoutOrders.map(order => (
              <OrderRow key={order.id} order={order} onRequestPicker={setActiveOrderId} />
            ))}
          </div>
          <ProductPicker
            items={catalogItems}
            active={activeOrderId !== null}
            onAdd={handleAdd}
            onClose={() => setActiveOrderId(null)}
          />
        </div>

        {/* Bill to */}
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
              <span className="text-xs text-zinc-400">(auto)</span>
            </span>
          )}
        </div>

        {/* Grand total */}
        <div className="px-4 py-3 border-t border-zinc-200/60 dark:border-zinc-700/60 flex items-center justify-between flex-shrink-0">
          <p className="text-xs text-zinc-400 dark:text-zinc-500">Grand total</p>
          <p className="text-sm font-bold text-zinc-800 dark:text-zinc-100 tabular-nums">
            {formatMoney({ cents: grandTotalCents, currency_iso: currencyIso })}
          </p>
        </div>

      </div>

      {/* Pay button — outside the card */}
      <div className="flex justify-end pt-3">
        <button
          type="button"
          onClick={handlePay}
          disabled={payDisabled}
          className="px-5 py-1.5 rounded-xl text-sm font-semibold bg-teal-500 text-white hover:bg-teal-600 disabled:opacity-40 disabled:cursor-not-allowed transition"
        >
          Pay
        </button>
      </div>
    </div>
  )
}
