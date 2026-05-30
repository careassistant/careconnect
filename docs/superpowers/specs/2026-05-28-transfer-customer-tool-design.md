# Design: `transfer_customer` Tool

**Date:** 2026-05-28
**Status:** Approved

---

## Summary

Add a `transfer_customer` assistant tool that moves a queued customer from their current provider to a different one (or to the generic/any-provider line) by updating the `owner` on their existing `Calendar::Event`.

---

## Motivation

Staff frequently need to reassign a waiting customer to a different provider — a provider runs late, another becomes available, or the customer requests a change. The current toolset has no way to do this without cancelling and re-queuing, which resets wait-time ordering and changes the session code.

---

## Decisions

| Question | Decision | Reason |
|----------|----------|--------|
| Trust level | `auto` (`trusted? = true`) | Reassignment is a frequent, fast floor operation; requiring confirmation adds friction |
| Implementation strategy | Direct `owner` update on existing event | Preserves `starts_at` (and thus wait-time ordering in new provider's queue) and keeps the same `session_code` |
| Cancel + re-queue alternative | Rejected | Would place customer at the back of new queue regardless of wait time; changes `session_code` |
| Generic queue support | `provider_code: "generic"` | Consistent with how `QueueCustomer` treats a nil owner (sets owner to `Organization.current`) |

---

## Tool Specification

**File:** `app/domains/assistant/services/tools/transfer_customer.rb`
**Class:** `Assistant::Tools::TransferCustomer`

### Parameters

| Param | Type | Required | Description |
|-------|------|----------|-------------|
| `customer_code` | string | yes | Customer code (e.g. `C-ABC1`) |
| `provider_code` | string | yes | New provider code (e.g. `P-XYZ`), or the literal string `"generic"` to move to the any-provider line |

### Trust flags

```ruby
def self.read?    = false
def self.write?   = true
def self.trusted? = true   # auto tool — no staff confirmation needed
```

### Success payload

```json
{
  "session_code":        "Qabc123",
  "customer_code":       "C-AAA1",
  "customer_name":       "Carl Queue",
  "from_provider_code":  "P-OLD1",
  "to_provider_code":    "P-NEW2",
  "summary":             "Carl Queue transferred to Alice (P-NEW2)"
}
```

`from_provider_code` and `to_provider_code` are `nil` when the respective side is the generic queue.

### Error payloads

| Error key | Condition |
|-----------|-----------|
| `not_found` | `customer_code` does not match any customer |
| `not_queued` | Customer has no `status_upcoming` event |
| `provider_not_found` | `provider_code` (non-`"generic"`) does not match any provider |
| `already_assigned` | Customer's current event owner is already the requested provider (or generic, if `"generic"` was passed) |

### Edge cases

- **New provider is busy (in_session):** Transfer proceeds anyway. Queue reassignment is independent of the provider's current session state.
- **Customer is in_session (not upcoming):** Returns `not_queued` — only queued (upcoming) entries can be transferred.
- **`provider_code: "generic"`:** Sets `event.owner` to `Organization.current`, matching `QueueCustomer`'s behavior for no-provider queuing.

### Implementation logic

```
1. Find customer by customer_code → error :not_found if missing
2. Find oldest upcoming event for customer → error :not_queued if missing
3. Resolve new owner:
     "generic" → Organization.current
     anything else → Provider::Profile.find_by(code: provider_code)
                     → error :provider_not_found if nil
4. Compare current owner to new owner → error :already_assigned if same
5. event.update!(owner: new_owner)
6. Broadcast sessions + old provider + new provider + customer
7. Return success payload
```

---

## ToolRegistry Changes

Add `transfer_customer` to:
- `session_ops`
- `multi`
- `customer_ops`

Add to `TOOL_CLASSES`:
```ruby
transfer_customer: Tools::TransferCustomer
```

---

## DispatchAgent Prompt Changes

### 1. Opening WRITE tools list (line ~39)

Add `transfer_customer` to the parenthetical list of write tools ActorAgent executes.

### 2. Auto tools list (line ~53)

Add `transfer_customer` to the auto tools line:
> Auto tools (status "auto", no confirmation): create_customer, queue_customer, start_queued_session, add_item_to_order, **transfer_customer**.

### 3. New section: "Transfer queue entry"

Add after the "Cancel queue requests" section:

> **## Transfer queue entry (verb "transfer", "move", "reassign", "switch provider")**
>
> When staff says "move Carl to Alice" or "transfer Carl's queue entry to Bob", use `transfer_customer`. This is an auto tool — emit `status "auto"` immediately.
>
> Steps:
> 1. Call `find_customer` to resolve the customer code.
> 2. Call `find_provider` to resolve the new provider code.
> 3. Emit `status "auto"` with a brief announcement and `tool_names: ["transfer_customer"]`.
>
> Use `provider_code: "generic"` in the prompt when staff says "move to any provider" or "remove from [provider]'s queue".

### 4. New example (EXAMPLE 11)

```json
Input: "move Carl to Alice"
Resolved: Carl → C-AAA1, Alice → P9N1Q.
Output:
{
  "status": "auto",
  "confirmation_message": "Transferring Carl (C-AAA1) to Alice (P9N1Q)...",
  "tool_names": ["transfer_customer"],
  "prompt": "Transfer customer C-AAA1 to provider P9N1Q. Call transfer_customer(customer_code=\"C-AAA1\", provider_code=\"P9N1Q\"). No confirmation needed — auto tool."
}
```

---

## ActorAgent Prompt Changes

Add a "Customer transfer" procedure:

> **### Customer transfer (transfer_customer)**
>
> Call `transfer_customer(customer_code, provider_code)`.
> - Success: narrate the transfer (from provider → to provider, with codes). Stop.
> - Failure `already_assigned`: narrate that the customer is already with that provider. Stop.
> - Failure `not_queued`: narrate that the customer is not in the queue. Stop.

---

## Testing

**Spec file:** `spec/domains/assistant/tools/transfer_customer_spec.rb`

### Cases to cover

| Case | Expected |
|------|----------|
| Transfers customer to a new provider | `event.owner` changes; success payload returned |
| Transfers customer to generic queue (`"generic"`) | `event.owner` becomes `Organization.current` |
| Returns `not_found` for unknown `customer_code` | `{error: :not_found}` |
| Returns `not_queued` when no upcoming event | `{error: :not_queued}` |
| Returns `provider_not_found` for unknown provider | `{error: :provider_not_found}` |
| Returns `already_assigned` when same provider | `{error: :already_assigned}` |
| Payload includes `from_provider_code` and `to_provider_code` | Both codes present |
| Broadcasting: old provider, new provider, customer, session all broadcast | Broadcaster collections updated |
