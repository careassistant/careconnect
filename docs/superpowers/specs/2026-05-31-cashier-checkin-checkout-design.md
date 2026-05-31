# Cashier Checkin / Checkout — Design

**Date:** 2026-05-31
**Branch:** `cashier-ui-integration`
**Status:** Approved (brainstorm) → ready for implementation plan

---

## 1. Goal

A cashier must **check in** before they can use the Chat workspace at the start of
the day, and **check out** at the end of the day. A single `Account` may never have
more than one **open** `Commerce::Cashier` at a time. While checked in, every order
and invoice created in that session is automatically attributed to the open cashier.

This integrates into the existing `Assistant::ChatChannel` / `CareAppContext`
(ActionCable `perform`/`received`) architecture — no new auth surface.

---

## 2. Decisions (from brainstorm)

| # | Decision |
|---|----------|
| Gate UX | **Blocking checkin modal** over a dimmed Chat. Non-dismissable until checked in. Open-state status chip + checkout modal once open. |
| Gate scope | **Chat route only** (`Chat/index.jsx`). Other routes (`/providers`, `/catalogs`, …) remain reachable. |
| Checkout | **Counted closing cash + variance display.** Cashier may close regardless of variance. |
| Expected drawer | **`opening_cash + invoices_total`** (orders excluded to avoid double-count). `orders_total` still snapshotted at close for reporting. |
| Transport | **ChatChannel actions + broadcast.** `perform("checkin"|"checkout", …)`; backend broadcasts a `cashier` key the context hydrates. |
| Execution | **Inline in the channel** (like the existing `current_account.chats…` write), not GoodJob — tiny writes, UI must unblock immediately. |
| Currency | **Organization-level setting**, default `"PHP"`. Drives money currency + modal labels. |
| `Current.cashier` | **Lazily derived** from the open cashier for `Current.account`; auto-attributed to orders/invoices via **`before_create` only**. Explicit `cashier:` always wins. |

---

## 3. Backend

### 3.1 `Organization` currency setting (Δ3)

- **Migration:** add `currency` (`string`, default `"PHP"`, `null: false`) to `organizations`.
- `Organization#currency` is the source of truth for new money values and UI labels.
- No currency picker UI in this scope — the column is the setting (editable later via
  org settings; out of scope here).

### 3.2 `Commerce::Cashier`

- Extend chat serialization so the modals have everything they need:
  ```ruby
  to_string :chat,
    locale: false,
    attributes: [:hashid, :name, :state, :opening_cash, :opened_at,
                 :orders_total, :invoices_total]
  ```
  (Monetized attrs serialize to `{ cents:, currency_iso: }`, consumed by `formatMoney`.)
- Add scope/finder:
  ```ruby
  scope :current_for, ->(account) { open.find_by(account:) }
  ```
- Add validation enforcing **one open cashier per account**:
  ```ruby
  validate :single_open_cashier_per_account, on: :create
  # fails when Commerce::Cashier.open.where(account:).exists?
  ```

### 3.3 Partial unique index (DB-level guard)

Migration adds a partial unique index as a backstop to the validation:
```ruby
add_index :commerce_cashiers, :account_id, unique: true,
  where: "state = 'open'", name: "index_open_cashier_per_account"
```
The index lives in each tenant schema, so it means "one open cashier per account
**per organization**", which matches the requirement.

### 3.4 Service objects (SRP)

- `Commerce::Cashier::Checkin`
  - Input: `account:`, `opening_cash_cents:`
  - Builds + saves an `open` cashier with `opening_cash` (currency = `org.currency`),
    `opened_at: Time.current`. Returns the cashier or an error if one is already open
    (validation/`RecordNotUnique`).
- `Commerce::Cashier::Checkout`
  - Input: `cashier:`, `closing_cash_cents:`
  - Snapshots `orders_total_cents` / `invoices_total_cents` into their columns,
    sets `closing_cash`, `closed_at: Time.current`, `state: :closed`.
  - Closing the **last** open cashier still triggers `GuaranteeReconciliationJob`
    via the existing `after_update` callback — unchanged.

### 3.5 `Current.cashier` (Δ4)

```ruby
class Current < ActiveSupport::CurrentAttributes
  attribute :account, :organization, :cashier

  def cashier
    attributes[:cashier] ||= account && Commerce::Cashier.current_for(account)
  end
end
```

- Lazily derived → no change needed to `CurrentAttributesForActiveJob`. Works in
  channel actions (`ApplicationCable::Channel#perform_action` sets `Current.account`)
  and in jobs (`account` restored from `job_data`).
- Checkin sets `Current.cashier = cashier` immediately (same-turn order creation picks
  it up); checkout sets `Current.cashier = nil`.

### 3.6 Auto-attribution to orders & invoices (Δ4)

Add to **both** `Commerce::Order` and `Commerce::Invoice`:
```ruby
before_create { self.cashier ||= Current.cashier }
```
- `||=` → an explicit `cashier:`/`cashier_id:` (e.g. `FinalizeOrderJob`) always wins.
- `before_create` only → existing records are never reassigned. `FinalizeOrderJob`
  remains the explicit back-fill path for orders finalized later.
- Covers every creation path: `SessionOrchestrator`, `Calendar::CreateOrderJob`,
  `InvoiceIssuance::Dispatch#create_invoice`, assistant tools.
- Caveat: paths using `update_columns`/`insert_all` bypass callbacks (none currently
  create orders/invoices that way except order-stamping, which is post-creation).

### 3.7 `Assistant::ChatChannel`

Two new actions mirroring `ask`, run inline then broadcast:
```ruby
def checkin(data)   # { opening_cash_cents: }
  cashier = Commerce::Cashier::Checkin.call(
    account: current_account, opening_cash_cents: data["opening_cash_cents"]
  )
  Current.cashier = cashier
  broadcast_to(current_account, { cashier: cashier.to_string_hash_chat })
rescue => e
  broadcast_to(current_account, { cashier_error: e.message })
end

def checkout(data)  # { closing_cash_cents: }
  cashier = Commerce::Cashier.current_for(current_account)
  Commerce::Cashier::Checkout.call(cashier:, closing_cash_cents: data["closing_cash_cents"])
  Current.cashier = nil
  broadcast_to(current_account, { cashier: nil })
end
```
(Final error-handling shape to be settled in the plan; `cashier_error` is the
contract the frontend listens for.)

### 3.8 Initial state broadcast

`BroadcastOnSubscribeJob#careapp_context` gains:
```ruby
json.currency Organization.current.currency
json.cashier  Commerce::Cashier.current_for(Current.account)&.to_string_hash_chat
```
So on connect the frontend knows the currency (for the checkin input label) and
whether to show the gate.

---

## 4. Frontend

### 4.1 `CareAppContext`

- New state: `cashier` (nullable hash), `currency` (string), `cashierError`.
- In `received`:
  ```js
  if ("currency" in data) setCurrency(data.currency);
  if ("cashier" in data) setCashier(data.cashier);          // null clears it
  if ("cashier_error" in data) setCashierError(data.cashier_error);
  ```
- Expose `cashier`, `currency`, `cashierError` via context.

### 4.2 New components — `features/Chat/Cashier/`

- **`CashierBar.jsx`** — open-state header chip + checkout trigger:
  `🟢 Open · {name} · {formatMoney(opening_cash)}  [ Check Out ]`
- **`CheckinModal.jsx`** — catalyst `Dialog` with **no close path** (no backdrop/Esc
  dismiss). PHP/`currency` float input → `perform("checkin", { opening_cash_cents })`.
  Shown whenever `cashier == null`.
- **`CheckoutModal.jsx`** — opened from `CashierBar`. Shows:
  ```
  Opening float      ₱ opening_cash
  Invoices total   + ₱ invoices_total
  Expected drawer    ₱ (opening + invoices)
  Counted closing  [ ₱ ______ ]
  Variance           counted − expected   (live)
  [ Check Out ] → perform("checkout", { closing_cash_cents })
  ```
  Reuses `formatMoney` from `features/Chat/moneyUtils`.

### 4.3 `Chat/index.jsx` integration

```
┌────────────────────────────────────────┐
│ CashierBar  🟢 Open · Maria · ₱2,000   │  ← rendered only when cashier present
│                            [ Check Out ]│
├────────────────────────────────────────┤
│  Conversation                           │
│  ChatBox                                │
└────────────────────────────────────────┘
   + <CheckinModal open={!cashier} />        ← overlay; dims + blocks when no cashier
```
- When `cashier == null`: `CheckinModal` is open over the dimmed/blocked Chat.
- When `cashier` present: `CashierBar` renders above the conversation; chat usable.

---

## 5. Data flow

```
START OF DAY
  connect → ChatChannel#subscribed → BroadcastOnSubscribeJob
         → { currency, cashier: null }      → CheckinModal shown
  user submits opening float
         → perform("checkin", {opening_cash_cents})
         → Cashier::Checkin → Current.cashier set
         → broadcast { cashier: {...} }      → modal closes, CashierBar shows

DURING DAY
  order/invoice created (any path)
         → before_create { cashier ||= Current.cashier }  → attributed

END OF DAY
  CashierBar → Check Out → CheckoutModal (expected = opening + invoices_total)
         → perform("checkout", {closing_cash_cents})
         → Cashier::Checkout (snapshot totals, close) → Current.cashier = nil
         → last open cashier? → GuaranteeReconciliationJob
         → broadcast { cashier: null }       → CheckinModal shown again
```

---

## 6. Edge cases

- **Double checkin** (race / two tabs): validation + partial unique index reject the
  second; channel broadcasts `cashier_error`.
- **System/cron-created orders** (no account in context): `Current.cashier` is `nil`,
  order created without a cashier — same as today.
- **Reconnect mid-day**: `subscribed` re-broadcasts current open cashier → no re-gate.
- **Checkout with no open cashier** (stale tab): `current_for` returns `nil`; guard and
  broadcast an error rather than raising.

---

## 7. Testing (TDD)

**RSpec**
- `organization_spec` — `currency` defaults to `"PHP"`.
- `cashier_spec` — `current_for`, `single_open_cashier_per_account` validation, partial
  unique index (`RecordNotUnique`).
- `cashier/checkin_spec`, `cashier/checkout_spec` — happy path, already-open guard,
  totals snapshot, last-cashier reconciliation trigger.
- `current_spec` — `cashier` derivation (with/without account, with/without open cashier).
- `order_spec` / `invoice_spec` — auto-attribution on create; explicit `cashier:` wins;
  no reassignment on update.
- `chat_channel_spec` — `checkin`/`checkout` actions + broadcast payloads (`cashier`,
  `cashier_error`).
- `broadcast_on_subscribe_job_spec` — `currency` + `cashier` keys.

**Jest / RTL**
- `CheckinModal` — submits `opening_cash_cents`, cannot be dismissed.
- `CheckoutModal` — expected = opening + invoices, live variance, submits `closing_cash_cents`.
- `CashierBar` — renders open state, opens checkout.
- `CareAppContext` — hydrates `cashier`/`currency`, clears on `cashier: null`.
- Chat gate integration — modal shown when `cashier` null, hidden when present.

---

## 8. Out of scope

- Organization currency **settings UI** (only the column + default).
- Multi-branch cashier selection at checkin (`branch` stays optional/unset).
- Reassigning historical orders/invoices to a cashier (only `before_create`).
- App-wide gating beyond the Chat route.
- Cash-payment-only expected-drawer math (using `invoices_total` per decision).
