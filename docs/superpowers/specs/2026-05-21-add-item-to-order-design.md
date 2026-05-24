# Design: AddItemToOrder Tool

**Date:** 2026-05-21
**Branch context:** care-connect-v3-agent

---

## Summary

A new v3 orchestrator tool that adds one or more catalog items (services and/or products) to an existing, non-terminal order in a single LLM tool call. The LLM reads codes directly from the user message (e.g. "add hair gel PRD-123 x 3 to O-abc123") — no prior `find_service` or `find_product` lookup needed.

---

## Parameters

| Param | Type | Required | Default | Description |
|---|---|---|---|---|
| `order_code` | string | yes | — | Order hashid, e.g. `O-abc123` |
| `service_codes` | array | no | `[]` | Service codes to add (e.g. `["SVC-abc"]`) |
| `product_codes` | array | no | `[]` | Product codes to add (e.g. `["PRD-123"]`) |
| `unit_qty` | integer | no | `1` | Quantity applied to every item in this call |

At least one of `service_codes` or `product_codes` must be non-empty.

---

## Execute Flow

1. **Resolve order** — `Commerce::Order.find_by_hashid(order_code)`, rescue `ActiveRecord::RecordNotFound` → `{error: "not_found"}`
2. **Guard modifiability** — `order.modifiable?` returns false for completed/cancelled/refunded → `{error: "order_not_modifiable", status: order.status}`
3. **Validate inputs** — both arrays empty → `{error: "no_items"}`
4. **Resolve services** — `Catalog::Service.where(code: service_codes)`, diff against requested codes → `{error: "service_not_found", codes: missing}`
5. **Resolve products** — `Catalog::Product.where(code: product_codes)`, diff against requested codes → `{error: "product_not_found", codes: missing}`
6. **Add items** — call `order.line_items.add_catalog_item(record, unit_qty: unit_qty)` for each resolved record
7. **Persist** — `order.save!` (triggers `compute_percentage_adjustments` + `recalculate_totals` via `OrderLineItems`)
8. **Return** — `order_code`, array of added item summaries (name, qty, amount_cents), updated `total_cents`

---

## Classification

```ruby
def self.read?  = false
def self.write? = true
```

---

## ToolRegistry Changes

**`TOOL_CLASSES`** — add:
```ruby
add_item_to_order: Tools::AddItemToOrder
```

**`CATEGORY_TOOLS`** — append `:add_item_to_order` to:
- `session_ops` — items are added during active sessions
- `multi` — catch-all for complex intents

Not added to `report` (read-only) or `customer_ops` (unrelated).

---

## File

```
app/domains/assistant/services/assistant/tools/add_item_to_order.rb
```

---

## Confirm Gate

`add_item_to_order` is a write operation with financial impact. Like `queue_customer`, `start_queued_session`, and `finish_session`, the orchestrator sets a `pending_action` on the first turn so the user must confirm before the tool executes.

---

## Tests

**End-to-end spec:** `spec/domains/assistant/orchestrator_flows_spec.rb`

Added: `"Add item to existing order end-to-end"` — two-turn flow (message → confirm, "yes" → item added). Stubs `Commerce::Order.find_by_hashid` to redirect cassette-era hashids to the current run's order. VCR cassette: `features/assistant/v3_add_item_to_order`.

---

**Unit spec:** `spec/domains/assistant/services/assistant/tools/add_item_to_order_spec.rb`

Cases to cover:
- order not found (invalid hashid)
- order not modifiable (completed/cancelled status)
- both arrays empty → `no_items` error
- service code not found in catalog
- product code not found in catalog
- adds a single service correctly (qty 1)
- adds a single product correctly (qty 1)
- respects `unit_qty` > 1
- mixed: one service + one product in a single call
- `total_cents` on the returned hash reflects updated order total

**Registry spec:** verify `:add_item_to_order` present in `session_ops` and `multi`, absent from `report` and `customer_ops`.

No VCR cassettes — pure ActiveRecord, no LLM calls.
