# ReactAgent Recursive Delegate Plugin System — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A plugin registry for `Assistant::ReactAgent` where adding a sub-agent = one class + one `DELEGATES` entry — self-contained delegates (Desk) and recursive `ReactAgent`-subclass delegates with per-write confirmation bubbling and a hard depth limit.

**Architecture:** Spec: `docs/superpowers/specs/2026-07-03-react-agent-delegate-plugin-design.md`. Slice 1 generalizes today's hard-wired `ask_desk` into a `DELEGATES` registry + `Delegates::Base` contract with prompt auto-generation. Slice 2 makes `ReactAgent` subclass-configurable (toolbox/delegates/step agent behind class methods) so a delegate IS a nested `ReactAgent` on its own child chat; its existing per-chat confirm gate is the suspend primitive — `:confirmation` envelopes bubble up to staff, answers route back down, `MAX_DEPTH = 2` bounds recursion, aborts stay root-scoped.

**Tech Stack:** Rails, ros-apartment multi-tenant, RSpec (deterministic `Chat#ask` stubs; VCR only for pre-existing live flows), dry-initializer `option`s, RubyLLM 1.14.1.

## Global Constraints

- **Root prompt byte-identical:** `Assistant::ReactAgent::Prompt.build` output must not change by a single byte (existing VCR-recorded model behavior depends on it). Verified by diffing against a baseline captured before any change (Task 1 Step 1) and re-checked in Tasks 1, 2, and 6.
- **Existing behavior frozen:** the flows spec `spec/domains/assistant/react_agent_flows_spec.rb` (886 lines, incl. the "ask_desk delegation" block and live VCR analytics flows) must stay green on **unchanged cassettes** throughout.
- `MAX_DEPTH = 2` — root agent is depth 0; delegation is refused when `depth >= MAX_DEPTH` with `{error: :max_depth_reached, message: "Delegation limit reached — answer with your own tools."}`.
- Delegate pending state reuses the existing `ai_session` `react_confirm` slot with one extra `"delegate"` key. **No schema changes.**
- Delegates are routed at the head of `act`, **outside** the `transaction(requires_new: true)` block.
- `Interrupt#abort_cache_key` derives from `root_chat` so one abort kills the whole tree.
- Ruby commands run through RVM: prefix with `with-rvm` (`~/bin/with-rvm` if not on PATH). Prefer `rtk` command prefix (e.g. `rtk git add …`, `rtk proxy with-rvm bundle exec rspec …`).
- Freeze constant values. Prefer symbols for hash-structure defaults. Match existing style (aligned `=`, endless class methods like `def self.read? = false`).
- Commit messages use gitmoji (see repo convention), no Co-Authored-By trailer.

## File Structure

| File | Responsibility |
|---|---|
| `app/domains/assistant/services/react_agent/delegates/base.rb` (new) | Self-contained delegate contract (`DESCRIPTION`, `#call`) |
| `app/domains/assistant/services/react_agent/delegates/desk.rb` (new) | Desk as a delegate (verbatim `ask_desk` body) |
| `app/domains/assistant/services/concerns/react_agent/delegation.rb` (new) | Registry routing: both delegate kinds, depth guard, confirmation bubbling, chain cleanup |
| `app/domains/assistant/services/concerns/react_agent/desk_delegation.rb` (**deleted**) | superseded by the three files above |
| `app/domains/assistant/services/react_agent.rb` | registry, class-method config surface, `depth`/`root_chat` options, `delegate_call`, drive bubble hook |
| `app/domains/assistant/services/react_agent/prompt.rb` | `delegate_descriptions` generation; parameterized helpers |
| `app/domains/assistant/services/react_agent/step_turn.rb` | `actions:` kwarg (per-agent action list) |
| `app/domains/assistant/services/react_agent/step_schema.rb` | enum from `ReactAgent.actions` |
| `app/domains/assistant/services/concerns/react_agent/step_chat.rb` | `step_agent_class` indirection |
| `app/domains/assistant/services/concerns/react_agent/confirmation.rb` | delegate branch in `resolve_pending` |
| `app/domains/assistant/services/concerns/react_agent/interrupt.rb` | root-scoped abort key |
| `spec/domains/assistant/react_agent/delegates_spec.rb` (new) | plugin-surface + recursion coverage (deterministic, no cassettes) |
| `docs/assistant/react-agent-feature.md`, `app/domains/assistant/ARCHITECTURE.md` | docs (Task 5) |

Verified facts the implementer can rely on (checked against current code):
- `Assistant::Chat` supports arbitrary parent/child nesting (`parent_id`); `status_closed!` cascades to open children via `close_children_chats` (one level per close, recursively through each child's own callback). `Chat.create!` needs no AI model (acts_as_chat `belongs_to … optional: true` — `ReactChatJob` already does `Chat.create!(account: account)`).
- Constant lookup like `Assistant::ReactAgent::AWAITING` resolves through included modules (`Confirmation`), so existing specs keep working.
- The flows spec stubs LLM turns with `allow_any_instance_of(Assistant::Chat).to receive(:ask)` — sequential `.and_return(a, b, …)` or a block with a queue. Nested agents' step chats are also `Assistant::Chat`s, so ONE stub serves every level; calls interleave deterministically.

---

### Task 1: Plugin surface — registry, `Delegates::Base`, Desk migration, prompt generation

**Files:**
- Create: `app/domains/assistant/services/react_agent/delegates/base.rb`
- Create: `app/domains/assistant/services/react_agent/delegates/desk.rb`
- Create: `app/domains/assistant/services/concerns/react_agent/delegation.rb`
- Delete: `app/domains/assistant/services/concerns/react_agent/desk_delegation.rb`
- Modify: `app/domains/assistant/services/react_agent.rb`
- Modify: `app/domains/assistant/services/react_agent/prompt.rb`
- Test: `spec/domains/assistant/react_agent/delegates_spec.rb` (new)

**Interfaces:**
- Consumes: existing `DeskAgent.resolve_for(chat)` / `.attach_charts!(reply, desk:, since_id:)`; `ReactAgent#envelope`, `#finalize`.
- Produces (later tasks rely on these exact names): `ReactAgent::DELEGATES` (frozen hash, `Symbol => Class`); `Delegates::Base#initialize(chat:)`, `#call(action_input)` → Hash with `:message`/`:status` (+ optional `:options`/`:charts`/`:error`); `Delegation#delegate?(step)`, `#delegate(step)`, `#remember_delegate_extras(result)`; `Prompt.delegate_descriptions(delegates = DELEGATES)`; ivars `@delegate_options`/`@delegate_charts` read by `finalize`.

- [ ] **Step 1: Capture the prompt baseline (BEFORE any code change)**

```bash
~/bin/with-rvm bin/rails runner 'print Assistant::ReactAgent::Prompt.build' > tmp/prompt_baseline.txt
wc -c tmp/prompt_baseline.txt
```

Expected: a few KB written. `tmp/` is gitignored; this file is the byte-identity oracle for Tasks 1, 2, 6.

- [ ] **Step 2: Write the failing tests**

Create `spec/domains/assistant/react_agent/delegates_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe "ReactAgent delegate plugin surface" do
  describe "DELEGATES registry" do
    it "maps ask_desk to the Desk delegate" do
      expect(Assistant::ReactAgent::DELEGATES).to eq(ask_desk: Assistant::ReactAgent::Delegates::Desk)
    end

    it "is frozen" do
      expect(Assistant::ReactAgent::DELEGATES).to be_frozen
    end
  end

  describe "Prompt.delegate_descriptions" do
    it "renders one '### <name>' section per registry entry from its DESCRIPTION" do
      section = Assistant::ReactAgent::Prompt.delegate_descriptions

      expect(section).to start_with("### ask_desk\n")
      expect(section).to include("Delegate to the read-only desk assistant")
      expect(section).to include("Arguments: query: string — the question, in natural language.")
    end

    it "keeps the built prompt carrying the generated section" do
      expect(Assistant::ReactAgent::Prompt.build)
        .to include(Assistant::ReactAgent::Prompt.delegate_descriptions)
    end
  end

  describe "Delegates::Base contract" do
    it "exposes DESCRIPTION via .description" do
      klass = Class.new(Assistant::ReactAgent::Delegates::Base)
      klass.const_set(:DESCRIPTION, "Does things. Arguments: query: string.")

      expect(klass.description).to eq("Does things. Arguments: query: string.")
    end

    it "raises NotImplementedError from Base#call" do
      base = Assistant::ReactAgent::Delegates::Base.new(chat: build(:assistant_chat))

      expect { base.call({}) }.to raise_error(NotImplementedError)
    end
  end
end
```

- [ ] **Step 3: Run to verify failure**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/react_agent/delegates_spec.rb
```

Expected: FAIL — `uninitialized constant Assistant::ReactAgent::Delegates` and `undefined method 'delegate_descriptions'`.

- [ ] **Step 4: Create `app/domains/assistant/services/react_agent/delegates/base.rb`**

```ruby
# frozen_string_literal: true

module Assistant
  class ReactAgent
    module Delegates
      # A delegate is a sub-agent the ReAct loop can hand a step to — the
      # standard "sub-agent as tool" pattern behind the ReactAgent::DELEGATES
      # registry (see docs/assistant/react-agent-feature.md §11). Two kinds
      # of registry entry exist:
      #
      #   Delegates::Base subclasses — self-contained: one #call runs their
      #     own internal loop and returns a finished reply (Desk). They
      #     bypass the confirm gate, so they MUST NOT write.
      #   ReactAgent subclasses — recursive agent delegates with their own
      #     toolbox/prompt, entered via #delegate_call (see Delegation).
      #
      # Contract per Base subclass:
      #   DESCRIPTION — frozen heredoc; becomes the "### <name>" prompt
      #     section (include an "Arguments:" line).
      #   #call(action_input) — returns a Hash with :message and :status
      #     (+ optional :options/:charts, surfaced on the turn's final
      #     envelope, and :error for the FailureBreaker).
      #
      # Delegates run OUTSIDE act's write transaction — they drive their own
      # LLM calls; never hold a DB savepoint across one.
      class Base
        def self.description = self::DESCRIPTION

        attr_reader :chat

        def initialize(chat:)
          @chat = chat
        end

        def call(_action_input)
          raise NotImplementedError, "#{self.class.name} must implement #call"
        end

        private

        def query_from(action_input)
          action_input.is_a?(Hash) ? action_input["query"].to_s : action_input.to_s
        end
      end
    end
  end
end
```

- [ ] **Step 5: Create `app/domains/assistant/services/react_agent/delegates/desk.rb`**

The `#call` body is `DeskDelegation#ask_desk` moved verbatim; `DESCRIPTION` is the prompt's current `### ask_desk` body **byte-for-byte** (line breaks included — do not rewrap).

```ruby
# frozen_string_literal: true

module Assistant
  class ReactAgent
    module Delegates
      # The read-only desk assistant (Assistant::DeskAgent) as a delegate —
      # platform-FAQ and open-ended/multi-metric analytics requests. Desk
      # runs its own internal RubyLLM tool loop and returns a finished
      # structured reply; options/charts ride along for the turn's final
      # envelope (Delegation keeps them out of the reasoning trail).
      class Desk < Base
        DESCRIPTION = <<~DESC.freeze
          Delegate to the read-only desk assistant for platform help/FAQ
          questions (how a Care Connect feature works) or open-ended/multi-
          metric analytics and report requests (e.g. "how's today going?",
          "revenue this week vs last week", "top services by revenue"). It has
          its own tools and composes a full answer in one call — do not also
          call the count/summary tools yourself for the same request.
          Arguments: query: string — the question, in natural language.
        DESC

        def call(action_input)
          query    = query_from(action_input)
          desk     = DeskAgent.resolve_for(chat)
          baseline = desk.messages.maximum(:id).to_i
          reply    = desk.ask(query).content
          DeskAgent.attach_charts!(reply, desk: desk, since_id: baseline)

          {
            message: reply["message"],
            status: reply["status"],
            options: reply.is_a?(Hash) ? reply["options"] : nil,
            charts: reply.is_a?(Hash) ? reply["charts"] : nil
          }.compact
        end
      end
    end
  end
end
```

- [ ] **Step 6: Create `app/domains/assistant/services/concerns/react_agent/delegation.rb`**

(Task 1 handles only the self-contained kind; Task 3 extends this file for agent delegates.)

```ruby
# frozen_string_literal: true

module Assistant
  class ReactAgent
    # Generic delegation routing behind the DELEGATES registry — see
    # docs/assistant/react-agent-feature.md §11.
    #
    # Only message/status/error go back into the reasoning trail as the
    # Observation; options/charts are tracked here and surface once on the
    # turn's final envelope (they'd be noise in the trail).
    #
    # Shared instance state (owned here, read by ReactAgent#finalize):
    #   @delegate_options, @delegate_charts
    module Delegation
      extend ActiveSupport::Concern

      def delegate?(step)
        DELEGATES.key?(step.action.to_sym)
      end

      def delegate(step)
        klass = DELEGATES.fetch(step.action.to_sym)

        remember_delegate_extras(klass.new(chat: chat).call(step.action_input))
      end

      def remember_delegate_extras(result)
        @delegate_options = result[:options] if result[:options].present?
        @delegate_charts  = result[:charts] if result[:charts].present?

        result.slice(:message, :status, :error).compact
      end
    end
  end
end
```

- [ ] **Step 7: Delete the old concern and rewire `react_agent.rb`**

```bash
rm app/domains/assistant/services/concerns/react_agent/desk_delegation.rb
```

In `app/domains/assistant/services/react_agent.rb` make exactly these edits:

7a. Header comment code-map: replace the line pair

```ruby
  #   concerns/react_agent/desk_delegation.rb       §11 — the ask_desk action
```

with

```ruby
  #   react_agent/delegates/*.rb                    §11 — delegate registry
  #                                                 entries (Desk, …)
  #   concerns/react_agent/delegation.rb            §11 — DELEGATES routing
```

7b. `include DeskDelegation` → `include Delegation`.

7c. Delete the line `ASK_DESK     = "ask_desk"` and fix the alignment of the remaining `FINAL_ANSWER = "final_answer"`.

7d. After the `TOOLBOX = ToolRegistry::TOOL_CLASSES` line, add:

```ruby
    # Delegation registry — sub-agents the loop can hand a step to. Two
    # kinds of entry: Delegates::Base subclasses (self-contained, e.g.
    # Desk) and ReactAgent subclasses (recursive agent delegates).
    # Adding an agent = one class + one entry here.
    DELEGATES = {ask_desk: Delegates::Desk}.freeze
```

7e. Replace the `ACTIONS` line with (same resulting value — `ask_desk` keeps its position before `final_answer`):

```ruby
    ACTIONS = (TOOLBOX.keys.map(&:to_s) + DELEGATES.keys.map(&:to_s) + [FINAL_ANSWER]).freeze
```

7f. In `act`, replace

```ruby
      return ask_desk(step.action_input) if step.action == ASK_DESK
```

with

```ruby
      return delegate(step) if delegate?(step)
```

7g. In `finalize`, replace `@desk_options`/`@desk_charts`:

```ruby
    def finalize(text)
      envelope(:done, text, options: @delegate_options, charts: @delegate_charts)
    end
```

- [ ] **Step 8: Generate the prompt section in `react_agent/prompt.rb`**

8a. Replace the hand-written block (everything from `### ask_desk` through `Arguments: query: string — the question, in natural language.`, keeping the blank lines above and below) with a single interpolation, so the region reads:

```
          ## Tools

          #{tool_descriptions}

          #{delegate_descriptions}

          ## Code identification
```

8b. Below `tool_descriptions`, add:

```ruby
      # Derived from the registry so the prompt stays in sync — same pattern
      # as #tool_descriptions. DESCRIPTION text is owned by each delegate.
      def delegate_descriptions(delegates = DELEGATES)
        delegates.map { |name, klass| "### #{name}\n#{klass.description.strip}" }.join("\n\n")
      end
```

- [ ] **Step 9: Verify — new spec, byte-identity, existing contract**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/react_agent/delegates_spec.rb
~/bin/with-rvm bin/rails runner 'print Assistant::ReactAgent::Prompt.build' > tmp/prompt_after.txt
diff tmp/prompt_baseline.txt tmp/prompt_after.txt && echo PROMPT_IDENTICAL
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/react_agent_flows_spec.rb
```

Expected: delegates spec PASS; `PROMPT_IDENTICAL` printed (empty diff); flows spec green with **no cassette changes** (`rtk git status` shows no modified files under `spec/cassettes/`). If the diff is non-empty, fix `DESCRIPTION`/interpolation — do not touch the baseline.

- [ ] **Step 10: Rubocop + commit**

```bash
rtk proxy with-rvm bundle exec rubocop app/domains/assistant/services/react_agent.rb app/domains/assistant/services/react_agent/prompt.rb app/domains/assistant/services/react_agent/delegates spec/domains/assistant/react_agent/delegates_spec.rb app/domains/assistant/services/concerns/react_agent/delegation.rb
rtk git add -A && rtk git commit -m "♻️ Generalize ask_desk into a DELEGATES plugin registry"
```

---

### Task 2: Subclass-configurable ReactAgent (pure refactor)

**Files:**
- Modify: `app/domains/assistant/services/react_agent.rb`
- Modify: `app/domains/assistant/services/react_agent/step_turn.rb`
- Modify: `app/domains/assistant/services/react_agent/step_schema.rb`
- Modify: `app/domains/assistant/services/react_agent/prompt.rb`
- Modify: `app/domains/assistant/services/concerns/react_agent/step_chat.rb`
- Modify: `app/domains/assistant/services/concerns/react_agent/confirmation.rb`
- Modify: `app/domains/assistant/services/concerns/react_agent/delegation.rb`
- Test: `spec/domains/assistant/react_agent/delegates_spec.rb` (extend)

**Interfaces:**
- Produces: class methods `ReactAgent.toolbox`, `.delegates`, `.step_agent`, `.actions` (derived, NOT memoized — test isolation with `stub_const` depends on that); `StepTurn.from(data, actions: ReactAgent.actions)`; `StepChat#step_agent_class`. The `ACTIONS` constant is **deleted**.
- Consumes: Task 1's `DELEGATES`.

- [ ] **Step 1: Write the failing test** (append to `delegates_spec.rb`)

```ruby
  describe "subclass configuration" do
    it "derives actions from the subclass's own toolbox and delegates" do
      subclass = Class.new(Assistant::ReactAgent)
      subclass.define_singleton_method(:toolbox) { {fake_tool: Assistant::Tools::ListQueue} }
      subclass.define_singleton_method(:delegates) { {} }

      expect(subclass.actions).to eq(%w[fake_tool final_answer])
    end

    it "keeps the root agent's action list unchanged" do
      expect(Assistant::ReactAgent.actions)
        .to eq(Assistant::ReactAgent::TOOLBOX.keys.map(&:to_s) + %w[ask_desk final_answer])
    end
  end
```

- [ ] **Step 2: Run to verify failure**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/react_agent/delegates_spec.rb
```

Expected: FAIL — `undefined method 'actions'`.

- [ ] **Step 3: Implement the configuration surface**

3a. `react_agent.rb` — delete the `ACTIONS = …` line added in Task 1 and, after the `DELEGATES` constant, add:

```ruby
    # Subclass configuration surface — a recursive agent delegate is a
    # ReactAgent subclass overriding these (plus its own StepAgent subclass
    # for instructions/model/schema). Root defaults return the constants
    # above, so root behavior is unchanged.
    class << self
      def toolbox    = TOOLBOX
      def delegates  = DELEGATES
      def step_agent = StepAgent

      # Derived (deliberately not memoized: specs swap DELEGATES with
      # stub_const, and a cached list would leak across examples).
      def actions
        (toolbox.keys.map(&:to_s) + delegates.keys.map(&:to_s) + [FINAL_ANSWER]).freeze
      end
    end
```

3b. `react_agent.rb` `act` — the toolbox lookup becomes:

```ruby
      tool_class = self.class.toolbox[step.action.to_sym]
```

3c. `react_agent.rb` `think` — pass the per-class action list:

```ruby
      StepTurn.from(response&.content, actions: self.class.actions)
```

3d. `step_turn.rb` — parameterize the enum check (default keeps `step_turn_spec.rb`'s direct `described_class.from(content)` calls working):

```ruby
      # Returns a StepTurn, or nil when the data is unparseable or names an
      # action outside the calling agent's action list.
      def self.from(data, actions: ReactAgent.actions)
        parsed = data.is_a?(Hash) ? data : JSON.parse(data.to_s)
        parsed = parsed.transform_keys(&:to_s)

        action = parsed["action"].to_s
        return nil unless actions.include?(action)
```

(rest of the method unchanged)

3e. `step_schema.rb` — the enum source becomes the derived list (same value as the old constant):

```ruby
      string :action,
        enum: ReactAgent.actions,
        description: "The tool to call next, or final_answer when done"
```

3f. `prompt.rb` — in `build`, the action list line becomes:

```ruby
          - action:        one of #{ReactAgent.actions.join(", ")}
```

and `tool_descriptions` gains a parameter for future specialist prompts:

```ruby
      def tool_descriptions(toolbox = TOOLBOX)
        toolbox.map do |name, klass|
```

(rest unchanged)

3g. `confirmation.rb` — `gated?` and `restore_step` use the per-class config:

```ruby
      def gated?(step)
        tool_class = self.class.toolbox[step.action.to_sym]
        tool_class ? tool_class.write? && !tool_class.trusted? : false
      end
```

```ruby
      def restore_step(raw)
        return nil unless raw.is_a?(Hash)

        StepTurn.from(raw, actions: self.class.actions)
      end
```

3h. `delegation.rb` — registry reads go through the class method:

```ruby
      def delegate?(step)
        self.class.delegates.key?(step.action.to_sym)
      end

      def delegate(step)
        klass = self.class.delegates.fetch(step.action.to_sym)

        remember_delegate_extras(klass.new(chat: chat).call(step.action_input))
      end
```

3i. `step_chat.rb` — indirect the agent class (root value identical, so the flows spec's `step_child` helper querying `agent: "Assistant::ReactAgent::StepAgent"` still matches):

```ruby
      def step_chat
        @step_chat ||= pending_step_chat || step_agent_class.create_agent!(parent: chat)
      end

      def pending_step_chat
        id = chat.children.status_open.where(agent: step_agent_class.name).ids.first
        step_agent_class.find(id) if id.present?
      end

      # Close the open StepAgent child, if any — the next #step_chat call
      # starts a fresh reasoning trail. A no-op when nothing is open.
      def close_step_chat!
        chat.children.status_open.where(agent: step_agent_class.name).find_each(&:status_closed!)
      end

      def step_agent_class
        self.class.step_agent
      end
```

- [ ] **Step 4: Verify — pure refactor, everything green, prompt still byte-identical**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/react_agent/delegates_spec.rb spec/domains/assistant/react_agent/step_turn_spec.rb spec/domains/assistant/react_agent/interrupt_spec.rb
~/bin/with-rvm bin/rails runner 'print Assistant::ReactAgent::Prompt.build' > tmp/prompt_after.txt
diff tmp/prompt_baseline.txt tmp/prompt_after.txt && echo PROMPT_IDENTICAL
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/react_agent_flows_spec.rb
```

Expected: all PASS, `PROMPT_IDENTICAL`, no cassette diffs.

- [ ] **Step 5: Rubocop + commit**

```bash
rtk proxy with-rvm bundle exec rubocop app/domains/assistant/services/react_agent.rb app/domains/assistant/services/react_agent/step_turn.rb app/domains/assistant/services/react_agent/step_schema.rb app/domains/assistant/services/react_agent/prompt.rb app/domains/assistant/services/concerns/react_agent/step_chat.rb app/domains/assistant/services/concerns/react_agent/confirmation.rb app/domains/assistant/services/concerns/react_agent/delegation.rb
rtk git add -A && rtk git commit -m "♻️ Make ReactAgent subclass-configurable (toolbox, delegates, step agent, actions)"
```

---

### Task 3: Recursive agent delegates — `delegate_call`, depth limit, root-scoped abort key

**Files:**
- Modify: `app/domains/assistant/services/react_agent.rb`
- Modify: `app/domains/assistant/services/concerns/react_agent/delegation.rb`
- Modify: `app/domains/assistant/services/concerns/react_agent/interrupt.rb`
- Test: `spec/domains/assistant/react_agent/delegates_spec.rb` (extend)

**Interfaces:**
- Produces: `ReactAgent::MAX_DEPTH = 2`; `option :depth` (default 0), `option :root_chat` (default `chat`); `ReactAgent.description`; `#delegate_call(message)` → parsed envelope Hash (string keys); `Delegation#delegate_to_agent(klass, step)`, `#delegate_agent(klass)`, `#delegate_chat_for(klass)`, `#delegate_query(step)`, `#remember_agent_extras(reply)`, `Delegation::MAX_DEPTH_MESSAGE`.
- Consumes: Task 2's class-method surface.
- Note for Task 4: agent-delegate replies are **string-keyed** (parsed JSON); self-contained delegate observations are symbol-keyed. Task 4's `delegate_confirmation?` relies on string keys.

- [ ] **Step 1: Write the failing tests** (append to `delegates_spec.rb`; also add these helpers inside the top-level `RSpec.describe` block)

```ruby
  # ---------------------------------------------------------------------
  # Deterministic harness for recursive delegates (mirrors the flows
  # spec's conventions). ONE any_instance stub serves every chat level —
  # parent and nested step chats interleave their asks deterministically.
  # ---------------------------------------------------------------------

  def step_response(action, input)
    instance_double(
      "RubyLLM::Message",
      content: {"thought" => "next", "action" => action, "action_input" => input.to_json, "answer" => ""}
    )
  end

  def final_answer_response(text)
    instance_double(
      "RubyLLM::Message",
      content: {"thought" => "", "action" => "final_answer", "action_input" => "", "answer" => text}
    )
  end

  # Returns the array of prompts asked so far (grows as the loop runs).
  def stub_asks(*responses)
    queue   = responses.flatten
    prompts = []
    allow_any_instance_of(Assistant::Chat).to receive(:ask) do |_instance, prompt|
      prompts << prompt
      queue.shift
    end
    prompts
  end

  def fake_tool_class(write: false, &body)
    Class.new(Assistant::Tools::Base) do
      define_singleton_method(:write?) { write }
      define_method(:call, &body)
    end
  end

  # A ReactAgent subclass with a scoped toolbox, registered under `name`
  # so Chat#agent (a class-name string column) round-trips.
  def fake_agent_class(name, toolbox:)
    klass = Class.new(Assistant::ReactAgent)
    klass.const_set(:DESCRIPTION, "Fake specialist. Arguments: query: string.")
    klass.define_singleton_method(:toolbox) { toolbox }
    klass.define_singleton_method(:delegates) { {} }
    stub_const(name, klass)
    klass
  end

  def last_payload
    JSON.parse(chat.reload.messages.where(role: "assistant").last.content)
  end
```

with `let(:chat) { create(:assistant_chat) }` and `def call_agent(message)` exactly as in the flows spec:

```ruby
  let(:chat) { create(:assistant_chat) }

  def call_agent(message)
    Assistant::ReactAgent.new(chat: chat).call(message: message)
    chat.reload.messages.where(role: "assistant").last.content
  end
```

Then the examples:

```ruby
  describe "recursive agent delegates" do
    let(:lookups) { [] }
    let(:read_tool) do
      log = lookups
      fake_tool_class { |args| log << args; {found: "C1", name: "Bob"} }
    end
    let(:fake_agent) { fake_agent_class("FakeSpecialist", toolbox: {fake_lookup: read_tool}) }

    before do
      stub_const("Assistant::ReactAgent::DELEGATES", {ask_fake: fake_agent})
    end

    it "runs the delegate loop on a nested child chat and feeds its answer back as the observation" do
      prompts = stub_asks(
        step_response("ask_fake", {query: "who is Bob?"}),      # parent think
        step_response("fake_lookup", {"q" => "Bob"}),           # delegate think
        final_answer_response("Bob is C1."),                    # delegate finishes
        final_answer_response("Found him: Bob (C1).")           # parent finishes
      )

      reply = call_agent("who is Bob?")

      expect(JSON.parse(reply)).to eq("status" => "done", "message" => "Found him: Bob (C1).")
      expect(lookups).to eq([{"q" => "Bob"}])
      # The delegate's finished envelope came back as the parent's Observation.
      expect(prompts.last).to include("Bob is C1.").and include("Observation:")

      delegate_chat = chat.reload.children.find_by(agent: "FakeSpecialist")
      expect(delegate_chat).to be_present
      expect(delegate_chat.children.where(agent: "Assistant::ReactAgent::StepAgent")).to be_present
    end

    it "reuses the open delegate chat across turns" do
      stub_asks(
        step_response("ask_fake", {query: "who is Bob?"}),
        step_response("fake_lookup", {"q" => "Bob"}),
        final_answer_response("Bob is C1."),
        final_answer_response("Found him."),
        step_response("ask_fake", {query: "and his email?"}),
        final_answer_response("bob@x.test"),
        final_answer_response("It's bob@x.test.")
      )
      allow(Assistant::DiscourseContinuity).to receive(:topic_shift?).and_return(false)
      allow(Assistant::DiscourseContinuity).to receive(:response_to?).and_return(true)

      call_agent("who is Bob?")
      first_delegate = chat.reload.children.find_by(agent: "FakeSpecialist")
      call_agent("and his email?")

      expect(chat.reload.children.where(agent: "FakeSpecialist").count).to eq(1)
      expect(chat.children.find_by(agent: "FakeSpecialist").id).to eq(first_delegate.id)
    end

    it "refuses delegation past MAX_DEPTH with a max_depth_reached observation" do
      delegate_chat = chat.children.create!(agent: "FakeSpecialist")
      fake_agent.define_singleton_method(:delegates) { {ask_fake: self} }
      agent = fake_agent.new(chat: delegate_chat, depth: Assistant::ReactAgent::MAX_DEPTH, root_chat: chat)

      prompts = stub_asks(
        step_response("ask_fake", {query: "go deeper"}),
        final_answer_response("Handled it myself.")
      )

      reply = agent.delegate_call("go deeper")

      expect(reply).to eq("status" => "done", "message" => "Handled it myself.")
      expect(prompts.last).to include("max_depth_reached")
        .and include("Delegation limit reached — answer with your own tools.")
      # No deeper container was created under the depth-limited agent's chat.
      expect(delegate_chat.children.where(agent: "FakeSpecialist")).to be_empty
    end
  end
```

- [ ] **Step 2: Run to verify failure**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/react_agent/delegates_spec.rb
```

Expected: FAIL — `NoMethodError` (`delegate_call`, `MAX_DEPTH`) and/or the delegate treated via `Delegates::Base#initialize` (arity error).

- [ ] **Step 3: Implement**

3a. `react_agent.rb` — after `REPEAT_FAILURE_LIMIT`, add (keep `=` alignment):

```ruby
    # Hard recursion ceiling — the root agent runs at depth 0, its
    # delegates at depth 1, theirs at depth 2. At MAX_DEPTH delegation is
    # refused (see Delegation) so a delegate answers with its own tools.
    MAX_DEPTH            = 2
```

3b. In the `class << self` block, add (subclasses declare `DESCRIPTION`; the root class never appears in a registry so never resolves it):

```ruby
      def description = self::DESCRIPTION
```

3c. After `option :max_iterations…`, add:

```ruby
    option :depth, default: -> { 0 }
    option :root_chat, default: -> { chat }
```

3d. Add the nested entry point, right after `call` (public section):

```ruby
    # Nested entry point — the parent loop is the "user" (see Delegation).
    # Same turn skeleton as #call minus the root-only concerns (reset
    # handling, discourse continuity, session-start detection stays because
    # the disambiguation guard needs it), and the reply envelope comes back
    # to the caller as a parsed Hash. Raises AbortError through to the
    # parent's own rescue — an abort must stop the whole tree.
    def delegate_call(message)
      chat.add_message(role: :user, content: message)
      consume_disambig_flag!
      @session_start = session_start?(message)

      answer = pending_confirmation? ? resolve_pending(message) : react_loop(message)

      chat.add_message(role: :assistant, content: answer)
      JSON.parse(answer)
    end
```

3e. `interrupt.rb` — the key derives from the root chat (root agents: `root_chat` defaults to `chat`, so the key is unchanged):

```ruby
      def abort_cache_key
        root_chat.to_gid(abort: :react_agent).to_param
      end
```

3f. `delegation.rb` — dispatch by registry-entry kind and add the agent path:

```ruby
    module Delegation
      extend ActiveSupport::Concern

      MAX_DEPTH_MESSAGE = "Delegation limit reached — answer with your own tools."

      def delegate?(step)
        self.class.delegates.key?(step.action.to_sym)
      end

      def delegate(step)
        klass = self.class.delegates.fetch(step.action.to_sym)
        return delegate_to_agent(klass, step) if klass <= ReactAgent

        remember_delegate_extras(klass.new(chat: chat).call(step.action_input))
      end

      def remember_delegate_extras(result)
        @delegate_options = result[:options] if result[:options].present?
        @delegate_charts  = result[:charts] if result[:charts].present?

        result.slice(:message, :status, :error).compact
      end

      # Recursive agent delegate: a nested ReactAgent on its own persisted
      # child chat (which the delegate's own step chat then nests under).
      # Its reply is a full envelope, string-keyed (parsed JSON).
      def delegate_to_agent(klass, step)
        return {error: :max_depth_reached, message: MAX_DEPTH_MESSAGE} if depth >= MAX_DEPTH

        remember_agent_extras(delegate_agent(klass).delegate_call(delegate_query(step)))
      end

      def delegate_agent(klass)
        klass.new(chat: delegate_chat_for(klass), depth: depth + 1, root_chat: root_chat)
      end

      # Resolve-or-create, keyed by the delegate's class name — the same
      # reuse-for-continuity pattern as StepChat, one container per
      # delegate. The container never #asks; it holds the parent↔delegate
      # dialogue, the delegate's ai_session, and its StepAgent child.
      def delegate_chat_for(klass)
        chat.children.status_open.find_by(agent: klass.name) ||
          chat.children.create!(agent: klass.name, account: chat.account)
      end

      def delegate_query(step)
        input = step.action_input
        input.is_a?(Hash) ? input["query"].to_s : input.to_s
      end

      def remember_agent_extras(reply)
        @delegate_options = reply["options"] if reply["options"].present?
        @delegate_charts  = reply["charts"] if reply["charts"].present?

        reply.slice("message", "status", "error").compact
      end
    end
```

- [ ] **Step 4: Run the tests**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/react_agent/delegates_spec.rb spec/domains/assistant/react_agent_flows_spec.rb
```

Expected: all PASS (flows spec proves the Desk path and root behavior are untouched).

- [ ] **Step 5: Rubocop + commit**

```bash
rtk proxy with-rvm bundle exec rubocop app/domains/assistant/services/react_agent.rb app/domains/assistant/services/concerns/react_agent/delegation.rb app/domains/assistant/services/concerns/react_agent/interrupt.rb spec/domains/assistant/react_agent/delegates_spec.rb
rtk git add -A && rtk git commit -m "✨ Recursive agent delegates: delegate_call, MAX_DEPTH guard, root-scoped abort key"
```

---

### Task 4: Confirmation bubbling up + answer routing down

**Files:**
- Modify: `app/domains/assistant/services/react_agent.rb` (drive hook)
- Modify: `app/domains/assistant/services/concerns/react_agent/delegation.rb`
- Modify: `app/domains/assistant/services/concerns/react_agent/confirmation.rb`
- Test: `spec/domains/assistant/react_agent/delegates_spec.rb` (extend)

**Interfaces:**
- Produces: `Delegation#delegate_confirmation?(reply)`, `#bubble_delegate_confirmation(name, reply)`, `#close_delegate_chats!`; `Confirmation#resolve_delegate_pending(name, message)`; pending shape `{"awaiting" => "react_confirm", "react" => {"delegate" => "<action name>"}}`.
- Consumes: Task 3's `delegate_agent`, `delegate_chat_for`; the delegate's own `Confirmation` machinery (`pending_confirmation?`, `resolve_pending`) which already persists on ITS chat.

- [ ] **Step 1: Write the failing tests** (append inside the `"recursive agent delegates"` describe; a second fake gets a **write** tool so its own gate fires)

```ruby
    describe "write confirmation bubbling" do
      let(:bookings) { [] }
      let(:write_tool) do
        log = bookings
        fake_tool_class(write: true) { |args| log << args; {booked: args["customer_code"]} }
      end
      let(:fake_agent) { fake_agent_class("FakeBooking", toolbox: {fake_book: write_tool}) }

      it "bubbles the delegate's confirm-gate ask to staff and executes on 'yes'" do
        stub_asks(
          step_response("ask_fake", {query: "book Bob"}),            # parent think
          step_response("fake_book", {"customer_code" => "CAAA"}),   # delegate think → gated
          final_answer_response("Booked CAAA."),                     # delegate resumes after yes
          final_answer_response("All booked.")                       # parent finishes
        )

        # Turn 1 — the delegate's own gate fires; staff sees ONE yes/no ask.
        reply1 = JSON.parse(call_agent("book Bob"))
        expect(reply1["status"]).to eq("confirmation")
        expect(reply1["message"]).to match(/confirm.*fake book.*CAAA/i)
        expect(reply1["options"]).to eq([{"label" => "Yes", "value" => "yes"}, {"label" => "No", "value" => "no"}])
        expect(bookings).to be_empty
        expect(chat.reload.ai_session).to eq(
          "awaiting" => "react_confirm", "react" => {"delegate" => "ask_fake"}
        )
        delegate_chat = chat.children.find_by(agent: "FakeBooking")
        expect(delegate_chat.ai_session["awaiting"]).to eq("react_confirm")

        # Turn 2 — 'yes' routes down; the delegate executes and its answer
        # feeds the parent loop.
        reply2 = JSON.parse(call_agent("yes"))
        expect(bookings).to eq([{"customer_code" => "CAAA"}])
        expect(reply2).to eq("status" => "done", "message" => "All booked.")
        expect(chat.reload.ai_session).to eq({})
      end

      it "routes 'no' down: the delegate cancels and nothing is written" do
        stub_asks(
          step_response("ask_fake", {query: "book Bob"}),
          step_response("fake_book", {"customer_code" => "CAAA"}),
          final_answer_response("Okay, no booking then.")            # parent narrates the abort observation
        )

        call_agent("book Bob")
        reply = JSON.parse(call_agent("no"))

        expect(bookings).to be_empty
        expect(reply["status"]).to eq("done")
        expect(reply["message"]).to eq("Okay, no booking then.")
      end

      it "treats a non-yes/no answer to a gate ask as a fresh request and drops the delegate chain" do
        stub_asks(
          step_response("ask_fake", {query: "book Bob"}),
          step_response("fake_book", {"customer_code" => "CAAA"}),
          final_answer_response("Sure — the queue is empty.")        # parent handles the new request
        )

        call_agent("book Bob")
        delegate_chat = chat.reload.children.find_by(agent: "FakeBooking")
        reply = JSON.parse(call_agent("actually, what's in the queue?"))

        expect(bookings).to be_empty
        expect(delegate_chat.reload.status_closed?).to be true
        expect(reply).to eq("status" => "done", "message" => "Sure — the queue is empty.")
      end

      it "forwards a menu pick when the delegate bubbled a non-gate confirmation (disambiguation-style)" do
        # A delegate can bubble a :confirmation that is NOT a confirm-gate
        # ask (its chat has no pending state) — e.g. its disambiguation
        # guard's menu. Producing that state deterministically through the
        # guard needs a full find_customer fixture dance, so this test
        # injects the menu reply at the delegate_call seam instead: turn 1
        # returns a canned menu envelope; turn 2 exercises the REAL routing
        # (delegate not gate-pending → forward the pick).
        allow_any_instance_of(Assistant::ReactAgent).to receive(:delegate_call).and_wrap_original do |original, message|
          if message == "which Bob?"
            {"status" => "confirmation", "message" => "Which one?\n1. Bob A\n2. Bob B",
             "options" => [{"label" => "Bob A", "value" => "1"}, {"label" => "Bob B", "value" => "2"}]}
          else
            original.call(message)
          end
        end
        stub_asks(
          step_response("ask_fake", {query: "which Bob?"}),          # parent think → delegate bubbles menu
          step_response("fake_book", {"customer_code" => "CAAA"}),   # delegate think on forwarded "1" → gated
          final_answer_response("unused")
        )

        reply1 = JSON.parse(call_agent("book Bob"))
        expect(reply1["status"]).to eq("confirmation")
        expect(reply1["options"].map { |o| o["label"] }).to eq(["Bob A", "Bob B"])

        # "1" is neither yes nor no, but the delegate is NOT gate-pending —
        # so it is forwarded as a plain continuation, and the delegate's
        # next reply (a real gate ask this time) bubbles again.
        reply2 = JSON.parse(call_agent("1"))
        expect(reply2["status"]).to eq("confirmation")
        expect(reply2["message"]).to match(/confirm.*fake book/i)
        expect(chat.reload.ai_session["react"]).to eq("delegate" => "ask_fake")
      end
    end
```

- [ ] **Step 2: Run to verify failure**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/react_agent/delegates_spec.rb
```

Expected: FAIL — turn 1 returns the delegate's confirmation envelope as a `done` observation narration instead of bubbling (no pending on the parent), `resolve_pending` has no delegate branch.

- [ ] **Step 3: Implement**

3a. `delegation.rb` — add the bubble half (below `remember_agent_extras`):

```ruby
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
```

3b. `react_agent.rb` `drive` — right after `observation = act(step)`, insert:

```ruby
        return bubble_delegate_confirmation(step.action, observation) if delegate?(step) && delegate_confirmation?(observation)
```

3c. `confirmation.rb` `resolve_pending` — add the routing branch right after `SessionStore.clear(chat)`:

```ruby
        return resolve_delegate_pending(pending["delegate"], message) if pending["delegate"].present?
```

3d. `confirmation.rb` — add below `resume_approved`:

```ruby
      # The pending ask belongs to a delegate agent (see
      # Delegation#bubble_delegate_confirmation). Routing:
      # - delegate gate-pending + yes/no  → forward; its own resolve_pending
      #   executes or cancels and continues its loop.
      # - delegate gate-pending + neither → staff moved on: drop the chain,
      #   fresh request (mirrors the non-delegate branch below).
      # - delegate NOT gate-pending (it bubbled a disambiguation-style ask)
      #   → forward whatever staff said as a plain continuation.
      # A reply that bubbles again re-persists; anything else feeds the
      # parent loop as the Observation.
      def resolve_delegate_pending(name, message)
        agent = delegate_agent(self.class.delegates.fetch(name.to_sym))

        if agent.pending_confirmation? && !ConfirmGate.affirmative?(message) && !ConfirmGate.negative?(message)
          close_delegate_chats!
          return react_loop(message)
        end

        reply = agent.delegate_call(message)
        return bubble_delegate_confirmation(name, reply) if delegate_confirmation?(reply)

        drive(observation_prompt(reply.slice("message", "status", "error").compact))
      end
```

- [ ] **Step 4: Run the tests**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/react_agent/delegates_spec.rb spec/domains/assistant/react_agent_flows_spec.rb
```

Expected: all PASS.

- [ ] **Step 5: Rubocop + commit**

```bash
rtk proxy with-rvm bundle exec rubocop app/domains/assistant/services/react_agent.rb app/domains/assistant/services/concerns/react_agent/delegation.rb app/domains/assistant/services/concerns/react_agent/confirmation.rb spec/domains/assistant/react_agent/delegates_spec.rb
rtk git add -A && rtk git commit -m "✨ Bubble delegate confirmations to staff and route answers back down"
```

---

### Task 5: Cross-cutting guarantees (abort tree-kill, breaker inside a delegate) + docs

**Files:**
- Test: `spec/domains/assistant/react_agent/delegates_spec.rb` (extend — behavior already implemented; these tests lock it)
- Modify: `docs/assistant/react-agent-feature.md`
- Modify: `app/domains/assistant/ARCHITECTURE.md`

**Interfaces:**
- Consumes: `Interrupt` (root-scoped key, Task 3), `FailureBreaker` (inherited by every level).

- [ ] **Step 1: Write the tests** (append inside `"recursive agent delegates"`)

```ruby
    describe "cross-cutting guarantees" do
      it "rolls back a delegate's in-flight write when the ROOT chat is aborted mid-tree" do
        root_key = chat.to_gid(abort: :react_agent).to_param
        write_tool = fake_tool_class(write: true) do |_args|
          created = Customer::Record.create!(name: "rollback probe")
          Rails.cache.write(root_key, Time.current.to_f, expires_in: 30.minutes)
          {booked: created.id}
        end
        fake = fake_agent_class("FakeAborting", toolbox: {fake_book: write_tool})
        stub_const("Assistant::ReactAgent::DELEGATES", {ask_fake: fake})

        stub_asks(
          step_response("ask_fake", {query: "book it"}),
          step_response("fake_book", {"customer_code" => "CAAA"})
        )
        chat.update!(ai_session: {
          "awaiting" => "react_confirm", "react" => {"delegate" => "ask_fake"}
        })
        chat.children.create!(agent: "FakeAborting").update!(ai_session: {
          "awaiting" => "react_confirm",
          "react" => {"step" => {"thought" => "", "action" => "fake_book",
                                 "action_input" => {"customer_code" => "CAAA"}, "answer" => ""}}
        })

        # Approving executes the delegate's write inside its transaction; the
        # abort signal (written on the ROOT key during the write) is seen by
        # the delegate's post-write check → AbortError → rollback → silent.
        expect { call_agent("yes") }.not_to change(Customer::Record, :count)

        # 'yes' + no assistant reply for it — the turn ended silently.
        expect(chat.reload.messages.where(role: "user").last.content).to eq("yes")
        expect(chat.messages.where(role: "assistant")).to be_empty
      ensure
        Rails.cache.delete(chat.to_gid(abort: :react_agent).to_param)
      end

      it "trips the FailureBreaker inside a delegate and surfaces its fallback to the parent" do
        failing_tool = fake_tool_class { |_args| {error: :busted, message: "backend down"} }
        fake = fake_agent_class("FakeFailing", toolbox: {fake_lookup: failing_tool})
        stub_const("Assistant::ReactAgent::DELEGATES", {ask_fake: fake})

        garbage = instance_double("RubyLLM::Message", content: "not json {{{")
        stub_asks(
          step_response("ask_fake", {query: "look up"}),         # parent think
          step_response("fake_lookup", {"q" => "x"}),            # delegate fail 1
          step_response("fake_lookup", {"q" => "x"}),            # delegate fail 2
          step_response("fake_lookup", {"q" => "x"}),            # delegate 3rd identical → breaker
          garbage,                                               # delegate forced-finish attempt fails
          final_answer_response("The lookup backend is down.")   # parent narrates
        )

        reply = JSON.parse(call_agent("look up x"))

        expect(reply["status"]).to eq("done")
        expect(reply["message"]).to eq("The lookup backend is down.")
      end
    end
```

Note for the implementer: in the abort test the root key is written **while the root turn is already running** (`run_at` < abort time for both levels), which is exactly the supersession scenario; the assertion that the *delegate's* check honors a key scoped to the *root* chat is the point of the test. The pre-seeded `ai_session` rows use the same shapes Tasks 3/4 persist (cf. the flows spec's own "Reset" describe, which pre-seeds pending state the same way).

- [ ] **Step 2: Run the tests**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant/react_agent/delegates_spec.rb
```

Expected: PASS without production-code changes (Tasks 3–4 already implement the behavior). If the abort test fails on the "assistant messages empty" assertion, check that `AbortError` propagates: `act`'s `rescue AbortError; raise` and `call`'s silent `rescue AbortError` are both required.

- [ ] **Step 3: Update `docs/assistant/react-agent-feature.md`**

Rewrite §11 (ask_desk delegation) to describe the `DELEGATES` registry and add a new subsection (place it inside §11) covering:
- the two registry entry kinds and the `Delegates::Base` contract (`DESCRIPTION`, `#call(action_input)` → `{message:, status:, options:, charts:, error:}`);
- recursive agent delegates: subclass configuration surface (`self.toolbox`/`delegates`/`step_agent` + own `StepAgent` subclass for instructions/model), the delegate container chat (root chat → delegate chat → delegate step chat), `#delegate_call`;
- confirmation bubbling: delegate's own gate persists on its chat, parent persists `{"react" => {"delegate" => name}}`, yes/no routes down, neither drops the chain, non-gate confirmations (disambiguation) forward any answer;
- `MAX_DEPTH = 2` and the `max_depth_reached` observation;
- abort is root-scoped (cross-reference the existing Interrupt section).

Also update the §2 code map for the new/renamed files (`delegates/*`, `delegation.rb`, removed `desk_delegation.rb`).

- [ ] **Step 4: Update `app/domains/assistant/ARCHITECTURE.md`**

In the ReactAgent wiring note added previously, append one sentence: sub-agent delegation now goes through the `ReactAgent::DELEGATES` registry (self-contained delegates like Desk, plus recursive `ReactAgent` subclasses with depth limit `MAX_DEPTH = 2` and confirmation bubbling) — details in `docs/assistant/react-agent-feature.md` §11.

- [ ] **Step 5: Commit**

```bash
rtk git add -A && rtk git commit -m "🧪 Lock root-scoped abort + in-delegate breaker; 📝 delegate registry docs"
```

---

### Task 6: Full verification

- [ ] **Step 1: Prompt byte-identity, one last time**

```bash
~/bin/with-rvm bin/rails runner 'print Assistant::ReactAgent::Prompt.build' > tmp/prompt_after.txt
diff tmp/prompt_baseline.txt tmp/prompt_after.txt && echo PROMPT_IDENTICAL
```

Expected: `PROMPT_IDENTICAL`.

- [ ] **Step 2: Full assistant suite**

```bash
rtk proxy with-rvm bundle exec rspec spec/domains/assistant
```

Expected: green except the 2 known pre-existing failures (`spec/domains/assistant/orchestrator_flows_spec.rb:308` and `:492` — time-of-day/business-hours dependent, documented in `.superpowers/sdd/progress.md`). Any OTHER failure is a regression from this plan — fix before proceeding. Confirm `rtk git status` shows no modified cassettes under `spec/cassettes/`.

- [ ] **Step 3: Channel spec (live wiring unaffected)**

```bash
rtk proxy with-rvm bundle exec rspec spec/channels/chat_channel_spec.rb
```

Expected: green (14 examples as of the last run).

- [ ] **Step 4: Rubocop on every changed file**

```bash
rtk proxy with-rvm bundle exec rubocop \
  app/domains/assistant/services/react_agent.rb \
  app/domains/assistant/services/react_agent/prompt.rb \
  app/domains/assistant/services/react_agent/step_turn.rb \
  app/domains/assistant/services/react_agent/step_schema.rb \
  app/domains/assistant/services/react_agent/delegates/base.rb \
  app/domains/assistant/services/react_agent/delegates/desk.rb \
  app/domains/assistant/services/concerns/react_agent/delegation.rb \
  app/domains/assistant/services/concerns/react_agent/confirmation.rb \
  app/domains/assistant/services/concerns/react_agent/step_chat.rb \
  app/domains/assistant/services/concerns/react_agent/interrupt.rb \
  spec/domains/assistant/react_agent/delegates_spec.rb
```

Expected: no offenses.

- [ ] **Step 5: Refresh the knowledge graph**

```bash
graphify update .
```

---

## Self-review notes (spec → plan cross-check)

- Registry + Base contract + prompt generation + Desk migration → Task 1. Byte-identity → Tasks 1/2/6.
- Subclass configuration (`toolbox`/`delegates`/`step_agent`/derived `actions`, `ACTIONS` deletion, `StepTurn` kwarg, `StepSchema` enum) → Task 2. `self.model` from the spec is intentionally realized as "the subclass's own StepAgent subclass declares `model`/`instructions`/`schema`" — the model lives on the step agent (RubyLLM DSL), not on ReactAgent; the spec's intent (per-subclass model) is preserved with less indirection.
- `delegate_call`, depth/root_chat options, `MAX_DEPTH` + exact refusal copy, container-chat nesting, root-scoped abort key → Task 3.
- Confirmation bubbling/routing incl. "neither" chain-drop and non-gate forwarding → Task 4.
- FailureBreaker/Interrupt reuse at depth, docs → Task 5. Testing list from the spec maps 1:1 onto the examples in Tasks 1–5.
- Out of scope (unchanged from spec): no concrete inventory/booking agents, no Orchestrator changes, Desk not rewritten.
