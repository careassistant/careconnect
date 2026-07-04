# Generic Delegate Passback Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace `ReactAgent`'s hardcoded `options:`/`charts:` delegate-passback plumbing with a generic mechanism where any key beyond `message`/`status`/`error` in a delegate's reply rides through untouched to the turn's final envelope.

**Architecture:** `Delegation` collapses its two named ivars (`@delegate_options`, `@delegate_charts`) into one `@delegate_extras` Hash, split from each delegate reply by a `RESERVED_KEYS` constant (`message`/`status`/`error`) rather than by name. `ReactAgent#envelope` takes a generic `**fields` splat instead of named kwargs, and `#finalize` spreads `@delegate_extras` onto it. `Delegates::Desk#call` blanket-forwards `DeskAgent`'s whole reply hash instead of naming which keys it surfaces.

**Tech Stack:** Ruby on Rails, RSpec (existing `delegates_spec.rb` stubbing conventions — `stub_asks`/`step_response`/`final_answer_response`/`fake_agent_class`), no new gems.

## Global Constraints

- Follow TDD: write the failing test, confirm it fails, implement, confirm green (per project CLAUDE.md).
- After each task's spec run, confirm previously-passing examples in the same file(s) are still green — this is a refactor, not new behavior, so no existing assertion should need to change.
- Prefer symbols over strings for hash keys/constants (project convention) — `RESERVED_KEYS = %i[message status error].freeze`.
- Freeze constant values (project convention) — `RESERVED_KEYS` ships frozen, matching `MAX_DEPTH_MESSAGE`'s existing style in the same file.
- Run `rubocop` on every changed Ruby file and fix offenses before moving to the next task.
- Update `docs/assistant/react-agent-feature.md` (§11.1, §12) to match — this domain has documentation under `docs/`, so CLAUDE.md requires keeping it in sync.
- Ruby commands must be run via `with-rvm` (e.g. `with-rvm bundle exec rspec ...`, `with-rvm bundle exec rubocop ...`) — this machine's RVM is not sourced in non-interactive shells.
- Do not commit automatically — stop after the final task and let the user review the diff. (Only commit if the user explicitly says so during execution.)

---

### Task 1: Generalize the delegate → envelope passback mechanism

**Files:**
- Modify: `app/domains/assistant/services/concerns/react_agent/delegation.rb`
- Modify: `app/domains/assistant/services/react_agent.rb:221-234`
- Modify: `app/domains/assistant/services/react_agent/delegates/base.rb:22-25`
- Test: `spec/domains/assistant/react_agent/delegates_spec.rb`

**Interfaces:**
- Consumes: existing `Delegates::Base#call` contract (`Hash` w/ `:message`/`:status`/optional `:error`), existing `ReactAgent#drive`/`#finalize` call sites, existing `fake_agent_class`/`stub_asks`/`step_response`/`final_answer_response`/`call_agent` spec helpers already defined in `delegates_spec.rb`.
- Produces: `Delegation::RESERVED_KEYS` (`%i[message status error]`), `Delegation#merge_delegate_extras!`, `@delegate_extras` (Hash ivar, read by `ReactAgent#finalize`), `ReactAgent#envelope(status, message, **fields)`.

- [ ] **Step 1: Write the failing tests**

Open `spec/domains/assistant/react_agent/delegates_spec.rb`. Insert this new `describe` block right after the `describe "Delegates::Base contract"` block ends (i.e. immediately before the line `describe "Delegates::Base elicitation" do`):

```ruby
  describe "generic delegate passback" do
    it "surfaces an arbitrary extra key from a Base delegate's reply on the final envelope, untouched" do
      fake_delegate = Class.new(Assistant::ReactAgent::Delegates::Base) do
        const_set(:DESCRIPTION, "Fake delegate. Arguments: query: string.")
        define_method(:call) { |_action_input| {message: "Handled.", status: "done", table: [{"row" => 1}]} }
      end
      stub_const("Assistant::ReactAgent::DELEGATES", {ask_fake: fake_delegate})

      stub_asks(
        step_response("ask_fake", {query: "anything"}),
        final_answer_response("All set.")
      )

      reply = JSON.parse(call_agent("anything"))

      expect(reply).to eq("status" => "done", "message" => "All set.", "table" => [{"row" => 1}])
    end

    it "surfaces an arbitrary extra key from a recursive agent delegate's finished reply, untouched" do
      fake_agent = fake_agent_class("FakeGenericExtras", toolbox: {})
      stub_const("Assistant::ReactAgent::DELEGATES", {ask_fake: fake_agent})
      allow_any_instance_of(Assistant::ReactAgent).to receive(:delegate_call).and_wrap_original do |original, message|
        original.call(message).merge("table" => [{"row" => 1}])
      end

      stub_asks(
        step_response("ask_fake", {query: "anything"}),
        final_answer_response("Handled."),
        final_answer_response("All set.")
      )

      reply = JSON.parse(call_agent("anything"))

      expect(reply).to eq("status" => "done", "message" => "All set.", "table" => [{"row" => 1}])
    end
  end
```

- [ ] **Step 2: Run the new tests to verify they fail**

Run: `with-rvm bundle exec rspec spec/domains/assistant/react_agent/delegates_spec.rb -e "generic delegate passback"`

Expected: 2 examples, 2 failures. Both fail because today's `remember_delegate_extras`/`remember_agent_extras` only forward `options`/`charts` by name — the `"table"` key never reaches the final envelope, so `reply` is missing the `"table"` entry (`expect(reply).to eq(...)` fails on the missing key).

- [ ] **Step 3: Implement the generalization in `Delegation`**

Replace the full contents of `app/domains/assistant/services/concerns/react_agent/delegation.rb` with:

```ruby
# frozen_string_literal: true

module Assistant
  class ReactAgent
    # Generic delegation routing behind the DELEGATES registry — see
    # docs/assistant/react-agent-feature.md §11.
    #
    # A delegate's reply carries a few reserved control keys (RESERVED_KEYS)
    # that the ReAct loop itself inspects — message/status feed the
    # Observation, error feeds FailureBreaker. Everything else in the reply
    # is opaque passback data: merged onto @delegate_extras here and
    # surfaced untouched on the turn's final envelope (see
    # ReactAgent#finalize) rather than cluttering the reasoning trail.
    #
    # Shared instance state (owned here, read by ReactAgent#finalize):
    #   @delegate_extras
    module Delegation
      extend ActiveSupport::Concern

      MAX_DEPTH_MESSAGE = "Delegation limit reached — answer with your own tools."
      RESERVED_KEYS = %i[message status error].freeze

      def delegate?(step)
        self.class.delegates.key?(step.action.to_sym)
      end

      def delegate(step)
        klass = self.class.delegates.fetch(step.action.to_sym)
        return delegate_to_agent(klass, step) if klass <= ReactAgent

        remember_delegate_extras(klass.new(chat: chat).call(step.action_input))
      end

      # Base delegate reply is symbol-keyed. Reserved keys go back into the
      # Observation; every other key is opaque passback data merged onto
      # @delegate_extras.
      def remember_delegate_extras(result)
        merge_delegate_extras!(result.except(*RESERVED_KEYS))
        result.slice(*RESERVED_KEYS).compact
      end

      # Recursive agent delegate: a nested ReactAgent on its own persisted
      # child chat (which the delegate's own step chat then nests under).
      # Its reply is a full envelope, string-keyed (parsed JSON). A
      # confirmation-status reply is returned as-is (raw, string-keyed) so
      # ReactAgent#drive's bubble check (see #delegate_confirmation?) can
      # recognize it — remember_agent_extras would otherwise squash it into
      # the symbol-keyed Observation shape before that check ever runs.
      def delegate_to_agent(klass, step)
        return {error: :max_depth_reached, message: MAX_DEPTH_MESSAGE} if depth >= MAX_DEPTH

        reply = delegate_agent(klass).delegate_call(delegate_query(step))
        return reply if delegate_confirmation?(reply)

        remember_agent_extras(reply)
      end

      def delegate_agent(klass)
        klass.new(chat: delegate_chat_for(klass), depth: depth + 1, root_chat: root_chat)
      end

      # Resolve-or-create, keyed by the delegate's class name — the same
      # reuse-for-continuity pattern as StepChat, one container per
      # delegate. The container never #asks; it holds the parent↔delegate
      # dialogue, the delegate's ai_session, and its StepAgent child.
      #
      # RubyLLM's before_save callback resolves a default model on any Chat
      # that doesn't have one — a real catalog/network lookup unless told
      # otherwise. This chat never asks anything itself, so the model is
      # never used, but it still must be told to skip that lookup, the same
      # way StepAgent's own `model MODEL, provider: PROVIDER,
      # assume_model_exists: true` declaration does.
      def delegate_chat_for(klass)
        chat.children.status_open.find_by(agent: klass.name) ||
          chat.children.create!(agent: klass.name, account: chat.account) do |delegate_chat|
            delegate_chat.assume_model_exists = true
            delegate_chat.model               = ReactAgent::MODEL
            delegate_chat.provider            = ReactAgent::PROVIDER
          end
      end

      def delegate_query(step)
        input = step.action_input
        input.is_a?(Hash) ? input["query"].to_s : input.to_s
      end

      # Agent-delegate reply is string-keyed (parsed JSON). Reserved keys go
      # back into the Observation as a symbol-keyed hash — matching every
      # other Observation shape, since FailureBreaker's
      # record_step_failure checks observation.key?(:error), so a
      # string-keyed hash here would silently defeat the breaker for
      # repeated agent-delegate failures. Every other key is opaque
      # passback data merged onto @delegate_extras.
      def remember_agent_extras(reply)
        merge_delegate_extras!(reply.except(*RESERVED_KEYS.map(&:to_s)).symbolize_keys)
        {message: reply["message"], status: reply["status"], error: reply["error"]}.compact
      end

      def merge_delegate_extras!(extras)
        @delegate_extras = (@delegate_extras || {}).merge(extras.compact)
      end

      # Agent-delegate replies are string-keyed (parsed JSON); tool
      # observations and self-contained delegate results are symbol-keyed,
      # so they can never false-positive here.
      def delegate_confirmation?(reply)
        reply.is_a?(Hash) && reply["status"] == "confirmation"
      end

      # The delegate asked staff something (its confirm gate or its
      # disambiguation guard). Persist WHICH delegate awaits the answer —
      # the same one-turn-sticky react_confirm slot the parent's own gate
      # uses — and end the turn with the delegate's envelope. See
      # Confirmation#resolve_delegate_pending for the answer routing.
      def bubble_delegate_confirmation(name, reply)
        chat.update!(ai_session: {"awaiting" => Confirmation::AWAITING, "react" => {"delegate" => name.to_s}})

        envelope(:confirmation, reply["message"], options: reply["options"])
      end

      # Drop every open agent-delegate container (cascades to their step
      # chats) — used when staff abandon a bubbled ask mid-flight.
      def close_delegate_chats!
        names = self.class.delegates.values.select { |klass| klass <= ReactAgent }.map(&:name)
        chat.children.status_open.where(agent: names).find_each(&:status_closed!)
      end
    end
  end
end
```

- [ ] **Step 4: Update `ReactAgent#envelope`/`#finalize`**

In `app/domains/assistant/services/react_agent.rb`, replace lines 221-234:

```ruby
    # Every ReactAgent reply is wrapped in the same {status, message, options,
    # charts} envelope Orchestrator's desk/dispatch/actor lanes store — see
    # docs/assistant/react-agent-feature.md §11/§12. `options`/`charts` are
    # only present when the caller passes them (disambiguation menu,
    # confirm-gate yes/no, or what an ask_desk call returned).
    def envelope(status, message, options: nil, charts: nil)
      {status: status, message: message, options: options, charts: charts}.compact.to_json
    end

    # Successful completion. When a turn delegated to ask_desk, Desk's choice
    # options and/or rendered charts ride along on the "done" envelope too.
    def finalize(text)
      envelope(:done, text, options: @delegate_options, charts: @delegate_charts)
    end
```

with:

```ruby
    # Every ReactAgent reply is wrapped in the same {status, message, ...}
    # envelope Orchestrator's desk/dispatch/actor lanes store — see
    # docs/assistant/react-agent-feature.md §11/§12. Extra fields (e.g.
    # `options`, `charts`) are only present when the caller passes them
    # (disambiguation menu, confirm-gate yes/no, or opaque passback data a
    # delegate call returned — see Delegation).
    def envelope(status, message, **fields)
      {status: status, message: message, **fields}.compact.to_json
    end

    # Successful completion. Any opaque passback data a delegated call
    # accumulated on @delegate_extras (see Delegation) rides along on the
    # "done" envelope too.
    def finalize(text)
      envelope(:done, text, **(@delegate_extras || {}))
    end
```

- [ ] **Step 5: Update the `Delegates::Base` contract comment**

In `app/domains/assistant/services/react_agent/delegates/base.rb`, replace lines 22-25:

```ruby
      #   #call(action_input) — returns a Hash with :message and :status
      #     (+ optional :options/:charts, surfaced on the turn's final
      #     envelope, and :error for the FailureBreaker).
```

with:

```ruby
      #   #call(action_input) — returns a Hash with :message and :status
      #     (+ optional :error, read by FailureBreaker). Any other key is
      #     opaque passback data, merged onto the turn's final envelope
      #     untouched — see Delegation::RESERVED_KEYS.
```

- [ ] **Step 6: Run the new tests to verify they pass**

Run: `with-rvm bundle exec rspec spec/domains/assistant/react_agent/delegates_spec.rb -e "generic delegate passback"`

Expected: 2 examples, 0 failures.

- [ ] **Step 7: Run the full delegates spec file to confirm no regressions**

Run: `with-rvm bundle exec rspec spec/domains/assistant/react_agent/delegates_spec.rb`

Expected: all examples green, including the pre-existing "carries options/charts through when the delegate finishes with them right after approval" example (`delegates_spec.rb:396`) — it must still pass unchanged, proving the generic mechanism reproduces the old named-field behavior.

- [ ] **Step 8: Run rubocop on the changed files**

Run: `with-rvm bundle exec rubocop app/domains/assistant/services/concerns/react_agent/delegation.rb app/domains/assistant/services/react_agent.rb app/domains/assistant/services/react_agent/delegates/base.rb spec/domains/assistant/react_agent/delegates_spec.rb`

Expected: no offenses. Fix any that appear before continuing.

- [ ] **Step 9: Commit**

```bash
git add app/domains/assistant/services/concerns/react_agent/delegation.rb \
        app/domains/assistant/services/react_agent.rb \
        app/domains/assistant/services/react_agent/delegates/base.rb \
        spec/domains/assistant/react_agent/delegates_spec.rb
git commit -m "refactor: generalize ReactAgent delegate passback beyond options/charts"
```

(Only run this step if the user has explicitly authorized committing during this session — otherwise stop and report the diff for review.)

---

### Task 2: Blanket-forward Desk's reply instead of naming options/charts

**Files:**
- Modify: `app/domains/assistant/services/react_agent/delegates/desk.rb`

**Interfaces:**
- Consumes: `Delegation::RESERVED_KEYS`/`#remember_delegate_extras` from Task 1 (already merged — no signature changes needed here, `Desk#call`'s return Hash just flows into the same `remember_delegate_extras` as before).
- Produces: `Delegates::Desk#call` still returns a `Hash` (contract-compatible with `Delegates::Base`), now built via `reply.symbolize_keys.compact` instead of a manual `{message:, status:, options:, charts:}.compact` literal.

- [ ] **Step 1: Update `Delegates::Desk`**

Replace the full contents of `app/domains/assistant/services/react_agent/delegates/desk.rb` with:

```ruby
# frozen_string_literal: true

module Assistant
  class ReactAgent
    module Delegates
      # The read-only desk assistant (Assistant::DeskAgent) as a delegate —
      # platform-FAQ and open-ended/multi-metric analytics requests. Desk
      # runs its own internal RubyLLM tool loop and returns a finished
      # structured reply; any extra keys beyond message/status (options,
      # charts, ...) ride along for the turn's final envelope untouched
      # (Delegation keeps them out of the reasoning trail).
      class Desk < Base
        DESCRIPTION = <<~DESC
          Delegate to the read-only desk assistant for platform help/FAQ
          questions (how a Care Connect feature works) or open-ended/multi-
          metric analytics and report requests (e.g. "how's today going?",
          "revenue this week vs last week", "top services by revenue"). It has
          its own tools and composes a full answer in one call — do not also
          call the count/summary tools yourself for the same request.
          Arguments: query: string — the question, in natural language.
        DESC
        ELICITATION = <<~EX
          Example — delegating an open-ended analytics question (free-text query, not structured args):
          Request: how's business been trending this month compared to last?
          {"thought": "Open-ended, multi-metric comparison — needs analysis, not a single tool.", "action": "ask_desk", "action_input": {"query": "How has business trended this month compared to last month?"}, "answer": ""}
          Observation: {"message": "Revenue is up 12% month-over-month, driven mainly by...", "status": "done"}
          {"thought": "Desk answered fully.", "action": "final_answer", "action_input": "", "answer": "Revenue is up 12% month-over-month, driven mainly by..."}
        EX

        def call(action_input)
          query    = query_from(action_input)
          desk     = DeskAgent.resolve_for(chat)
          baseline = desk.messages.maximum(:id).to_i
          reply    = desk.ask(query).content
          DeskAgent.attach_charts!(reply, desk: desk, since_id: baseline)

          reply.is_a?(Hash) ? reply.symbolize_keys.compact : {message: reply.to_s, status: "done"}
        end
      end
    end
  end
end
```

- [ ] **Step 2: Run the Desk-related examples to confirm no regressions**

Run: `with-rvm bundle exec rspec spec/domains/assistant/react_agent_flows_spec.rb -e "ask_desk"`

Expected: all examples green — including "wraps the final answer with Desk's options when Desk returns a choice menu" and "wraps the final answer with rendered charts when Desk's analyze call is chartable" (`react_agent_flows_spec.rb:347` and `:376`). These prove `reply.symbolize_keys.compact` reproduces the old explicit `options:`/`charts:` extraction exactly.

- [ ] **Step 3: Run the full flows spec and delegates spec together**

Run: `with-rvm bundle exec rspec spec/domains/assistant/react_agent_flows_spec.rb spec/domains/assistant/react_agent/delegates_spec.rb`

Expected: all examples green.

- [ ] **Step 4: Run rubocop on the changed file**

Run: `with-rvm bundle exec rubocop app/domains/assistant/services/react_agent/delegates/desk.rb`

Expected: no offenses. Fix any that appear before continuing.

- [ ] **Step 5: Commit**

```bash
git add app/domains/assistant/services/react_agent/delegates/desk.rb
git commit -m "refactor: blanket-forward Desk's reply instead of naming options/charts"
```

(Only run this step if the user has explicitly authorized committing during this session — otherwise stop and report the diff for review.)

---

### Task 3: Update the react-agent-feature.md documentation

**Files:**
- Modify: `docs/assistant/react-agent-feature.md` (§11.1 around line 929-936, §12 around line 1142-1147)

**Interfaces:**
- Consumes: nothing (documentation only, no code interfaces).
- Produces: nothing (documentation only).

- [ ] **Step 1: Update §11.1's `Delegates::Base` contract description**

In `docs/assistant/react-agent-feature.md`, replace:

```markdown
- `#call(action_input)` — returns a Hash with `:message` and `:status`
  (+ optional `:options`/`:charts`, tracked separately and surfaced once on
  the turn's final envelope — see §12 — rather than cluttering the
  reasoning trail; and `:error`, read by `FailureBreaker#record_step_failure`
  so repeated identical delegate failures still trip the breaker, §9.2).
  `Delegation#remember_delegate_extras` is the one place that trims a
  `Base` delegate's reply down to `{message:, status:, error:}.compact` for
  the Observation while stashing `options`/`charts` on instance state.
```

with:

```markdown
- `#call(action_input)` — returns a Hash with `:message` and `:status`
  (+ optional `:error`, read by `FailureBreaker#record_step_failure` so
  repeated identical delegate failures still trip the breaker, §9.2). Any
  other key in the returned Hash is opaque passback data — surfaced
  untouched on the turn's final envelope (see §12) rather than cluttering
  the reasoning trail.
  `Delegation#remember_delegate_extras` is the one place that trims a
  `Base` delegate's reply down to `{message:, status:, error:}.compact` for
  the Observation while merging every other key onto `@delegate_extras`.
```

- [ ] **Step 2: Update §12's envelope description and table row**

Replace:

```markdown
`ReactAgent#envelope(status, message, options: nil, charts: nil)` is now the
single choke point every terminal return in `react_agent.rb` goes through:
```

with:

```markdown
`ReactAgent#envelope(status, message, **fields)` is now the single choke
point every terminal return in `react_agent.rb` goes through — a generic
keyword splat rather than named `options:`/`charts:` params, so any
delegate can surface a new envelope field without changing `envelope`'s
signature (see §11.1's `Delegation#remember_delegate_extras`/
`#remember_agent_extras` and `@delegate_extras`):
```

Then, in the table immediately below, replace this row:

```markdown
| successful `final_answer` | `{status: "done", message:}` (+ `options`/`charts` if `ask_desk` returned some) | `finalize` |
```

with:

```markdown
| successful `final_answer` | `{status: "done", message:}` (+ any opaque passback data a delegate call accumulated on `@delegate_extras` — `options`/`charts` today via `ask_desk`) | `finalize` |
```

- [ ] **Step 3: Verify the doc matches the code**

This doc file isn't loaded by any spec, so there's no command to run. Instead, re-read `delegation.rb`'s `RESERVED_KEYS`/`remember_delegate_extras`/`remember_agent_extras` and `react_agent.rb`'s `envelope`/`finalize` (as landed in Task 1) side-by-side with the §11.1/§12 text above, and confirm the prose matches the actual method names, constant name, and behavior — no drift between doc and code.

- [ ] **Step 4: Commit**

```bash
git add docs/assistant/react-agent-feature.md
git commit -m "docs: describe the generic delegate passback mechanism in react-agent-feature.md"
```

(Only run this step if the user has explicitly authorized committing during this session — otherwise stop and report the diff for review.)
