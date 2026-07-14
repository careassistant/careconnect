# Customer CRUD Interface Design

**Date:** 2026-07-14
**Scope:** `Customer::Record` CRUD UI at `/customers`, replacing the `CustomersPage.tsx` stub

---

## Overview

A CRUD interface for customers, mirroring the existing Provider/Staff pattern (`features/Provider/`) but adapted to two customer-specific facts:

- `Customer::Record` distinguishes **identified** (has email or phone) from **anonymous** (walk-ins with neither) via the model's existing `identified`/`anonymous` scopes. Only identified customers are directly editable through a form; anonymous rows open the same form pre-filled, and gain an identity the moment staff add an email or phone and save — there's no separate "convert" action.
- Anonymous customers accumulate fast (every walk-in with no contact info creates one) and are only useful to browse recently, so the "Anonymous" filter is **always** capped to the last 7 days, enforced server-side, not just as a UI default.

Customer detail additionally surfaces: a chart of past-session frequency, the customer's upcoming/future bookings, and their full paginated invoice history.

---

## Routes

### React Router (client-side)

`/customers/*` is already wired to `CustomersPage` in `App.tsx:71`. `CustomersPage` becomes a routing boundary with nested routes, rather than adding more top-level entries to `App.tsx`:

| Path (relative to `/customers`) | Component | Description |
|---|---|---|
| `/` | `CustomerList` | Index — tab filter (Identified / Anonymous / All) + search |
| `/new` | `CustomerFormPage` | Create new customer |
| `/:id` | `CustomerDetailPage` | Info, session chart, upcoming bookings, invoices |
| `/:id/edit` | `CustomerFormPage` | Edit existing (identified) or add identity (anonymous) |

### Rails API

```ruby
namespace :api do
  resources :customers, only: [:index, :show, :create, :update] do
    member do
      get :session_summary, to: "customers/session_summary#show"
      get :bookings,         to: "customers/bookings#index"
      get :invoices,         to: "customers/invoices#index"
    end
  end
end
```

No `destroy` — deletion is out of scope (customers have dependent bookings/invoices; removing one risks orphaning financial/audit records).

---

## Frontend Structure

```
app/frontend/
  pages/
    CustomersPage.tsx          (routing boundary, nested <Routes>)
    CustomerFormPage.tsx
    CustomerDetailPage.tsx
  features/
    Customer/
      CustomerList.tsx
      CustomerForm.tsx
      useCustomer.ts            (list/show/create/update — React Query)
      Sessions/
        useCustomerSessionSummary.ts
        CustomerSessionChart.tsx
      Bookings/
        useCustomerBookings.ts
        CustomerBookingsList.tsx
      Invoices/
        useCustomerInvoices.ts   (useInfiniteQuery)
        CustomerInvoiceList.tsx
```

---

## Customer Index (`/customers`)

```
┌─ Sidebar ──┬─────────────────────────────────────────────────┐
│            │  Customers                     [+ New Customer] │
│ Assistant  │  ─────────────────────────────────────────────  │
│ Staff      │  [ Identified ] [ Anonymous ] [ All ]            │
│ Customers ◀│  Search: [_____________________________]        │
│ Catalogs   │                                                  │
│            │  Code    Name           Contact         Actions │
│            │  ─────────────────────────────────────────────  │
│            │  C-ABC   Jane Cruz      jane@x.com      [Edit]  │
│            │  C-XYZ   Mark Reyes     +63 900 000 0   [Edit]  │
└────────────┴─────────────────────────────────────────────────┘
```

- Default tab: **Identified**.
- Search filters by name (`Customer::Record.search`), scoped within whichever tab is active.
- **Identified** rows → `[Edit]` → `/customers/:id/edit`.
- **Anonymous** rows are clickable (no `[Edit]` label, whole row navigates) → same `/customers/:id/edit` form, pre-filled with just a name; saving with an email or phone identifies them.
- **All** = identified ∪ anonymous(last 7 days).

---

## Customer Form (`/customers/new`, `/customers/:id/edit`)

```
┌─ Sidebar ──┬─────────────────────────────────────────────────┐
│            │  ← Back to Customers                            │
│            │  New Customer   (or: Edit Jane Cruz)             │
│            │  ─────────────────────────────────────────────  │
│            │  Name       [________________________________]  │
│            │  Birth Date [___________]                        │
│            │                                                  │
│            │  Contact (email or phone required)               │
│            │  Email   [________________________________]     │
│            │  Phone   [________________________________]     │
│            │  Address [________________________________]     │
│            │                                                  │
│            │                    [Cancel]  [Save Customer]     │
└────────────┴─────────────────────────────────────────────────┘
```

- Single `name` field, parsed server-side into `first_name`/`last_name`/etc. via `PersonalDetails` (same as Provider/Staff).
- Client-side validates "email or phone present" for fast feedback; server enforces the same rule authoritatively (see below) since this is a rule of *this UI*, not of `Customer::Record` itself — the AI assistant's `create_customer` tool must still be able to create contact-less walk-ins.

---

## Customer Detail (`/customers/:id`)

```
┌─ Sidebar ──┬─────────────────────────────────────────────────┐
│            │  ← Back to Customers                            │
│            │  Jane Cruz (C-ABC)                    [Edit]    │
│            │  jane@x.com · +63 900 000 0000                  │
│            │  ─────────────────────────────────────────────  │
│            │  Session Frequency (last 12 weeks)              │
│            │  ▁▂▃▅▃▂▁▂▄▅▃▂  (weekly bar chart)               │
│            │                                                  │
│            │  Upcoming Bookings                               │
│            │   • Jul 20, 2:00 PM — Dr. Santos                 │
│            │   • Aug 02, 10:00 AM — Dr. Santos                │
│            │                                                  │
│            │  Invoices                                        │
│            │   INV-0004   Jul 10   ₱1,200.00   paid           │
│            │   INV-0003   Jun 28   ₱  800.00   paid           │
│            │                                    [Load more]   │
└────────────┴─────────────────────────────────────────────────┘
```

- `[Edit]` only shown when `customer.identified? == true`.
- Session chart: recharts bar chart, one bar per week, count of `status_occured` events over the last 12 weeks. No period toggle (weekly/monthly) for now — YAGNI; can add if the fixed window proves insufficient.
- Upcoming Bookings: `upcoming`/`tentative` events with future `starts_at`, ascending, capped at the next 10 — not paginated (small, informational).
- Invoices: full history, cursor-paginated via `useInfiniteQuery` + "Load more", mirroring `Api::InvoicesController`'s existing `before`/`per_page` cursor convention.

---

## API Behavior

### `GET /api/customers?q=&scope=`

`scope` ∈ `identified` (default) | `anonymous` | `all`.

```ruby
def index
  scope = case params[:scope]
          when "anonymous" then Customer::Record.anonymous.where(created_at: 7.days.ago..)
          when "all"       then Customer::Record.identified.or(Customer::Record.anonymous.where(created_at: 7.days.ago..))
          else                   Customer::Record.identified
          end
  scope = scope.search(params[:q]) if params[:q].present?
  render json: scope.order(:name).map { |c| customer_summary(c) }
end
```

The 7-day cap on `scope=anonymous` is applied unconditionally — a client cannot request older anonymous records by manipulating query params.

### `GET /api/customers/:id`

Lookup via `Customer::Record.find_by_hashid(params[:id])` (Customer includes the `HashID` concern — same as `Commerce::Invoice` — **not** `find_by!(code:)`, which is Provider::Profile's separate `CodeHashids`/`Hashid::Rails` setup). Renders `identified?`, contact fields, `birth_date`, `age`.

### `POST /api/customers` / `PATCH /api/customers/:id`

`API::CustomersController` wrapping `Customer::Record`, following `API::ProvidersController`'s contact upsert pattern (`upsert_contact`/`upsert_address` via `HasManyContacts`). Permitted params: `name`, `birth_date`, plus `email`/`phone`/`address`.

Controller-level validation (not a model validation): reject with 422 unless `email.present? || phone.present?`.

### `GET /api/customers/:id/session_summary`

`API::Customers::SessionSummaryController#show`. Buckets the customer's `booked_events.status_occured` into the last 12 ISO weeks:

```ruby
def show
  buckets = @customer.booked_events.status_occured
    .where(starts_at: 12.weeks.ago..)
    .group("date_trunc('week', starts_at)")
    .count
  render json: {weeks: normalize_weeks(buckets)}
end
```

### `GET /api/customers/:id/bookings`

`API::Customers::BookingsController#index`:

```ruby
Calendar::Event.where(customer: @customer, status: [:upcoming, :tentative])
  .where(starts_at: Time.current..)
  .ascending_event
  .limit(10)
```

### `GET /api/customers/:id/invoices`

`API::Customers::InvoicesController#index`, same cursor shape as `API::InvoicesController#index`:

```ruby
scope = Commerce::Invoice.where(recipient: @customer, direction: :inbound).order(created_at: :desc)
scope = scope.where(created_at: ...cursor) if params[:before].present?
render json: scope.limit(per_page).map { |i| i.to_string_hash_chat.merge("created_at" => i.created_at.iso8601) }
```

---

## Backend Controllers

| Controller | Model | Notes |
|---|---|---|
| `API::CustomersController` | `Customer::Record` | index/show/create/update only, tenant-scoped |
| `API::Customers::SessionSummaryController` | `Calendar::Event` | Read-only, weekly bucket counts |
| `API::Customers::BookingsController` | `Calendar::Event` | Read-only, future bookings |
| `API::Customers::InvoicesController` | `Commerce::Invoice` | Read-only, cursor-paginated |

---

## Testing

- **RSpec:** `API::CustomersController` request specs (scope filters incl. 7-day enforcement on `anonymous`, hashid-based `show` 404, create/update contact-required validation) plus one request spec each for `SessionSummaryController`, `BookingsController`, `InvoicesController` (cursor pagination, `recipient`/`direction` scoping).
- **Jest + RTL:** `CustomerList` (tab filter + search behavior, anonymous-row-click-to-edit), `CustomerForm` (email-or-phone validation), and the three feature hooks (`useCustomer`, `useCustomerSessionSummary`, `useCustomerBookings`, `useCustomerInvoices`).
