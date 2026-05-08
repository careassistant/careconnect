# Care Connect v2 — Foundation & Walk-In Session (Plan 1 of 4)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Land the v2 task-scoped agentic architecture as a parallel, feature-flagged path inside `ChatAskJob`, validated end-to-end through a single intent (`walk_in_session`).

**Architecture:** Three layers — `Assistant::AI::Router` dispatches to per-intent state-machine sub-agents (extending a new `Assistant::BaseAgent`), which return either a prompt-the-user reply or an `(action, params)` tuple that `Assistant::AI::ToolExecutor` runs against existing ActiveRecord models. Session state lives in a new `ai_session` JSONB column on `Assistant::Chat`. The v1 supervisor (`Assistant::ChatAI` + `*::SubAgentTool`) is untouched and continues to serve all non-flagged organizations and Facebook Messenger.

**Tech Stack:** Ruby 3.x · Rails 8 · `ruby_llm` (Mistral Small) · `informers` (existing embedding fast-path) · GoodJob · ros-apartment (multi-tenancy) · RSpec + FactoryBot + VCR.

**Source spec:** `docs/superpowers/specs/2026-05-08-care-connect-v2-design.md`

**Plan boundary:** This plan covers Phases 0–2 of the spec — rename, foundation primitives, and `WalkInSessionAgent` end-to-end. Phases 3–6 (other agents, Planner) get follow-up plans once Plan 1 lands. Phases 7–9 are operational, not implementation.

**Conventions for every task:**
- Run new specs with `with-rvm bin/rspec <path>` (RVM is required — see `~/CLAUDE.md`).
- VCR cassettes are **never** auto-recorded by these tasks. When a spec hits a real LLM, the task explicitly says: "User will record this cassette manually with `RERECORD_CASSETTES=1`." The task's commit step skips that spec and notes it for manual run.
- Commit messages follow the project's gitmoji convention. Suggested prefixes per task type: `🚧` (in-progress / scaffolding), `✨` (new feature), `🧪` (tests), `♻️` (refactor / rename).
- Don't push, don't open PRs. Per `CLAUDE.local.md`, `git push` and `gh pr create` require explicit user confirmation.

---

## File Map

### New files (created in this plan)

| Path | Responsibility |
|---|---|
| `db/migrate/<timestamp>_add_ai_session_to_assistant_chats.rb` | JSONB column + GIN index for v2 session state |
| `db/migrate/<timestamp>_add_care_connect_v2_enabled_to_organizations.rb` | Per-org feature flag (only if `Organization#settings` JSONB doesn't exist — Task 3 audits) |
| `app/domains/assistant/ai_agents/assistant/base_agent.rb` | **Replaced** — new v2 plain-Ruby state-machine base. Old contents move to `chat_base_agent.rb`. |
| `app/domains/assistant/ai_agents/assistant/chat_base_agent.rb` | The renamed v1 RubyLLM-based base for `Customer/Calendar/Commerce/Provider::ChatAgent` |
| `app/domains/assistant/ai_agents/assistant/needs_clarification.rb` | `Assistant::NeedsClarification` exception |
| `app/domains/assistant/ai_agents/assistant/ai/session_store.rb` | Read/write/clear `ai_session` on `Assistant::Chat` |
| `app/domains/assistant/ai_agents/assistant/ai/broadcaster.rb` | Append `Assistant::Message(role: :assistant)` and trigger `ChatChannel` broadcast |
| `app/domains/assistant/ai_agents/assistant/ai/out_of_scope.rb` | Fixed-reply module for refused intents |
| `app/domains/assistant/ai_agents/assistant/ai/tool_executor.rb` | Action dispatcher + `Result` struct |
| `app/domains/assistant/ai_agents/assistant/ai/intent_classifier.rb` | LLM intent classifier (mistral-small) |
| `app/domains/assistant/ai_agents/assistant/ai/field_extractor.rb` | LLM structured-output extractors (one tool per agent) |
| `app/domains/assistant/ai_agents/assistant/ai/session_orchestrator.rb` | Transactional walk-in `start!` (and `finish!`, deferred) |
| `app/domains/assistant/ai_agents/assistant/ai/router.rb` | TASK_MAP dispatch, session resume, `NeedsClarification` rescue |
| `app/domains/assistant/ai_agents/assistant/ai/agents/walk_in_session_agent.rb` | First task agent — proves the architecture |

### Modified files

| Path | Change |
|---|---|
| `app/domains/customer/ai_agents/customer/chat_agent.rb` | `< Assistant::BaseAgent` → `< Assistant::ChatBaseAgent` |
| `app/domains/calendar/ai_agents/calendar/chat_agent.rb` | Same |
| `app/domains/commerce/ai_agents/commerce/chat_agent.rb` | Same |
| `app/domains/provider/ai_agents/provider/chat_agent.rb` | Same |
| `app/domains/assistant/ARCHITECTURE.md` | Update one reference from `Assistant::BaseAgent` → `Assistant::ChatBaseAgent` |
| `app/domains/_organization/models/organization.rb` (or wherever defined) | Add `care_connect_v2?` predicate |
| `app/domains/assistant/jobs/assistant/chat_ask_job.rb` | Branch on flag → call `Assistant::AI::Router#route` |
| `app/domains/customer/models/customer/record.rb` | Add `Customer::Record.search(...)` class method (only if missing — Task 14 audits) |
| `app/domains/provider/models/provider/profile.rb` | Add `Provider::Profile.search(...)` (audit) |
| `app/domains/catalog/models/catalog/service.rb` | Add `Catalog::Service.search(...)` (audit) |
| `app/domains/calendar/models/calendar/event.rb` | Add `Calendar::Event.enqueue_and_start!` if missing (audit) |
| `docs/prd/plan_execute_multi_agent.md` | Add "Status: superseded" header |

### New test files

| Path | Covers |
|---|---|
| `spec/ai_agents/assistant/ai/session_store_spec.rb` | Pure unit |
| `spec/ai_agents/assistant/ai/broadcaster_spec.rb` | Pure unit |
| `spec/ai_agents/assistant/ai/out_of_scope_spec.rb` | Pure unit |
| `spec/ai_agents/assistant/ai/tool_executor_spec.rb` | Pure unit, real AR |
| `spec/ai_agents/assistant/ai/intent_classifier_spec.rb` | VCR — user records manually |
| `spec/ai_agents/assistant/ai/field_extractor_spec.rb` | VCR — user records manually |
| `spec/ai_agents/assistant/ai/session_orchestrator_spec.rb` | Pure unit, real AR + transactions |
| `spec/ai_agents/assistant/ai/router_spec.rb` | Integration, FieldExtractor stubbed |
| `spec/ai_agents/assistant/ai/agents/walk_in_session_agent_spec.rb` | Unit — FieldExtractor stubbed, AR real |
| `spec/ai_agents/assistant/ai/feature/walk_in_session_spec.rb` | End-to-end through `ChatAskJob` — VCR, user records manually |
| `spec/ai_agents/assistant/base_agent_spec.rb` | Class methods `affirmative?`/`negative?` + serialize |

---

## Task list (Phase 0 — rename, then Phase 1 — foundation, then Phase 2 — walk-in)

### Task 1: Rename `Assistant::BaseAgent` → `Assistant::ChatBaseAgent`

The v1 base will be displaced by the new v2 base in Task 5. To free the name without breaking the four `*::ChatAgent` subclasses, do a mechanical rename first. **No behavior change.**

**Files:**
- Rename: `app/domains/assistant/ai_agents/assistant/base_agent.rb` → `app/domains/assistant/ai_agents/assistant/chat_base_agent.rb`
- Modify: `app/domains/customer/ai_agents/customer/chat_agent.rb`
- Modify: `app/domains/calendar/ai_agents/calendar/chat_agent.rb`
- Modify: `app/domains/commerce/ai_agents/commerce/chat_agent.rb`
- Modify: `app/domains/provider/ai_agents/provider/chat_agent.rb`
- Modify: `app/domains/assistant/ARCHITECTURE.md` (one mention)

- [ ] **Step 1: List all references to `Assistant::BaseAgent` first** (sanity check there are no surprises).

  Run:
  ```bash
  rtk grep -rn "Assistant::BaseAgent\|< BaseAgent" app/ spec/ docs/
  ```
  Expected: 4 subclasses (`*::ChatAgent`), 1 doc mention, 1 self-reference inside the file itself, plus the file's own class declaration. No spec subclasses.

- [ ] **Step 2: Move the file with `git mv`** so history is preserved.

  Run:
  ```bash
  git mv app/domains/assistant/ai_agents/assistant/base_agent.rb \
         app/domains/assistant/ai_agents/assistant/chat_base_agent.rb
  ```

- [ ] **Step 3: Rename the class inside the moved file.**

  Edit `app/domains/assistant/ai_agents/assistant/chat_base_agent.rb`:
  ```ruby
  # change line 4 from:
    class BaseAgent
  # to:
    class ChatBaseAgent
  ```
  Make the same change anywhere `BaseAgent` appears literally inside this file (e.g. `def self.create_agent` references, log messages). Use a single replace_all if all occurrences are intended.

- [ ] **Step 4: Update the four subclasses.**

  In each of these files, change the parent class declaration:
  ```ruby
  # before
  class ChatAgent < Assistant::BaseAgent
  # after
  class ChatAgent < Assistant::ChatBaseAgent
  ```
  Files: `customer/ai_agents/customer/chat_agent.rb`, `calendar/ai_agents/calendar/chat_agent.rb`, `commerce/ai_agents/commerce/chat_agent.rb`, `provider/ai_agents/provider/chat_agent.rb`.

- [ ] **Step 5: Update `app/domains/assistant/ARCHITECTURE.md`.**

  Find any reference to `Assistant::BaseAgent` describing the v1 RubyLLM base and rename to `Assistant::ChatBaseAgent`. The file may have several mentions — replace_all if they all describe the same class.

- [ ] **Step 6: Run the full v1 sub-agent spec suite to confirm zero behavior change.**

  Run:
  ```bash
  with-rvm bin/rspec spec/ai_agents/customer spec/ai_agents/calendar \
                     spec/ai_agents/commerce spec/ai_agents/provider \
                     spec/ai_agents/assistant
  ```
  Expected: every example that was green before is still green. (Some `:deepseek`/VCR-tagged specs may skip — that's fine, just confirm no failures.)

- [ ] **Step 7: Commit the rename.**

  ```bash
  git add app/domains/assistant/ai_agents/assistant/chat_base_agent.rb \
          app/domains/customer/ai_agents/customer/chat_agent.rb \
          app/domains/calendar/ai_agents/calendar/chat_agent.rb \
          app/domains/commerce/ai_agents/commerce/chat_agent.rb \
          app/domains/provider/ai_agents/provider/chat_agent.rb \
          app/domains/assistant/ARCHITECTURE.md
  git commit -m "$(cat <<'EOF'
  ♻️ Rename Assistant::BaseAgent to Assistant::ChatBaseAgent

  Frees the unqualified BaseAgent name for the upcoming v2
  task-scoped state-machine base. No behaviour change — v1
  *::ChatAgent classes now extend Assistant::ChatBaseAgent.

  Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
  EOF
  )"
  ```

---

### Task 2: Migration — `ai_session` JSONB on `assistant_chats`

**Files:**
- Create: `db/migrate/<timestamp>_add_ai_session_to_assistant_chats.rb`

- [ ] **Step 1: Generate the migration.**

  Run:
  ```bash
  with-rvm bin/rails generate migration AddAiSessionToAssistantChats ai_session:jsonb
  ```
  This creates `db/migrate/<timestamp>_add_ai_session_to_assistant_chats.rb`. Open it.

- [ ] **Step 2: Replace the generated body with this exact content.**

  ```ruby
  # frozen_string_literal: true

  class AddAiSessionToAssistantChats < ActiveRecord::Migration[8.0]
    def change
      add_column :assistant_chats, :ai_session, :jsonb, default: {}, null: false
      add_index  :assistant_chats, :ai_session, using: :gin
    end
  end
  ```

  Confirm `ActiveRecord::Migration[8.0]` matches `Rails::VERSION::STRING` major+minor in this repo. If it's `7.x` use that.

- [ ] **Step 3: Run the migration in development and test.**

  ```bash
  with-rvm bin/rails db:migrate
  RAILS_ENV=test with-rvm bin/rails db:migrate
  ```
  Expected: both succeed. `assistant_chats` has a new `ai_session` JSONB column with `default: {}`.

- [ ] **Step 4: Verify the schema.**

  ```bash
  with-rvm bin/rails runner "puts Assistant::Chat.columns_hash['ai_session'].inspect"
  ```
  Expected output contains `:type=>:jsonb` and `:default=>"{}"`.

- [ ] **Step 5: Commit.**

  ```bash
  git add db/migrate db/schema.rb
  git commit -m "$(cat <<'EOF'
  ✨ Add ai_session JSONB to assistant_chats

  Stores v2 routing-agent session state (active_agent + agent_state,
  or active_plan) between turns. GIN index supports future queries
  by intent.

  Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
  EOF
  )"
  ```

---

### Task 3: Audit `Organization` for an existing `settings` JSONB; add column or helper accordingly

The spec prefers reusing `Organization#settings` JSONB if present. We need to check.

**Files:**
- Modify: `app/domains/_organization/models/organization.rb` (path may differ — Step 1 finds it)
- Possibly create: `db/migrate/<timestamp>_add_care_connect_v2_enabled_to_organizations.rb`

- [ ] **Step 1: Locate the Organization model and inspect its columns.**

  ```bash
  rtk grep -rn "class Organization" app/domains/ app/models/ 2>/dev/null
  with-rvm bin/rails runner "puts Organization.columns.map { |c| [c.name, c.type] }.inspect"
  ```
  Look for a `settings` column of type `:jsonb` in the output.

- [ ] **Step 2A: If `settings` JSONB exists** — add only the predicate method.

  Open the Organization model file. Add:
  ```ruby
  def care_connect_v2? = settings.fetch("care_connect_v2", false) == true
  ```
  Skip Steps 2B and 3 — go to Step 4.

- [ ] **Step 2B: If `settings` JSONB does NOT exist** — add a boolean column.

  Run:
  ```bash
  with-rvm bin/rails generate migration AddCareConnectV2EnabledToOrganizations care_connect_v2_enabled:boolean
  ```
  Edit the generated migration to:
  ```ruby
  # frozen_string_literal: true

  class AddCareConnectV2EnabledToOrganizations < ActiveRecord::Migration[8.0]
    def change
      add_column :organizations, :care_connect_v2_enabled, :boolean,
                 default: false, null: false
    end
  end
  ```

- [ ] **Step 3 (only if 2B): Add the predicate.**

  In the Organization model file:
  ```ruby
  def care_connect_v2? = care_connect_v2_enabled?
  ```

- [ ] **Step 4: Migrate.**

  ```bash
  with-rvm bin/rails db:migrate
  RAILS_ENV=test with-rvm bin/rails db:migrate
  ```

- [ ] **Step 5: Write a tiny spec.**

  Create or append to the Organization spec file (path: `spec/models/organization_spec.rb` or `spec/domains/_organization/...` — match what already exists):
  ```ruby
  describe "#care_connect_v2?" do
    it "defaults to false" do
      expect(create(:organization).care_connect_v2?).to eq(false)
    end

    it "is true when the flag is set" do
      org = create(:organization)
      # If using settings JSONB:
      org.update!(settings: org.settings.merge("care_connect_v2" => true))
      # If using a boolean column instead, replace the line above with:
      # org.update!(care_connect_v2_enabled: true)
      expect(org.care_connect_v2?).to eq(true)
    end
  end
  ```
  Pick the matching `update!` line based on which path (2A or 2B) you took.

- [ ] **Step 6: Run the spec.**

  ```bash
  with-rvm bin/rspec spec/models/organization_spec.rb -e "care_connect_v2"
  ```
  Expected: 2 examples, 0 failures.

- [ ] **Step 7: Commit.**

  ```bash
  git add db/ app/domains/_organization spec/
  git commit -m "$(cat <<'EOF'
  ✨ Add care_connect_v2? per-organization feature flag

  Default off. ChatAskJob will branch on this flag in a later
  commit to route traffic to the v2 task-scoped agent stack.

  Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
  EOF
  )"
  ```

---

### Task 4: New v2 `Assistant::BaseAgent` (state-machine base) + `Assistant::NeedsClarification`

This replaces the *old* `Assistant::BaseAgent` (which was renamed in Task 1). The v2 base is plain Ruby — no `RubyLLM::Agent`. v1 sub-agents now use `Assistant::ChatBaseAgent`, so this name is free.

**Files:**
- Create: `app/domains/assistant/ai_agents/assistant/base_agent.rb`
- Create: `app/domains/assistant/ai_agents/assistant/needs_clarification.rb`
- Create: `spec/ai_agents/assistant/base_agent_spec.rb`

- [ ] **Step 1: Write the failing spec.**

  Create `spec/ai_agents/assistant/base_agent_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Assistant::BaseAgent do
    describe ".affirmative?" do
      it { expect(described_class.affirmative?("yes")).to be true }
      it { expect(described_class.affirmative?("Yes please")).to be true }
      it { expect(described_class.affirmative?("ok")).to be true }
      it { expect(described_class.affirmative?("yep")).to be true }
      it { expect(described_class.affirmative?("Confirm")).to be true }
      it { expect(described_class.affirmative?("go ahead")).to be true }
      it { expect(described_class.affirmative?("nope")).to be false }
      it { expect(described_class.affirmative?("uhh")).to be false }
      it { expect(described_class.affirmative?("")).to be false }
      it { expect(described_class.affirmative?(nil)).to be false }
    end

    describe ".negative?" do
      it { expect(described_class.negative?("no")).to be true }
      it { expect(described_class.negative?("Cancel")).to be true }
      it { expect(described_class.negative?("change")).to be true }
      it { expect(described_class.negative?("yes")).to be false }
    end

    describe "#serialize" do
      it "returns state and collected by default" do
        agent = described_class.new(state: :resolving, collected: { foo: 1 })
        expect(agent.serialize).to eq(state: :resolving, collected: { foo: 1 })
      end

      it "merges extra_serialize from subclass" do
        klass = Class.new(described_class) do
          def initialize(*); super; @extra = "hi"; end
          private def extra_serialize = { extra: @extra }
        end
        expect(klass.new.serialize).to include(extra: "hi")
      end
    end

    describe "#advance" do
      it "raises NotImplementedError on the base class" do
        expect { described_class.new.advance("yes") }.to raise_error(NotImplementedError)
      end
    end
  end
  ```

- [ ] **Step 2: Run the spec to confirm it fails.**

  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/base_agent_spec.rb
  ```
  Expected: errors loading constant `Assistant::BaseAgent` (we just renamed the file out from under it).

- [ ] **Step 3: Create the new v2 base.**

  Create `app/domains/assistant/ai_agents/assistant/base_agent.rb`:
  ```ruby
  # frozen_string_literal: true

  module Assistant
    # v2 task-scoped agent base. Plain Ruby state machine.
    # Subclasses live under Assistant::AI::Agents::* and own one user intent.
    # The v1 RubyLLM-based base lives at Assistant::ChatBaseAgent.
    class BaseAgent
      AFFIRMATIVE = /\A(yes|y|confirm|go ahead|ok|okay|sure|yep|yup|proceed)\b/i.freeze
      NEGATIVE    = /\A(no|n|cancel|stop|change|edit|abort)\b/i.freeze

      def self.affirmative?(msg) = msg.to_s.strip.match?(AFFIRMATIVE)
      def self.negative?(msg)    = msg.to_s.strip.match?(NEGATIVE)

      def initialize(state = {})
        state      = state.to_h.deep_symbolize_keys
        @state     = (state[:state] || initial_state).to_sym
        @collected = state[:collected] || {}
        restore(state)
      end

      # Single-intent entry. Called by Router on every turn while active.
      # Returns one of:
      #   { reply:, agent_state: }                       # mid-workflow
      #   { action:, params:, done: true, summary: }     # ready to execute
      #   { reply:, done: true, summary: }               # finished, no action
      def advance(_user_message)
        raise NotImplementedError, "#{self.class}#advance must be implemented"
      end

      # Planner entry. Pre-feeds params; default skips :collecting → :confirming.
      def advance_with_params(params)
        @collected = params.to_h.symbolize_keys
        resolve_entities!
        @state = :confirming
        { reply: confirmation_summary, agent_state: serialize }
      end

      def serialize
        { state: @state, collected: @collected }.merge(extra_serialize)
      end

      private

      def initial_state         = :resolving
      def restore(_state)       = nil
      def extra_serialize       = {}
      def resolve_entities!     = nil
      def confirmation_summary  = raise(NotImplementedError, "#{self.class}#confirmation_summary must be implemented")

      def affirmative?(msg) = self.class.affirmative?(msg)
      def negative?(msg)    = self.class.negative?(msg)
    end
  end
  ```

- [ ] **Step 4: Create the `NeedsClarification` exception.**

  Create `app/domains/assistant/ai_agents/assistant/needs_clarification.rb`:
  ```ruby
  # frozen_string_literal: true

  module Assistant
    # Raised by a sub-agent when entity resolution is ambiguous (e.g. multiple
    # customers match). Caught by Router/Planner, surfaced to the user.
    class NeedsClarification < StandardError
      attr_reader :reply, :agent_state

      def initialize(reply:, agent_state:)
        @reply       = reply
        @agent_state = agent_state
        super(reply)
      end
    end
  end
  ```

- [ ] **Step 5: Run the spec; it should pass.**

  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/base_agent_spec.rb
  ```
  Expected: all examples green.

- [ ] **Step 6: Run the full v1 sub-agent suite again to confirm Task 1's rename + Task 4's new file don't collide.**

  ```bash
  with-rvm bin/rspec spec/ai_agents/customer spec/ai_agents/calendar \
                     spec/ai_agents/commerce spec/ai_agents/provider \
                     spec/ai_agents/assistant
  ```
  Expected: still green. If anything fails referencing `Assistant::BaseAgent`, you missed a subclass in Task 1.

- [ ] **Step 7: Commit.**

  ```bash
  git add app/domains/assistant/ai_agents/assistant/base_agent.rb \
          app/domains/assistant/ai_agents/assistant/needs_clarification.rb \
          spec/ai_agents/assistant/base_agent_spec.rb
  git commit -m "$(cat <<'EOF'
  ✨ Add v2 Assistant::BaseAgent (state-machine base)

  Plain-Ruby base for task-scoped sub-agents. Owns the
  AFFIRMATIVE/NEGATIVE regex (deterministic confirmation —
  no LLM). Subclasses define :resolving → :confirming → :done.

  Also adds Assistant::NeedsClarification — the exception
  agents raise mid-resolution when entity resolution is
  ambiguous (multiple matches).

  Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
  EOF
  )"
  ```

---

### Task 5: `Assistant::AI::SessionStore`

**Files:**
- Create: `app/domains/assistant/ai_agents/assistant/ai/session_store.rb`
- Create: `spec/ai_agents/assistant/ai/session_store_spec.rb`

- [ ] **Step 1: Write the failing spec.**

  Create `spec/ai_agents/assistant/ai/session_store_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Assistant::AI::SessionStore do
    let(:chat) { create(:assistant_chat) }

    describe ".load" do
      it "returns an empty hash for a fresh chat" do
        expect(described_class.load(chat)).to eq({})
      end

      it "returns symbolized keys" do
        chat.update!(ai_session: { "active_agent" => "walk_in_session", "agent_state" => { "state" => "confirming" } })
        loaded = described_class.load(chat)
        expect(loaded[:active_agent]).to eq("walk_in_session")
        expect(loaded[:agent_state][:state]).to eq("confirming")
      end
    end

    describe ".save" do
      it "merges into existing ai_session" do
        chat.update!(ai_session: { "existing" => "value" })
        described_class.save(chat, active_agent: :walk_in_session, agent_state: { foo: 1 })
        chat.reload
        expect(chat.ai_session["existing"]).to eq("value")
        expect(chat.ai_session["active_agent"]).to eq("walk_in_session")
        expect(chat.ai_session["agent_state"]).to eq("foo" => 1)
      end
    end

    describe ".clear!" do
      it "removes only the named key" do
        chat.update!(ai_session: { "active_agent" => "x", "agent_state" => { "y" => 1 }, "active_plan" => { "z" => 2 } })
        described_class.clear!(chat, :active_agent)
        chat.reload
        expect(chat.ai_session).not_to have_key("active_agent")
        expect(chat.ai_session).not_to have_key("agent_state")
        expect(chat.ai_session["active_plan"]).to eq("z" => 2)
      end
    end
  end
  ```
  Note: `clear!(:active_agent)` clears both `active_agent` *and* the paired `agent_state` — that's the contract documented in the spec ("Router clears the matching key when state machine returns done: true").

- [ ] **Step 2: Run; confirm it fails.**

  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/session_store_spec.rb
  ```
  Expected: `uninitialized constant Assistant::AI::SessionStore`.

- [ ] **Step 3: Implement.**

  Create `app/domains/assistant/ai_agents/assistant/ai/session_store.rb`:
  ```ruby
  # frozen_string_literal: true

  module Assistant
    module AI
      # Single point of read/write for the ai_session JSONB on Assistant::Chat.
      # All keys round-trip as symbols on read; persisted as strings (JSONB).
      module SessionStore
        PAIRED_KEYS = {
          active_agent: :agent_state,
          active_plan:  nil
        }.freeze

        def self.load(chat)
          (chat.ai_session || {}).deep_symbolize_keys
        end

        def self.save(chat, **attrs)
          merged = (chat.ai_session || {}).merge(attrs.deep_stringify_keys)
          chat.update!(ai_session: merged)
        end

        def self.clear!(chat, key)
          key      = key.to_sym
          paired   = PAIRED_KEYS[key]
          stripped = (chat.ai_session || {}).except(key.to_s, paired&.to_s)
          chat.update!(ai_session: stripped)
        end
      end
    end
  end
  ```

- [ ] **Step 4: Run the spec; it should pass.**

  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/session_store_spec.rb
  ```
  Expected: 5 examples, 0 failures.

- [ ] **Step 5: Commit.**

  ```bash
  git add app/domains/assistant/ai_agents/assistant/ai/session_store.rb \
          spec/ai_agents/assistant/ai/session_store_spec.rb
  git commit -m "$(cat <<'EOF'
  ✨ Add Assistant::AI::SessionStore

  Single read/write/clear helper for ai_session JSONB on
  Assistant::Chat. clear!(:active_agent) also clears the
  paired :agent_state — the only way the Router exits a
  workflow.

  Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
  EOF
  )"
  ```

---

### Task 6: `Assistant::AI::Broadcaster`

The job needs a single helper that creates an `Assistant::Message(role: :assistant, parent_id: nil)` on the parent chat — the model's `after_commit :broadcast_to_account` does the ChatChannel push. ADR 0011 codifies this requirement.

**Files:**
- Create: `app/domains/assistant/ai_agents/assistant/ai/broadcaster.rb`
- Create: `spec/ai_agents/assistant/ai/broadcaster_spec.rb`

- [ ] **Step 1: Inspect the existing message-create call site to mirror its shape.**

  ```bash
  rtk grep -rn "role: :assistant\|role: \"assistant\"" app/domains/assistant
  ```
  Look at how `Assistant::ChatAI` creates user-visible messages. Match that exact attribute pattern (e.g. it may set `account:`, `parent_id: nil`, `content:` only, with no `tool_call`).

- [ ] **Step 2: Write the failing spec.**

  Create `spec/ai_agents/assistant/ai/broadcaster_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Assistant::AI::Broadcaster do
    let(:chat) { create(:assistant_chat) }

    describe ".assistant" do
      it "creates an assistant Message with the given content" do
        expect {
          described_class.assistant(chat, "Hello, customer.")
        }.to change(chat.messages, :count).by(1)

        msg = chat.messages.last
        expect(msg.role.to_s).to eq("assistant")
        expect(msg.content).to eq("Hello, customer.")
      end

      it "creates a top-level message (parent_id nil)" do
        described_class.assistant(chat, "Hi")
        expect(chat.messages.last.parent_id).to be_nil
      end
    end
  end
  ```
  If `assistant_chat` factory doesn't exist yet, search `spec/factories` for the existing factory name and adjust. Likely `:assistant_chat` or similar.

- [ ] **Step 3: Run; confirm it fails.**

  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/broadcaster_spec.rb
  ```

- [ ] **Step 4: Implement.**

  Create `app/domains/assistant/ai_agents/assistant/ai/broadcaster.rb`:
  ```ruby
  # frozen_string_literal: true

  module Assistant
    module AI
      # Appends an assistant-role message to the parent chat.
      # Assistant::Message#after_commit :broadcast_to_account fans the
      # message out via ChatChannel — see ADR 0011.
      module Broadcaster
        def self.assistant(chat, content)
          chat.messages.create!(role: :assistant, content: content, parent_id: nil)
        end
      end
    end
  end
  ```
  If `Assistant::Message` requires additional non-null attributes (e.g. `account_id`), add them — check the model and factory. Adjust the `create!` call accordingly. Re-run Step 2's spec until it passes.

- [ ] **Step 5: Run; confirm green.**

  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/broadcaster_spec.rb
  ```

- [ ] **Step 6: Commit.**

  ```bash
  git add app/domains/assistant/ai_agents/assistant/ai/broadcaster.rb \
          spec/ai_agents/assistant/ai/broadcaster_spec.rb
  git commit -m "$(cat <<'EOF'
  ✨ Add Assistant::AI::Broadcaster

  Single seam for v2 to emit user-visible assistant messages.
  Relies on Assistant::Message#after_commit :broadcast_to_account
  for the ChatChannel push (see ADR 0011).

  Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
  EOF
  )"
  ```

---

### Task 7: `Assistant::AI::OutOfScope`

**Files:**
- Create: `app/domains/assistant/ai_agents/assistant/ai/out_of_scope.rb`
- Create: `spec/ai_agents/assistant/ai/out_of_scope_spec.rb`

- [ ] **Step 1: Write the failing spec.**

  Create `spec/ai_agents/assistant/ai/out_of_scope_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Assistant::AI::OutOfScope do
    describe ".respond" do
      it "returns the default refusal" do
        reply = described_class.respond("delete customer C-JDC")
        expect(reply).to be_a(String)
        expect(reply).not_to be_empty
      end
    end
  end
  ```

- [ ] **Step 2: Run; confirm it fails.**

  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/out_of_scope_spec.rb
  ```

- [ ] **Step 3: Implement.**

  Create `app/domains/assistant/ai_agents/assistant/ai/out_of_scope.rb`:
  ```ruby
  # frozen_string_literal: true

  module Assistant
    module AI
      module OutOfScope
        REPLIES = {
          delete:  "I can't delete records — please use the admin interface.",
          export:  "I can't export data — please use the export tools.",
          payment: "I can only issue invoices, not capture payments.",
          default: "That's not something I can help with right now."
        }.freeze

        def self.respond(_user_message)
          REPLIES.fetch(:default)
        end
      end
    end
  end
  ```

- [ ] **Step 4: Run; confirm green.**

  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/out_of_scope_spec.rb
  ```

- [ ] **Step 5: Commit.**

  ```bash
  git add app/domains/assistant/ai_agents/assistant/ai/out_of_scope.rb \
          spec/ai_agents/assistant/ai/out_of_scope_spec.rb
  git commit -m "$(cat <<'EOF'
  ✨ Add Assistant::AI::OutOfScope

  Fixed-reply module returned by Router when the LLM
  classifier reports :out_of_scope (delete, export, payment
  capture, etc.). Default reply only — kind-specific
  branching is a future enhancement.

  Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
  EOF
  )"
  ```

---

### Task 8: `Assistant::AI::ToolExecutor` skeleton with `Result` struct

The Result struct lands first; per-action methods (`:start_walk_in_session`, etc.) are added in their own tasks alongside the agents that call them.

**Files:**
- Create: `app/domains/assistant/ai_agents/assistant/ai/tool_executor.rb`
- Create: `spec/ai_agents/assistant/ai/tool_executor_spec.rb`

- [ ] **Step 1: Write the failing spec.**

  Create `spec/ai_agents/assistant/ai/tool_executor_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Assistant::AI::ToolExecutor do
    describe ".run" do
      it "dispatches to a public instance method by action name" do
        klass = Class.new(described_class) do
          def ping(message:) = self.class::Result.new(ok: true, payload: "pong: #{message}")
        end
        result = klass.run(:ping, message: "hi")
        expect(result.ok?).to be true
        expect(result.payload).to eq("pong: hi")
      end

      it "wraps ActiveRecord::RecordInvalid as ok: false" do
        klass = Class.new(described_class) do
          def boom(**) = raise(ActiveRecord::RecordInvalid.new(Customer::Record.new))
        end
        result = klass.run(:boom)
        expect(result.ok?).to be false
        expect(result.error).to be_a(String)
      end

      it "wraps ActiveRecord::RecordNotFound as ok: false" do
        klass = Class.new(described_class) do
          def boom(**) = raise(ActiveRecord::RecordNotFound, "no such record")
        end
        result = klass.run(:boom)
        expect(result.ok?).to be false
      end

      it "lets non-AR exceptions bubble" do
        klass = Class.new(described_class) do
          def boom(**) = raise(ArgumentError, "bad")
        end
        expect { klass.run(:boom) }.to raise_error(ArgumentError, "bad")
      end
    end

    describe described_class::Result do
      it "ok? is true only when ok == true" do
        expect(described_class.new(ok: true).ok?).to be true
        expect(described_class.new(ok: false).ok?).to be false
        expect(described_class.new(ok: nil).ok?).to be false
      end
    end
  end
  ```

- [ ] **Step 2: Run; confirm it fails.**

  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/tool_executor_spec.rb
  ```

- [ ] **Step 3: Implement.**

  Create `app/domains/assistant/ai_agents/assistant/ai/tool_executor.rb`:
  ```ruby
  # frozen_string_literal: true

  module Assistant
    module AI
      # Action dispatch table — one public instance method per intent action.
      # Per-action methods are added in the agent's own task. ToolExecutor
      # never raises across the AI boundary for AR validation/lookup errors;
      # it returns Result(ok: false). Anything else bubbles to GoodJob.
      class ToolExecutor
        Result = Struct.new(:ok, :payload, :error, keyword_init: true) do
          def ok? = ok == true
        end

        def self.run(action, params = {})
          new.public_send(action, **params.to_h.symbolize_keys)
        rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => e
          Result.new(ok: false, error: e.message)
        end
      end
    end
  end
  ```

- [ ] **Step 4: Run; confirm green.**

  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/tool_executor_spec.rb
  ```

- [ ] **Step 5: Commit.**

  ```bash
  git add app/domains/assistant/ai_agents/assistant/ai/tool_executor.rb \
          spec/ai_agents/assistant/ai/tool_executor_spec.rb
  git commit -m "$(cat <<'EOF'
  ✨ Add Assistant::AI::ToolExecutor skeleton

  Dispatch table + Result struct. Per-action methods
  (start_walk_in_session, etc.) are added alongside the
  agents that call them. AR validation/lookup errors are
  wrapped as Result(ok: false); other exceptions bubble.

  Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
  EOF
  )"
  ```

---

### Task 9: `Assistant::AI::IntentClassifier` (LLM fallback)

This calls Mistral Small. The spec asserts intent symbol whitelisting; the cassette spec is written but **not run** in this task — the user records cassettes manually with `RERECORD_CASSETTES=1`.

**Files:**
- Create: `app/domains/assistant/ai_agents/assistant/ai/intent_classifier.rb`
- Create: `spec/ai_agents/assistant/ai/intent_classifier_spec.rb`

- [ ] **Step 1: Write the spec (no cassettes yet — user will record).**

  Create `spec/ai_agents/assistant/ai/intent_classifier_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Assistant::AI::IntentClassifier, type: :llm_chat do
    describe ".parse" do
      it "returns a single-intent hash" do
        result = described_class.parse('{"intent":"walk_in_session"}')
        expect(result).to eq(intent: :walk_in_session)
      end

      it "downgrades unknown intents to :out_of_scope" do
        result = described_class.parse('{"intent":"banana"}')
        expect(result).to eq(intent: :out_of_scope)
      end

      it "returns multi shape with filtered intents" do
        json = '{"intent":"multi","intents":["queue_customer","banana","walk_in_session"]}'
        result = described_class.parse(json)
        expect(result[:intent]).to eq(:multi)
        expect(result[:intents]).to contain_exactly(:queue_customer, :walk_in_session)
      end
    end

    describe ".classify (VCR — record manually)" do
      it "classifies a walk-in message", vcr: { cassette_name: "assistant/ai/intent_classifier/walk_in" } do
        result = described_class.classify("start a haircut session for Juan to John")
        expect(result[:intent]).to eq(:walk_in_session)
      end

      it "classifies an out-of-scope message", vcr: { cassette_name: "assistant/ai/intent_classifier/out_of_scope" } do
        result = described_class.classify("delete customer C-JDC permanently")
        expect(result[:intent]).to eq(:out_of_scope)
      end
    end
  end
  ```

- [ ] **Step 2: Run only the `.parse` examples (no cassettes needed).**

  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/intent_classifier_spec.rb -e ".parse"
  ```
  Expected: fails with `uninitialized constant Assistant::AI::IntentClassifier`.

- [ ] **Step 3: Implement.**

  Create `app/domains/assistant/ai_agents/assistant/ai/intent_classifier.rb`:
  ```ruby
  # frozen_string_literal: true

  require "json"

  module Assistant
    module AI
      class IntentClassifier
        INTENTS = %i[
          create_customer update_customer find_customer
          queue_customer  walk_in_session finish_session
          add_order       remove_order    issue_invoice
          out_of_scope
        ].freeze

        SYSTEM_PROMPT = <<~PROMPT.freeze
          Classify the user message into one or more intents from this list:
          #{INTENTS.join(' | ')}

          Single intent: return { "intent": "<value>" }
          Multiple intents: return { "intent": "multi", "intents": ["<value>", "<value>"] }
          Out of scope (delete, export, payment capture, etc.): { "intent": "out_of_scope" }

          Respond with JSON only.
        PROMPT

        def self.classify(user_message)
          chat = RubyLLM.chat(model: "mistral-small-latest")
          chat.add_message(role: :system, content: SYSTEM_PROMPT)
          response = chat.ask(user_message)
          parse(response.content)
        end

        def self.parse(content)
          data = JSON.parse(content)
          if data["intent"] == "multi"
            valid = (Array(data["intents"]).map(&:to_sym) & INTENTS) - [:out_of_scope]
            { intent: :multi, intents: valid }
          else
            intent = data["intent"].to_s.to_sym
            { intent: INTENTS.include?(intent) ? intent : :out_of_scope }
          end
        rescue JSON::ParserError
          { intent: :out_of_scope }
        end
      end
    end
  end
  ```

- [ ] **Step 4: Run the parse examples.**

  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/intent_classifier_spec.rb -e ".parse"
  ```
  Expected: 3 examples, 0 failures.

- [ ] **Step 5: Note the unrecorded VCR examples for the user.**

  Print this reminder so it's visible in the task output:
  ```
  NOTE: spec/ai_agents/assistant/ai/intent_classifier_spec.rb has 2 VCR
  examples that need cassettes. Run manually:
    RERECORD_CASSETTES=1 with-rvm bin/rspec spec/ai_agents/assistant/ai/intent_classifier_spec.rb -e ".classify"
  ```

- [ ] **Step 6: Commit.**

  ```bash
  git add app/domains/assistant/ai_agents/assistant/ai/intent_classifier.rb \
          spec/ai_agents/assistant/ai/intent_classifier_spec.rb
  git commit -m "$(cat <<'EOF'
  ✨ Add Assistant::AI::IntentClassifier (LLM fallback)

  Mistral Small classifier for v2 routing. Symbol whitelist
  prevents the LLM from injecting unknown intents that
  would crash TASK_MAP.fetch. JSON parse errors degrade to
  :out_of_scope. .parse covered by unit specs; .classify
  needs VCR cassettes — record manually:
    RERECORD_CASSETTES=1 with-rvm bin/rspec \\
      spec/ai_agents/assistant/ai/intent_classifier_spec.rb -e .classify

  Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
  EOF
  )"
  ```

---

### Task 10: `Assistant::AI::Router` skeleton (TASK_MAP empty, `:out_of_scope` works)

The Router lands without any agents wired in — just the resume / dispatch / out-of-scope branches. The walk-in agent gets wired in Task 17.

**Files:**
- Create: `app/domains/assistant/ai_agents/assistant/ai/router.rb`
- Create: `spec/ai_agents/assistant/ai/router_spec.rb`

- [ ] **Step 1: Write the spec for the out-of-scope branch (no cassettes — stub the classifier).**

  Create `spec/ai_agents/assistant/ai/router_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Assistant::AI::Router do
    let(:chat) { create(:assistant_chat) }

    describe "#route — out of scope" do
      before do
        allow(Assistant::IntentRouter).to receive(:classify).and_return(intent: :unknown, confidence: :low)
        allow(Assistant::AI::IntentClassifier).to receive(:classify).and_return(intent: :out_of_scope)
      end

      it "broadcasts the OutOfScope reply" do
        expect(Assistant::AI::Broadcaster).to receive(:assistant).with(chat, Assistant::AI::OutOfScope.respond("x"))
        described_class.new(chat).route("delete everything")
      end

      it "does not write active_agent" do
        described_class.new(chat).route("delete everything")
        expect(chat.reload.ai_session).to eq({})
      end
    end
  end
  ```

  > **Note:** the existing `Assistant::IntentRouter#classify` (embedding-based) may have a different signature than `(user_message)` returning `{intent:, confidence:}`. Step 3 below adapts. If the existing class is instance-based (`Assistant::IntentRouter.new(chat, message).classify`), update the stub and the call site in the implementation accordingly.

- [ ] **Step 2: Run; confirm it fails.**

  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/router_spec.rb
  ```
  Expected: `uninitialized constant Assistant::AI::Router`.

- [ ] **Step 3: Inspect the existing `Assistant::IntentRouter` so the call shape is right.**

  ```bash
  rtk grep -n "class IntentRouter\|def classify\|def initialize\|def routed" app/domains/assistant/ai_agents/assistant/intent_router.rb
  ```
  Note its public surface. The Router below assumes a class-method `classify(message)` returning `{intent:, confidence:}` and no organization/chat arg. If the actual API differs, write a tiny adapter inside `Router#fast_path_classify` rather than changing `IntentRouter`.

- [ ] **Step 4: Implement.**

  Create `app/domains/assistant/ai_agents/assistant/ai/router.rb`:
  ```ruby
  # frozen_string_literal: true

  module Assistant
    module AI
      class Router
        # Wired up incrementally as agents land. Empty initially.
        TASK_MAP = {}.freeze

        def initialize(chat)
          @chat    = chat
          @session = SessionStore.load(chat)
        end

        def route(user_message)
          assert_tenant!

          # Phase 6 (Plan 4): return Planner.new(@chat).resume(user_message) if @session[:active_plan]
          return resume_active_agent(user_message) if @session[:active_agent]

          classification = classify(user_message)
          dispatch(classification, user_message)
        end

        private

        def classify(user_message)
          fast = fast_path_classify(user_message)
          return fast if fast && fast[:confidence] == :high

          IntentClassifier.classify(user_message)
        end

        # Bridge to the existing embedding-based classifier. If its API differs
        # from class-method classify(message), adapt here only.
        def fast_path_classify(user_message)
          return nil unless defined?(Assistant::IntentRouter)
          Assistant::IntentRouter.classify(user_message)
        rescue StandardError
          nil
        end

        def resume_active_agent(user_message)
          agent_sym   = @session[:active_agent].to_sym
          agent_class = self.class::TASK_MAP.fetch(agent_sym) {
            return Broadcaster.assistant(@chat, "Lost the thread of the conversation — please start over.")
          }
          result = agent_class.new(@session[:agent_state] || {}).advance(user_message)
          handle_result(result, agent: agent_sym)
        end

        def dispatch(classification, _user_message)
          case classification[:intent]
          when :multi
            # Phase 6 (Plan 4): Planner.new(@chat).plan(_user_message, classification[:intents])
            Broadcaster.assistant(@chat, "Multi-step requests aren't supported yet — try one at a time.")
          when :out_of_scope
            Broadcaster.assistant(@chat, OutOfScope.respond(_user_message))
          else
            agent_sym   = classification[:intent]
            agent_class = self.class::TASK_MAP[agent_sym]
            return Broadcaster.assistant(@chat, OutOfScope.respond(_user_message)) if agent_class.nil?

            result = agent_class.new.advance(_user_message)
            handle_result(result, agent: agent_sym)
          end
        end

        def handle_result(result, agent:)
          if result[:done] && result[:action]
            outcome = ToolExecutor.run(result[:action], result[:params])
            SessionStore.clear!(@chat, :active_agent)
            Broadcaster.assistant(@chat, format_outcome(result[:summary], outcome))
          elsif result[:done]
            SessionStore.clear!(@chat, :active_agent)
            Broadcaster.assistant(@chat, result[:reply])
          else
            SessionStore.save(@chat, active_agent: agent, agent_state: result[:agent_state])
            Broadcaster.assistant(@chat, result[:reply])
          end
        rescue Assistant::NeedsClarification => e
          SessionStore.save(@chat, active_agent: agent, agent_state: e.agent_state)
          Broadcaster.assistant(@chat, e.reply)
        end

        def format_outcome(summary, outcome)
          return summary if outcome.ok?
          "#{summary}\n\nCouldn't complete: #{outcome.error}"
        end

        def assert_tenant!
          expected = @chat.account.organization.tenant_name
          return if Apartment::Tenant.current == expected
          raise "Tenant mismatch: expected #{expected}, got #{Apartment::Tenant.current}"
        end
      end
    end
  end
  ```

  Lines flagged `# Phase 6 (Plan 4):` are placeholder comments noting where the Planner branches will land in a later plan.

- [ ] **Step 5: Run; expect the 2 examples to pass.**

  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/router_spec.rb
  ```
  If the `Assistant::IntentRouter.classify(user_message)` adapter call fails (wrong API), the spec stubs sidestep it — but the production path will fail later. Verify with the actual class API in Step 3.

- [ ] **Step 6: Commit.**

  ```bash
  git add app/domains/assistant/ai_agents/assistant/ai/router.rb \
          spec/ai_agents/assistant/ai/router_spec.rb
  git commit -m "$(cat <<'EOF'
  ✨ Add Assistant::AI::Router skeleton

  TASK_MAP is empty — agents wire themselves in via their
  own tasks. Resume/dispatch/out-of-scope branches are
  green; multi-intent and Planner branches are stubbed for
  Plan 4.

  Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
  EOF
  )"
  ```

---

### Task 11: Branch `ChatAskJob#ask` on the v2 flag

With Router in place but TASK_MAP empty, the v2 path is reachable but always falls through to "out of scope". This is intentional — wires the seam without changing prod behavior for non-flagged orgs.

**Files:**
- Modify: `app/domains/assistant/jobs/assistant/chat_ask_job.rb`
- Create: `spec/ai_agents/assistant/jobs/chat_ask_job_v2_spec.rb`

- [ ] **Step 1: Re-read the current job.**

  ```bash
  with-rvm bin/rails runner 'puts Assistant::ChatAskJob.instance_method(:ask).source_location.inspect'
  ```
  Then read `app/domains/assistant/jobs/assistant/chat_ask_job.rb` end-to-end. The current `#ask` calls `Assistant::IntentRouter.new(chatai, message)` and either `router.execute` or `chatai.ask(message)`. We need to *prepend* a v2 branch that activates only when `chat.account.organization.care_connect_v2?` is true.

- [ ] **Step 2: Write a spec for the branch.**

  Create `spec/ai_agents/assistant/jobs/chat_ask_job_v2_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Assistant::ChatAskJob, "#ask v2 flag" do
    let(:account)      { create(:account) }
    let(:organization) { account.organization }
    let(:job)          { described_class.new }

    before do
      allow(Account).to receive(:find).with(account.id).and_return(account)
      Current.account = account
      Current.organization = organization
    end

    it "routes to Assistant::AI::Router when the org has v2 enabled" do
      organization.update!(settings: organization.settings.merge("care_connect_v2" => true)) if organization.respond_to?(:settings)
      organization.update!(care_connect_v2_enabled: true) if organization.respond_to?(:care_connect_v2_enabled)

      router = instance_double(Assistant::AI::Router, route: nil)
      expect(Assistant::AI::Router).to receive(:new).and_return(router)
      expect(router).to receive(:route).with("hello v2")

      job.send(:ask, "hello v2")
    end

    it "uses the v1 supervisor path when v2 is disabled" do
      expect(Assistant::AI::Router).not_to receive(:new)
      expect_any_instance_of(Assistant::IntentRouter).to receive(:routed?).and_return(false)
      expect(job).to receive_message_chain(:chatai, :ask).with("hello v1")
      job.send(:ask, "hello v1")
    end
  end
  ```
  > Adjust factory names to match your project (`:account`, `:organization`). The exact `update!` to flip the flag depends on Task 3's path (2A vs 2B) — keep both lines so whichever applies actually flips it; the other no-ops on `respond_to?`.

- [ ] **Step 3: Run; confirm both fail until the branch is wired.**

  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/jobs/chat_ask_job_v2_spec.rb
  ```

- [ ] **Step 4: Add the branch.**

  Edit `app/domains/assistant/jobs/assistant/chat_ask_job.rb` — replace the `def ask(message)` method:
  ```ruby
  def ask(message)
    if Current.organization&.care_connect_v2?
      Assistant::AI::Router.new(chatai).route(message)
      return
    end

    router = Assistant::IntentRouter.new(chatai, message)
    if router.routed?
      router.execute
    else
      @reply = chatai.ask(message)
    end
  end
  ```
  > `chatai` here is an `Assistant::ChatAI` instance (an `Assistant::Chat` AR record). `Router#initialize` accepts the chat record. If the v2 path needs a *bare* `Assistant::Chat` rather than the `Assistant::ChatAI` STI variant, swap to `Assistant::Chat.find_or_create_by!(account: account)` in v2-only code — but **don't** touch `chatai` for the v1 path.

- [ ] **Step 5: Run the spec to verify both branches.**

  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/jobs/chat_ask_job_v2_spec.rb
  ```
  Expected: 2 examples, 0 failures.

- [ ] **Step 6: Run the full pre-existing ChatAskJob spec suite to confirm v1 wasn't broken.**

  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/jobs/
  ```

- [ ] **Step 7: Commit.**

  ```bash
  git add app/domains/assistant/jobs/assistant/chat_ask_job.rb \
          spec/ai_agents/assistant/jobs/chat_ask_job_v2_spec.rb
  git commit -m "$(cat <<'EOF'
  ✨ Branch ChatAskJob on care_connect_v2? flag

  When the account's organization has the flag enabled, route
  through Assistant::AI::Router. Otherwise the existing v1
  IntentRouter → ChatAI path is unchanged. Default off — no
  behaviour change for any org until the flag is flipped.

  Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
  EOF
  )"
  ```

---

### Task 12: Audit `Customer::Record.search`, `Provider::Profile.search`, `Catalog::Service.search` — add if missing

The walk-in agent calls these. They may already exist (used by v1 tools); if not, add a minimal name/code search.

**Files:**
- Possibly modify: `app/domains/customer/models/customer/record.rb`
- Possibly modify: `app/domains/provider/models/provider/profile.rb`
- Possibly modify: `app/domains/catalog/models/catalog/service.rb` (or wherever `Catalog::Service` lives)
- Possibly create: small spec files for any methods added

- [ ] **Step 1: Audit each model for an existing `search`.**

  ```bash
  with-rvm bin/rails runner 'puts Customer::Record.respond_to?(:search), Provider::Profile.respond_to?(:search), Catalog::Service.respond_to?(:search)'
  ```
  Three booleans. If all three are `true`, skip to Step 6.

- [ ] **Step 2: For each missing `.search`, find what fields exist.**

  ```bash
  with-rvm bin/rails runner 'puts Customer::Record.column_names'
  with-rvm bin/rails runner 'puts Provider::Profile.column_names'
  with-rvm bin/rails runner 'puts Catalog::Service.column_names'
  ```
  Note `code`, `full_name`, `name`, `first_name`, `last_name` — whichever apply. The search method matches both the code (exact) and the name (case-insensitive ILIKE).

- [ ] **Step 3: For each missing model, write a tiny spec.**

  Example (`spec/models/customer/record_search_spec.rb`):
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Customer::Record, ".search" do
    it "matches by exact code" do
      target = create(:customer_record, full_name: "Juan Dela Cruz")
      result = described_class.search(target.code)
      expect(result).to contain_exactly(target)
    end

    it "matches by case-insensitive partial name" do
      target = create(:customer_record, full_name: "Juan Dela Cruz")
      _other = create(:customer_record, full_name: "Maria Santos")
      expect(described_class.search("juan")).to include(target)
      expect(described_class.search("juan")).not_to include(_other)
    end
  end
  ```
  Mirror for `Provider::Profile` and `Catalog::Service` (use `name` instead of `full_name` for `Catalog::Service`).

- [ ] **Step 4: Run; confirm fail.**

  ```bash
  with-rvm bin/rspec spec/models/customer/record_search_spec.rb \
                     spec/models/provider/profile_search_spec.rb \
                     spec/models/catalog/service_search_spec.rb
  ```
  (Skip the ones whose model already has `.search`.)

- [ ] **Step 5: Implement the missing methods.**

  Pattern (Customer::Record):
  ```ruby
  scope :search, ->(query) {
    q = query.to_s.strip
    return none if q.empty?
    by_code = where(code: q)
    by_name = where("full_name ILIKE ?", "%#{sanitize_sql_like(q)}%")
    by_code.or(by_name)
  }
  ```
  For `Provider::Profile`, pick the equivalent name column (likely `full_name` or build a virtual full name from `first_name`/`last_name` — match what `Provider::ChatAgent` already does).
  For `Catalog::Service`, search by `name` only (no `code` field on services).

- [ ] **Step 6: Run; confirm green.**

  ```bash
  with-rvm bin/rspec spec/models/customer spec/models/provider spec/models/catalog
  ```

- [ ] **Step 7: Commit.**

  ```bash
  git add app/domains/customer app/domains/provider app/domains/catalog spec/models
  git commit -m "$(cat <<'EOF'
  ✨ Add Customer/Provider/Catalog .search class methods

  Required by Assistant::AI::WalkInSessionAgent for entity
  resolution. Match by exact code (where applicable) or
  ILIKE partial name. Skip steps if a search already
  existed; this commit only adds what was missing.

  Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
  EOF
  )"
  ```

---

### Task 13: Audit `Calendar::Event.enqueue_and_start!`; add if missing

The walk-in path needs a single transactional method that creates a queue entry already in `:in_progress` state. v1's existing flow (queue first, then start) is split across multiple calls — v2 collapses them.

**Files:**
- Possibly modify: `app/domains/calendar/models/calendar/event.rb` (or a concern thereof)
- Create: `spec/models/calendar/event_enqueue_and_start_spec.rb`

- [ ] **Step 1: Check what the model already exposes.**

  Use LSP:
  ```
  LSP operation=documentSymbol filePath=app/domains/calendar/models/calendar/event.rb line=1 character=1
  ```
  Look for `enqueue!`, `start!`, `enqueue_and_start!`, `finish!`. Also look at the v1 walk-in flow:
  ```bash
  rtk grep -rn "Calendar::Event" app/domains/calendar/jobs/ app/domains/assistant
  ```
  The existing `Calendar::CreateOrderJob` and `Calendar::ChatAgent` show how queue entries are created and transitioned today.

- [ ] **Step 2: Write the spec.**

  Create `spec/models/calendar/event_enqueue_and_start_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Calendar::Event, ".enqueue_and_start!" do
    let(:customer) { create(:customer_record) }
    let(:provider) { create(:provider_profile) }
    let(:order)    { create(:commerce_order, customer: customer, assignee: provider) }

    it "creates an event in :in_progress state" do
      event = described_class.enqueue_and_start!(
        customer_id: customer.id, provider_id: provider.id, order_id: order.id
      )
      expect(event).to be_persisted
      # The exact status enum may be :in_progress, :in_session, etc — match
      # whatever v1 uses for "session is currently happening".
      expect(event.status.to_s).to match(/in_(?:progress|session)|active/)
    end

    it "links to the customer and provider and order" do
      event = described_class.enqueue_and_start!(
        customer_id: customer.id, provider_id: provider.id, order_id: order.id
      )
      expect(event.customer_id).to eq(customer.id)
      # provider association name depends on Calendar::Event schema — may be
      # owner_id or provider_id. Adjust to match.
      expect(event.attributes["owner_id"] || event.attributes["provider_id"]).to eq(provider.id)
    end
  end
  ```
  > This spec is intentionally somewhat permissive about column names — Calendar::Event's schema mixes `owner` (provider) with other columns. Match what's actually there.

- [ ] **Step 3: Run; observe failure.**

  ```bash
  with-rvm bin/rspec spec/models/calendar/event_enqueue_and_start_spec.rb
  ```

- [ ] **Step 4: Implement.**

  In `app/domains/calendar/models/calendar/event.rb` (or a new concern under `app/domains/calendar/models/calendar/concerns/`), add:
  ```ruby
  def self.enqueue_and_start!(customer_id:, provider_id:, order_id:)
    transaction do
      event = create!(
        customer_id: customer_id,
        owner_id:    provider_id,        # or :provider_id — match schema
        # other required columns: starts_at, ends_at, etc — set to now or
        # whatever v1's queue-then-start flow sets.
      )
      event.send(:start!) if event.respond_to?(:start!, true)
      # If status is managed by AASM/state-machines, transition explicitly:
      # event.transition_to!(:in_progress)
      event
    end
  end
  ```
  This is one of the places where the existing model's exact API matters. Look at v1's existing `Calendar::ChatAgent::Tools::StartSession` (or equivalent) to see the canonical state transition. Reuse — don't re-implement.

- [ ] **Step 5: Run; confirm green.**

  ```bash
  with-rvm bin/rspec spec/models/calendar
  ```

- [ ] **Step 6: Commit.**

  ```bash
  git add app/domains/calendar spec/models/calendar
  git commit -m "$(cat <<'EOF'
  ✨ Add Calendar::Event.enqueue_and_start!

  Single transactional entry point used by the v2 walk-in
  agent. Wraps the existing queue-then-start flow in one
  call. Skips steps if v1 already had this method.

  Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
  EOF
  )"
  ```

---

### Task 14: `Assistant::AI::FieldExtractor` + `extract_session_fields`

**Files:**
- Create: `app/domains/assistant/ai_agents/assistant/ai/field_extractor.rb`
- Create: `spec/ai_agents/assistant/ai/field_extractor_spec.rb`

- [ ] **Step 1: Write the spec (no cassettes — user records).**

  Create `spec/ai_agents/assistant/ai/field_extractor_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Assistant::AI::FieldExtractor, type: :llm_chat do
    describe ".extract_session_fields (VCR — record manually)", vcr: { cassette_name: "assistant/ai/field_extractor/session" } do
      it "extracts customer_name, service_names, provider_name" do
        result = described_class.extract_session_fields(
          "start a haircut session for Juan Dela Cruz to John"
        )
        expect(result[:customer_name]).to match(/juan/i)
        expect(result[:service_names]).to include(/haircut/i)
        expect(result[:provider_name]).to match(/john/i)
      end
    end
  end
  ```

- [ ] **Step 2: Implement.**

  Create `app/domains/assistant/ai_agents/assistant/ai/field_extractor.rb`:
  ```ruby
  # frozen_string_literal: true

  module Assistant
    module AI
      module FieldExtractor
        SESSION_TOOL = {
          name: "extract_session_fields",
          description: "Extract fields needed to start a service session",
          parameters: {
            type: "object",
            properties: {
              customer_name:  { type: "string" },
              customer_code:  { type: "string" },
              service_names:  { type: "array", items: { type: "string" } },
              provider_name:  { type: "string" }
            }
          }
        }.freeze

        def self.extract_session_fields(user_message)
          chat = RubyLLM.chat(model: "mistral-small-latest")
          chat.with_tool(SESSION_TOOL)
          response = chat.ask("Extract session fields: #{user_message}")
          args = response.tool_calls.first&.arguments || {}
          args.to_h.symbolize_keys
        end
      end
    end
  end
  ```

- [ ] **Step 3: Note for the user (no cassette runs in this commit).**

  ```
  NOTE: spec/ai_agents/assistant/ai/field_extractor_spec.rb is a VCR
  spec. Record the cassette manually:
    RERECORD_CASSETTES=1 with-rvm bin/rspec spec/ai_agents/assistant/ai/field_extractor_spec.rb
  ```

- [ ] **Step 4: Commit.**

  ```bash
  git add app/domains/assistant/ai_agents/assistant/ai/field_extractor.rb \
          spec/ai_agents/assistant/ai/field_extractor_spec.rb
  git commit -m "$(cat <<'EOF'
  ✨ Add Assistant::AI::FieldExtractor (session extractor)

  Mistral Small with structured tool call. extract_session_fields
  is the only extractor in this commit — others land alongside
  their respective agents.

  VCR cassette pending — record manually.

  Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
  EOF
  )"
  ```

---

### Task 15: `Assistant::AI::SessionOrchestrator.start!`

Transactional wrapper around `Commerce::Order.create!` + line items + `Calendar::Event.enqueue_and_start!`. Pure Ruby — no LLM.

**Files:**
- Create: `app/domains/assistant/ai_agents/assistant/ai/session_orchestrator.rb`
- Create: `spec/ai_agents/assistant/ai/session_orchestrator_spec.rb`

- [ ] **Step 1: Write the spec.**

  Create `spec/ai_agents/assistant/ai/session_orchestrator_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Assistant::AI::SessionOrchestrator do
    let(:customer) { create(:customer_record) }
    let(:provider) { create(:provider_profile) }
    let(:service)  { create(:catalog_service, price: 250) }

    describe ".start!" do
      it "creates an order, line item(s), and an in-progress event" do
        result = described_class.start!(
          customer_id: customer.id, provider_id: provider.id, service_ids: [service.id]
        )
        expect(result[:order]).to be_persisted
        expect(result[:order].line_items.count).to eq(1)
        expect(result[:event]).to be_persisted
        expect(result[:event].status.to_s).to match(/in_(?:progress|session)|active/)
      end

      it "is fully transactional — partial failure rolls back the order" do
        allow(Calendar::Event).to receive(:enqueue_and_start!).and_raise(ActiveRecord::RecordInvalid.new(Calendar::Event.new))

        expect {
          begin
            described_class.start!(
              customer_id: customer.id, provider_id: provider.id, service_ids: [service.id]
            )
          rescue ActiveRecord::RecordInvalid
            # expected
          end
        }.not_to change(Commerce::Order, :count)
      end

      it "creates one line item per service id" do
        s2 = create(:catalog_service, name: "Hair Color", price: 500)
        result = described_class.start!(
          customer_id: customer.id, provider_id: provider.id, service_ids: [service.id, s2.id]
        )
        expect(result[:order].line_items.count).to eq(2)
      end
    end
  end
  ```

- [ ] **Step 2: Run; confirm fail.**

  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/session_orchestrator_spec.rb
  ```

- [ ] **Step 3: Implement.**

  Create `app/domains/assistant/ai_agents/assistant/ai/session_orchestrator.rb`:
  ```ruby
  # frozen_string_literal: true

  module Assistant
    module AI
      class SessionOrchestrator
        def self.start!(customer_id:, provider_id:, service_ids:)
          ActiveRecord::Base.transaction do
            order = Commerce::Order.create!(customer_id: customer_id, assignee_id: provider_id)

            service_ids.each do |sid|
              service = Catalog::Service.find(sid)
              order.line_items.create!(
                kind:       :service,
                item:       service,
                unit_price: service.price
              )
            end

            event = Calendar::Event.enqueue_and_start!(
              customer_id: customer_id,
              provider_id: provider_id,
              order_id:    order.id
            )

            { order: order.reload, event: event, customer: order.customer }
          end
        end
      end
    end
  end
  ```
  Validate the actual `Commerce::Order.create!` API: `assignee_id` may be `assignee` (polymorphic) or `provider_id` or `pro_id`. If `assignee_id` doesn't exist, look at `app/domains/commerce/models/commerce/order.rb` for the right column. Same for `line_items.create!` — `kind`, `item`, `unit_price` are standard but verify.

- [ ] **Step 4: Run; confirm green.**

  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/session_orchestrator_spec.rb
  ```

- [ ] **Step 5: Commit.**

  ```bash
  git add app/domains/assistant/ai_agents/assistant/ai/session_orchestrator.rb \
          spec/ai_agents/assistant/ai/session_orchestrator_spec.rb
  git commit -m "$(cat <<'EOF'
  ✨ Add Assistant::AI::SessionOrchestrator.start!

  Transactional walk-in: order + line items + in-progress
  event. Pure Ruby — used by ToolExecutor (and reusable from
  other callers, e.g. controllers/jobs/console).

  Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
  EOF
  )"
  ```

---

### Task 16: `ToolExecutor#start_walk_in_session`

The action method that the `WalkInSessionAgent` will reference.

**Files:**
- Modify: `app/domains/assistant/ai_agents/assistant/ai/tool_executor.rb`
- Modify: `spec/ai_agents/assistant/ai/tool_executor_spec.rb`

- [ ] **Step 1: Add the spec.**

  Append to `spec/ai_agents/assistant/ai/tool_executor_spec.rb`:
  ```ruby
  describe "#start_walk_in_session" do
    let(:customer) { create(:customer_record) }
    let(:provider) { create(:provider_profile) }
    let(:service)  { create(:catalog_service, price: 250) }

    it "delegates to SessionOrchestrator.start!" do
      result = described_class.run(:start_walk_in_session,
        customer_id: customer.id, provider_id: provider.id, service_ids: [service.id])
      expect(result.ok?).to be true
      expect(result.payload[:order]).to be_persisted
    end
  end
  ```

- [ ] **Step 2: Run; confirm fail.**

  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/tool_executor_spec.rb -e "start_walk_in_session"
  ```

- [ ] **Step 3: Add the method.**

  Edit `app/domains/assistant/ai_agents/assistant/ai/tool_executor.rb` — append inside the class body:
  ```ruby
  def start_walk_in_session(customer_id:, provider_id:, service_ids:)
    payload = SessionOrchestrator.start!(customer_id:, provider_id:, service_ids:)
    Result.new(ok: true, payload: payload)
  end
  ```

- [ ] **Step 4: Run; confirm green.**

  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/tool_executor_spec.rb
  ```

- [ ] **Step 5: Commit.**

  ```bash
  git add app/domains/assistant/ai_agents/assistant/ai/tool_executor.rb \
          spec/ai_agents/assistant/ai/tool_executor_spec.rb
  git commit -m "$(cat <<'EOF'
  ✨ Wire :start_walk_in_session action into ToolExecutor

  Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
  EOF
  )"
  ```

---

### Task 17: `Assistant::AI::Agents::WalkInSessionAgent`

The full state machine: `:resolving → :confirming → :done`, with `NeedsClarification` on ambiguous matches.

**Files:**
- Create: `app/domains/assistant/ai_agents/assistant/ai/agents/walk_in_session_agent.rb`
- Create: `spec/ai_agents/assistant/ai/agents/walk_in_session_agent_spec.rb`

- [ ] **Step 1: Write the spec — happy path.**

  Create `spec/ai_agents/assistant/ai/agents/walk_in_session_agent_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Assistant::AI::Agents::WalkInSessionAgent do
    let(:provider) { create(:provider_profile, full_name: "John Santos") }
    let(:service)  { create(:catalog_service, name: "Haircut", price: 250) }
    let(:customer) { create(:customer_record, full_name: "Juan Dela Cruz") }

    before do
      provider; service; customer  # ensure persisted
      allow(Assistant::AI::FieldExtractor).to receive(:extract_session_fields)
        .and_return(customer_name: "Juan", service_names: ["haircut"], provider_name: "John")
    end

    describe "#advance — :resolving → :confirming" do
      it "extracts, resolves, and asks for confirmation" do
        result = described_class.new.advance("start a haircut session for Juan to John")

        expect(result[:reply]).to include("Juan Dela Cruz", "Haircut", "John Santos")
        expect(result[:agent_state]).to include(state: :confirming)
      end
    end

    describe "#advance — :confirming with yes" do
      it "returns the start_walk_in_session action" do
        state = {
          state:     :confirming,
          collected: { customer_name: "Juan", service_names: ["haircut"], provider_name: "John" },
          customer:  { id: customer.id, code: customer.code, full_name: customer.full_name },
          provider:  { id: provider.id, full_name: provider.full_name },
          services:  [{ id: service.id, name: service.name, price: service.price.to_s }]
        }
        result = described_class.new(state).advance("yes")
        expect(result[:done]).to be true
        expect(result[:action]).to eq(:start_walk_in_session)
        expect(result[:params]).to include(customer_id: customer.id, provider_id: provider.id)
        expect(result[:params][:service_ids]).to contain_exactly(service.id)
      end
    end

    describe "#advance — :confirming with no" do
      it "returns to :resolving" do
        state = { state: :confirming, collected: {}, customer: nil, provider: nil, services: [] }
        result = described_class.new(state).advance("no")
        expect(result[:agent_state][:state]).to eq(:resolving)
        expect(result[:reply]).to match(/what should i change|cancelled/i)
      end
    end

    describe "#advance — :confirming with ambiguous input" do
      it "stays in :confirming and re-prompts" do
        state = { state: :confirming, collected: {}, customer: nil, provider: nil, services: [] }
        result = described_class.new(state).advance("uhh")
        expect(result[:agent_state][:state]).to eq(:confirming)
        expect(result[:reply]).to match(/yes or no/i)
      end
    end

    describe "#advance — :resolving with ambiguous customer" do
      it "raises NeedsClarification" do
        create(:customer_record, full_name: "Juan Reyes")
        # both Juan Dela Cruz and Juan Reyes match
        expect {
          described_class.new.advance("start a haircut session for Juan to John")
        }.to raise_error(Assistant::NeedsClarification, /which one|multiple/i)
      end
    end

    describe "#advance — :resolving with no matching customer" do
      it "auto-resolves a new customer with the extracted name" do
        allow(Assistant::AI::FieldExtractor).to receive(:extract_session_fields)
          .and_return(customer_name: "Maria Cruz", service_names: ["haircut"], provider_name: "John")

        result = described_class.new.advance("start a haircut session for Maria Cruz")
        expect(result[:agent_state][:state]).to eq(:confirming)
        expect(result[:reply]).to include("Maria Cruz", "new")
      end
    end
  end
  ```

- [ ] **Step 2: Run; confirm fail.**

  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/agents/walk_in_session_agent_spec.rb
  ```

- [ ] **Step 3: Implement.**

  Create `app/domains/assistant/ai_agents/assistant/ai/agents/walk_in_session_agent.rb`:
  ```ruby
  # frozen_string_literal: true

  module Assistant
    module AI
      module Agents
        class WalkInSessionAgent < Assistant::BaseAgent
          def advance(user_message)
            case @state
            when :resolving  then resolve_and_confirm(user_message)
            when :confirming then handle_confirmation(user_message)
            else
              raise "WalkInSessionAgent in unexpected state: #{@state.inspect}"
            end
          end

          private

          def resolve_and_confirm(user_message)
            @collected = FieldExtractor.extract_session_fields(user_message)

            @customer = resolve_customer(@collected[:customer_name], @collected[:customer_code])
            @provider = resolve_provider(@collected[:provider_name])
            @services = resolve_services(Array(@collected[:service_names]))

            @state = :confirming
            { reply: confirmation_summary, agent_state: serialize }
          end

          def handle_confirmation(user_message)
            if affirmative?(user_message)
              @state = :done
              {
                action:  :start_walk_in_session,
                params:  {
                  customer_id: @customer[:id],
                  provider_id: @provider[:id],
                  service_ids: @services.map { |s| s[:id] }
                },
                done:    true,
                summary: success_summary
              }
            elsif negative?(user_message)
              @state = :resolving
              { reply: "Okay, what should I change?", agent_state: serialize }
            else
              { reply: "I didn't catch that — reply yes or no.", agent_state: serialize }
            end
          end

          def resolve_customer(name, code)
            return resolve_by_code(Customer::Record, code) if code.present?

            results = Customer::Record.search(name).to_a
            case results.size
            when 0
              { id: nil, code: nil, full_name: name, new: true }
            when 1
              h = results.first
              { id: h.id, code: h.code, full_name: h.full_name, new: false }
            else
              raise NeedsClarification.new(
                reply:       customer_choice_prompt(results),
                agent_state: serialize
              )
            end
          end

          def resolve_provider(name)
            return nil if name.blank?
            results = Provider::Profile.search(name).to_a
            raise NeedsClarification.new(reply: "I don't know that provider.", agent_state: serialize) if results.empty?
            raise NeedsClarification.new(reply: "Multiple providers match — which one?", agent_state: serialize) if results.size > 1
            { id: results.first.id, full_name: results.first.full_name }
          end

          def resolve_services(names)
            raise NeedsClarification.new(reply: "Which service?", agent_state: serialize) if names.empty?

            names.map do |name|
              hits = Catalog::Service.search(name).to_a
              raise NeedsClarification.new(reply: "I don't know that service: #{name}", agent_state: serialize) if hits.empty?
              raise NeedsClarification.new(reply: "Multiple services match #{name} — which one?", agent_state: serialize) if hits.size > 1
              { id: hits.first.id, name: hits.first.name, price: hits.first.price.to_s }
            end
          end

          def resolve_by_code(klass, code)
            rec = klass.find_by(code: code)
            raise NeedsClarification.new(reply: "No #{klass.name} with code #{code}.", agent_state: serialize) unless rec
            { id: rec.id, code: rec.code, full_name: rec.try(:full_name) || rec.try(:name) }
          end

          def confirmation_summary
            services_line = @services.map { |s| s[:name] }.join(", ")
            tag = @customer[:new] ? " (new)" : ""
            <<~MSG.strip
              Please confirm:
                Customer:  #{@customer[:full_name]}#{tag}#{customer_code_suffix}
                Service:   #{services_line}
                Provider:  #{@provider[:full_name]}
              Reply yes to start the session.
            MSG
          end

          def customer_code_suffix
            return "" unless @customer[:code]
            " (#{@customer[:code]})"
          end

          def customer_choice_prompt(records)
            options = records.each_with_index.map { |r, i| "#{i + 1}. #{r.full_name} (#{r.code})" }
            "I found multiple customers — which one?\n" + options.join("\n")
          end

          def success_summary
            "Session started — #{@services.map { |s| s[:name] }.join(', ')} for #{@customer[:full_name]}."
          end

          def restore(state)
            @customer = state[:customer]
            @provider = state[:provider]
            @services = state[:services] || []
          end

          def extra_serialize
            { customer: @customer, provider: @provider, services: @services }
          end
        end
      end
    end
  end
  ```

- [ ] **Step 4: Run the spec; expect green.**

  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/agents/walk_in_session_agent_spec.rb
  ```
  If a "no matching customer" example fails because the agent tries to resolve a provider on `provider_name: "John"` but no factory created John for that example, set the factory in `before` for that example block. Adjust narrowly — don't change agent semantics.

- [ ] **Step 5: Commit.**

  ```bash
  git add app/domains/assistant/ai_agents/assistant/ai/agents/walk_in_session_agent.rb \
          spec/ai_agents/assistant/ai/agents/walk_in_session_agent_spec.rb
  git commit -m "$(cat <<'EOF'
  ✨ Add Assistant::AI::Agents::WalkInSessionAgent

  First v2 task agent — proves the architecture end-to-end.
  State machine :resolving → :confirming → :done. Auto-creates
  unknown walk-in customers; raises NeedsClarification on
  ambiguous customer / provider / service.

  Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
  EOF
  )"
  ```

---

### Task 18: Wire `WalkInSessionAgent` into `Router::TASK_MAP`

**Files:**
- Modify: `app/domains/assistant/ai_agents/assistant/ai/router.rb`
- Modify: `spec/ai_agents/assistant/ai/router_spec.rb`

- [ ] **Step 1: Add an integration spec covering the wired agent.**

  Append to `spec/ai_agents/assistant/ai/router_spec.rb`:
  ```ruby
  describe "#route — walk_in_session wired" do
    let(:provider) { create(:provider_profile, full_name: "John Santos") }
    let(:service)  { create(:catalog_service, name: "Haircut", price: 250) }
    let(:customer) { create(:customer_record, full_name: "Juan Dela Cruz") }

    before do
      provider; service; customer
      allow(Assistant::IntentRouter).to receive(:classify).and_return(intent: :walk_in_session, confidence: :high)
      allow(Assistant::AI::FieldExtractor).to receive(:extract_session_fields)
        .and_return(customer_name: "Juan", service_names: ["haircut"], provider_name: "John")
    end

    it "broadcasts the confirmation prompt and saves active_agent" do
      described_class.new(chat).route("start a haircut session for Juan to John")

      msg = chat.reload.messages.last
      expect(msg.content).to include("Reply yes")
      expect(chat.ai_session["active_agent"]).to eq("walk_in_session")
    end

    it "executes ToolExecutor on yes confirmation" do
      described_class.new(chat).route("start a haircut session for Juan to John")
      expect {
        described_class.new(chat.reload).route("yes")
      }.to change(Commerce::Order, :count).by(1)

      expect(chat.reload.ai_session).to eq({})
    end
  end
  ```

- [ ] **Step 2: Run; expect fail (TASK_MAP empty).**

  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/router_spec.rb
  ```

- [ ] **Step 3: Wire the agent.**

  Edit `app/domains/assistant/ai_agents/assistant/ai/router.rb` — replace `TASK_MAP = {}.freeze` with:
  ```ruby
  TASK_MAP = {
    walk_in_session: Agents::WalkInSessionAgent
  }.freeze
  ```

  Confirm the agent constant is autoloadable from this path. Rails Zeitwerk should find `Assistant::AI::Agents::WalkInSessionAgent` at `app/domains/assistant/ai_agents/assistant/ai/agents/walk_in_session_agent.rb` automatically — but if the existing `_organization` / `_conversation` underscore-prefix convention applies here, mirror it. Run `with-rvm bin/rails zeitwerk:check` after the wire to confirm.

- [ ] **Step 4: Run.**

  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/router_spec.rb
  ```
  Expected: all examples green.

- [ ] **Step 5: Commit.**

  ```bash
  git add app/domains/assistant/ai_agents/assistant/ai/router.rb \
          spec/ai_agents/assistant/ai/router_spec.rb
  git commit -m "$(cat <<'EOF'
  ✨ Wire WalkInSessionAgent into Router::TASK_MAP

  v2 walk-in is now end-to-end through the Router for any
  organization with care_connect_v2? = true.

  Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
  EOF
  )"
  ```

---

### Task 19: End-to-end feature spec via `ChatAskJob` (cassette deferred to user)

The final stitch: a feature spec that drives a real `Assistant::Chat` through `ChatAskJob` with the v2 flag on, simulating the staff message → confirmation → execution flow. Uses the existing `llm_chat` helper if already v2-aware; otherwise extends it.

**Files:**
- Possibly modify: `spec/support/llm_chat.rb`
- Create: `spec/ai_agents/assistant/ai/feature/walk_in_session_spec.rb`

- [ ] **Step 1: Inspect the existing `llm_chat` helper.**

  ```bash
  rtk grep -n "def llm_chat" spec/support/
  ```
  Read the implementation. It probably builds an `Assistant::Chat`, enqueues `ChatAskJob`, performs jobs synchronously, and returns the latest assistant message content.

- [ ] **Step 2: If `llm_chat` doesn't already accept a tenant/org parameter, extend it.**

  Add (or edit) to `spec/support/llm_chat.rb`:
  ```ruby
  # Extends llm_chat to flip the v2 flag on the test organization for the
  # duration of the spec. No-op for v1-flagged specs.
  def llm_chat_v2(message)
    org = Current.organization || Organization.first
    if org.respond_to?(:settings)
      org.update!(settings: org.settings.merge("care_connect_v2" => true))
    elsif org.respond_to?(:care_connect_v2_enabled)
      org.update!(care_connect_v2_enabled: true)
    end
    llm_chat(message)
  ensure
    if org.respond_to?(:settings)
      org.update!(settings: org.settings.except("care_connect_v2"))
    elsif org.respond_to?(:care_connect_v2_enabled)
      org.update!(care_connect_v2_enabled: false)
    end
  end
  ```

- [ ] **Step 3: Write the feature spec.**

  Create `spec/ai_agents/assistant/ai/feature/walk_in_session_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe "v2 — walk-in session end-to-end", type: :llm_chat do
    let!(:provider) { create(:provider_profile, full_name: "John Santos") }
    let!(:service)  { create(:catalog_service, name: "Haircut", price: 250) }

    it "creates a customer, starts session, on confirmation",
       vcr: { cassette_name: "assistant/ai/feature/walk_in_session" } do
      response = llm_chat_v2("start a haircut session for Juan Dela Cruz to John")
      expect(response).to include("Juan Dela Cruz", "Haircut", "John Santos", "Reply yes")

      response = llm_chat_v2("yes")
      expect(response).to match(/session started|order #/i)

      created_customer = Customer::Record.find_by(full_name: "Juan Dela Cruz")
      expect(created_customer).to be_present
      expect(Calendar::Event.where(customer: created_customer)).to exist
    end
  end
  ```

- [ ] **Step 4: Note for the user (cassette pending).**

  ```
  NOTE: spec/ai_agents/assistant/ai/feature/walk_in_session_spec.rb
  drives real Mistral Small calls. Record the cassette manually:
    RERECORD_CASSETTES=1 with-rvm bin/rspec \
      spec/ai_agents/assistant/ai/feature/walk_in_session_spec.rb
  Until then, leave the spec marked pending or skip it in CI.
  ```

- [ ] **Step 5: Run a sanity-check verifying the file at least parses.**

  ```bash
  with-rvm bin/rspec --dry-run spec/ai_agents/assistant/ai/feature/walk_in_session_spec.rb
  ```
  Expected: prints the example name with no syntax errors.

- [ ] **Step 6: Commit.**

  ```bash
  git add spec/support/llm_chat.rb \
          spec/ai_agents/assistant/ai/feature/walk_in_session_spec.rb
  git commit -m "$(cat <<'EOF'
  🧪 Add v2 walk-in session feature spec (cassette pending)

  Drives Assistant::Chat → ChatAskJob → Assistant::AI::Router
  → WalkInSessionAgent → ToolExecutor → SessionOrchestrator
  with the care_connect_v2 flag on for the test org. VCR
  cassette to be recorded manually.

  Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
  EOF
  )"
  ```

---

### Task 20: Mark the prior plan-execute PRD as superseded

**Files:**
- Modify: `docs/prd/plan_execute_multi_agent.md`

- [ ] **Step 1: Add a status header to the existing PRD.**

  Edit `docs/prd/plan_execute_multi_agent.md`. After the existing front-matter (likely first ~5 lines), insert:
  ```markdown
  > **Status: superseded** by `docs/superpowers/specs/2026-05-08-care-connect-v2-design.md`.
  > v2 uses an inline Planner with sequential execution and a single confirmation,
  > persisting only via the `ai_session` JSONB on `Assistant::Chat`. No `ExecutionPlan`
  > AR model, no `PlanExecutorJob`. The artifacts described in this document
  > (`PlannerTool`, `RetryPlanTool`, `PlanExecutor`, `PlanBuilder`, `PlanSchema`,
  > `Assistant::ExecutionPlan`, `PlanExecutorJob`) remain in the v1 supervisor
  > path. They will be removed when v1 is sunset (Phase 9 of the v2 spec).
  ```

- [ ] **Step 2: Commit.**

  ```bash
  git add docs/prd/plan_execute_multi_agent.md
  git commit -m "$(cat <<'EOF'
  📝 Mark plan_execute_multi_agent.md as superseded

  Replaced by docs/superpowers/specs/2026-05-08-care-connect-v2-design.md
  which uses an inline Planner with single-confirmation atomicity.
  Existing v1 plan-execute artifacts remain until v1 sunset.

  Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
  EOF
  )"
  ```

---

## Closing checklist

After all tasks above are complete, verify:

- [ ] `with-rvm bin/rspec spec/ai_agents/assistant` is fully green (no v2 specs failing).
- [ ] `with-rvm bin/rspec spec/ai_agents/customer spec/ai_agents/calendar spec/ai_agents/commerce spec/ai_agents/provider` is still fully green (v1 untouched).
- [ ] `with-rvm bin/rails zeitwerk:check` passes.
- [ ] `with-rvm bundle exec rubocop -a app/domains/assistant/ai_agents/assistant/ai spec/ai_agents/assistant/ai` shows no offenses.
- [ ] Three VCR cassettes still need manual recording — call them out at handoff:
  - `spec/cassettes/assistant/ai/intent_classifier/`
  - `spec/cassettes/assistant/ai/field_extractor/`
  - `spec/cassettes/assistant/ai/feature/walk_in_session/`
- [ ] No production org has `care_connect_v2_enabled` flipped on. The flag stays default-off until cassettes are in place and a dev/staging org has been smoke-tested manually.

## Out of scope for this plan

- The other 8 sub-agents (Plans 2–4).
- The Planner / multi-intent / `advance_with_params` overrides (Plan 4).
- Embedding centroid retraining (Phase 7 — operational, separate workstream).
- Production rollout, FB Messenger migration, v1 sunset (Phases 8–9).
