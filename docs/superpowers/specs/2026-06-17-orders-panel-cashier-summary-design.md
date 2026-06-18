# Orders Panel Cashier Summary — Design Spec

**Date:** 2026-06-17
**Status:** Approved

## Problem

When a cashier has no pending orders, `OrdersPanel` renders "No orders to check out" — an unhelpful dead end. There is no summary of today's income, no way to review completed invoices, and no way to close out the register without navigating elsewhere. `CheckoutModal` (`Cashier/CheckoutModal.jsx`) already exists but is commented out in `Chat/index.jsx` with no trigger.

## Solution

When a cashier is checked in and the `checking_out` orders list is empty, replace the empty state with a `CashierSummary` component that shows today's total income, a scrollable list of the session's invoices, and a "Close your day" button that opens `CheckoutModal`.

## Component Structure

```
OrdersPanel/
  index.jsx          ← coordinator: swap component based on state
  CashierSummary.jsx ← NEW: income header + invoice table + checkout button + modal
  OrderList.jsx      ← unchanged
  CancelOrderModal.jsx ← unchanged

Chat/
  index.jsx          ← remove two commented-out blocks (CashierBar, CheckoutModal)
```

### `OrdersPanel/index.jsx` — swap logic

| Condition | Renders |
|-----------|---------|
| `account && !cashier` | `<CheckinCard>` |
| `cashier && checkingOut.size === 0` | `<CashierSummary>` |
| `cashier && checkingOut.size > 0` | `<OrderList>` |

No props change to `CheckinCard` or `OrderList`.

### `CashierSummary.jsx`

Reads from `useCareApp()`: `cashier`, `invoices`, `perform`.

Manages local state: `showCheckout` (boolean).

Sections:
1. **Income header** — `cashier.invoices_total` formatted with `formatMoney`, labeled "TODAY'S INCOME" in mono uppercase.
2. **Invoice table** — scrollable (`flex-1 overflow-y-auto`). Columns: Receipt #, Customer, Total. Each row navigates to `/invoices/:id` on click. Empty state: centered muted "No invoices yet" text.
3. **Footer button** — full-width "Close your day" accent button. Sets `showCheckout = true`.
4. **`CheckoutModal`** — mounted when `showCheckout`. Props: `cashier`, `onCheckout`, `onDismiss`. `onCheckout(closing_cash_cents)` calls `perform("checkout", { closing_cash_cents })` then sets `showCheckout = false`. `onDismiss` sets `showCheckout = false`.

## UI Layout (ASCII)

### Normal state (invoices present)

```
┌──────────────────────────────────┐
│ Register                         │
├──────────────────────────────────┤
│                                  │
│  TODAY'S INCOME                  │
│  ₱ 12,500.00                     │
│                                  │
├──────────────────────────────────┤
│  Receipt #     Customer  Total   │
│  ─────────────────────────────── │
│  OR-2026-001   Alice      ₱500   │
│  OR-2026-002   Bob        ₱750   │
│  OR-2026-003   Carol    ₱1,250   │
│  · · ·  (scrollable)             │
├──────────────────────────────────┤
│      [ Close your day ]          │
└──────────────────────────────────┘
```

### Empty invoices state

```
├──────────────────────────────────┤
│  TODAY'S INCOME                  │
│  ₱ 0.00                          │
│                                  │
│      No invoices yet             │
│                                  │
├──────────────────────────────────┤
│      [ Close your day ]          │
└──────────────────────────────────┘
```

### CheckoutModal (existing component, no changes)

```
╔══════════════════════════════════╗
║  Closing register                ║
║  Close your day                  ║
║  Count your closing cash float   ║
║                                  ║
║  Opening float        ₱ 500.00  ║
║  Expected drawer    ₱ 13,000.00  ║
║  Variance                ₱ 0.00  ║
║                                  ║
║  COUNTED CLOSING CASH — PHP      ║
║  ┌──────────────────────────┐   ║
║  │ PHP          0.00        │   ║
║  └──────────────────────────┘   ║
║                                  ║
║  [ Cancel ]    [ Check Out ]     ║
╚══════════════════════════════════╝
```

## Data Sources

| Data | Source |
|------|--------|
| Total income | `cashier.invoices_total` (money object: `{ cents, currency_iso }`) |
| Invoice rows | `invoices` from `useCareApp()` — updated via ActionCable channel broadcast |
| Currency formatting | `formatMoney` from `@/features/Chat/moneyUtils` |
| Invoice detail navigation | `useNavigate()` → `navigate(\`/invoices/${inv.id}\`)` |
| Checkout action | `perform("checkout", { closing_cash_cents })` from `useCareApp()` |

## Catalyst UI

Use Catalyst components wherever they fit rather than raw HTML elements. Relevant components available in `@/components/catalyst/`:

| Need | Catalyst component |
|------|--------------------|
| "Close your day" button | `<Button color="…">` (accent color) |
| Invoice row navigation | `<Link href={…}>` (wraps the row) |
| Divider between income header and table | `<Divider />` |
| Table structure | `<Table>`, `<TableHead>`, `<TableBody>`, `<TableRow>`, `<TableCell>`, `<TableHeader>` from `catalyst/table` |
| Modal dialog | `<Dialog>` already used by `CheckoutModal` — no change needed |

Do not reach for raw `<table>`, `<button>`, `<a>`, or `<hr>` elements when a Catalyst equivalent exists. If a Catalyst component doesn't quite fit (e.g., needs a custom style that Catalyst can't accommodate), extend the className rather than bypassing the component.

## What Is NOT Changing

- `CheckoutModal` — zero changes to the component itself
- `CashierBar` — remains commented out (not re-enabled by this feature)
- `OrderList` — zero changes
- `CheckinCard` — zero changes
- `InvoicePanel` — zero changes (existing route handles invoice detail)
- Backend — no new API endpoints or channel events needed

## Tests

- `CashierSummary` renders income total from `cashier.invoices_total`
- `CashierSummary` renders one row per invoice with receipt number, customer name, total
- `CashierSummary` renders "No invoices yet" when `invoices` is empty
- `CashierSummary` renders `CheckoutModal` when "Close your day" is clicked
- `CashierSummary` calls `perform("checkout", ...)` when modal confirmed
- `CashierSummary` closes modal on dismiss without calling `perform`
- `OrdersPanel` renders `CashierSummary` when cashier present and no checking-out orders
- `OrdersPanel` renders `OrderList` when checking-out orders exist
