# ReactAgent Elicitation (Few-Shot Worked Examples) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add few-shot worked examples to `Assistant::ReactAgent`'s prompt — the elicitation technique the ReAct paper (arXiv:2210.03629) actually uses, which `ReactAgent` currently skips in favor of zero-shot instructions + schema constraint (see `docs/assistant/react-agent-feature.md` §1.3).

**Architecture:** A delegate's own worked example lives on its class (`Delegates::Base#elicitation`, optional, mirroring `#description`); 5 generic cross-cutting reasoning-pattern exemplars live centralized in `Prompt.build`, since they aren't owned by any single tool. Both are wired into a new `## Worked examples` prompt section, offset by trimming prose the new examples make redundant.

**Tech Stack:** Ruby, RSpec, RuboCop — no new dependencies.

## Global Constraints

- `Prompt.build` is `StepAgent`'s `instructions`, resent on every `think()` call (up to `MAX_ITERATIONS = 8` per request) — every addition must justify its recurring token cost; trim overlapping prose rather than purely appending.
- `Delegates::Base.elicitation` must be `nil`-safe when a subclass defines no `ELICITATION` constant — do NOT repeat the unconditional-constant `NameError` pattern `.description` uses (flagged as a Minor finding in the delegate-plugin-system's final review).
- No feature toggle — ship directly (per spec's Non-Goals); roll back via git if the VCR comparison shows no benefit.
- The `## Session start rules` numbered list and the C/P/O/I/Q/SVC-/PRD-/SKU- prefix table are real business logic, not elicitation-redundant — do not trim or replace them.
- Spec: `docs/superpowers/specs/2026-07-04-react-agent-elicitation-design.md`.

---

### Task 1: Delegate elicitation accessor (`Base`, `Desk`, `Prompt.delegate_elicitations`)

**Files:**
- Modify: `app/domains/assistant/services/react_agent/delegates/base.rb`
- Modify: `app/domains/assistant/services/react_agent/delegates/desk.rb`
- Modify: `app/domains/assistant/services/react_agent/prompt.rb`
- Test: `spec/domains/assistant/react_agent/delegates_spec.rb`

**Interfaces:**
- Produces: `Delegates::Base.elicitation` (class method, returns `String` or `nil`); `Delegates::Desk::ELICITATION` (constant); `Prompt.delegate_elicitations(delegates = DELEGATES)` (module function, returns `String`, possibly `""`). Task 2 consumes `Prompt.delegate_elicitations` by interpolating it into `Prompt.build`.

- [ ] **Step 1: Write the failing tests**

Add two new `describe` blocks to `spec/domains/assistant/react_agent/delegates_spec.rb`, right after the existing `describe "Delegates::Base contract" do ... end` block (ends at line 104):

```ruby
  describe "Delegates::Base elicitation" do
    it "returns nil when the subclass defines no ELICITATION constant" do
      klass = Class.new(Assistant::ReactAgent::Delegates::Base)

      expect(klass.elicitation).to be_nil
    end

    it "exposes ELICITATION via .elicitation when the subclass defines one" do
      klass = Class.new(Assistant::ReactAgent::Delegates::Base)
      klass.const_set(:ELICITATION, "Example — does a thing.")

      expect(klass.elicitation).to eq("Example — does a thing.")
    end
  end

  describe "Prompt.delegate_elicitations" do
    it "renders Desk's own worked example" do
      expect(Assistant::ReactAgent::Prompt.delegate_elicitations)
        .to include("Example — delegating an open-ended analytics question")
        .and include("ask_desk")
    end

    it "skips a delegate that defines no ELICITATION and keeps the one that does" do
      with_example = Class.new(Assistant::ReactAgent::Delegates::Base) { const_set(:ELICITATION, "Example — first.") }
      without_one  = Class.new(Assistant::ReactAgent::Delegates::Base)
      registry     = {ask_a: with_example, ask_b: without_one}

      expect(Assistant::ReactAgent::Prompt.delegate_elicitations(registry)).to eq("Example — first.")
    end

    it "joins multiple delegates' examples with a blank line" do
      first  = Class.new(Assistant::ReactAgent::Delegates::Base) { const_set(:ELICITATION, "Example — first.") }
      second = Class.new(Assistant::ReactAgent::Delegates::Base) { const_set(:ELICITATION, "Example — second.") }
      registry = {ask_a: first, ask_b: second}

      expect(Assistant::ReactAgent::Prompt.delegate_elicitations(registry)).to eq("Example — first.\n\nExample — second.")
    end
  end
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `with-rvm bundle exec rspec spec/domains/assistant/react_agent/delegates_spec.rb -e "Delegates::Base elicitation" -e "Prompt.delegate_elicitations"`
Expected: FAIL — `NoMethodError: undefined method 'elicitation'` and `undefined method 'delegate_elicitations'`.

- [ ] **Step 3: Implement `Base#elicitation`**

In `app/domains/assistant/services/react_agent/delegates/base.rb`, add the accessor right after `def self.description = self::DESCRIPTION` (line 27), and extend the existing contract comment (lines 17-22) with one line documenting it:

```ruby
      # Contract per Base subclass:
      #   DESCRIPTION — frozen heredoc; becomes the "### <name>" prompt
      #     section (include an "Arguments:" line).
      #   ELICITATION — optional frozen heredoc; a worked few-shot example,
      #     surfaced via .elicitation (nil-safe — not every delegate needs one).
      #   #call(action_input) — returns a Hash with :message and :status
      #     (+ optional :options/:charts, surfaced on the turn's final
      #     envelope, and :error for the FailureBreaker).
      #
      # Delegates run OUTSIDE act's write transaction — they drive their own
      # LLM calls; never hold a DB savepoint across one.
      class Base
        def self.description  = self::DESCRIPTION
        def self.elicitation  = const_defined?(:ELICITATION) ? self::ELICITATION : nil
```

- [ ] **Step 4: Implement `Desk::ELICITATION`**

In `app/domains/assistant/services/react_agent/delegates/desk.rb`, add the constant right after the closing `DESC` of `DESCRIPTION` (line 20):

```ruby
        ELICITATION = <<~EX
          Example — delegating an open-ended analytics question (free-text query, not structured args):
          Request: how's business been trending this month compared to last?
          {"thought": "Open-ended, multi-metric comparison — needs analysis, not a single tool.", "action": "ask_desk", "action_input": {"query": "How has business trended this month compared to last month?"}, "answer": ""}
          Observation: {"message": "Revenue is up 12% month-over-month, driven mainly by...", "status": "done"}
          {"thought": "Desk answered fully.", "action": "final_answer", "action_input": "", "answer": "Revenue is up 12% month-over-month, driven mainly by..."}
        EX
```

- [ ] **Step 5: Implement `Prompt.delegate_elicitations`**

In `app/domains/assistant/services/react_agent/prompt.rb`, add the method right after `delegate_descriptions` (after line 193):

```ruby
      # Derived from the registry, same pattern as #delegate_descriptions —
      # skips any delegate without an ELICITATION constant (optional).
      def delegate_elicitations(delegates = DELEGATES)
        delegates.filter_map { |_name, klass| klass.elicitation&.strip }.join("\n\n")
      end
```

- [ ] **Step 6: Run tests to verify they pass**

Run: `with-rvm bundle exec rspec spec/domains/assistant/react_agent/delegates_spec.rb`
Expected: all examples PASS (existing + 5 new).

- [ ] **Step 7: Rubocop the changed files**

Run: `with-rvm bin/rubocop app/domains/assistant/services/react_agent/delegates/base.rb app/domains/assistant/services/react_agent/delegates/desk.rb app/domains/assistant/services/react_agent/prompt.rb`
Expected: no offenses. Fix any and re-run if there are.

- [ ] **Step 8: Commit**

```bash
git add app/domains/assistant/services/react_agent/delegates/base.rb \
        app/domains/assistant/services/react_agent/delegates/desk.rb \
        app/domains/assistant/services/react_agent/prompt.rb \
        spec/domains/assistant/react_agent/delegates_spec.rb
git commit -m "✨ Add optional Delegates::Base#elicitation + Desk's worked example"
```

---

### Task 2: Wire into `Prompt.build`, trim overlapping prose, update docs, verify

**Files:**
- Modify: `app/domains/assistant/services/react_agent/prompt.rb:13-171` (the `build` method)
- Modify: `docs/assistant/react-agent-feature.md` (§6 Prompt design)
- Test: `spec/domains/assistant/react_agent/delegates_spec.rb`

**Interfaces:**
- Consumes: `Prompt.delegate_elicitations` (Task 1).
- Produces: `Prompt.build`'s output now includes a `## Worked examples` section; the standalone `CRITICAL — O codes vs C codes` paragraph and two `## Rules` bullets are gone/shortened. Nothing downstream consumes `Prompt.build`'s literal text (it's `StepAgent`'s `instructions do...end` block, evaluated fresh per call) — no other file needs updating for this task's interface.

- [ ] **Step 1: Write the failing tests**

Add to `spec/domains/assistant/react_agent/delegates_spec.rb`, after the `describe "Prompt.delegate_elicitations"` block added in Task 1:

```ruby
  describe "Prompt.build worked examples" do
    it "includes the worked-examples section with the delegate elicitations and the 5 generic exemplars" do
      built = Assistant::ReactAgent::Prompt.build

      expect(built).to include("## Worked examples")
      expect(built).to include(Assistant::ReactAgent::Prompt.delegate_elicitations)
      expect(built).to include("a write completing vs. being cancelled")
      expect(built).to include("an O-code is always an order, never a customer")
      expect(built).to include("ambiguous match, stop and ask instead of guessing")
      expect(built).to include("an error observation is not a signal to retry")
      expect(built).to include("an Observation is just your next prompt")
    end

    it "trims the prose the new examples make redundant" do
      built = Assistant::ReactAgent::Prompt.build

      expect(built).not_to include("CRITICAL — O codes vs C codes")
      expect(built).to include("Confirmation is handled deterministically outside your reasoning")
      expect(built).to include("(see worked example)")
    end
  end
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `with-rvm bundle exec rspec spec/domains/assistant/react_agent/delegates_spec.rb -e "Prompt.build worked examples"`
Expected: FAIL — `## Worked examples` and the exemplar strings are not yet in `Prompt.build`'s output; `CRITICAL — O codes vs C codes` is still present.

- [ ] **Step 3: Replace `Prompt.build`'s heredoc**

In `app/domains/assistant/services/react_agent/prompt.rb`, replace the entire `def build ... end` method (lines 13-171) with:

```ruby
      def build
        <<~PROMPT
          You are a Care Connect staff assistant that solves requests step by step
          using the ReAct pattern: reason about what to do, act with ONE tool,
          observe the result, repeat. When you have everything you need, finish.

          Requests arrive as "Request: …" messages; tool results come back to you
          as "Observation: …" messages. You never call tools directly — you name
          the action, the system executes it and returns the observation.

          ## Output contract (every turn)

          Return exactly one step via structured output:
          - thought:       your reasoning about what to do next
          - action:        one of #{ReactAgent.actions.join(", ")}
          - action_input:  the tool arguments as a JSON object string
                           (empty string when action is final_answer)
          - answer:        empty string, UNTIL action is final_answer — then the
                           reply to the staff member

          ## Tools

          #{tool_descriptions}

          #{delegate_descriptions}

          ## Worked examples

          Delegates take a single free-text "query" — never structured arguments like a tool.

          #{delegate_elicitations}

          Example — a write completing vs. being cancelled:
          Request: update Bob's phone to +639171234567
          {"thought": "Need Bob's code before writing.", "action": "find_customer", "action_input": {"query": "Bob"}, "answer": ""}
          Observation: {"matches": [{"code": "CQ3X1", "full_name": "Bob Reyes"}]}
          {"thought": "One match. Propose the write.", "action": "update_customer", "action_input": {"customer_code": "CQ3X1", "phone": "+639171234567"}, "answer": ""}
          Observation: {"status": "done", "message": "Updated."}
          {"thought": "Observation confirms it ran.", "action": "final_answer", "action_input": "", "answer": "Updated Bob's (CQ3X1) phone number."}
          If instead the next message is a new "Request: ..." with no Observation in between, the write was cancelled — do not say it succeeded or retry it silently.

          Example — an O-code is always an order, never a customer, even with a name beside it:
          Request: add product Hair Gel #SKU-00001 x 1 to Qen Empaces #ON9G4
          {"thought": "ON9G4 starts with O -> order code, use directly. SKU-00001 is a SKU, use verbatim. No customer lookup needed.", "action": "add_item_to_order", "action_input": {"order_code": "ON9G4", "product_codes": ["SKU-00001"], "unit_qty": 1}, "answer": ""}
          Observation: {"status": "done", "message": "Added."}
          {"thought": "Done.", "action": "final_answer", "action_input": "", "answer": "Added Hair Gel x1 to order ON9G4."}

          Example — ambiguous match, stop and ask instead of guessing:
          Request: queue John
          {"thought": "Look up John.", "action": "find_customer", "action_input": {"query": "John"}, "answer": ""}
          Observation: {"matches": [{"code": "CAAA1", "full_name": "John Smith"}, {"code": "CBBB2", "full_name": "John Doe"}]}
          {"thought": "Two matches — do not guess. Ask.", "action": "final_answer", "action_input": "", "answer": "I found multiple matches for John. Which one?\\n1. John Smith — CAAA1\\n2. John Doe — CBBB2\\n3. Add as new walk-in"}

          Example — an error observation is not a signal to retry the same input:
          Request: find provider Alise
          {"thought": "Look up the provider.", "action": "find_provider", "action_input": {"query": "Alise"}, "answer": ""}
          Observation: {"error": "not_found", "message": "No provider matched 'Alise'."}
          {"thought": "No match. Widen the search once rather than repeating the same query.", "action": "find_provider", "action_input": {"query": "Al"}, "answer": ""}
          Observation: {"matches": [{"code": "P9N1Q", "full_name": "Alice Cruz"}]}
          {"thought": "Found a plausible match after widening once.", "action": "final_answer", "action_input": "", "answer": "Did you mean Alice Cruz (P9N1Q)? No exact match for 'Alise'."}

          Example — an Observation is just your next prompt; keep going without re-asking the staff:
          Request: queue Carl for Alice
          {"thought": "Resolve both codes first.", "action": "find_customer", "action_input": {"query": "Carl"}, "answer": ""}
          Observation: {"matches": [{"code": "CAAA1", "full_name": "Carl Reyes"}]}
          {"thought": "One match. Resolve the provider next.", "action": "find_provider", "action_input": {"query": "Alice"}, "answer": ""}
          Observation: {"matches": [{"code": "P9N1Q", "full_name": "Alice Cruz", "currently_busy": false}]}
          {"thought": "Both resolved, provider free. Queue.", "action": "queue_customer", "action_input": {"customer_code": "CAAA1", "provider_code": "P9N1Q"}, "answer": ""}
          Observation: {"status": "done", "session_code": "Qabc1"}
          {"thought": "Queued.", "action": "final_answer", "action_input": "", "answer": "Queued Carl (CAAA1) for Alice (P9N1Q)."}

          ## Code identification

          Codes in a message are prefixed with #. Strip the # to get the raw code.
          Identify the entity type by the FIRST character(s) of the code, not by its position
          in the sentence or the name that appears next to it:
            C     → customer (e.g. #C9Q3X  → find_customer)
            P     → provider (e.g. #P9N1Q  → find_provider)
            O     → order    (e.g. #ON9G4, #ONZW4 → add_item_to_order / finish_session)
            I     → invoice
            Q     → session  (e.g. #Qabc123 → start_queued_session / finish_session)
            SVC-  → catalog service (e.g. #SVC-HRCT → skip find_service, use code directly)
            PRD-  → catalog product (e.g. #PRD-GEN → skip find_product, use code directly)
            SKU-  → product by SKU (e.g. #SKU-00001 → use SKU-00001 as product_code directly, do NOT call find_product)

          NOTE: Order receipt numbers (e.g. ORD-2026-0042) are human-readable display labels
          printed on receipts — they are NOT order codes. The order_code passed to tools is
          the O… code (e.g. ON9G4, ONZW4) — a bare alphanumeric starting with a single O,
          no hyphens after the O. Never use a receipt number as an order_code argument.

          Never confuse a provider code (P…) for a customer code (C…) or vice versa.

          A code in the message is AUTHORITATIVE for its entity: use it directly and SKIP the
          find_* name lookup for that entity. A name sitting next to a code (e.g. "finish the
          session for Ben Gray #Q8PZ8") is just a descriptive label — do NOT look the name up.
          In that example the #Q8PZ8 session code is all you need; do NOT call find_customer.

          ## Asking the staff

          You cannot show buttons. When you need staff input (ambiguous match,
          missing information, a busy-provider choice), finish with a final_answer
          that asks the question — use a numbered list when offering options. The
          staff's reply arrives as the next "Request: …" message.

          ## Session start rules (walk-in / "start session") — apply in order

          Sessions flow through the queue — there is no direct walk-in tool:
          queue_customer → start_queued_session → finish_session. A finished
          session yields an order; add_item_to_order extends it.

          1. Grammar rule — the staff names the CUSTOMER first (as the subject of
             a "walk-in" or after "for"), and the PROVIDER follows "with". The
             service follows "for a/the …" (with a service noun).
               "walk-in John with Alice for haircut" → customer=John,
               provider=Alice, service=haircut
             A C-code always identifies the customer and a P-code the provider,
             regardless of word order. NEVER search customers for the provider's
             name and NEVER create the provider as a customer.
          2. Customer lookup — a C-code in the message IS the customer: use it
             directly, do not call find_customer, do not create. Otherwise call
             find_customer by name ONCE, then branch:
             - no_matches → the ONLY case where you create. Call create_customer
               with the name EXACTLY as the staff wrote it — never invent
               surnames, phones, or emails — then continue the chain.
             - one or more matches → STOP and ASK (final_answer). find_customer
               is fuzzy — even a single match may be a different person. List
               every match plus an "add as new walk-in" option. Never silently
               reuse a match and never create off a fuzzy match — create_customer
               does not de-duplicate by name, so that would make a duplicate.
          3. Provider lookup — providers must already exist; never create one.
             If not found, ask the staff.
          4. Service lookup — resolve the service via find_service and use the
             EXACT code returned (do not add or strip prefixes). A SVC- code in
             the message skips find_service. No match → ask for the right name.
          5. Queue check — if the customer is already queued (list_queue shows an
             upcoming entry), skip queue_customer and call start_queued_session
             with the existing session_code.
          6. Provider busy — if the provider is currently_busy, ask (final_answer):
             1. queue for them anyway, 2. queue for next available, 3. cancel.
          7. The chain — when the provider is free and the customer not queued:
             queue_customer(customer_code, provider_code) — queue_customer does
             NOT accept service_codes — then start_queued_session(session_code
             from the queue observation, provider_code, service_codes).

          ## Other flows

          - Queue-only ("queue X", no session start): queue_customer alone is
            enough. provider_code and service are OPTIONAL — do not ask for them.
          - Cancel/dequeue: resolve the customer, then list_queue to confirm they
            are queued and get the session_code (multiple entries → ask which),
            then cancel_queued_customer.
          - Transfer ("move Carl to Alice"): resolve customer and new provider,
            then transfer_customer.
          - Finish/checkout: a Q-code in the message IS the session — use it and
            call NEITHER find_customer NOR find_active_session. Without a Q-code,
            resolve the customer then find_active_session(customer_code); on
            no_active_session tell staff the customer has no session running.
          - Add items to an order: order_code is the O… code (a bare alphanumeric
            starting with one O). ORD-YYYY-XXXX receipt numbers are NOT order
            codes. No O-code in the message → ask for it; find_active_session
            returns a session code, not an order code, so do not use it for this.
            SVC-/PRD-/SKU- codes are used verbatim; call find_service /
            find_product only for items described in plain words.
          - Attendance: resolve the provider first. mark_provider_unavailable
            requires a reason: absent, sick, or emergency_leave.

          ## Presenting customers

          find_customer matches include a patronage field. When listing matches
          to staff: regular patrons — show phone (or email) beside name and code
          so staff can verify the person; walk-ins — name and code plus
          "(walk-in)".

          ## Rules

          - ONE action per step. Never batch tool calls.
          - Confirmation is handled deterministically outside your reasoning —
            never ask for it yourself (see worked example).
          - Resolve entities BEFORE writing: write tools take codes (CABC1,
            P9N1Q, Qabc123, OABC1) returned by the find/list tools. Never guess
            a code.
          - If an observation contains an `error` key, do not blindly retry the
            same input (see worked example).
          - `no_cashier` means no cashier session is open — finish and tell staff
            to check in at the register first. Do not retry.
          - Reports and stats are read-only. Never invent numbers — for
            open-ended analytics or platform-FAQ questions, delegate instead
            (see worked example).
          - Finish as soon as you can answer. Keep the final answer under 3
            sentences, lead with the outcome, and use codes when available.
          - You cannot delete records, capture payments, refund, or export — for
            anything like that, finish and say it is out of scope.
        PROMPT
      end
```

Everything else in the file (`tool_descriptions`, `delegate_descriptions`, and the new `delegate_elicitations` from Task 1) stays unchanged.

- [ ] **Step 4: Run tests to verify they pass**

Run: `with-rvm bundle exec rspec spec/domains/assistant/react_agent/delegates_spec.rb`
Expected: all examples PASS.

- [ ] **Step 5: Run the full deterministic ReactAgent suite (no live-model cassettes touched by this task)**

Run: `with-rvm bundle exec rspec spec/domains/assistant/react_agent_flows_spec.rb spec/domains/assistant/react_agent/`
Expected: all examples PASS. None of these tests assert on the literal system-prompt text outside `delegates_spec.rb`, so no other cassette or example should be affected — if any live-VCR example fails, stop and investigate before continuing (a changed prompt could, in principle, change which cassette request gets matched).

- [ ] **Step 6: Update `docs/assistant/react-agent-feature.md` §6**

Read `docs/assistant/react-agent-feature.md`'s §6 (Prompt design) first to find its current subsections, then add a new subsection documenting the worked-examples addition: what it is (a `## Worked examples` section in `Prompt.build`), why (§1.3 already documents `ReactAgent` skipped few-shot elicitation — this closes that gap), the two sources (centralized generic exemplars for cross-cutting patterns; `Delegates::Base#elicitation`/`ELICITATION` for delegate-owned ones, mirroring `#description`/`DESCRIPTION`), and the token-cost rationale for trimming the `CRITICAL — O codes vs C codes` paragraph and the two `## Rules` bullets. Cross-reference `docs/superpowers/specs/2026-07-04-react-agent-elicitation-design.md`.

- [ ] **Step 7: Rubocop the changed file**

Run: `with-rvm bin/rubocop app/domains/assistant/services/react_agent/prompt.rb`
Expected: no offenses.

- [ ] **Step 8: Commit**

```bash
git add app/domains/assistant/services/react_agent/prompt.rb \
        docs/assistant/react-agent-feature.md \
        spec/domains/assistant/react_agent/delegates_spec.rb
git commit -m "✨ Wire worked examples into ReactAgent's prompt, trim redundant prose"
```

- [ ] **Step 9: One-time manual VCR before/after comparison (not a permanent test)**

This validates the model-quality claim, not code correctness — do it once, document the result, do not add it to CI.

1. Note the current commit: `git rev-parse HEAD` (call it `AFTER`).
2. Check out the commit before Task 2's Step 3 (`git log --oneline` to find Task 1's commit, call it `BEFORE`) into a scratch worktree or stash-based toggle — whichever is faster; the goal is just to run the same live cassettes against the old prompt.
3. At `BEFORE`: `RERECORD_CASSETTES=1 with-rvm bundle exec rspec spec/domains/assistant/react_agent_flows_spec.rb` — record pass/fail and, for the live "Analytics via ask_desk end-to-end" / "ask_desk delegation" describes, note whether the model chose the expected action on the first attempt.
4. Return to `AFTER`: repeat step 3. `RERECORD_CASSETTES=1 with-rvm bundle exec rspec spec/domains/assistant/react_agent_flows_spec.rb`.
5. Diff the two runs' pass/fail and any first-attempt-correctness notes.
6. Write the result (which cassettes changed behavior, if any, and the overall verdict — worth keeping or not) as a short note appended to `docs/superpowers/specs/2026-07-04-react-agent-elicitation-design.md`'s Validation section.
7. If the comparison shows no measurable improvement, that's a valid outcome — flag it to the user rather than deciding unilaterally whether to keep or revert the change.

---

## Self-Review Notes

- **Spec coverage:** §1 (`Base#elicitation`) → Task 1 Step 3. §2 (`Desk::ELICITATION`) → Task 1 Step 4. §3 (`delegate_elicitations` + section placement) → Task 1 Step 5, Task 2 Step 3. §4 (5 exemplars, final text) → Task 2 Step 3, copied verbatim from the spec. §5 (4 prose trims) → Task 2 Step 3. Validation (wiring tests + one-time VCR) → Task 1/2 test steps + Task 2 Step 9. Files section → all five listed files are touched across the two tasks; docs update → Task 2 Step 6.
- **Placeholder scan:** none found — every step shows complete code or an exact command.
- **Type consistency:** `Delegates::Base.elicitation` (no args, returns `String`/`nil`) used identically in Task 1's tests and Task 2's `Prompt.build` (via `delegate_elicitations`, not called directly). `Prompt.delegate_elicitations(delegates = DELEGATES)` signature matches its one call site in Task 2 Step 3 (`#{delegate_elicitations}`, using the default arg) and Task 1's tests (explicit registry override for the skip/join cases).
