# Void Order Tool — Design Spec

**Date:** 2026-04-16
**Scope:** Add a `VoidOrder` tool to `Commerce::ChatAgent` that cancels an order via the chat interface.

## Context

The Commerce::ChatAgent currently has three tools: `AddLineItem`, `VoidLineItem`, and `FinalizeCheckout`. All operate on orders in `checking_out` status. There is no way for the chat agent to cancel an order. The Order model already supports cancellation from any non-terminal status via `transition_status_to`, requiring a `cancellation_reason` and optionally a `cancelled_by`.

## Tool: `Commerce::ChatAgent::Tools::VoidOrder`

**File:** `app/domains/commerce/ai_agents/commerce/chat_agent/tools/void_order.rb`

### Parameters

| Name | Type | Required | Description |
|------|------|----------|-------------|
| `order_receipt_number` | string | yes | Receipt number of the order (e.g. ORD-2026-0001) |
| `cancellation_reason` | string | yes | Reason for cancelling the order |

### Guards

1. Order must exist — rescue `ActiveRecord::RecordNotFound`, return failure halt.
2. Order must not be in a terminal status (`completed`, `cancelled`, `refunded`) — return failure halt with current status.

### Logic

```ruby
order = Order.find_by!(receipt_number: order_receipt_number)

# Guard: terminal statuses cannot be cancelled
if order.status.in?(Order::TERMINAL_STATUSES)
  return halt(failure: "Order #{order_receipt_number} is #{order.status} and cannot be cancelled")
end

order.update!(
  status: :cancelled,
  cancellation_reason: cancellation_reason,
  cancelled_by: chat.account
)

broadcast_orders(order.id)
halt(success: "Order #{order_receipt_number} has been cancelled")
```

### Return format

Follows the same JSON halt pattern as all other Commerce::ChatAgent tools:
- Success: `{ status: :unfullfilled, message: "Success: ...", data: { type: "order", toon: order.to_string_toon_chat } }`
- Failure: `{ status: :unfullfilled, message: "Failure: ..." }`
- Error: `{ status: :unfullfilled, message: "Error: ..." }`

### Error handling

- `ActiveRecord::RecordNotFound` — halt with failure message
- Any other exception — halt with error message

## Prompt Updates: `Commerce::ChatAgent`

**File:** `app/domains/commerce/ai_agents/commerce/chat_agent.rb`

### CAPABILITIES

Add: `"cancel/void an order that has not yet been completed"`

### Responsibilities

Add bullet: "Cancelling/voiding an order (any non-terminal status)"

### New procedure section: "Voiding an order"

- Required: order receipt number and cancellation reason
- Works on any order that is not completed, cancelled, or refunded
- Do NOT ask for confirmation — cancel immediately once receipt number and reason are provided
- Call `void_order` exactly once, then stop
- Tool result is the final response — relay verbatim

## Test Coverage

**File:** `spec/ai_agents/commerce/chat_agent/tools/void_order_spec.rb`

### Test cases

1. **Cancels a checking_out order** — changes status from `checking_out` to `cancelled`, returns success with `.content`
2. **Cancels a draft order** — cancellation works from any non-terminal status
3. **Cancels a pending order** — confirms it works across non-terminal statuses
4. **Persists the cancellation_reason** — the provided reason is saved on the order
5. **Sets cancelled_by to the chat account** — auto-assigned from chat context
6. **Sets cancelled_at timestamp** — stamped by StampStatusAt concern
7. **Rejects cancellation of a completed order** — returns failure, order unchanged
8. **Rejects cancellation of an already cancelled order** — returns failure
9. **Rejects cancellation of a refunded order** — returns failure
10. **Returns failure for a non-existent order** — RecordNotFound handled gracefully
11. **Does not raise on any failure path** — all errors caught and returned as halt

### Test structure

Follows the existing pattern from `add_line_item_spec.rb` and `void_line_item_spec.rb`:
- `let!(:account)`, `let!(:ai_model)`, `let!(:chat)`, `let(:tool)`
- Assert return values via `result.content` (Halt object)
- Assert DB state via `change` matchers and `reload`
