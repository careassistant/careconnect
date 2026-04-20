# AI Agent Prompt & Tool Fixes — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix 4 Commerce tool status bugs, add a Provider "available today" filter, and apply 15 prompt instruction improvements across all 5 AI agent files.

**Architecture:** Two layers — Ruby tool fixes (correctness bugs) followed by prompt instruction edits (string changes to `instructions` heredocs). Each Ruby fix is driven by a failing spec written first. Prompt changes have no automated tests; they are verified by reading the updated file.

**Tech Stack:** Rails 7, RubyLLM, RSpec, FactoryBot, PostgreSQL (tenant: `acme-test-01`)

---

## File Map

| File | Change |
|------|--------|
| `app/domains/commerce/ai_agents/commerce/chat_agent/tools/add_line_item.rb` | `status: :unfullfilled` → `:done` on success halt |
| `app/domains/commerce/ai_agents/commerce/chat_agent/tools/void_line_item.rb` | same |
| `app/domains/commerce/ai_agents/commerce/chat_agent/tools/finalize_checkout.rb` | same |
| `app/domains/commerce/ai_agents/commerce/chat_agent/tools/void_order.rb` | same |
| `app/domains/provider/ai_agents/provider/chat_agent/tools/find.rb` | filter by working hours when no criteria given |
| `app/domains/commerce/ai_agents/commerce/chat_agent.rb` | prompt: finalize triggers, void PII note |
| `app/domains/assistant/ai_agents/assistant/chat_ai.rb` | prompt: 7 changes (persona order, RULE 0, cancel guard, unfullfilled rule, walk-in parity, query_state docs, idle guard) |
| `app/domains/calendar/ai_agents/calendar/chat_agent.rb` | prompt: re-queue note, sequential fallback, provider-name ownership note |
| `app/domains/customer/ai_agents/customer/chat_agent.rb` | prompt: stale date, created-today note, walk-in bypass |
| `app/domains/provider/ai_agents/provider/chat_agent.rb` | prompt: available-today, full_name composition |
| `spec/ai_agents/commerce/chat_agent/tools/add_line_item_spec.rb` | add `status: "done"` assertion |
| `spec/ai_agents/commerce/chat_agent/tools/void_line_item_spec.rb` | same |
| `spec/ai_agents/commerce/chat_agent/tools/finalize_checkout_spec.rb` | same |
| `spec/ai_agents/commerce/chat_agent/tools/void_order_spec.rb` | same |
| `spec/ai_agents/provider/chat_agent/tools/find_spec.rb` | replace "no criteria" context |
| `spec/ai_agents/calendar/chat_agent/tools/queue_spec.rb` | add failure status assertions |

---

## Task 1: Write failing status specs for Commerce tools

**Files:**
- Modify: `spec/ai_agents/commerce/chat_agent/tools/add_line_item_spec.rb`
- Modify: `spec/ai_agents/commerce/chat_agent/tools/void_line_item_spec.rb`
- Modify: `spec/ai_agents/commerce/chat_agent/tools/finalize_checkout_spec.rb`
- Modify: `spec/ai_agents/commerce/chat_agent/tools/void_order_spec.rb`

These specs assert that success paths return `status: "done"`. They will **fail** until Task 2 fixes the tools.

- [ ] **Step 1: Add status spec to AddLineItem**

In `spec/ai_agents/commerce/chat_agent/tools/add_line_item_spec.rb`, inside the `"when the order is in checking_out status"` → `"when adding a service item by code"` context, add after the existing examples:

```ruby
it "returns status done in the halt payload" do
  result = tool.execute(
    order_receipt_number: order.receipt_number,
    order_items: {"service_codes" => [service.code]}
  )
  payload = JSON.parse(result.content)
  expect(payload["status"]).to eq("done")
end
```

- [ ] **Step 2: Add status spec to VoidLineItem**

In `spec/ai_agents/commerce/chat_agent/tools/void_line_item_spec.rb`, find the success context (where an item is removed successfully) and add:

```ruby
it "returns status done in the halt payload" do
  result = tool.execute(
    order_receipt_number: order.receipt_number,
    order_items: {"service_codes" => [service.code]}
  )
  payload = JSON.parse(result.content)
  expect(payload["status"]).to eq("done")
end
```

- [ ] **Step 3: Add status spec to FinalizeCheckout**

In `spec/ai_agents/commerce/chat_agent/tools/finalize_checkout_spec.rb`, inside `"when the order is in checking_out status"`, add:

```ruby
it "returns status done in the halt payload" do
  result = tool.execute(order_receipt_number: order.receipt_number)
  payload = JSON.parse(result.content)
  expect(payload["status"]).to eq("done")
end
```

- [ ] **Step 4: Add status spec to VoidOrder**

In `spec/ai_agents/commerce/chat_agent/tools/void_order_spec.rb`, inside `"when the order is in a non-terminal status"`, add:

```ruby
it "returns status done in the halt payload" do
  result = tool.execute(
    order_receipt_number: order.receipt_number,
    cancellation_reason: "Customer changed their mind"
  )
  payload = JSON.parse(result.content)
  expect(payload["status"]).to eq("done")
end
```

- [ ] **Step 5: Run the 4 new specs and confirm they FAIL**

```bash
with-rvm bin/rspec \
  spec/ai_agents/commerce/chat_agent/tools/add_line_item_spec.rb \
  spec/ai_agents/commerce/chat_agent/tools/void_line_item_spec.rb \
  spec/ai_agents/commerce/chat_agent/tools/finalize_checkout_spec.rb \
  spec/ai_agents/commerce/chat_agent/tools/void_order_spec.rb \
  --format documentation 2>&1 | grep -E "(status done|FAILED|expected)"
```

Expected: 4 failures, each saying `expected "unfullfilled" to eq "done"`.

---

## Task 2: Fix Commerce tool success status (make specs pass)

**Files:**
- Modify: `app/domains/commerce/ai_agents/commerce/chat_agent/tools/add_line_item.rb`
- Modify: `app/domains/commerce/ai_agents/commerce/chat_agent/tools/void_line_item.rb`
- Modify: `app/domains/commerce/ai_agents/commerce/chat_agent/tools/finalize_checkout.rb`
- Modify: `app/domains/commerce/ai_agents/commerce/chat_agent/tools/void_order.rb`

- [ ] **Step 1: Fix AddLineItem**

In `app/domains/commerce/ai_agents/commerce/chat_agent/tools/add_line_item.rb`, find the success `halt()` call (after `broadcast_orders(order.id)`) and change `status: :unfullfilled` to `status: :done`:

```ruby
halt(
  {
    status: :done,
    message: "Success: Items added to order #{order_receipt_number}",
    data: {type: "order", toon: order.to_string_hash_chat.to_toon}
  }.to_json
)
```

Leave the failure-path `halt()` calls (in `rescue` blocks and the `unless order.checking_out?` guard) as `status: :unfullfilled` — those are correct.

- [ ] **Step 2: Fix VoidLineItem**

In `app/domains/commerce/ai_agents/commerce/chat_agent/tools/void_line_item.rb`, find the success `halt()` call (after `broadcast_orders(order.id)`) and change:

```ruby
halt(
  {
    status: :done,
    message: "Success: Removed items from order #{order_receipt_number}",
    data: {type: "order", toon: order.to_string_toon_chat}
  }.to_json
)
```

- [ ] **Step 3: Fix FinalizeCheckout**

In `app/domains/commerce/ai_agents/commerce/chat_agent/tools/finalize_checkout.rb`, find the success `halt()` call (after `order.reload`) and change:

```ruby
halt(
  {
    status: :done,
    message: "Success: Order #{order_receipt_number} completed.",
    data: {type: "order", toon: "#{order.to_string_toon_chat}\n---\n#{invoice.to_string_toon_chat}"}
  }.to_json
)
```

- [ ] **Step 4: Fix VoidOrder**

In `app/domains/commerce/ai_agents/commerce/chat_agent/tools/void_order.rb`, find the success `halt()` call (after `broadcast_orders(order.id)`) and change:

```ruby
halt(
  {
    status: :done,
    message: "Success: Order #{order_receipt_number} has been cancelled",
    data: {type: "order", toon: order.to_string_toon_chat}
  }.to_json
)
```

- [ ] **Step 5: Run all 4 Commerce tool specs and confirm they PASS**

```bash
with-rvm bin/rspec \
  spec/ai_agents/commerce/chat_agent/tools/add_line_item_spec.rb \
  spec/ai_agents/commerce/chat_agent/tools/void_line_item_spec.rb \
  spec/ai_agents/commerce/chat_agent/tools/finalize_checkout_spec.rb \
  spec/ai_agents/commerce/chat_agent/tools/void_order_spec.rb \
  --format progress
```

Expected: all green, no failures.

- [ ] **Step 6: Stage Commerce tool files**

```bash
git add \
  app/domains/commerce/ai_agents/commerce/chat_agent/tools/add_line_item.rb \
  app/domains/commerce/ai_agents/commerce/chat_agent/tools/void_line_item.rb \
  app/domains/commerce/ai_agents/commerce/chat_agent/tools/finalize_checkout.rb \
  app/domains/commerce/ai_agents/commerce/chat_agent/tools/void_order.rb \
  spec/ai_agents/commerce/chat_agent/tools/add_line_item_spec.rb \
  spec/ai_agents/commerce/chat_agent/tools/void_line_item_spec.rb \
  spec/ai_agents/commerce/chat_agent/tools/finalize_checkout_spec.rb \
  spec/ai_agents/commerce/chat_agent/tools/void_order_spec.rb
```

---

## Task 3: Write failing spec for Provider Find available-today behavior

**Files:**
- Modify: `spec/ai_agents/provider/chat_agent/tools/find_spec.rb`

The current `"when no search criteria are provided"` context expects a "Please select the search criteria" message from commented-out code — it is stale. Replace it entirely with the new expected behavior.

- [ ] **Step 1: Replace the no-criteria context**

In `spec/ai_agents/provider/chat_agent/tools/find_spec.rb`, replace the entire:

```ruby
context "when no search criteria are provided" do
  it "returns an error message" do
    result = tool.execute
    expect(result).to include("Please select the search criteria")
  end
end
```

with:

```ruby
context "when no search criteria are provided" do
  context "when a provider has working hours scheduled for today" do
    let!(:profile_today) do
      create(:provider_profile).tap do |p|
        create(:calendar_working_hour, owner: p, wday: Time.zone.now.wday)
      end
    end

    let!(:profile_no_hours) { create(:provider_profile) }

    it "returns the provider scheduled today" do
      result = tool.execute
      expect(result).to include("Success")
      expect(result).to include(profile_today.code)
    end

    it "does not return providers with no working hours for today" do
      result = tool.execute
      expect(result).not_to include(profile_no_hours.code)
    end
  end

  context "when no providers have working hours for today" do
    it "returns a failure message" do
      result = tool.execute
      expect(result).to include("Failure")
    end
  end
end
```

Note: `:calendar_working_hour` is the factory for `Calendar::WorkingHour`. If it doesn't exist, check `spec/factories/` and use the correct factory name. The key attributes are `owner:` (the provider profile) and `wday:` (integer 0=Sunday…6=Saturday).

- [ ] **Step 2: Run the new specs and confirm they FAIL**

```bash
with-rvm bin/rspec spec/ai_agents/provider/chat_agent/tools/find_spec.rb \
  --example "when no search criteria" --format documentation
```

Expected: failures because the tool currently returns all providers, not today-filtered ones.

---

## Task 4: Fix Provider Find tool to filter by working hours

**Files:**
- Modify: `app/domains/provider/ai_agents/provider/chat_agent/tools/find.rb`

- [ ] **Step 1: Add the available-today filter**

In `app/domains/provider/ai_agents/provider/chat_agent/tools/find.rb`, update `execute` to apply the working-hours filter when no criteria are given. Replace:

```ruby
def execute(code: nil, name: nil, created_at: nil, birth_date: nil)
  profiles = Profile.browse
  # return "Please select the search criteria for seaching #{Provider.t(:term)} record" if [
  #   code,
  #   name,
  #   created_at,
  #   birth_date
  # ].compact.blank?

  profiles = search_profiles_by_date(created_at:, birth_date:) if [created_at, birth_date].compact.present?
```

with:

```ruby
def execute(code: nil, name: nil, created_at: nil, birth_date: nil)
  profiles = Profile.browse

  if [code, name, created_at, birth_date].compact.blank?
    profiles = profiles.joins(:working_hours)
                       .merge(Calendar::WorkingHour.available_on(datetime: Time.zone.now))
  end

  profiles = search_profiles_by_date(created_at:, birth_date:) if [created_at, birth_date].compact.present?
```

Remove the commented-out block entirely — it is no longer relevant.

- [ ] **Step 2: Run the Provider Find specs and confirm they PASS**

```bash
with-rvm bin/rspec spec/ai_agents/provider/chat_agent/tools/find_spec.rb \
  --format documentation
```

Expected: all green. The new "available today" examples pass; the existing code/name/date search examples are unaffected.

- [ ] **Step 3: Stage Provider Find tool and spec**

```bash
git add \
  app/domains/provider/ai_agents/provider/chat_agent/tools/find.rb \
  spec/ai_agents/provider/chat_agent/tools/find_spec.rb
```

---

## Task 5: Add Queue tool failure status regression specs

**Files:**
- Modify: `spec/ai_agents/calendar/chat_agent/tools/queue_spec.rb`

These specs verify that Queue failure paths halt with `status: "unfullfilled"`. They should pass immediately — this is regression protection, not a bug fix.

- [ ] **Step 1: Add status assertions to existing failure contexts**

In `spec/ai_agents/calendar/chat_agent/tools/queue_spec.rb`, inside `"when the customer does not exist"`, add:

```ruby
it "returns status unfullfilled in the halt payload" do
  result = tool.execute(customer_code: "CZZZZ")
  payload = JSON.parse(result.content)
  expect(payload["status"]).to eq("unfullfilled")
end
```

Also add a new context for invalid queue (validation failure):

```ruby
context "when the event fails validation" do
  before do
    allow_any_instance_of(Calendar::Event).to receive(:valid?).and_return(false)
    allow_any_instance_of(Calendar::Event).to receive_message_chain(:errors, :full_messages, :to_sentence)
      .and_return("is invalid")
  end

  it "returns a failure message" do
    result = tool.execute(customer_code: customer.code)
    expect(result.content).to include("Failure")
  end

  it "returns status unfullfilled in the halt payload" do
    result = tool.execute(customer_code: customer.code)
    payload = JSON.parse(result.content)
    expect(payload["status"]).to eq("unfullfilled")
  end
end
```

- [ ] **Step 2: Run the Queue specs and confirm they all pass**

```bash
with-rvm bin/rspec spec/ai_agents/calendar/chat_agent/tools/queue_spec.rb \
  --format documentation
```

Expected: all green including the new examples.

- [ ] **Step 3: Stage Queue spec**

```bash
git add spec/ai_agents/calendar/chat_agent/tools/queue_spec.rb
```

---

## Task 6: Update Commerce ChatAgent prompt

**Files:**
- Modify: `app/domains/commerce/ai_agents/commerce/chat_agent.rb`

Two prompt changes: expanded finalize trigger vocabulary and a void reason PII guardrail.

- [ ] **Step 1: Expand finalize trigger vocabulary**

In `commerce/chat_agent.rb`, find the `Finalizing checkout procedure:` section. Locate the line that defines the trigger:

```
- TRIGGER: only call finalize_checkout when the current user message explicitly and unambiguously requests it using words like "finalize", "complete checkout", or "confirm order".
```

Replace with:

```
- TRIGGER: only call finalize_checkout when the current user message explicitly and unambiguously requests it using words like "finalize", "complete checkout", "confirm order", "finish the order", "close the order", "submit the order", "process payment", or "done adding items".
```

- [ ] **Step 2: Add void reason PII guardrail**

In `commerce/chat_agent.rb`, find the `Voiding an order procedure:` section. Locate:

```
- If the user provides a receipt number but no reason, ask for the reason before calling the tool
```

Add a new line directly after it:

```
- When asking for a reason, request an operational description (e.g., "duplicate order", "customer no-show") rather than clinical or personal details
```

- [ ] **Step 3: Verify the file looks correct**

Read `app/domains/commerce/ai_agents/commerce/chat_agent.rb` and confirm both changes are present with correct indentation and no duplicated text.

- [ ] **Step 4: Stage**

```bash
git add app/domains/commerce/ai_agents/commerce/chat_agent.rb
```

---

## Task 7: Update ChatAI orchestrator prompt

**Files:**
- Modify: `app/domains/assistant/ai_agents/assistant/chat_ai.rb`

Seven changes. Apply them in the order listed — each builds on the structural position of the previous.

- [ ] **Step 1: Move persona declaration to top**

The prompt currently starts with `RULE 0 — MULTI-DOMAIN PLANNING`. Find the paragraph beginning with:

```
You are a workflow orchestrator. Your job is to coordinate sub-agent tools to fulfill user requests.
Orchestration means delegating to sub-agents — you never reason or answer directly. ALWAYS call a sub-agent tool.
```

Cut it from its current position and paste it as the very first paragraph of the `instructions <<~PROMPT` heredoc, before `RULE 0`.

- [ ] **Step 2: Fix RULE 0 domain-count threshold**

Find:

```
If the user request requires 3 or more independent sub-agent operations across different
domains, or a conditional multi-domain sequence that cannot be expressed as the existing
queue-by-name workflow (Customer → Calendar), call the `planner` tool.
```

Replace `3 or more independent sub-agent operations across different domains` with `2 or more cross-domain operations that require sequential execution`:

```
If the user request requires 2 or more cross-domain operations that require sequential
execution, or a conditional multi-domain sequence that cannot be expressed as the existing
queue-by-name workflow (Customer → Calendar), call the `planner` tool.
```

- [ ] **Step 3: Add "cancel" disambiguation before RULE 0b**

Find the line that begins `RULE 0b — PAUSED PLAN RESUMPTION:` and insert the following block immediately before it:

```
NOTE — "cancel" keyword disambiguation:
RULE 0b applies only when the message contains no order receipt number.
If the message contains "cancel order ORD-..." or any order receipt number (ORD-YYYY-NNNN),
route to the Commerce sub-agent — do NOT call retry_plan.
```

- [ ] **Step 4: Add unhandled "unfullfilled" routing rule**

Find the numbered routing rules. They currently read:
```
1. If you just called a sub-agent in this turn ...
2. Look at your last tool call result ...
3. If a multi-step workflow is in progress ...
4. If no sub-agent conversation is in progress ...
5. If you truly cannot determine ...
```

Insert a new rule between the current rule 3 and rule 4, then renumber 4→5 and 5→6:

```
4. If the last sub-agent call returned status "unfullfilled", stop and return that response
   to the user immediately. Do NOT re-route to another sub-agent or retry.
5. If no sub-agent conversation is in progress (status from previous turn was "done", "idle", or no previous tool call),
   classify the current user request and call the correct sub-agent tool.
6. If you truly cannot determine which sub-agent to use, ask the user to clarify.
   This is the ONLY case where you may respond without calling a tool.
```

- [ ] **Step 5: Add Provider-name resolution to walk-in workflow**

Find the `Walk-in start session workflow` section. Locate step 2 which begins:
```
2. When the Customer sub-agent returns "done" with a Customer code,
   immediately call the Calendar sub-agent:
   "Queue [customer_code] and immediately start a [service] session."
   If the user also provided a Provider code (e.g. #P23NQ), append it:
   "Queue [customer_code] and immediately start a [service] session with [pro_code]."
```

Add a new bullet before step 2:

```
   If the user supplied a Provider NAME instead of a Provider code (a name not starting with "P"),
   you MUST resolve it first: call the Provider sub-agent to look up the Provider code for that name.
   Once the Provider sub-agent returns "done" with the code, then proceed to step 2 with that code.
```

- [ ] **Step 6: Document query_state values**

Find the `How to call sub-agents:` section. After the existing examples, add:

```
- query_state values: use "initialise" to start a new sub-agent session (clears prior context).
  Use "reply" for all subsequent turns forwarding messages to the same sub-agent.
```

- [ ] **Step 7: Add Conversational idle loop guard**

Find the routing rule that handles "need feedback" or "waiting confirmation":

```
- When a sub-agent returns "need feedback" or "waiting confirmation", return that response to the user immediately — do NOT make another call.
```

Add a new bullet after it in the CRITICAL RULES block:

```
- If the Conversational sub-agent returns status "idle", do NOT re-route to it. Return the response to the user and wait for a new message.
```

- [ ] **Step 8: Read the file and verify all 7 changes are present**

Read `app/domains/assistant/ai_agents/assistant/chat_ai.rb` from top to bottom and confirm:
1. Persona paragraph is first
2. RULE 0 says "2 or more cross-domain"
3. Cancel disambiguation note appears before RULE 0b
4. Routing rules are numbered 1–6 (not 1–5)
5. Walk-in section mentions Provider name resolution before step 2
6. query_state values are documented in "How to call sub-agents"
7. Idle guard bullet is in CRITICAL RULES

- [ ] **Step 9: Stage**

```bash
git add app/domains/assistant/ai_agents/assistant/chat_ai.rb
```

---

## Task 8: Update Calendar ChatAgent prompt

**Files:**
- Modify: `app/domains/calendar/ai_agents/calendar/chat_agent.rb`

Three prompt changes.

- [ ] **Step 1: Add re-queue notification note**

Find the `Queuing a Customer procedure` section. Locate:

```
- Do NOT ask for confirmation — queue the Customer immediately once you have the Customer code
```

Add a new bullet after it:

```
- If the tool response indicates the Customer was re-assigned to a different Provider (rather than newly queued), mention this in your reply (e.g., "Re-assigned to [provider]")
```

- [ ] **Step 2: Add sequential fallback note for parallel tool calls**

Find the `Queue overview / status summary procedure` section. Locate:

```
- Call waiting_list and in_session_list tools (you may call both in the same turn)
```

Replace with:

```
- Call waiting_list and in_session_list tools (you may call both in the same turn; if called sequentially, treat "Failure: Empty list" from the first tool as "no records" and still call the second)
```

- [ ] **Step 3: Add Provider-name failsafe ownership note**

Find the constraint about Provider names in the `Starting a session procedure`:

```
- CONSTRAINT — Provider name without a code: If the request contains a Provider NAME but no Provider code (a code starting with "P"),
  do NOT attempt to derive, guess, or construct a code from that name.
  Return status "need feedback" and ask: "Please provide the Provider code for [name]."
  Do not call start_session until a valid Provider code is supplied.
```

Add a note on a new line after this block:

```
  Note: the orchestrator is expected to resolve Provider names to codes before calling this agent. This constraint is a failsafe for unexpected direct calls.
```

- [ ] **Step 4: Stage**

```bash
git add app/domains/calendar/ai_agents/calendar/chat_agent.rb
```

---

## Task 9: Update Customer ChatAgent prompt

**Files:**
- Modify: `app/domains/customer/ai_agents/customer/chat_agent.rb`

Three prompt changes.

- [ ] **Step 1: Replace stale date interpolation**

Find:

```ruby
- When filtering by created date, the maximum lookback is 6 months (#{6.months.ago.to_date}); reject requests beyond this range
```

Replace with:

```ruby
- When filtering by created date, the maximum lookback is 6 months before today's date; reject requests beyond this range
```

This removes the Ruby expression that evaluates once at class load and becomes stale.

- [ ] **Step 2: Add intentional default documentation**

Find in the `Searching Customer records procedure`:

```
- If the request is a customer search but no criteria is specified, list all Customer records created today
```

Replace with:

```
- If the request is a customer search but no criteria is specified, list all Customer records created today (this default is intentional)
```

- [ ] **Step 3: Robustify walk-in bypass trigger**

Find in the `Creating a new Customer record` procedure:

```
Exception: if the instruction explicitly says "do not ask for confirmation" or "this is a walk-in", skip this step and create immediately.
```

Replace with:

```
Exception: if the instruction includes any phrase indicating this is a walk-in or automated creation (e.g., "do not ask for confirmation", "this is a walk-in", "immediately"), skip this step and create immediately.
```

- [ ] **Step 4: Stage**

```bash
git add app/domains/customer/ai_agents/customer/chat_agent.rb
```

---

## Task 10: Update Provider ChatAgent prompt

**Files:**
- Modify: `app/domains/provider/ai_agents/provider/chat_agent.rb`

Two prompt changes.

- [ ] **Step 1: Update no-criteria default instruction**

Find in the `Searching Provider records procedure`:

```
- If no search criteria is provided, ask the user what they would like to search by
```

Replace with:

```
- If no search criteria is provided, list all providers available today (those scheduled to work today)
```

- [ ] **Step 2: Add full name composition guidance**

Find in `Creating a new Provider record — follow these steps in order:`, step 1:

```
1. The only required field is Provider full name.
```

After that line (or after the optional fields list), add:

```
   If the user provides a first name and last name separately, combine them into a single full name value before calling the create tool.
```

- [ ] **Step 3: Stage**

```bash
git add app/domains/provider/ai_agents/provider/chat_agent.rb
```

---

## Task 11: Final verification

- [ ] **Step 1: Run the full relevant spec suite**

```bash
with-rvm bin/rspec \
  spec/ai_agents/commerce/ \
  spec/ai_agents/calendar/chat_agent/tools/queue_spec.rb \
  spec/ai_agents/provider/chat_agent/tools/find_spec.rb \
  --format progress
```

Expected: all green.

- [ ] **Step 2: Run RuboCop on changed Ruby files**

```bash
with-rvm bundle exec rubocop \
  app/domains/commerce/ai_agents/commerce/chat_agent/tools/add_line_item.rb \
  app/domains/commerce/ai_agents/commerce/chat_agent/tools/void_line_item.rb \
  app/domains/commerce/ai_agents/commerce/chat_agent/tools/finalize_checkout.rb \
  app/domains/commerce/ai_agents/commerce/chat_agent/tools/void_order.rb \
  app/domains/provider/ai_agents/provider/chat_agent/tools/find.rb
```

Expected: no offenses. Fix any that appear before proceeding.

- [ ] **Step 3: Confirm staged files**

```bash
git status
```

Expected staged files (10 source + 5 spec + 1 provider spec):
- `app/domains/commerce/ai_agents/commerce/chat_agent/tools/add_line_item.rb`
- `app/domains/commerce/ai_agents/commerce/chat_agent/tools/void_line_item.rb`
- `app/domains/commerce/ai_agents/commerce/chat_agent/tools/finalize_checkout.rb`
- `app/domains/commerce/ai_agents/commerce/chat_agent/tools/void_order.rb`
- `app/domains/provider/ai_agents/provider/chat_agent/tools/find.rb`
- `app/domains/commerce/ai_agents/commerce/chat_agent.rb`
- `app/domains/assistant/ai_agents/assistant/chat_ai.rb`
- `app/domains/calendar/ai_agents/calendar/chat_agent.rb`
- `app/domains/customer/ai_agents/customer/chat_agent.rb`
- `app/domains/provider/ai_agents/provider/chat_agent.rb`
- `spec/ai_agents/commerce/chat_agent/tools/add_line_item_spec.rb`
- `spec/ai_agents/commerce/chat_agent/tools/void_line_item_spec.rb`
- `spec/ai_agents/commerce/chat_agent/tools/finalize_checkout_spec.rb`
- `spec/ai_agents/commerce/chat_agent/tools/void_order_spec.rb`
- `spec/ai_agents/calendar/chat_agent/tools/queue_spec.rb`
- `spec/ai_agents/provider/chat_agent/tools/find_spec.rb`
