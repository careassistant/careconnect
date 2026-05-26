# Invoice Revenue Summary Endpoint

**Date:** 2026-05-26
**Branch:** chat-ui-polishing (to be implemented on a feature branch)

## Goal

Add `GET /api/invoices/summary` — a human-facing dashboard endpoint that returns today's inbound paid revenue alongside two statistical comparisons: a trailing 7-day average and a same-weekday 4-week average.

---

## Route

```ruby
resources :invoices, only: [:index, :create, :show] do
  collection { get :summary }
end
```

No new authentication or authorization changes. Inherits tenant scoping from `Api::BaseController`.

---

## Architecture

A thin controller action delegates all query and calculation work to `Commerce::InvoiceSummary`, a plain Ruby object (not an ActiveRecord model). The controller calls it and renders the result directly.

```
GET /api/invoices/summary
  → Api::InvoicesController#summary
    → Commerce::InvoiceSummary.new(date: Date.today).call
      → { today_revenue:, trailing_7day_avg:, trailing_7day_delta_pct:,
          same_weekday_4week_avg:, same_weekday_4week_delta_pct: }
    → render json: result
```

---

## Commerce::InvoiceSummary

**Location:** `app/domains/commerce/models/invoice_summary.rb`

**Interface:**

```ruby
Commerce::InvoiceSummary.new(date: Date.today).call
```

**Returns a plain hash:**

```json
{
  "today_revenue":               { "cents": 150000, "currency_iso": "PHP" },
  "trailing_7day_avg":           { "cents": 120000, "currency_iso": "PHP" },
  "trailing_7day_delta_pct":     25.0,
  "same_weekday_4week_avg":      { "cents": 110000, "currency_iso": "PHP" },
  "same_weekday_4week_delta_pct": 36.4
}
```

Money fields use `Money#to_hash` — consistent with `ToStringAttributes#resolve_value` across the app. Delta percentages are floats rounded to 1 decimal place. Both delta fields return `null` when the comparison window has zero revenue (avoids division-by-zero).

**Queries (3 DB calls):**

1. **Today's revenue** — `Commerce::Invoice.inbound.paid.where(created_at: date.all_day).sum(:total_cents)`
2. **Trailing 7-day avg** — sum over `(date - 7.days)..(date - 1.day)`, divided by 7.0
3. **Same-weekday 4-week avg** — sum revenue for `date - 1.week`, `date - 2.weeks`, `date - 3.weeks`, `date - 4.weeks` as four individual queries, averaged over 4.0

**Delta formula:**

```
delta_pct = (today_cents - avg_cents) / avg_cents.to_f * 100
```

Rounded to 1 decimal. Returns `nil` when `avg_cents == 0`.

---

## Controller Action

```ruby
def summary
  render json: Commerce::InvoiceSummary.new(date: Date.today).call
end
```

No error handling needed — the query object returns a well-formed hash in all cases (zeros, nils for empty windows).

---

## Error Handling & Edge Cases

| Scenario | Behaviour |
|---|---|
| No revenue today | `today_revenue: { cents: 0, currency_iso: "PHP" }` |
| Comparison window is empty (new tenant, no history) | delta returns `null` |
| Today revenue > 0, avg = 0 | delta returns `null` (not Infinity) |
| Today revenue = 0, avg > 0 | delta = `-100.0` |

---

## Testing

### Unit: `spec/domains/commerce/models/invoice_summary_spec.rb`

- Returns correct `today_revenue` when paid inbound invoices exist today
- Excludes outbound invoices from today's revenue
- Excludes unpaid (non-`:paid` status) invoices
- Computes `trailing_7day_delta_pct` correctly with known fixtures
- Computes `same_weekday_4week_delta_pct` correctly with known fixtures
- Returns `null` deltas when comparison window is empty
- Returns `-100.0` delta when today is zero and avg > 0

### Request: `spec/requests/api/invoices_summary_spec.rb`

- `GET /api/invoices/summary` returns 200 with correct money shape
- Response keys and `currency_iso` present

---

## Files Changed

| File | Change |
|---|---|
| `config/routes/api.rb` | Add `collection { get :summary }` inside `resources :invoices` |
| `app/controllers/api/invoices_controller.rb` | Add `summary` action |
| `app/domains/commerce/models/invoice_summary.rb` | New plain Ruby object |
| `spec/domains/commerce/models/invoice_summary_spec.rb` | Unit tests |
| `spec/requests/api/invoices_summary_spec.rb` | Request spec |
