# Parent-chat confirmation state Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Consolidate AI-assistant confirmation / continuation state from the two child chats (`DispatchAgent`, `DeskAgent`) onto the parent chat's `ai_session`, and make `Orchestrator#resolve_category` reuse the stored category when the user's message is a confirmation of the prior turn.

**Architecture:** The parent `Assistant::Chat#ai_session` becomes the single source of truth: `{ "category" => <string>, "awaiting" => "confirmation" | "pending" | "followup" }`. `SessionStore.pending?` is redefined to read this (public predicate unchanged, so most flow specs stay green). `Orchestrator` sets `awaiting` on confirmation/pending/follow-up turns and clears it on execution/cancel. Detection of "confirmation vs new goal" is deterministic via existing `ConfirmGate` primitives, branched per lane.

**Tech Stack:** Ruby on Rails, RSpec, `ruby_llm`, `ros-apartment` (multi-tenant), VCR for LLM cassettes.

## Global Constraints

- Ruby commands MUST be prefixed with `with-rvm` (RVM is a shell function; non-interactive shells don't source it). Example: `with-rvm bundle exec rspec <path>`.
- Multi-tenant: the `acme-test-01` tenant is active in specs (set up in `spec/support/database_cleaner.rb`). Do not call `Apartment::Tenant.switch` in new code.
- Freeze constant values; prefer symbols for default values of constants holding hashes/symbols.
- `ai_session` is a `jsonb` column (`default: {}, null: false`) — keys are stored/read as **strings** (`"category"`, `"awaiting"`).
- `awaiting` values, verbatim: `"confirmation"`, `"pending"` (dispatch lane), `"followup"` (desk lane).
- Desk-lane categories, verbatim: `%i[meta lookup analytics]`.
- Do NOT commit or push without explicit user confirmation. The "Commit" steps below stage and prepare a commit message; run the actual `git commit` only after the user approves (per project CLAUDE.md).
- Do not run rubocop on AI prompt-text-only changes; this plan changes Ruby logic, so rubocop applies to the changed `.rb` files.

---

### Task 1: Move confirmation state to the parent chat `ai_session`

This is one atomic refactor: `SessionStore`, `ConfirmGate.pending_signal?`, and `Orchestrator` must change together, plus the specs that directly seed the old (child-based) mechanism. The regression safety net is the existing assistant spec suite — most of it stays green because the `SessionStore.pending?(chat)` predicate is preserved.

**Files:**
- Modify: `app/domains/assistant/services/session_store.rb`
- Modify: `app/domains/assistant/services/confirm_gate.rb:82-88`
- Modify: `app/domains/assistant/services/orchestrator.rb`
- Test (rewrite): `spec/domains/assistant/session_store_spec.rb`
- Test (modify): `spec/domains/assistant/confirm_gate_spec.rb:121-148, 170-187`
- Test (modify): `spec/domains/assistant/orchestrator_spec.rb`
- Test (modify): `spec/domains/assistant/orchestrator_flows_spec.rb:333-347, 692-705, 708-731`

**Interfaces:**
- Produces:
  - `Assistant::SessionStore.pending?(chat) -> Boolean` — true iff `chat.ai_session["awaiting"]` is present.
  - `Assistant::SessionStore.clear(chat) -> Chat` — sets `chat.ai_session = {}` (via `update!`).
  - Parent `chat.ai_session` shape: `{ "category" => String, "awaiting" => "confirmation"|"pending"|"followup" }`.
- Consumes: `ConfirmGate.affirmative?`, `ConfirmGate.negative?`, `ConfirmGate.option_pick?(message, previous_message)`, `CategoryClassifier.classify`, `ParsedDispatchResponse.from` (all unchanged).

---

- [ ] **Step 1: Rewrite `SessionStore`**

Replace the entire body of `app/domains/assistant/services/session_store.rb` with:

```ruby
# frozen_string_literal: true

module Assistant
  # Single source of truth for "is there a pending action awaiting the user".
  # Pending state lives on the PARENT chat's ai_session (key "awaiting"), not on
  # child dispatch/desk chats.
  module SessionStore
    module_function

    def pending?(chat)
      chat.ai_session.is_a?(Hash) && chat.ai_session["awaiting"].present?
    end

    def clear(chat)
      chat.update!(ai_session: {})
    end
  end
end
```

(The legacy `set_pending` / `clear_pending` no-ops are removed — their only callers were `session_store_spec.rb`, rewritten in Step 7.)

- [ ] **Step 2: Point `ConfirmGate.pending_signal?` at the parent ai_session**

In `app/domains/assistant/services/confirm_gate.rb`, replace lines 82-88:

```ruby
    # A "pending" signal exists when either:
    #   - legacy ai_session has a pending_action (v2 / pre-v3 paths), OR
    #   - v3 dispatch child chat is still open (SessionStore.pending?).
    def pending_signal?(chat)
      legacy = chat.ai_session.is_a?(Hash) && chat.ai_session["pending_action"].present?
      legacy || SessionStore.pending?(chat)
    end
```

with:

```ruby
    # A "pending" signal exists when the parent chat has a stored `awaiting`
    # action (see Assistant::SessionStore).
    def pending_signal?(chat)
      SessionStore.pending?(chat)
    end
```

- [ ] **Step 3: Add the `DESK_CATEGORIES` constant and rewrite `Orchestrator#call`**

In `app/domains/assistant/services/orchestrator.rb`, after the existing `INVALID_ANSWER_REPLY` constant block (around line 23), add:

```ruby
    DESK_CATEGORIES = %i[meta lookup analytics].freeze
```

Replace the `call` method (lines 36-66) — only the negative short-circuit changes (`dispatch_open?` → `dispatch_awaiting?`, and the cancel is factored into `cancel_pending!`):

```ruby
    def call(message:)
      chat.add_message(role: :user, content: message)

      if ConfirmGate.negative?(message) && dispatch_awaiting?
        cancel_pending!
        return chat.add_message(
          role: :assistant,
          content: {
            status: :abort,
            message: NEGATIVE_REPLY
          }.to_json
        )
      end

      run_pipeline(message: message)
    rescue => e
      log_error("Chat failure", e)
      chat.add_message(
        role: :assistant,
        content: {
          status: :failure,
          message: "General failure encountered #{chat.id}",
          error: e.message
        }.to_json
      )
      chat.status_error!
      Sentry.capture_exception(e)
    rescue InterruptError
      # NOTE: a newer message was sent by the user
    end
```

- [ ] **Step 4: Rewrite `run_pipeline` to capture prior `awaiting` and clear on terminal branches**

Replace `run_pipeline` (lines 70-116). Changes: capture `prior_status` from the parent ai_session at turn start; route by `desk_category?`; `SessionStore.clear(chat)` on out-of-scope and iteration-cap; pass `prior_status:` through:

```ruby
    def run_pipeline(message:)
      prior_status = chat.ai_session.is_a?(Hash) ? chat.ai_session["awaiting"] : nil

      category = resolve_category(message)
      if category == :out_of_scope
        close_dispatch!
        SessionStore.clear(chat)
        return chat.add_message(role: :assistant, content: PromptBuilder::OUT_OF_SCOPE_REPLY)
      end

      # The read lane (:meta knowledge, :lookup live entity reads, :analytics
      # stats) is answered by DeskAgent in a single call. These are
      # conversational asides — they intentionally do NOT close an open write
      # dispatch, so staff can ask "how's today going?" mid-flow and resume.
      # Contrast with :out_of_scope, which terminates the dispatch entirely.
      return run_desk(message: message, category: category) if desk_category?(category)

      confirm_gate  = ConfirmGate.evaluate(chat, message, previous_message)
      chat_dispatch = resolve_chat_dispatch(category)

      if dispatch_user_turns(chat_dispatch) >= MAX_DISPATCH_TURNS
        chat_dispatch.status_closed!
        SessionStore.clear(chat)
        return chat.add_message(role: :assistant, content: ITERATION_CAP_REPLY)
      end

      dispatch_resp = with_slow_response_warning { chat_dispatch.ask(message) }

      interrupt_on_updated_instructions!(chat_dispatch)
      return close_dispatch! if force_abort?

      parsed = ParsedDispatchResponse.from(dispatch_resp)

      route_dispatch(
        category: category,
        gate: confirm_gate,
        prior_status: prior_status,
        parsed: parsed,
        chat_dispatch: chat_dispatch
      )
    rescue Assistant::Embedder::Error => e
      log_error("Embedder failure", e)
      chat.add_message(
        role: :assistant,
        content: {
          status: :invalid,
          message: INVALID_ANSWER_REPLY
        }.to_json
      )
    end
```

- [ ] **Step 5: Update `route_dispatch` to set/clear `awaiting`**

Replace `route_dispatch` (lines 120-175). Changes: `confirmation`/`pending` now call `set_awaiting!`; `unfulfilled` now calls `SessionStore.clear(chat)` instead of writing the child's ai_session:

```ruby
    def route_dispatch(category:, gate:, prior_status:, parsed:, chat_dispatch:)
      case parsed.status
      when "done"
        run_actor(
          category: category,
          gate: gate,
          prior_status: prior_status,
          parsed: parsed,
          chat_dispatch: chat_dispatch
        )

      when "auto"
        chat.add_message(
          role: :assistant,
          content: {
            status: :ephemeral,
            message: parsed.confirmation_message
          }.to_json
        )
        run_actor(
          category: category,
          gate: gate,
          prior_status: prior_status,
          parsed: parsed,
          chat_dispatch: chat_dispatch
        )

      when "confirmation", "pending"
        set_awaiting!(category, parsed.status)
        chat.add_message(
          role: :assistant,
          content: {
            status: :confirmation,
            message: parsed.confirmation_message,
            options: parsed.options
          }.to_json
        )

      when "unfulfilled"
        SessionStore.clear(chat)
        chat.add_message(
          role: :assistant,
          content: {
            status: :done,
            message: parsed.confirmation_message
          }.to_json
        )
      else
        chat.add_message(
          role: :assistant,
          content: {
            status: :failure,
            message: PARSE_FAILURE_REPLY
          }.to_json
        )
      end
    end
```

- [ ] **Step 6: Update `run_actor` (clear on success + abort) and `run_desk` (preserve write awaiting)**

Replace `run_actor` (lines 177-220). Changes: `SessionStore.clear(chat)` after closing children inside the transaction (committed on success, rolled back on failure → matches today's "dispatch stays pending on failure"); and `SessionStore.clear(chat)` in the `AbortError` rescue so a cancelled actor leaves no pending:

```ruby
    def run_actor(category:, gate:, prior_status:, parsed:, chat_dispatch:)
      transaction do
        allowed    = compute_allowed_writes(
          named: parsed.tool_names,
          category: category,
          gate: gate,
          prior_status: prior_status
        )
        actor_chat = ActorAgent.create_agent!(
          parent: chat,
          category: category,
          tool_whitelist: allowed
        )
        actor_chat.status_closed!
        chat_dispatch.status_closed!
        SessionStore.clear(chat)
        actor_resp = actor_chat.ask(parsed.prompt)

        raise_abort! if force_abort?

        chat.add_message(
          role: :assistant,
          content: {
            status: :done,
            message: actor_resp.content
          }.to_json
        )
      end
      Broadcaster.push
    rescue => e
      log_error("Actor failure", e)
      chat.add_message(
        role: :assistant,
        content: {
          status: :failure,
          message: "General failure encountered #{chat.id}",
          error: e.message,
          parsed: parsed
        }.to_json
      )
      Sentry.capture_exception(e)
    rescue AbortError
      chat_dispatch.status_closed!
      SessionStore.clear(chat)
    end
```

Replace `run_desk` (lines 222-243). Changes: track follow-up on the PARENT ai_session via `set_awaiting!(category, "followup")` / `SessionStore.clear`, but SKIP touching `awaiting` when a write dispatch is already pending (a read aside must not clobber it):

```ruby
    def run_desk(message:, category:)
      preserve_awaiting = dispatch_awaiting? # read aside must not clobber a pending write
      desk     = resolve_desk_chat
      response = desk.ask(message).content
      answer   = response.is_a?(Hash) ? response["message"] : nil
      followup = answer.to_s.strip.end_with?("?") ||
        (response.is_a?(Hash) && response["status"] == "confirmation")

      unless preserve_awaiting
        followup ? set_awaiting!(category, "followup") : SessionStore.clear(chat)
      end

      chat.add_message(
        role: :assistant,
        content: response.to_json
      )
    rescue => e
      log_error("Desk failure", e)
      Sentry.capture_exception(e)
      chat.add_message(
        role: :assistant,
        content: {status: :done, message: DeskAgent::READ_FAILURE_REPLY}.to_json
      )
    end
```

- [ ] **Step 7: Replace the category-resolution helpers**

Replace the block from `resolve_category` through `previous_dispatch_status` (lines 250-350) with the consolidated, parent-ai_session-based helpers below. This removes `answered_confirmation?`, `desk_pending?`, `desk_last_category`, `dispatch_category`, `dispatch_open?`, and `previous_dispatch_status`; keeps `pending_dispatch_agent`, `resolve_chat_dispatch` (simplified — no child ai_session write), `close_dispatch!`, `force_abort!`, `clear_abort!`, `force_abort?`, `raise_abort!`, `dispatch_user_turns`:

```ruby
    # Reuse the in-flight category when the user's message confirms / answers the
    # prior turn; otherwise classify a fresh goal. The "is this a confirmation"
    # test is deterministic (ConfirmGate regex + embeddings), branched per lane to
    # preserve prior behaviour:
    #   - desk lane (read): only an explicit affirmative continues a follow-up.
    #   - dispatch lane (write): an affirmative, an option pick, OR a free-form
    #     answer to a pending question continues the flow.
    def resolve_category(message)
      if awaiting? && continuation?(message) && session_category
        session_category
      else
        CategoryClassifier.classify(message)
      end
    end

    def continuation?(message)
      if desk_category?(session_category)
        ConfirmGate.affirmative?(message)
      else
        ConfirmGate.affirmative?(message) || ConfirmGate.option_pick?(message, previous_message)
      end
    end

    def awaiting?
      chat.ai_session.is_a?(Hash) && chat.ai_session["awaiting"].present?
    end

    def session_category
      return nil unless chat.ai_session.is_a?(Hash)

      raw = chat.ai_session["category"]
      raw.present? ? raw.to_sym : nil
    end

    def desk_category?(category)
      DESK_CATEGORIES.include?(category)
    end

    # True only when there is a pending action in the WRITE (dispatch) lane — a
    # bare "no" cancels it; read-lane follow-ups are not cancelled this way.
    def dispatch_awaiting?
      awaiting? && !desk_category?(session_category)
    end

    def set_awaiting!(category, status)
      chat.update!(ai_session: {"category" => category.to_s, "awaiting" => status})
    end

    def cancel_pending!
      SessionStore.clear(chat)
      close_dispatch!
      force_abort!
    end

    def resolve_desk_chat
      id = chat.children.status_open.where(agent: DeskAgent.name).ids.first
      id.present? ? DeskAgent.find(id) : DeskAgent.create_agent!(parent: chat)
    end

    def pending_dispatch_agent(category)
      id = chat.children.status_open.where(agent: DispatchAgent.name).ids.first
      DispatchAgent.find(id, category: category) if id.present?
    end

    def resolve_chat_dispatch(category)
      pending_dispatch_agent(category) || DispatchAgent.create_agent!(parent: chat, category: category)
    end

    def close_dispatch!
      chat.children.status_open.where(agent: DispatchAgent.name).find_each(&:status_closed!)
    end
```

> Note: `resolve_desk_chat` is moved here unchanged from its old location (lines 245-248) so the surrounding helper block reads top-to-bottom; verify no duplicate definition remains after the edit.

- [ ] **Step 8: Run the orchestrator unit specs to see the current failures**

Run: `with-rvm bundle exec rspec spec/domains/assistant/session_store_spec.rb spec/domains/assistant/confirm_gate_spec.rb spec/domains/assistant/orchestrator_spec.rb`
Expected: FAIL — the specs still assert the old child-based mechanism (next steps fix them).

- [ ] **Step 9: Rewrite `session_store_spec.rb`**

Replace the entire file `spec/domains/assistant/session_store_spec.rb` with:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::SessionStore do
  let(:chat) { create(:assistant_chat) }

  describe ".pending?" do
    it "is false when ai_session has no awaiting key" do
      expect(described_class.pending?(chat)).to be false
    end

    it "is true when ai_session has an awaiting value" do
      chat.update!(ai_session: {"category" => "session_ops", "awaiting" => "confirmation"})
      expect(described_class.pending?(chat)).to be true
    end

    it "is false when awaiting is blank" do
      chat.update!(ai_session: {"category" => "session_ops", "awaiting" => ""})
      expect(described_class.pending?(chat)).to be false
    end
  end

  describe ".clear" do
    it "resets ai_session to an empty hash" do
      chat.update!(ai_session: {"category" => "session_ops", "awaiting" => "confirmation"})
      described_class.clear(chat)
      expect(chat.reload.ai_session).to eq({})
      expect(described_class.pending?(chat.reload)).to be false
    end

    it "is a no-op when ai_session is already empty" do
      expect { described_class.clear(chat) }.not_to raise_error
      expect(described_class.pending?(chat.reload)).to be false
    end
  end
end
```

- [ ] **Step 10: Update `confirm_gate_spec.rb` `.evaluate` setups**

In `spec/domains/assistant/confirm_gate_spec.rb`, change the two `chat_with_pending` `let` blocks to seed `awaiting` instead of `pending_action`.

Lines 122-127, replace:

```ruby
    let(:chat_with_pending) do
      build_stubbed(
        :assistant_chat,
        ai_session: {"pending_action" => {"summary" => "Create John", "category" => "customer_ops"}}
      )
    end
```

with:

```ruby
    let(:chat_with_pending) do
      build_stubbed(
        :assistant_chat,
        ai_session: {"category" => "customer_ops", "awaiting" => "confirmation"}
      )
    end
```

Lines 171-176, replace:

```ruby
    let(:chat_with_pending) do
      build_stubbed(
        :assistant_chat,
        ai_session: {"pending_action" => {"summary" => "options...", "category" => "session_ops"}}
      )
    end
```

with:

```ruby
    let(:chat_with_pending) do
      build_stubbed(
        :assistant_chat,
        ai_session: {"category" => "session_ops", "awaiting" => "confirmation"}
      )
    end
```

- [ ] **Step 11: Update `orchestrator_spec.rb`**

In `spec/domains/assistant/orchestrator_spec.rb`:

(a) The "unfulfilled dispatch" test (lines 8-36) — assert the PARENT ai_session is cleared (the child is no longer written). Replace lines 13-14:

```ruby
      dispatch = Assistant::DispatchAgent.create_agent!(parent: chat, category: :customer_ops)
      dispatch.update!(ai_session: {"category" => "customer_ops", "intent" => "create"})
```

with:

```ruby
      chat.update!(ai_session: {"category" => "customer_ops", "awaiting" => "confirmation"})
      dispatch = Assistant::DispatchAgent.create_agent!(parent: chat, category: :customer_ops)
```

and replace line 28:

```ruby
      expect(dispatch.reload.ai_session).to eq({})
```

with:

```ruby
      expect(chat.reload.ai_session).to eq({})
```

(b) The "sets pending_followup on the DeskAgent child" test (lines 50-69) — rename intent to the parent and assert parent ai_session. Replace lines 63-68:

```ruby
      described_class.new(chat: chat).call(message: "revenue this week")

      expect(desk_chat.reload.ai_session).to include(
        "pending_followup" => true,
        "last_category" => "analytics"
      )
```

with:

```ruby
      described_class.new(chat: chat).call(message: "revenue this week")

      expect(chat.reload.ai_session).to include(
        "awaiting" => "followup",
        "category" => "analytics"
      )
```

Also update the example title on line 50 from:

```ruby
    it "sets pending_followup on the DeskAgent child when the response ends with a question" do
```

to:

```ruby
    it "sets awaiting=followup on the parent chat when the response ends with a question" do
```

(c) The "routes a bare affirmative back to the DeskAgent" test (lines 71-84) — seed the PARENT ai_session. Replace lines 73-74:

```ruby
      desk_chat = Assistant::DeskAgent.create_agent!(parent: chat)
      desk_chat.update!(ai_session: {"pending_followup" => true, "last_category" => "analytics"})
```

with:

```ruby
      chat.update!(ai_session: {"category" => "analytics", "awaiting" => "followup"})
      desk_chat = Assistant::DeskAgent.create_agent!(parent: chat)
```

(d) The "negative + pending" short-circuit test (lines 87-101) — seed the PARENT ai_session (dispatch lane). Replace lines 89-94:

```ruby
      # Seed an open dispatch child to simulate a pending confirmation
      chat.children.create!(
        agent: Assistant::DispatchAgent.name,
        status: :open,
        ai_model: chat.ai_model
      )
```

with:

```ruby
      # Seed a pending write confirmation on the parent chat
      chat.update!(ai_session: {"category" => "session_ops", "awaiting" => "confirmation"})
```

- [ ] **Step 12: Add new unit specs for confirmation-first routing**

Append the following `describe` block inside `RSpec.describe Assistant::Orchestrator do ... end` in `spec/domains/assistant/orchestrator_spec.rb` (before the final closing `end`):

```ruby
  describe ".call — confirmation-first category resolution" do
    it "reuses the stored category on a bare affirmative without re-classifying" do
      chat.update!(ai_session: {"category" => "analytics", "awaiting" => "followup"})
      expect(Assistant::CategoryClassifier).not_to receive(:classify)

      desk = Assistant::DeskAgent.create_agent!(parent: chat)
      allow(desk).to receive(:ask).and_return(double(content: "Here's the breakdown."))
      allow_any_instance_of(described_class).to receive(:resolve_desk_chat).and_return(desk)

      described_class.new(chat: chat).call(message: "yes")

      expect(desk).to have_received(:ask).with("yes")
    end

    it "classifies a new goal when the message is not a confirmation of the prior turn" do
      chat.update!(ai_session: {"category" => "analytics", "awaiting" => "followup"})
      expect(Assistant::CategoryClassifier).to receive(:classify).with("queue Carl").and_return(:out_of_scope)

      described_class.new(chat: chat).call(message: "queue Carl")

      reply = chat.reload.messages.where(role: "assistant").last.content
      expect(reply).to eq(Assistant::PromptBuilder::OUT_OF_SCOPE_REPLY)
    end

    it "preserves a pending write awaiting across a read-lane aside" do
      chat.update!(ai_session: {"category" => "session_ops", "awaiting" => "confirmation"})
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:analytics)

      desk = Assistant::DeskAgent.create_agent!(parent: chat)
      allow(desk).to receive(:ask).and_return(double(content: {"status" => "done", "message" => "All good today."}))
      allow_any_instance_of(described_class).to receive(:resolve_desk_chat).and_return(desk)

      described_class.new(chat: chat).call(message: "how's today going?")

      expect(chat.reload.ai_session).to eq({"category" => "session_ops", "awaiting" => "confirmation"})
    end
  end
```

- [ ] **Step 13: Update the three direct-seed flow specs**

In `spec/domains/assistant/orchestrator_flows_spec.rb`:

(a) "force_abort! on bare 'no' with an open dispatch" (lines 333-347) — seed parent awaiting. Replace line 335:

```ruby
      Assistant::DispatchAgent.create_agent!(parent: chat, category: :session_ops)
```

with:

```ruby
      chat.update!(ai_session: {"category" => "session_ops", "awaiting" => "confirmation"})
      Assistant::DispatchAgent.create_agent!(parent: chat, category: :session_ops)
```

(b) "resolve_category — dispatch open with missing category key" (lines 692-705) — drive off parent awaiting with no category. Replace lines 696-698:

```ruby
      # Open dispatch without a stored category in ai_session
      dispatch = Assistant::DispatchAgent.create_agent!(parent: chat, category: :customer_ops)
      dispatch.update_column(:ai_session, {})
```

with:

```ruby
      # Awaiting set on the parent but no stored category → must fall back to classify
      chat.update!(ai_session: {"awaiting" => "confirmation"})
```

(c) "Orchestrator embedder failure path" (lines 708-731) — seed parent awaiting; remove reliance on the removed `previous_dispatch_status`. Replace lines 712-722:

```ruby
      # Stage an open dispatch chat so dispatch_open? is true and resolve_category's
      # ConfirmGate.option_pick? branch is taken. The dispatch needs at least one
      # assistant message so previous_dispatch_status doesn't blow up.
      dispatch = Assistant::DispatchAgent.create_agent!(parent: chat, category: :customer_ops)
      dispatch.update!(ai_session: dispatch.ai_session.merge("category" => "customer_ops"))
      dispatch.messages.create!(role: :assistant, content: '{"status":"confirmation","options":[{"label":"X","value":"1"}]}')

      # Stage the parent chat's last assistant message to have options so
      # previous_message.options is non-empty (triggering the cosine branch).
      chat.messages.create!(role: :assistant, content: '{"status":"confirmation","options":[{"label":"X","value":"1"}]}')
```

with:

```ruby
      # Awaiting set on the parent (dispatch lane) so resolve_category takes the
      # continuation branch and calls ConfirmGate.option_pick? (stubbed to raise).
      chat.update!(ai_session: {"category" => "customer_ops", "awaiting" => "confirmation"})
      dispatch = Assistant::DispatchAgent.create_agent!(parent: chat, category: :customer_ops)

      # Parent's last assistant message carries options so previous_message.options
      # is non-empty (the path that would hit the cosine branch).
      chat.messages.create!(role: :assistant, content: '{"status":"confirmation","options":[{"label":"X","value":"1"}]}')
```

- [ ] **Step 14: Run the full assistant spec suite (non-VCR + VCR replay)**

Run: `with-rvm bundle exec rspec spec/domains/assistant`
Expected: PASS (green). VCR-driven multi-turn flows (busy fallback, finish session, mark late/unavailable, queue, disambiguation) replay unchanged because turn-2 confirmations still skip the classifier and the write gate still opens on `awaiting == "confirmation"` + affirmative.

If any VCR example errors with a missing-cassette / unexpected-request error (not a logic failure), it indicates an interaction-count change — re-verify the turn-2 path skips `CategoryClassifier.classify` (it must, via `session_category`). Do not re-record cassettes unless the user approves.

- [ ] **Step 15: Run rubocop on the changed Ruby files**

Run: `with-rvm bundle exec rubocop app/domains/assistant/services/session_store.rb app/domains/assistant/services/confirm_gate.rb app/domains/assistant/services/orchestrator.rb`
Expected: no offenses. Fix any that appear (e.g. `Metrics/MethodLength` is already disabled around the relevant methods — keep those `rubocop:disable` comments intact).

- [ ] **Step 16: Stage and prepare the commit (await user approval before committing)**

Run: `git add app/domains/assistant/services/session_store.rb app/domains/assistant/services/confirm_gate.rb app/domains/assistant/services/orchestrator.rb spec/domains/assistant/session_store_spec.rb spec/domains/assistant/confirm_gate_spec.rb spec/domains/assistant/orchestrator_spec.rb spec/domains/assistant/orchestrator_flows_spec.rb`

Proposed commit message (run `git commit` only after the user confirms):

```
♻️ Store assistant confirmation state on the parent chat

Consolidate dispatch/desk confirmation + continuation state onto the
parent chat's ai_session ({category, awaiting}). SessionStore.pending?
now reads the parent; resolve_category reuses the stored category when
the user confirms the prior turn (deterministic, lane-branched), else
re-classifies. Read-lane asides preserve a pending write.
```

---

### Task 2: Update ARCHITECTURE.md

**Files:**
- Modify: `app/domains/assistant/ARCHITECTURE.md:198-208` (the "Pending state" section)

**Interfaces:**
- Consumes: the parent-`ai_session` model and `SessionStore.pending?` semantics from Task 1.

- [ ] **Step 1: Rewrite the "Pending state" section**

In `app/domains/assistant/ARCHITECTURE.md`, replace the "## Pending state" section (lines 198-208):

```markdown
## Pending state

Pending state lives in the **open dispatch chat**, not in `ai_session`.

```ruby
SessionStore.pending?(chat)
  == chat.children.status_open.where(agent: "Assistant::DispatchAgent").exists?
```

`ai_session.pending_action` is no longer written by the orchestrator. The
column is retained for compatibility but its v3 contents are deprecated.
```

with:

```markdown
## Pending state

Pending state lives on the **parent chat's `ai_session`**, the single source of
truth for "is there an action awaiting the user":

```ruby
chat.ai_session
  # => { "category" => "session_ops", "awaiting" => "confirmation" }

SessionStore.pending?(chat)
  == chat.ai_session["awaiting"].present?
```

`awaiting` is one of `"confirmation"` / `"pending"` (write/dispatch lane) or
`"followup"` (read/desk lane). The orchestrator sets it on confirmation,
pending, and follow-up turns (`set_awaiting!`) and clears it on execution,
cancellation, out-of-scope, and iteration-cap (`SessionStore.clear`). Child
dispatch/desk chats are pure LLM scratchpads and no longer carry `ai_session`.

`resolve_category` reuses `ai_session["category"]` when the user's message is a
confirmation of the prior turn (deterministic `ConfirmGate` check, branched per
lane); otherwise it re-classifies as a new goal. A read-lane aside preserves an
open write `awaiting` so staff can ask "how's today going?" mid-confirmation and
resume.
```

- [ ] **Step 2: Update the safety-invariants reference to `previous_dispatch_status`**

In the same file, the "## Safety invariants" section (around lines 210-222) references the prior-turn rule via the dispatch child's last message. Replace the invariant text at lines 213-217:

```markdown
1. **Prior turn rule** — the immediately preceding assistant message in the
   open dispatch chat had `status: "confirmation"`.
2. **Regex floor** — the current user message matches
   `ConfirmGate.affirmative?` (so `ConfirmGate.evaluate(chat, message, previous_message) == :open`).
```

with:

```markdown
1. **Prior turn rule** — the parent chat's `ai_session["awaiting"]` was
   `"confirmation"` at the start of the turn (captured before this turn mutates it).
2. **Regex floor** — the current user message matches
   `ConfirmGate.affirmative?` (so `ConfirmGate.evaluate(chat, message, previous_message) == :open`).
```

- [ ] **Step 3: Stage and prepare the docs commit (await user approval)**

Run: `git add app/domains/assistant/ARCHITECTURE.md`

Proposed commit message (run `git commit` only after the user confirms):

```
📝 Document parent-chat pending state in assistant ARCHITECTURE
```

---

## Self-Review

**1. Spec coverage** (design doc → tasks):
- Parent `ai_session` shape `{category, awaiting}` → Task 1 Steps 1, 5, 6, 7.
- `SessionStore.pending?` redefined as the stable seam → Task 1 Step 1; `ConfirmGate.pending_signal?` delegates → Step 2.
- `resolve_category` confirmation-first → Task 1 Step 7; deterministic, lane-branched `continuation?` → Step 7.
- Set/clear `awaiting` table (confirmation/pending/auto/done/unfulfilled/followup/cap/out-of-scope/parse-failure) → Steps 4, 5, 6.
- Negative/cancel scoped to dispatch lane → Steps 3, 7 (`dispatch_awaiting?`, `cancel_pending!`).
- Write gate prior-status from `awaiting` → Step 4 (capture) + unchanged `compute_allowed_writes`.
- Read-aside preservation (ARCHITECTURE invariant) → Step 6 (`preserve_awaiting`) + Step 12 new spec.
- Testing: session_store/confirm_gate/orchestrator/flows updates → Steps 9–13; new specs → Step 12; full suite → Step 14.
- Docs → Task 2.
- Known limitation (reuse of open child on new differing-category goal) — intentionally not changed; no task, consistent with design.

**2. Placeholder scan:** No TBD/TODO/"handle edge cases"/"similar to" — all code blocks are complete and self-contained.

**3. Type consistency:** `awaiting?`, `session_category`, `continuation?`, `desk_category?`, `dispatch_awaiting?`, `set_awaiting!(category, status)`, `cancel_pending!`, `SessionStore.pending?`, `SessionStore.clear` are named identically across all steps and tasks. `DESK_CATEGORIES` defined in Step 3, used in Steps 4 & 7. `prior_status` (string from `ai_session["awaiting"]`) flows Step 4 → `route_dispatch`/`run_actor` → `compute_allowed_writes` (compares `== "confirmation"`), consistent.
