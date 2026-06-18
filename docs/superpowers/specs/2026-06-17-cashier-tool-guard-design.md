# Cashier Tool Guard — Design Spec

**Date:** 2026-06-17
**Status:** Approved

## Problem

Four write tools (`start_queued_session`, `finish_session`, `cancel_queued_customer`, `add_item_to_order`) interact with Commerce objects (sessions, orders). They must not execute unless a cashier session is open (`Current.cashier` present). Currently there is no guard — these tools run regardless of cashier state. The agents also have no awareness of which tools require a cashier.

## Solution

1. Add a `cashier_required?` opt-in flag to `Assistant::Tools::Base`, enforced in a `call` override.
2. The 4 affected tools declare `cashier_required? = true`.
3. `ToolRegistry` surfaces the flag in its tool catalog so DispatchAgent sees it in its prompt.
4. Update `DispatchAgent` and `ActorAgent` prompts to handle the cashier requirement.

## Changes

### 1. `Assistant::Tools::Base`

Two additions:

```ruby
def self.cashier_required? = false

def call(args)
  return {error: :no_cashier} if self.class.cashier_required? && Current.cashier.nil?
  super
end
```

- `cashier_required?` defaults to `false` — all existing tools unaffected unless they opt in.
- The `call` override runs before `super` (which validates args then calls `execute`), so the guard fires before any business logic.
- `Current.cashier` lazily resolves to `Commerce::Cashier.current_for(Current.account)` when `Current.account` is set — no explicit assignment needed in the job.

### 2. The 4 tools

Each adds one line alongside existing class-level declarations:

```ruby
def self.cashier_required? = true
```

Affected files:
- `app/domains/assistant/services/tools/start_queued_session.rb`
- `app/domains/assistant/services/tools/finish_session.rb`
- `app/domains/assistant/services/tools/cancel_queued_customer.rb`
- `app/domains/assistant/services/tools/add_item_to_order.rb`

### 3. `ToolRegistry#tools`

Add a `cashier` column to each row:

```ruby
def tools
  rows = TOOL_CLASSES.map do |sym, klass|
    type = if klass.read?
             "read"
           elsif klass.trusted?
             "auto"
           else
             "write"
           end
    cashier = klass.cashier_required? ? "yes" : "no"
    [sym.to_s, type, cashier, klass.description.to_s]
  end
  rows.sort_by! { |_name, type, _cashier, _desc| %w[read auto write].index(type) }
end
```

### 4. `ToolRegistry#tool_catalogs`

Render the cashier column:

```ruby
def tool_catalogs
  tools.map do |name, type, cashier, desc|
    "  #{name.ljust(30)} — #{type.ljust(5)} — cashier:#{cashier.ljust(3)} — #{desc}"
  end.join("\n")
end
```

Output example:
```
  finish_session                 — write — cashier:yes — Mark an in-progress session as completed...
  queue_customer                 — auto  — cashier:no  — Add a customer to the queue...
```

### 5. `DispatchAgent` prompt

Add a section (after the tool catalog) explaining the cashier requirement:

> **Cashier requirement**
>
> Tools marked `cashier:yes` require an active cashier session to be open. If staff context
> makes clear that no cashier is checked in (e.g. they mention it, or a prior tool returned
> `no_cashier`), set status "pending" and tell them:
> "No cashier session is currently open — please check in at the register first, then retry."
> Do not attempt to call cashier-required tools in this state.

### 6. `ActorAgent` prompt

Add `no_cashier` to the error handling section, after the existing generic error rule:

> `no_cashier` — no cashier session is currently open. Tell staff:
> "No cashier session is open — please check in at the register and then retry."
> Stop immediately. Do not retry or call any further tools.

## Error Response

When the guard fires, the tool returns:

```ruby
{error: :no_cashier}
```

Same shape as other tool errors (`{error: :not_found}`, etc.).

## Tests

- **`spec/domains/assistant/services/tools/base_spec.rb`** — verify `call` returns `{error: :no_cashier}` for a `cashier_required?` tool when `Current.cashier` is nil; verify it passes through when cashier is present; verify non-cashier-required tools are unaffected.
- **Each of the 4 tool specs** — one example asserting the guard triggers when `Current.cashier` is nil.

## What is NOT changing

- Read tools — unaffected (`cashier_required?` defaults to `false`).
- Other write tools (`create_customer`, `update_customer`, `queue_customer`, `transfer_customer`, `mark_provider_late`, `mark_provider_unavailable`) — unaffected.
