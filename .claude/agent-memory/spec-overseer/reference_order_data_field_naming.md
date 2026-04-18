---
name: Order/provider/booking data field naming convention
description: Snake_case field keys replaced CamelCase in order, provider, and booking data after a refactor; tests using old keys will fail silently
type: reference
---

After a refactor (visible in git diff on this branch), data field names changed from CamelCase to snake_case:

| Old key | New key |
|---------|---------|
| `"Name"` (on customer) | `"name"` |
| `"Customer full name"` | `"customer_full_name"` |
| `"Service"` | `"service"` |
| `"Position #"` | `"position"` |
| `"In Session since"` | `"in_session_since"` |
| `"Waiting since"` | `"waiting_since"` |
| `"Queue status"` | `"queue_status"` |
| `"Queue ID"` | `"queue_id"` |
| `"Pro full name"` | `"pro_full_name"` |

These affect:
- `ProvidersDropup.jsx` `in_progress_queue` field access
- `QueuedCustomersDropup.jsx` booking field access
- `CheckingOutOrdersDropup.jsx` `order.customer?.["name"]`

Known pre-existing test failures due to stale keys: `useCommandTemplates.test.js` (`makeCustomerWithBookings` uses old "Queue status"/"Queue ID" keys); `QueuedCustomersDropup.test.jsx` has a component typo `booking["waiting)since"]` that prevents badge tests from passing.
