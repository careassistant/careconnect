---
name: Commerce::Order factory state setup
description: How to create Commerce::Order records in non-draft states in specs — direct factory traits fail due to line_items_present_for_transition validation
type: reference
---

The `:in_progress`, `:completed`, etc. factory traits on `:commerce_order` set status directly.
This works for `build` (no DB) but **fails on `create`** if the status is not `draft` or `cancelled`,
because `line_items_present_for_transition` fires on the initial INSERT when `status_changed?` is true
(nil → value counts as a change).

Two safe patterns for specs that need a persisted non-draft order:

**Pattern A — step through the state machine (preferred for transition tests):**
```ruby
order = create(:commerce_order, :with_service_item)
order.transition_to!(:pending)
order.transition_to!(:confirmed)
order.transition_to!(:in_progress)
```

**Pattern B — bypass with update_column (acceptable for job/service tests where you're not testing the transition itself):**
```ruby
order = create(:commerce_order, :with_service_item)
order.update_column(:status, "in_progress")
```

`update_column` skips validations and callbacks, making it safe for setting up background state.
The `:with_service_item` trait is always required for non-draft/non-cancelled creation to satisfy
the line_items_present_for_transition guard.

State machine (Commerce::Order):
  draft → pending, cancelled
  pending → confirmed, cancelled
  confirmed → in_progress, cancelled
  in_progress → completed, cancelled
  completed → refunded
  cancelled → (terminal)
  refunded → (terminal)
