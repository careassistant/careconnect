# Orders Panel Cashier Summary Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** When a cashier is checked in and there are no pending orders, replace `OrdersPanel`'s empty state with a `CashierSummary` showing today's income, a scrollable invoice table, and a "Close your day" button that opens `CheckoutModal`.

**Architecture:** A new `CashierSummary` component reads `cashier` and `invoices` directly from `useCareApp()`. `OrdersPanel` switches between `CheckinCard`, `CashierSummary`, and `OrderList` based on cashier+order state. `CheckoutModal` (unchanged) is mounted locally inside `CashierSummary` when triggered. Commented-out `CashierBar`/`CheckoutModal` code is removed from `Chat/index.jsx`.

**Tech Stack:** React, Immutable.js, React Router v6, Catalyst UI (`Button`, `Divider`, `Table`/`TableHead`/`TableBody`/`TableRow`/`TableHeader`/`TableCell`), Jest + React Testing Library, ActionCable mock.

---

### Task 1: Create `CashierSummary` component (TDD)

**Files:**
- Create: `app/frontend/features/Chat/OrdersPanel/__tests__/CashierSummary.test.jsx`
- Create: `app/frontend/features/Chat/OrdersPanel/CashierSummary.jsx`

**Context you need:**

`useCareApp()` exposes: `cashier` (`{ name, invoices_total: { cents, currency_iso }, opening_cash: { cents, currency_iso } }`), `invoices` (Immutable `List` of `{ id, receipt_number, total: { cents, currency_iso }, recipient: { name } | null }`), `perform(action, data)`.

`formatMoney({ cents, currency_iso })` lives in `../moneyUtils`.

`CheckoutModal` props: `cashier`, `onCheckout(closing_cash_cents)`, `onDismiss()`. It renders text "Closing register" and a `<button>Check Out</button>` (disabled until amount is entered).

The ActionCable mock (`@rails/actioncable`) exports `mockSubscription`. The `perform` function in context calls `mockSubscription?.perform(action, data)`. To assert on `perform` calls, add `mockSubscription.perform = jest.fn()` in `beforeEach`.

- [ ] **Step 1: Write the failing spec**

Create `app/frontend/features/Chat/OrdersPanel/__tests__/CashierSummary.test.jsx`:

```jsx
import { render, screen, fireEvent } from "@testing-library/react";
import { useEffect } from "react";
import { List } from "immutable";
import { MemoryRouter, Routes, Route } from "react-router-dom";
import { CareAppProvider, useCareApp } from "../../CareAppContext";
import { CashierSummary } from "../CashierSummary";
import { mockSubscription } from "@rails/actioncable";

const CASHIER = {
  name: "Terminal A",
  invoices_total: { cents: 125000, currency_iso: "PHP" },
  opening_cash: { cents: 50000, currency_iso: "PHP" },
};

const INVOICE_A = {
  id: 1,
  receipt_number: "OR-2026-001",
  total: { cents: 60000, currency_iso: "PHP" },
  recipient: { name: "Alice" },
};

const INVOICE_B = {
  id: 2,
  receipt_number: "OR-2026-002",
  total: { cents: 65000, currency_iso: "PHP" },
  recipient: { name: "Bob" },
};

function ContextSeeder({ cashier, invoices, children }) {
  const { setCashier, setInvoices } = useCareApp();
  useEffect(() => {
    if (cashier) setCashier(cashier);
    if (invoices) setInvoices(invoices);
  }, []); // eslint-disable-line react-hooks/exhaustive-deps
  return children;
}

function renderSummary({ cashier = CASHIER, invoices } = {}) {
  return render(
    <MemoryRouter initialEntries={["/register"]}>
      <CareAppProvider>
        <ContextSeeder cashier={cashier} invoices={invoices}>
          <Routes>
            <Route path="/register" element={<CashierSummary />} />
            <Route path="/invoices/:invoiceId" element={<div data-testid="invoice-panel" />} />
          </Routes>
        </ContextSeeder>
      </CareAppProvider>
    </MemoryRouter>,
  );
}

beforeEach(() => {
  mockSubscription.perform = jest.fn();
  jest.clearAllMocks();
});

describe("CashierSummary", () => {
  describe("income header", () => {
    it("renders the TODAY'S INCOME label", () => {
      renderSummary();
      expect(screen.getByText(/today's income/i)).toBeInTheDocument();
    });

    it("renders cashier.invoices_total formatted as money", () => {
      renderSummary();
      // 125000 cents = ₱1,250.00
      expect(screen.getByText(/1,250\.00/)).toBeInTheDocument();
    });
  });

  describe("invoice table", () => {
    it("renders a row per invoice with receipt number, customer name, and total", () => {
      renderSummary({ invoices: new List([INVOICE_A, INVOICE_B]) });
      expect(screen.getByText("OR-2026-001")).toBeInTheDocument();
      expect(screen.getByText("Alice")).toBeInTheDocument();
      expect(screen.getByText(/600\.00/)).toBeInTheDocument();
      expect(screen.getByText("OR-2026-002")).toBeInTheDocument();
      expect(screen.getByText("Bob")).toBeInTheDocument();
      expect(screen.getByText(/650\.00/)).toBeInTheDocument();
    });

    it("renders 'No invoices yet' when invoices list is empty", () => {
      renderSummary({ invoices: new List([]) });
      expect(screen.getByText(/no invoices yet/i)).toBeInTheDocument();
    });

    it("renders 'No invoices yet' when no invoices have been seeded", () => {
      renderSummary();
      expect(screen.getByText(/no invoices yet/i)).toBeInTheDocument();
    });

    it("renders '—' for invoices with no recipient", () => {
      renderSummary({
        invoices: new List([{ ...INVOICE_A, recipient: null }]),
      });
      expect(screen.getByText("—")).toBeInTheDocument();
    });
  });

  describe("Close your day button", () => {
    it("renders the Close your day button", () => {
      renderSummary();
      expect(
        screen.getByRole("button", { name: /close your day/i }),
      ).toBeInTheDocument();
    });

    it("opens CheckoutModal when Close your day is clicked", () => {
      renderSummary();
      fireEvent.click(screen.getByRole("button", { name: /close your day/i }));
      expect(screen.getByText(/closing register/i)).toBeInTheDocument();
    });

    it("closes CheckoutModal when Cancel is clicked without calling perform", () => {
      renderSummary();
      fireEvent.click(screen.getByRole("button", { name: /close your day/i }));
      fireEvent.click(screen.getByRole("button", { name: /cancel/i }));
      expect(screen.queryByText(/closing register/i)).not.toBeInTheDocument();
      expect(mockSubscription.perform).not.toHaveBeenCalled();
    });

    it("calls perform('checkout', { closing_cash_cents }) and closes modal on Check Out", () => {
      renderSummary();
      fireEvent.click(screen.getByRole("button", { name: /close your day/i }));
      fireEvent.change(screen.getByRole("spinbutton"), {
        target: { value: "500" },
      });
      fireEvent.click(screen.getByRole("button", { name: /check out/i }));
      expect(mockSubscription.perform).toHaveBeenCalledWith("checkout", {
        closing_cash_cents: 50000,
      });
      expect(screen.queryByText(/closing register/i)).not.toBeInTheDocument();
    });
  });
});
```

- [ ] **Step 2: Run spec to confirm it fails**

```bash
npx jest --config jest/jest.config.cjs "CashierSummary" --no-coverage
```

Expected: suite fails with "Cannot find module '../CashierSummary'".

- [ ] **Step 3: Implement `CashierSummary`**

Create `app/frontend/features/Chat/OrdersPanel/CashierSummary.jsx`:

```jsx
import { useState } from "react";
import { useCareApp } from "../CareAppContext";
import { formatMoney } from "../moneyUtils";
import { CheckoutModal } from "@/features/Chat/Cashier/CheckoutModal";
import { Button } from "@/components/catalyst/button";
import { Divider } from "@/components/catalyst/divider";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/catalyst/table";

export function CashierSummary() {
  const { cashier, invoices, perform } = useCareApp();
  const [showCheckout, setShowCheckout] = useState(false);

  const invoiceList = invoices.toArray();

  function handleCheckout(closing_cash_cents) {
    perform("checkout", { closing_cash_cents });
    setShowCheckout(false);
  }

  return (
    <div className="flex flex-col h-full">
      <div className="px-4 py-4">
        <p className="font-mono text-xs tracking-widest uppercase text-[var(--cc-panel-header-text)] mb-1">
          Today's Income
        </p>
        <p className="font-mono text-2xl font-semibold text-[var(--cc-input-text)]">
          {formatMoney(cashier.invoices_total)}
        </p>
      </div>

      <Divider />

      <div className="flex-1 overflow-y-auto">
        {invoiceList.length === 0 ? (
          <div
            className="flex items-center justify-center py-12 text-sm"
            style={{ color: "var(--cc-panel-empty-text)" }}
          >
            No invoices yet
          </div>
        ) : (
          <Table dense>
            <TableHead>
              <TableRow>
                <TableHeader>Receipt #</TableHeader>
                <TableHeader>Customer</TableHeader>
                <TableHeader className="text-right">Total</TableHeader>
              </TableRow>
            </TableHead>
            <TableBody>
              {invoiceList.map((inv) => (
                <TableRow
                  key={inv.id}
                  href={`/invoices/${inv.id}`}
                  title={inv.receipt_number}
                >
                  <TableCell className="font-mono text-xs">
                    {inv.receipt_number}
                  </TableCell>
                  <TableCell>{inv.recipient?.name ?? "—"}</TableCell>
                  <TableCell className="text-right tabular-nums">
                    {formatMoney(inv.total)}
                  </TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        )}
      </div>

      <div
        className="px-4 py-3 border-t"
        style={{ borderColor: "var(--cc-panel-divider)" }}
      >
        <Button
          className="w-full bg-[var(--cc-accent)] text-[var(--cc-accent-text)] hover:bg-[var(--cc-accent-hover)]"
          onClick={() => setShowCheckout(true)}
        >
          Close your day
        </Button>
      </div>

      {showCheckout && (
        <CheckoutModal
          cashier={cashier}
          onCheckout={handleCheckout}
          onDismiss={() => setShowCheckout(false)}
        />
      )}
    </div>
  );
}
```

- [ ] **Step 4: Run spec to confirm it passes**

```bash
npx jest --config jest/jest.config.cjs "CashierSummary" --no-coverage
```

Expected: all 11 examples pass.

- [ ] **Step 5: Stage changes**

```bash
git add \
  app/frontend/features/Chat/OrdersPanel/CashierSummary.jsx \
  app/frontend/features/Chat/OrdersPanel/__tests__/CashierSummary.test.jsx
```

---

### Task 2: Wire `CashierSummary` into `OrdersPanel`

**Files:**
- Modify: `app/frontend/features/Chat/OrdersPanel/index.jsx`
- Modify: `app/frontend/features/Chat/OrdersPanel/__tests__/index.test.jsx`

**Context you need:**

Current `OrdersPanel/index.jsx` swap logic:
```jsx
const showCheckin = account && !cashier;
// then: {showCheckin && <CheckinCard>} {!showCheckin && <OrderList>}
```

New logic adds a third branch. Swap table:

| `account` | `cashier` | `checkingOut.size` | Renders |
|-----------|-----------|---------------------|---------|
| null | null | any | `OrderList` (empty state shows "No orders to check out") |
| truthy | null | any | `CheckinCard` |
| any | set | 0 | `CashierSummary` |
| any | set | > 0 | `OrderList` |

The existing test `"shows empty state when no checking_out orders"` still passes after this change because `cashier=null` falls to `OrderList`.

- [ ] **Step 1: Add failing specs for the new swap behaviors**

In `app/frontend/features/Chat/OrdersPanel/__tests__/index.test.jsx`, make the following changes:

**a) Update `ContextSeeder` to accept `cashier`:**

```jsx
function ContextSeeder({ orders, cashier, children }) {
  const { setOrders, setCashier } = useCareApp();
  useEffect(() => {
    if (orders) setOrders(orders);
    if (cashier) setCashier(cashier);
  }, []); // eslint-disable-line react-hooks/exhaustive-deps
  return children;
}
```

**b) Update `renderPanel` signature to accept options:**

```jsx
function renderPanel(orders, { cashier } = {}) {
  return render(
    <MemoryRouter initialEntries={["/register"]}>
      <CareAppProvider>
        <ContextSeeder orders={orders} cashier={cashier}>
          <Routes>
            <Route
              path="/register"
              element={
                <>
                  <OrdersPanel />
                  <LocationProbe />
                </>
              }
            />
            <Route path="/checkout/:orderIds" element={<LocationProbe />} />
            <Route path="/invoices/:invoiceId" element={<LocationProbe />} />
          </Routes>
        </ContextSeeder>
      </CareAppProvider>
    </MemoryRouter>,
  );
}
```

**c) Add `CASHIER` fixture and two new test cases** inside the existing `describe("OrdersPanel")` block, after the existing tests:

```jsx
const CASHIER = {
  name: "Terminal A",
  invoices_total: { cents: 150000, currency_iso: "PHP" },
  opening_cash: { cents: 50000, currency_iso: "PHP" },
};

it("renders CashierSummary income header when cashier is set and no checking_out orders", () => {
  renderPanel(new List([]), { cashier: CASHIER });
  expect(screen.getByText(/today's income/i)).toBeInTheDocument();
});

it("renders OrderList (not CashierSummary) when cashier is set and checking_out orders exist", () => {
  renderPanel(new List([ORDER]), { cashier: CASHIER });
  expect(screen.queryByText(/today's income/i)).not.toBeInTheDocument();
  expect(screen.getByText("Lila")).toBeInTheDocument();
});
```

- [ ] **Step 2: Run specs to confirm the two new cases fail**

```bash
npx jest --config jest/jest.config.cjs "OrdersPanel/__tests__/index" --no-coverage
```

Expected: 4 existing tests pass, 2 new tests fail.

- [ ] **Step 3: Implement the swap logic in `OrdersPanel/index.jsx`**

Replace the entire file with:

```jsx
import { useCallback, useMemo } from "react";
import { useNavigate } from "react-router-dom";
import { PanelShell } from "../PanelShell";
import { useCareApp, filterOrdersByStatus } from "../CareAppContext";
import { OrderList } from "./OrderList";
import { CashierSummary } from "./CashierSummary";
import { CheckinCard } from "@/features/Chat/Cashier/CheckinCard";

export function OrdersPanel() {
  const navigate = useNavigate();
  const { account, cashier, currency, perform, orders } = useCareApp();

  const checkingOut = useMemo(
    () => filterOrdersByStatus(orders, "checking_out"),
    [orders],
  );

  const onCheckin = useCallback(
    (opening_cash_cents) => perform("checkin", { opening_cash_cents }),
    [perform],
  );

  const handleCheckout = useCallback(
    (ids) => {
      const idList = Array.from(ids);
      if (idList.length === 0) return;
      navigate(`/checkout/${idList.join(",")}`);
    },
    [navigate],
  );

  const showCheckin = account && !cashier;
  const showSummary = cashier && checkingOut.size === 0;

  return (
    <PanelShell
      title="Register"
      count={checkingOut.size > 0 ? checkingOut.size : undefined}
    >
      {showCheckin && (
        <CheckinCard currency={currency} onCheckin={onCheckin} />
      )}
      {!showCheckin && showSummary && (
        <CashierSummary />
      )}
      {!showCheckin && !showSummary && (
        <OrderList orders={checkingOut} onCheckout={handleCheckout} />
      )}
    </PanelShell>
  );
}
```

- [ ] **Step 4: Run all OrdersPanel specs to confirm all pass**

```bash
npx jest --config jest/jest.config.cjs "OrdersPanel" --no-coverage
```

Expected: all tests in `__tests__/index.test.jsx`, `__tests__/OrderList.test.jsx`, and `__tests__/CashierSummary.test.jsx` pass.

- [ ] **Step 5: Stage changes**

```bash
git add \
  app/frontend/features/Chat/OrdersPanel/index.jsx \
  app/frontend/features/Chat/OrdersPanel/__tests__/index.test.jsx
```

---

### Task 3: Clean up `Chat/index.jsx`

**Files:**
- Modify: `app/frontend/features/Chat/index.jsx`

**Context you need:**

The current file has two commented-out import lines, a `checkingOut` state, an `onCheckout` callback, and two commented JSX blocks. All of these are now handled inside `CashierSummary`. The `_cashier` destructuring and `cableConnected` are unused and should be removed.

There are no tests for `Chat/index.jsx` itself — verify the full Jest suite stays green after this cleanup.

- [ ] **Step 1: Replace `Chat/index.jsx` with the cleaned version**

Replace the entire file with:

```jsx
import { ChatBox } from "./Box";
import { Conversation } from "./Conversation";
import { AutocompleteProvider } from "./AutocompleteContext";
import { useCareApp } from "./CareAppContext";
import { useCallback, useEffect, useRef } from "react";
import clsx from "clsx";

export function Chat({ outlet }) {
  const conversationRef = useRef(null);
  const { perform, addBroadcastListener, setSending } = useCareApp();

  useEffect(() => {
    return addBroadcastListener((data) => {
      if ("reply" in data) conversationRef.current?.addMessage(data.reply);
    });
  }, [addBroadcastListener]);

  const onSubmit = useCallback(
    (text) => {
      setSending(text);
      requestAnimationFrame(() => {
        perform("ask", { message: text });
      });
    },
    [perform, setSending],
  );

  return (
    <div
      className={clsx(
        "prose dark:prose-invert min-w-0 print:hidden",
        outlet ? "flex-1 min-w-0" : "mx-auto w-full max-w-5xl flex-auto",
      )}
    >
      <AutocompleteProvider>
        <div className="flex flex-col justify-center min-h-[90vh]">
          <Conversation ref={conversationRef} />
          <ChatBox className="mt-[40px]" minHeight={100} onSubmit={onSubmit} />
        </div>
      </AutocompleteProvider>
    </div>
  );
}
```

- [ ] **Step 2: Run the full frontend test suite to confirm no regressions**

```bash
npx jest --config jest/jest.config.cjs --no-coverage
```

Expected: all tests pass. If any fail, investigate before continuing.

- [ ] **Step 3: Stage changes**

```bash
git add app/frontend/features/Chat/index.jsx
```
