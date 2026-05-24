# Care Connect v2 — Phase 9: v1 Sunset

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Delete the entire v1 supervisor stack now that v2 is feature-complete. After this plan, the only agent path is `Assistant::AI::Router → Assistant::AI::Agents::*`. The `care_connect_v2_enabled` flag is removed (v2 is the only path), the `assistant_execution_plans` table is dropped, and ~30 v1 files are gone.

**Architecture:** Mechanical deletion in dependency order. Flip the default first (so v2 actually serves all traffic), then delete specs (so the suite doesn't reference deleted classes), then delete code in leaf-first order, then drop migrations and update docs.

**Tech Stack:** Ruby 3.x · Rails 8 · RSpec · plain `git rm` + small edits.

**Source spec:** `docs/superpowers/specs/2026-05-08-care-connect-v2-design.md` §10.4 Phase 9.

**Risk awareness:**
- This branch (`catalyst-ui-kit`) has NOT been through Phase 8 (production pilot). v2 was validated by feature spec + unit specs, not by real-world traffic.
- After deletion, there's NO rollback path within the branch. To roll back, you `git revert` or branch off pre-Phase-9.
- FB Messenger (`Webhooks::Messenger::AssistantController` → `MessageDeliveriesJob` → `RouteMessaging` → `Conversation::Record#chat`) does NOT reference any v1 supervisor class directly — it has its own message-queuing chain. Verified during audit. Deleting v1 should not break Messenger ingress, but a Messenger smoke test is part of T8.

**Conventions** (carried from Plans 1-4):
- `with-rvm bin/rspec <path>`. RVM required.
- No `git commit`; user reviews + commits.
- `rtk` prefix for git/grep commands.
- Each task lands cleanly with the full spec suite green before the next task starts.

---

## File Inventory (everything that gets deleted or modified)

### Files to DELETE (production code)

**v1 supervisor:**
- `app/domains/assistant/ai_agents/assistant/chat_ai.rb`
- `app/domains/assistant/ai_agents/assistant/chat_ai/` (entire subdir — tools.rb and any nested files)
- `app/domains/assistant/ai_agents/assistant/chat_base_agent.rb`
- `app/domains/assistant/ai_agents/assistant/conversational_agent.rb`
- `app/domains/assistant/ai_agents/assistant/base_tool.rb`
- `app/domains/assistant/ai_agents/assistant/conversational_sub_agent_tool.rb`

**v1 plan-execute artifacts** (superseded by v2 Planner):
- `app/domains/assistant/ai_agents/assistant/plan_executor.rb`
- `app/domains/assistant/ai_agents/assistant/planner_tool.rb`
- `app/domains/assistant/ai_agents/assistant/retry_plan_tool.rb`
- `app/domains/assistant/ai_agents/assistant/plan_builder.rb`
- `app/domains/assistant/ai_agents/assistant/plan_schema.rb`
- `app/domains/assistant/models/assistant/execution_plan.rb`
- `app/domains/assistant/jobs/assistant/plan_executor_job.rb`

**v1 embedding stack:**
- `app/domains/assistant/ai_agents/assistant/intent_router.rb`
- `app/domains/assistant/ai_agents/assistant/intent_classifier.rb`
- `app/domains/assistant/ai_agents/assistant/domain_centroids.rb`

**Domain v1 sub-agents (entire `ai_agents/<domain>` subdirs):**
- `app/domains/customer/ai_agents/customer/chat_agent.rb` + `chat_agent/` subdir
- `app/domains/customer/ai_agents/customer/sub_agent_tool.rb`
- `app/domains/calendar/ai_agents/calendar/chat_agent.rb` + `chat_agent/` subdir
- `app/domains/calendar/ai_agents/calendar/sub_agent_tool.rb`
- `app/domains/commerce/ai_agents/commerce/chat_agent.rb` + `chat_agent/` subdir
- `app/domains/commerce/ai_agents/commerce/sub_agent_tool.rb`
- `app/domains/provider/ai_agents/provider/chat_agent.rb` + `chat_agent/` subdir
- `app/domains/provider/ai_agents/provider/sub_agent_tool.rb`

### Files to DELETE (specs + cassettes)

- `spec/ai_agents/assistant/chat_ai_spec.rb`
- `spec/ai_agents/assistant/chat_ai/` (entire subdir — `transient_instructions_spec.rb` etc.)
- `spec/ai_agents/assistant/base_tool_spec.rb`
- `spec/ai_agents/customer/` (entire subdir — chat_agent_spec.rb + tools/ specs)
- `spec/ai_agents/calendar/` (entire subdir)
- `spec/ai_agents/commerce/` (entire subdir)
- `spec/ai_agents/provider/` (entire subdir)
- `spec/domains/assistant/ai_agents/assistant/plan_builder_spec.rb`
- `spec/domains/assistant/ai_agents/assistant/plan_executor_spec.rb`
- `spec/domains/assistant/ai_agents/assistant/planner_tool_spec.rb`
- `spec/domains/assistant/ai_agents/assistant/retry_plan_tool_spec.rb`
- `spec/domains/assistant/models/assistant/execution_plan_spec.rb`
- `spec/shared_examples/chat_ai_conversations.rb`
- `spec/cassettes/assistant/chat_ai/` (entire dir)
- Plus any v1 cassettes scattered under other dirs — audit + delete in T2

### Files to MODIFY

| Path | Change |
|---|---|
| `app/domains/assistant/jobs/assistant/chat_ask_job.rb` | Remove v2 flag branch; always call `Assistant::AI::Router.new(chatai).route(message)` |
| `app/models/organization.rb` | Remove `care_connect_v2?` predicate |
| `config/console_chat.rb` | Update to use `Assistant::AI::Router` instead of `Assistant::ChatAI`, or delete if unused |
| `app/domains/assistant/ARCHITECTURE.md` | Strip v1 sections; add note pointing to v2 ADR |
| `app/domains/calendar/ARCHITECTURE.md` | Remove `Assistant::ChatAI` references |
| `docs/adr/0011-sub-agent-inject-halt-pattern.md` | Add "Status: superseded" header |

### NEW migrations

| Path | Purpose |
|---|---|
| `db/migrate/<timestamp>_drop_care_connect_v2_enabled_from_organizations.rb` | Drop the boolean column |
| `db/migrate/<timestamp>_drop_assistant_execution_plans.rb` | Drop the table backing the deleted `Assistant::ExecutionPlan` model |

### NEW docs

| Path | Purpose |
|---|---|
| `docs/adr/0013-task-scoped-agent-architecture.md` | Codify the v2 architectural decision (per spec §10.5) |

---

## Task list

### Task 1: Pre-deletion audit + ChatAskJob default flip

Before any deletion, flip `ChatAskJob` to always use v2. This way every test and dev console exercise hits v2 BEFORE v1 disappears. If anything breaks, we catch it now instead of mid-deletion.

**Files:**
- Modify: `app/domains/assistant/jobs/assistant/chat_ask_job.rb`
- Modify: `app/models/organization.rb`
- Modify: `spec/ai_agents/assistant/jobs/chat_ask_job_v2_spec.rb` (update the "v2 disabled" expectation)

- [ ] **Step 1: Read the current ChatAskJob to confirm the v2 branch shape.**
  ```bash
  rtk grep -n "care_connect_v2\|Assistant::AI::Router\|Assistant::IntentRouter" app/domains/assistant/jobs/assistant/chat_ask_job.rb
  ```

- [ ] **Step 2: Replace `#ask` to always call the v2 Router.**

  Edit `app/domains/assistant/jobs/assistant/chat_ask_job.rb`. Find:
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
  Replace with:
  ```ruby
  def ask(message)
    Assistant::AI::Router.new(chatai).route(message)
  end
  ```

- [ ] **Step 3: Remove the `care_connect_v2?` predicate from Organization.**

  Edit `app/models/organization.rb`. Find:
  ```ruby
  def care_connect_v2? = care_connect_v2_enabled?
  ```
  Delete that one line. (The column itself comes off in T6 — leave it for now so existing tests don't NameError.)

- [ ] **Step 4: Update the v2 ChatAskJob spec.**

  Edit `spec/ai_agents/assistant/jobs/chat_ask_job_v2_spec.rb`. The existing "when the org has v2 disabled" example now needs to expect v2 routing regardless. Replace the spec body so the file has exactly:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Assistant::ChatAskJob, "#ask" do
    let!(:account)      { create(:account) }
    let(:organization)  { Organization.current }
    let(:job)           { described_class.new }

    before do
      allow(Account).to receive(:find).with(account.id).and_return(account)
      Current.account      = account
      Current.organization = organization
    end

    after do
      Current.account      = nil
      Current.organization = nil
    end

    it "routes every message through Assistant::AI::Router" do
      router = instance_double(Assistant::AI::Router, route: nil)
      expect(Assistant::AI::Router).to receive(:new).and_return(router)
      expect(router).to receive(:route).with("hello")

      job.send(:ask, "hello")
    end

    it "does not invoke the v1 IntentRouter" do
      router = instance_double(Assistant::AI::Router, route: nil)
      allow(Assistant::AI::Router).to receive(:new).and_return(router)
      expect(Assistant::IntentRouter).not_to receive(:new)

      job.send(:ask, "hello")
    end
  end
  ```

- [ ] **Step 5: Run the v2 spec suite to confirm everything still passes with v2 as the only path.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai spec/ai_agents/assistant/jobs/chat_ask_job_v2_spec.rb
  ```
  Expected: same green baseline.

- [ ] **Step 6: Run the full v1 spec suite to see what breaks.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant spec/ai_agents/customer spec/ai_agents/calendar spec/ai_agents/commerce spec/ai_agents/provider 2>&1 | tail -10
  ```
  Expected: pre-existing v1 failures remain. New failures may appear — for example, anything that asserted on v1 fallback behavior via `ChatAskJob`. Note the count and continue.

- [ ] **Step 7: Stage (DO NOT COMMIT).**
  ```bash
  git add app/domains/assistant/jobs/assistant/chat_ask_job.rb \
          app/models/organization.rb \
          spec/ai_agents/assistant/jobs/chat_ask_job_v2_spec.rb
  ```

---

### Task 2: Delete v1 specs and cassettes

Specs first, because Rails autoload doesn't load specs — deleting the spec doesn't break the app. Deleting the spec FIRST means when we delete the production code, the test suite doesn't NameError on missing constants.

**Files:** all v1 spec files + cassette directories listed in the inventory above.

- [ ] **Step 1: Confirm working tree is clean except for T1's staged changes.**
  ```bash
  rtk git status
  ```

- [ ] **Step 2: Inventory v1 cassettes.**
  ```bash
  ls spec/cassettes/assistant/chat_ai/ 2>/dev/null
  rtk grep -rln "ChatAI\|chat_ai" spec/cassettes/ 2>/dev/null | head -10
  ```

- [ ] **Step 3: Delete v1 supervisor specs via `git rm`.**

  Run these one at a time so any unexpected file path errors are visible:
  ```bash
  git rm -r spec/ai_agents/assistant/chat_ai_spec.rb \
            spec/ai_agents/assistant/chat_ai/ \
            spec/ai_agents/assistant/base_tool_spec.rb 2>&1
  ```

- [ ] **Step 4: Delete v1 domain-agent specs.**
  ```bash
  git rm -r spec/ai_agents/customer/ \
            spec/ai_agents/calendar/ \
            spec/ai_agents/commerce/ \
            spec/ai_agents/provider/
  ```

- [ ] **Step 5: Delete v1 plan-execute specs.**
  ```bash
  git rm spec/domains/assistant/ai_agents/assistant/plan_builder_spec.rb \
         spec/domains/assistant/ai_agents/assistant/plan_executor_spec.rb \
         spec/domains/assistant/ai_agents/assistant/planner_tool_spec.rb \
         spec/domains/assistant/ai_agents/assistant/retry_plan_tool_spec.rb \
         spec/domains/assistant/models/assistant/execution_plan_spec.rb
  ```

- [ ] **Step 6: Delete the shared examples file.**
  ```bash
  git rm spec/shared_examples/chat_ai_conversations.rb
  ```
  Verify nothing still references it:
  ```bash
  rtk grep -rn "chat_ai_conversations" spec/ 2>/dev/null
  ```
  Expected: no matches.

- [ ] **Step 7: Delete v1 cassettes.**
  ```bash
  git rm -r spec/cassettes/assistant/chat_ai/
  ```
  Then check for any orphan cassettes referencing v1:
  ```bash
  rtk grep -rln "Assistant/ChatAI\|chat_ai/" spec/cassettes 2>/dev/null | head -10
  ```
  If any remain (e.g. under domain subdirs), delete them too with `git rm`.

- [ ] **Step 8: Run the v2 suite to confirm it's still green.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai spec/models/calendar/event_enqueue_spec.rb 2>&1 | tail -5
  ```
  Expected: 126 examples, 0 failures (same baseline as Plan 4).

- [ ] **Step 9: Stage (DO NOT COMMIT).** `git rm` already stages deletions.
  ```bash
  rtk git status
  ```

---

### Task 3: Delete v1 production code — domain sub-agents

Delete the 4 domain `ChatAgent` files and their `*/chat_agent/` tool subdirs, plus the 4 `SubAgentTool` files. These are leaf-level v1 code — they depend on `Assistant::ChatBaseAgent` and various ruby_llm DSLs, but nothing currently calls them now that `ChatAskJob` is v2-only.

**Files:**
- Delete: `app/domains/customer/ai_agents/customer/chat_agent.rb` + `app/domains/customer/ai_agents/customer/chat_agent/` (entire subdir)
- Delete: `app/domains/customer/ai_agents/customer/sub_agent_tool.rb`
- Same for `calendar`, `commerce`, `provider` domains

- [ ] **Step 1: Confirm no caller references domain ChatAgents.**

  Check each domain agent isn't referenced from outside its own folder. For Customer:
  ```bash
  rtk grep -rln "Customer::ChatAgent\|Customer::SubAgentTool" app/ spec/ 2>/dev/null | grep -v "app/domains/customer/ai_agents"
  ```
  Expected: empty (after T1 and T2). If anything appears, investigate before deleting. Repeat for calendar, commerce, provider.

- [ ] **Step 2: Delete Customer v1 agents + tools.**
  ```bash
  git rm -r app/domains/customer/ai_agents/customer/chat_agent.rb \
            app/domains/customer/ai_agents/customer/chat_agent/ \
            app/domains/customer/ai_agents/customer/sub_agent_tool.rb
  ```

- [ ] **Step 3: Delete Calendar v1 agents + tools.**
  ```bash
  git rm -r app/domains/calendar/ai_agents/calendar/chat_agent.rb \
            app/domains/calendar/ai_agents/calendar/chat_agent/ \
            app/domains/calendar/ai_agents/calendar/sub_agent_tool.rb
  ```

- [ ] **Step 4: Delete Commerce v1 agents + tools.**
  ```bash
  git rm -r app/domains/commerce/ai_agents/commerce/chat_agent.rb \
            app/domains/commerce/ai_agents/commerce/chat_agent/ \
            app/domains/commerce/ai_agents/commerce/sub_agent_tool.rb
  ```

- [ ] **Step 5: Delete Provider v1 agents + tools.**
  ```bash
  git rm -r app/domains/provider/ai_agents/provider/chat_agent.rb \
            app/domains/provider/ai_agents/provider/chat_agent/ \
            app/domains/provider/ai_agents/provider/sub_agent_tool.rb
  ```

- [ ] **Step 6: Run zeitwerk + v2 suite.**
  ```bash
  with-rvm bin/rails zeitwerk:check 2>&1 | tail -5
  with-rvm bin/rspec spec/ai_agents/assistant/ai 2>&1 | tail -5
  ```
  Expected: zeitwerk passes (or fails only on unrelated pre-existing issues like the `Middleware::ViteDevtoolsProxy` we saw earlier). v2 spec: 126 examples, 0 failures.

- [ ] **Step 7: Stage (DO NOT COMMIT).**

---

### Task 4: Delete v1 supervisor and conversational agent

Now delete the central v1 classes. By this point nothing references them.

**Files:**
- Delete: `app/domains/assistant/ai_agents/assistant/chat_ai.rb`
- Delete: `app/domains/assistant/ai_agents/assistant/chat_ai/` (entire subdir)
- Delete: `app/domains/assistant/ai_agents/assistant/chat_base_agent.rb`
- Delete: `app/domains/assistant/ai_agents/assistant/conversational_agent.rb`
- Delete: `app/domains/assistant/ai_agents/assistant/conversational_sub_agent_tool.rb`
- Delete: `app/domains/assistant/ai_agents/assistant/base_tool.rb` (verify no v2 dependency first)

- [ ] **Step 1: Verify `Assistant::BaseTool` is not used by v2.**
  ```bash
  rtk grep -rln "Assistant::BaseTool\|< BaseTool\b" app/ 2>/dev/null | head
  ```
  Expected: only references inside the file itself or v1-already-deleted callers. If v2 references it (e.g. by `Assistant::AI::*` somewhere), STOP and report — that's an undocumented dependency.

- [ ] **Step 2: Delete the supervisor.**
  ```bash
  git rm app/domains/assistant/ai_agents/assistant/chat_ai.rb \
         app/domains/assistant/ai_agents/assistant/chat_base_agent.rb \
         app/domains/assistant/ai_agents/assistant/conversational_agent.rb \
         app/domains/assistant/ai_agents/assistant/conversational_sub_agent_tool.rb \
         app/domains/assistant/ai_agents/assistant/base_tool.rb
  ```

- [ ] **Step 3: Delete the chat_ai subdir if it exists.**
  ```bash
  ls app/domains/assistant/ai_agents/assistant/chat_ai/ 2>/dev/null
  git rm -r app/domains/assistant/ai_agents/assistant/chat_ai/ 2>/dev/null || true
  ```

- [ ] **Step 4: Run zeitwerk + v2 suite.**
  ```bash
  with-rvm bin/rails zeitwerk:check 2>&1 | tail -5
  with-rvm bin/rspec spec/ai_agents/assistant/ai 2>&1 | tail -5
  ```
  Expected: zeitwerk green, v2 spec green.

- [ ] **Step 5: Stage.**

---

### Task 5: Delete v1 plan-execute artifacts (superseded by v2 Planner)

The plan-execute scaffolding never made it to production but it's been in the codebase. v2's Planner replaced its intent entirely.

**Files:**
- Delete: `app/domains/assistant/ai_agents/assistant/plan_executor.rb`
- Delete: `app/domains/assistant/ai_agents/assistant/planner_tool.rb`
- Delete: `app/domains/assistant/ai_agents/assistant/retry_plan_tool.rb`
- Delete: `app/domains/assistant/ai_agents/assistant/plan_builder.rb`
- Delete: `app/domains/assistant/ai_agents/assistant/plan_schema.rb`
- Delete: `app/domains/assistant/models/assistant/execution_plan.rb`
- Delete: `app/domains/assistant/jobs/assistant/plan_executor_job.rb`

- [ ] **Step 1: Verify nothing references these.**
  ```bash
  rtk grep -rln "Assistant::ExecutionPlan\|Assistant::PlanExecutor\|Assistant::PlanBuilder\|Assistant::PlannerTool\|Assistant::RetryPlanTool\|Assistant::PlanSchema\|Assistant::PlanExecutorJob" app/ spec/ 2>/dev/null | head
  ```
  Expected: matches only inside the files themselves. (Specs were deleted in T2.) If there's a stray reference, investigate before deletion.

- [ ] **Step 2: Delete.**
  ```bash
  git rm app/domains/assistant/ai_agents/assistant/plan_executor.rb \
         app/domains/assistant/ai_agents/assistant/planner_tool.rb \
         app/domains/assistant/ai_agents/assistant/retry_plan_tool.rb \
         app/domains/assistant/ai_agents/assistant/plan_builder.rb \
         app/domains/assistant/ai_agents/assistant/plan_schema.rb \
         app/domains/assistant/models/assistant/execution_plan.rb \
         app/domains/assistant/jobs/assistant/plan_executor_job.rb
  ```

- [ ] **Step 3: Run zeitwerk.**
  ```bash
  with-rvm bin/rails zeitwerk:check 2>&1 | tail -5
  ```

- [ ] **Step 4: Stage.**

---

### Task 6: Delete v1 embedding stack

`Assistant::IntentRouter`, `Assistant::IntentClassifier`, `Assistant::DomainCentroids` were the v1 fast-path. v2's `Assistant::AI::Router` doesn't call them (it always falls through to the LLM `Assistant::AI::IntentClassifier`). Phase 7 had planned to retrain centroids to support v2 intents — but Phase 7 is operational ML work, not in-codebase. With Phase 9, we accept "LLM always" as the steady state.

**Files:**
- Delete: `app/domains/assistant/ai_agents/assistant/intent_router.rb`
- Delete: `app/domains/assistant/ai_agents/assistant/intent_classifier.rb`
- Delete: `app/domains/assistant/ai_agents/assistant/domain_centroids.rb`

Plus look for v1-only specs covering these.

- [ ] **Step 1: Verify nothing references them.**
  ```bash
  rtk grep -rln "Assistant::IntentRouter\|Assistant::IntentClassifier\|Assistant::DomainCentroids" app/ spec/ 2>/dev/null | head
  ```
  Expected: only the files themselves. (The chat_ask_job_v2_spec from T1 references `Assistant::IntentRouter` in its `expect(...).not_to receive(:new)` assertion — that assertion now refers to a class that doesn't exist. Remove the `not_to receive` line from the spec, since the class is gone and the negative expectation is meaningless.)

- [ ] **Step 2: Trim the `chat_ask_job_v2_spec.rb` "does not invoke the v1 IntentRouter" example.**

  Edit `spec/ai_agents/assistant/jobs/chat_ask_job_v2_spec.rb`. Delete this whole `it` block:
  ```ruby
  it "does not invoke the v1 IntentRouter" do
    router = instance_double(Assistant::AI::Router, route: nil)
    allow(Assistant::AI::Router).to receive(:new).and_return(router)
    expect(Assistant::IntentRouter).not_to receive(:new)

    job.send(:ask, "hello")
  end
  ```

- [ ] **Step 3: Delete the v1 embedding files.**
  ```bash
  git rm app/domains/assistant/ai_agents/assistant/intent_router.rb \
         app/domains/assistant/ai_agents/assistant/intent_classifier.rb \
         app/domains/assistant/ai_agents/assistant/domain_centroids.rb
  ```

- [ ] **Step 4: Run zeitwerk + ChatAskJob spec.**
  ```bash
  with-rvm bin/rails zeitwerk:check 2>&1 | tail -5
  with-rvm bin/rspec spec/ai_agents/assistant/jobs/chat_ask_job_v2_spec.rb 2>&1 | tail -5
  ```
  Expected: zeitwerk green, ChatAskJob spec 1 example / 0 failures (after the deletion in Step 2).

- [ ] **Step 5: Stage.**

---

### Task 7: Drop the feature flag column + ExecutionPlan table

Now that no production code references `care_connect_v2_enabled` or `Assistant::ExecutionPlan`, drop the underlying tables/columns.

**Files:**
- Create: `db/migrate/<timestamp>_drop_care_connect_v2_enabled_from_organizations.rb`
- Create: `db/migrate/<timestamp>_drop_assistant_execution_plans.rb`

- [ ] **Step 1: Generate the column-drop migration.**
  ```bash
  with-rvm bin/rails generate migration DropCareConnectV2EnabledFromOrganizations
  ```
  Edit the generated migration:
  ```ruby
  # frozen_string_literal: true

  class DropCareConnectV2EnabledFromOrganizations < ActiveRecord::Migration[8.0]
    def change
      remove_column :organizations, :care_connect_v2_enabled, :boolean,
                    default: false, null: false
    end
  end
  ```

- [ ] **Step 2: Generate the table-drop migration.**
  ```bash
  with-rvm bin/rails generate migration DropAssistantExecutionPlans
  ```

  First inspect the current schema to capture the table shape for the reversible `create_table` (so `db:rollback` works):
  ```bash
  with-rvm bin/rails runner 'puts ActiveRecord::Base.connection.columns(:assistant_execution_plans).map { |c| [c.name, c.type, c.null] }.inspect'
  ```

  Then edit the generated migration:
  ```ruby
  # frozen_string_literal: true

  class DropAssistantExecutionPlans < ActiveRecord::Migration[8.0]
    def change
      drop_table :assistant_execution_plans do |t|
        # Reproduce the original column shape so rollback works.
        # Read the columns from db/schema.rb before this migration runs
        # and paste them here. Example (real values come from your
        # `bin/rails runner` output above):
        #   t.bigint   "assistant_chat_id", null: false
        #   t.string   "status", null: false
        #   t.jsonb    "steps", default: {}, null: false
        #   t.datetime "created_at", null: false
        #   t.datetime "updated_at", null: false
        # ... etc.
      end
    end
  end
  ```
  Fill in the column shape from Step 2's runner output exactly.

- [ ] **Step 3: Run migrations in dev + test DBs.**
  ```bash
  with-rvm bin/rails db:migrate
  RAILS_ENV=test with-rvm bin/rails db:migrate
  ```
  Expected: both succeed. Verify the column and table are gone:
  ```bash
  with-rvm bin/rails runner 'puts Organization.columns_hash.key?("care_connect_v2_enabled"); puts ActiveRecord::Base.connection.table_exists?(:assistant_execution_plans)'
  ```
  Expected: `false` twice.

- [ ] **Step 4: Run v2 suite + Organization spec.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai spec/models/organization_spec.rb 2>&1 | tail -10
  ```
  The Organization spec from Plan 1 T3 has two examples on `#care_connect_v2?` — those will now fail since the method is gone (deleted in T1) and the column is gone (T7). Delete the `describe "#care_connect_v2?"` block from `spec/models/organization_spec.rb`.

- [ ] **Step 5: Run again to confirm green.**
  ```bash
  with-rvm bin/rspec spec/models/organization_spec.rb
  ```

- [ ] **Step 6: Stage migrations + schema.rb + spec edit.**

---

### Task 8: Update dev tools + docs

**Files:**
- Modify: `config/console_chat.rb`
- Modify: `app/domains/assistant/ARCHITECTURE.md`
- Modify: `app/domains/calendar/ARCHITECTURE.md`
- Modify: `docs/adr/0011-sub-agent-inject-halt-pattern.md` (mark superseded)
- Create: `docs/adr/0013-task-scoped-agent-architecture.md`

- [ ] **Step 1: Update `config/console_chat.rb`.**

  Read the existing file:
  ```bash
  cat config/console_chat.rb
  ```

  `Assistant::ChatAI` was deleted in T4. Either delete `config/console_chat.rb` (if unused) or replace its contents with a v2-friendly version that uses the base `Assistant::Chat`:

  ```ruby
  require "factory_bot"
  include FactoryBot::Syntax::Methods

  Organization.last.switch! if Rails.env.development?

  Current.account      = Account.first
  Current.organization = Organization.current

  @chat = Assistant::Chat.find_or_create_by!(account: Account.first)

  def chat = @chat
  def router = @router ||= Assistant::AI::Router.new(@chat)

  def reset_chat
    @chat = Assistant::Chat.find_or_create_by!(account: Account.first)
    @router = nil
  end

  def send_message(text)
    router.route(text)
    chat.assistant_messages
        .where(role: "assistant")
        .where.not("content LIKE ?", '{"transient_system_messages%')
        .reorder(created_at: :desc)
        .first
  end

  def chat_all_messages
    chat.assistant_messages.order(:created_at)
  end
  ```

  Check `git log -- config/console_chat.rb` for recent activity. If nobody's touched it in 6+ months, delete the file outright with `git rm config/console_chat.rb`.

- [ ] **Step 2: Trim `app/domains/assistant/ARCHITECTURE.md`.**

  Open the file. Find sections describing v1 (`ChatAI`, `SubAgentTool`, `ChatBaseAgent`, `PlannerTool`, etc.). Either:
  - Replace each with a one-line "Removed in Phase 9 sunset — see ADR 0013" note, OR
  - Rewrite the document to describe only v2.

  Recommended: short rewrite. The doc should explain `Assistant::AI::Router`, `Assistant::AI::Agents::*`, `Assistant::AI::Planner`, `Assistant::AI::SessionStore`, `Assistant::AI::ToolExecutor` — the live architecture.

- [ ] **Step 3: Trim `app/domains/calendar/ARCHITECTURE.md`.**

  Find any `Assistant::ChatAI` references. Replace with `Assistant::AI::Router` or just remove the reference if it's noise.

- [ ] **Step 4: Mark ADR 0011 as superseded.**

  Edit `docs/adr/0011-sub-agent-inject-halt-pattern.md`. After the existing front-matter, add:
  ```markdown
  > **Status: superseded** by `docs/adr/0013-task-scoped-agent-architecture.md`.
  > The SubAgentTool inject-then-halt pattern only applied to the v1 supervisor
  > (`Assistant::ChatAI` + `*::SubAgentTool`). All of those classes were removed
  > in the Phase 9 sunset (2026-05-16). v2's `Assistant::AI::Router` uses a
  > different mechanism — deterministic state-machine agents with the `done:`
  > return shape replacing inject-halt.
  ```

- [ ] **Step 5: Write ADR 0013.**

  Create `docs/adr/0013-task-scoped-agent-architecture.md`:
  ```markdown
  # ADR 0013: Task-Scoped Agent Architecture (v2)

  **Status:** Accepted
  **Date:** 2026-05-16
  **Supersedes:** ADR 0011

  ## Context

  v1 used a supervisor pattern: `Assistant::ChatAI` (a `RubyLLM::Agent`) routed
  every message through domain-scoped sub-agents (Customer/Calendar/Commerce/
  Provider) via `SubAgentTool`s. The supervisor relied on the LLM to decide
  confirmation state, multi-step coordination, and tool dispatch — which
  produced inconsistent output, confirmation bypass risk, and untestable
  state transitions.

  ## Decision

  Adopt task-scoped agents:

  - `Assistant::AI::Router` — thin LLM intent classifier + dispatch
  - `Assistant::AI::Agents::*` — one Ruby state-machine class per intent
    (`:resolving → :confirming → :done`)
  - `Assistant::AI::ToolExecutor` — pure ActiveRecord, no LLM
  - `Assistant::AI::Planner` — multi-intent decomposition with a single
    plan-level confirmation
  - `Assistant::AI::SessionStore` — persists plan state on `Assistant::Chat`

  Confirmation is regex-matched in Ruby, not LLM-decided. The LLM is used
  only for intent classification and structured field extraction; every
  state transition is deterministic.

  ## Consequences

  - **Predictable output** — return values are structured Hashes with three
    fixed shapes.
  - **Independently testable** — each layer has its own unit/integration spec.
    Full v2 suite covers 126 examples without LLM calls (cassettes pinned).
  - **New intent cost** — one new agent class + one TASK_MAP entry. No
    routing changes.
  - **Lost capability** — v1's `ConversationalAgent` ("chat with me about
    anything") is gone. v2 refuses out-of-scope messages with a fixed reply.
    This is intentional per the staff-facing scope.

  ## References

  - Spec: `docs/superpowers/specs/2026-05-08-care-connect-v2-design.md`
  - Plans 1-4: `docs/superpowers/plans/2026-05-{08,11,12}-care-connect-v2-*.md`
  - Phase 9 sunset: `docs/superpowers/plans/2026-05-16-care-connect-v2-phase-9-sunset.md`
  - Superseded ADR: `docs/adr/0011-sub-agent-inject-halt-pattern.md`
  ```

- [ ] **Step 6: Stage docs + console_chat.**

---

### Task 9: Final sweep — full suite + zeitwerk + manual smoke test

**Files:** none modified — verification only.

- [ ] **Step 1: Run the entire spec suite.**
  ```bash
  with-rvm bin/rspec 2>&1 | tail -15
  ```
  Expected: 0 failures. Pre-existing flaky/skipped specs may remain (especially anything with LLM dependencies that don't have cassettes), but nothing should reference deleted v1 classes. If a failure mentions a deleted constant (NameError on `Assistant::ChatAI` etc.), that's a stray reference that needs cleanup before commit.

- [ ] **Step 2: Run zeitwerk check.**
  ```bash
  with-rvm bin/rails zeitwerk:check 2>&1 | tail -10
  ```
  Expected: "All is good!" or only pre-existing unrelated warnings (the `Middleware::ViteDevtoolsProxy` issue we've seen before is unchanged by Phase 9).

- [ ] **Step 3: Confirm no v1 constants are referenced anywhere.**
  ```bash
  rtk grep -rln "Assistant::ChatAI\|Assistant::ChatBaseAgent\|Assistant::ConversationalAgent\|Assistant::IntentRouter\|Assistant::IntentClassifier\|Assistant::DomainCentroids\|Assistant::PlannerTool\|Assistant::RetryPlanTool\|Assistant::PlanExecutor\|Assistant::PlanBuilder\|Assistant::PlanSchema\|Assistant::ExecutionPlan\|Assistant::PlanExecutorJob\|Assistant::BaseTool\|Customer::ChatAgent\|Calendar::ChatAgent\|Commerce::ChatAgent\|Provider::ChatAgent\|::SubAgentTool" app/ spec/ config/ 2>/dev/null | grep -v "docs/" | head -20
  ```
  Expected: empty result. Anything that comes back is a leftover that needs an Edit pass to remove the reference (or — if it's a doc-style comment — leave it; only flag references in executable code).

- [ ] **Step 4: Boot the dev server and load the chat UI manually.**

  Run separately in the user's terminal (not via Bash tool, since `bin/dev` is interactive):
  ```
  bin/dev
  ```
  Then open the chat UI, send a message, confirm the v2 path responds. This is a smoke check that nothing critical was missed.

- [ ] **Step 5: Smoke-check FB Messenger ingress.**

  Open a Rails console:
  ```bash
  with-rvm bin/rails console
  ```
  Inside the console:
  ```ruby
  Webhooks::Messenger::RouteMessaging.instance_methods - Object.methods
  # Just confirm the class still loads. No assertion needed.
  ```
  If the class loads without NameError, the Messenger ingress is intact.

- [ ] **Step 6: Stage anything from the smoke testing (probably nothing — verification only).**

---

## Closing checklist

After all tasks above are complete:

- [ ] `with-rvm bin/rspec` runs green (full suite — modulo pre-existing flakies).
- [ ] `with-rvm bin/rails zeitwerk:check` passes.
- [ ] `rtk grep -rln "Assistant::ChatAI" app/ spec/ config/` returns nothing (docs OK).
- [ ] `db/schema.rb` no longer contains `care_connect_v2_enabled` or `assistant_execution_plans`.
- [ ] `Organization` model has no `care_connect_v2?` method.
- [ ] `ChatAskJob#ask` is two lines (just `Router.new(chatai).route(message)`).
- [ ] `docs/adr/0011-sub-agent-inject-halt-pattern.md` is marked superseded.
- [ ] `docs/adr/0013-task-scoped-agent-architecture.md` exists.
- [ ] Manual smoke test: web chat works, FB Messenger ingress loads.

## What v2 looks like after Phase 9

- Single chat path: `ChatAskJob → Assistant::AI::Router → Assistant::AI::Agents::* → Assistant::AI::ToolExecutor → ActiveRecord`.
- Multi-intent: `Router → Assistant::AI::Planner → tasks sequentially`.
- No feature flag — v2 is the only thing.
- No `ExecutionPlan` table, no `transient_system_messages` injection, no `RubyLLM::Tool`-based v1 SubAgentTools.
- Embedding fast-path classifier is GONE — every fresh-turn classification goes to `mistral-small-latest`. If LLM call latency becomes a problem, retrain centroids for v2 intents as a follow-up (originally Phase 7 of the spec).

## Out of scope for Phase 9

- Migrating FB Messenger from `Conversation::Record#chat` queue path to `Assistant::AI::Router`. Messenger is left untouched — it was always parallel to the web chat, and v1 supervisor was never on its critical path.
- Retraining `IntentRouter` centroids (was Phase 7 — deleted here since the v1 router itself is gone).
- Removing `Assistant::Message`'s `transient_system_messages` column/concern. v1 used it; v2 does not. The column can stay; cleaning it up is out of scope but a future small commit.
