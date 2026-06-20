# Platform-Knowledge GuideAgent Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let staff ask the assistant to explain the platform (concepts, how-tos, capabilities, business rules) and get a real grounded answer instead of "I didn't catch that."

**Architecture:** A new read-only `Assistant::GuideAgent` answers platform questions from a curated `Assistant::PlatformKnowledge` constant. The classifier's `:meta` category is broadened to catch concept/how-to/rule questions and routed to the GuideAgent (replacing the static `META_REPLY`). As a backstop, the orchestrator stops dropping `DispatchAgent` `unfulfilled` responses.

**Tech Stack:** Ruby on Rails, `ruby_llm` (`RubyLLM::Agent`), Mistral (`mistral-small-latest`), RSpec + VCR, `ros-apartment` multi-tenancy.

## Global Constraints

- **Commits require explicit user authorization** (per `CLAUDE.md`). The "Commit" step in each task means: `git add` the listed files and PAUSE for the user to review and commit. Do **not** run `git commit` unless the user has lifted this rule for the session.
- **`# frozen_string_literal: true`** at the top of every new Ruby file.
- **Freeze constant values** (`.freeze` on the knowledge heredoc and example arrays).
- **Prefer symbols** for hash default/constant values.
- **RuboCop:** run `bin/rubocop <changed_file>` on changed Ruby files and fix offenses — BUT do not re-run or fuss over RuboCop purely for prompt/heredoc *text* edits (project preference: heredoc prompt copy is not code style).
- **Multi-tenancy:** specs run inside the `acme-test-01` tenant automatically (`spec/support/database_cleaner.rb`); no manual `switch` needed.
- **LLM specs** are tagged (`:mistral`) and use VCR cassettes matched on `%i[method uri]`. Record new cassettes once with `RERECORD_CASSETTES=1 bundle exec rspec <file>` (requires live Mistral API access), then re-run normally to confirm replay.
- **Ruby commands** must be run through the project's version manager (`with-rvm bundle exec rspec …` / `with-rvm bin/rubocop …`).
- **Message envelope:** assistant replies that carry text use `{status: <symbol>, message: <string>}.to_json` as `content`. `Assistant::Message` extracts `status` for the frontend and the `message` key as the rendered `text`. Use `status: :done` for a successful answer.

---

## File Structure

- `app/domains/assistant/services/platform_knowledge.rb` *(new)* — curated staff-facing knowledge constant. Data only.
- `app/domains/assistant/services/guide_agent.rb` *(new)* — read-only Q&A agent grounded in `PlatformKnowledge`.
- `app/domains/assistant/services/category_centroids.rb` *(modify)* — broaden `EXAMPLES[:meta]`.
- `app/domains/assistant/services/category_classifier.rb` *(modify)* — broaden `:meta` prompt + add disambiguation.
- `app/domains/assistant/services/orchestrator.rb` *(modify)* — `:meta` → GuideAgent path; add `unfulfilled` case.
- `app/domains/assistant/services/dispatch_agent.rb` *(modify)* — cross-reference comment only (sync note).
- `app/domains/assistant/ARCHITECTURE.md` *(modify)* — document the GuideAgent path.
- Specs alongside, under `spec/domains/assistant/`.

---

## Task 1: `Assistant::PlatformKnowledge` constant module

**Files:**
- Create: `app/domains/assistant/services/platform_knowledge.rb`
- Test: `spec/domains/assistant/platform_knowledge_spec.rb`

**Interfaces:**
- Produces: `Assistant::PlatformKnowledge::CONTENT` → frozen `String` (the knowledge doc).

- [ ] **Step 1: Write the failing test**

```ruby
# spec/domains/assistant/platform_knowledge_spec.rb
require "rails_helper"

RSpec.describe Assistant::PlatformKnowledge do
  describe "CONTENT" do
    subject(:content) { described_class::CONTENT }

    it "is a frozen, non-empty string" do
      expect(content).to be_a(String)
      expect(content).to be_frozen
      expect(content).not_to be_empty
    end

    it "covers the four knowledge areas" do
      expect(content).to match(/patronage/i)        # concepts
      expect(content).to match(/walk-?in/i)
      expect(content).to match(/regular/i)
      expect(content).to match(/start.*session/i)   # how-to
      expect(content).to match(/concern/i)          # business rules
      expect(content).to match(/cashier/i)
    end
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/assistant/platform_knowledge_spec.rb`
Expected: FAIL — `uninitialized constant Assistant::PlatformKnowledge`.

- [ ] **Step 3: Write the module**

```ruby
# app/domains/assistant/services/platform_knowledge.rb
# frozen_string_literal: true

module Assistant
  # Single source of truth for staff-facing platform knowledge that the
  # GuideAgent answers from. Data only — no behaviour.
  #
  # SYNC NOTE: the business-rule numbers below (report concern thresholds,
  # cashier requirement) are intentionally duplicated from the DispatchAgent
  # prompt (app/domains/assistant/services/dispatch_agent.rb — "## Reports"
  # and "## Cashier requirement"). If you change a threshold in one place,
  # update the other.
  module PlatformKnowledge
    CONTENT = <<~KNOWLEDGE.freeze
      # Care Connect — platform guide for staff

      Care Connect helps front-desk staff run a salon / barbershop / spa:
      managing customers, the waiting queue, walk-in sessions, and orders.

      ## Core concepts

      - Customer — a person you serve. Every customer has a `patronage`:
        - regular — has contact info (phone and/or email) on file.
        - walk-in — an anonymous walk-in served today with no contact info.
        A walk-in becomes a regular once you add a phone or email to their record.
      - Provider — a practitioner who serves customers (e.g. a stylist). A
        provider can be free or currently busy (mid-session).
      - Service / Product — a service is performed (e.g. Haircut); a product is
        sold (e.g. hair gel). Both can be added to an order.
      - Session — one customer being served by one provider. Sessions always go
        through the queue first: a customer is queued, then their session starts.
      - Queue — the waiting line. A queued customer holds an "upcoming" spot;
        starting their session promotes it to "in session".
      - Order — the bill for a session. Items (services/products) are added to it
        while open; finishing the session settles the order.

      ## Codes

      Entities are referenced by short codes, prefixed with `#` in messages:
        C… = customer, P… = provider, O… = order, Q… = session,
        SVC- = catalog service, PRD- = catalog product, I… = invoice.
      Order receipt numbers (ORD-YEAR-XXXX) are printed labels, not order codes.

      ## What you can ask me to do

      - Find, create, or update customers.
      - Queue a customer, cancel a queue entry, or transfer them to another provider.
      - Start a walk-in session and finish / check out a session.
      - Add services or products to an in-progress order.
      - Mark a provider late or unavailable (absent / sick / emergency leave).
      - Pull a daily report or a scoped stat (walk-ins, new customers, revenue, queue).

      For deletes, refunds, exports, or payment capture, use the admin panel — I
      can't do those.

      ## How-to

      - Start a session: tell me the customer, the provider, and the service —
        e.g. "walk-in John with Alice for a haircut". If the customer isn't on
        file I'll add them as a new walk-in. If the provider is busy I'll offer to
        queue anyway, pick the next available provider, or cancel.
      - Queue only (no session yet): "queue Carl" — provider and service optional.
      - Cancel a queue entry: "remove Carl from the queue" (I'll confirm first).
      - Transfer: "move Carl to Bob" reassigns their queued spot.
      - Finish / checkout: "finish Carl's session" or "close #Qabc1" (I'll confirm;
        needs an open cashier session).
      - Add items: "add a gel to order #OXYZ" (needs an open cashier session).
      - Attendance: "mark Jane late today" or "mark Jane absent today" (I'll confirm).

      ## Business rules

      - Cashier session: finishing a session and adding items to an order require a
        cashier to be checked in at the register first.
      - Attendance impact: marking a provider unavailable means they take no
        customers that day and forfeit their daily commission guarantee; marking
        them late affects that guarantee.
      - Report concerns — in a status report I flag a concern when:
        - a customer has been waiting more than 20 minutes,
        - the queue has 5 or more people waiting,
        - revenue is $0 and it is past 10:00 AM, or
        - there are no walk-ins and it is past noon.
    KNOWLEDGE
  end
end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `with-rvm bundle exec rspec spec/domains/assistant/platform_knowledge_spec.rb`
Expected: PASS (3 examples).

- [ ] **Step 5: Commit (stage + pause — see Global Constraints)**

```bash
git add app/domains/assistant/services/platform_knowledge.rb \
        spec/domains/assistant/platform_knowledge_spec.rb
# git commit -m "✨ Add Assistant::PlatformKnowledge staff-facing knowledge constant"  # only if authorized
```

---

## Task 2: `Assistant::GuideAgent`

**Files:**
- Create: `app/domains/assistant/services/guide_agent.rb`
- Test: `spec/domains/assistant/guide_agent_spec.rb`

**Interfaces:**
- Consumes: `Assistant::PlatformKnowledge::CONTENT` (Task 1); `Assistant::BaseAgent.create_agent!(parent:)`.
- Produces: `Assistant::GuideAgent` — a `RubyLLM::Agent`. `create_agent!(parent: chat)` returns an instance whose `#ask(message)` returns a response with `.content` (a plain answer string).

- [ ] **Step 1: Write the failing test**

```ruby
# spec/domains/assistant/guide_agent_spec.rb
require "rails_helper"

RSpec.describe Assistant::GuideAgent, :mistral do
  let(:chat) { create(:assistant_chat) }

  it "answers a domain-concept question from the knowledge doc",
    vcr: {
      cassette_name: "assistant/guide_agent/customer_types",
      match_requests_on: %i[method uri]
    } do
    guide = described_class.create_agent!(parent: chat)
    reply = guide.ask("what are the types of customer?")

    expect(reply.content).to match(/walk-?in/i)
    expect(reply.content).to match(/regular/i)
  end

  it "embeds the platform knowledge in its instructions" do
    expect(described_class.new.instructions).to include(Assistant::PlatformKnowledge::CONTENT)
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/assistant/guide_agent_spec.rb`
Expected: FAIL — `uninitialized constant Assistant::GuideAgent`.

- [ ] **Step 3: Write the agent**

```ruby
# app/domains/assistant/services/guide_agent.rb
# frozen_string_literal: true

module Assistant
  # Read-only Q&A agent. Answers staff questions about how the platform works,
  # grounded strictly in PlatformKnowledge. It has no tools and never performs
  # or promises an action.
  class GuideAgent < RubyLLM::Agent
    include BaseAgent

    chat_model Chat
    temperature 0.3

    model "mistral-small-latest", provider: :mistral, assume_model_exists: true

    instructions do
      <<~PROMPT
        You are the Care Connect staff assistant's guide. Staff ask you to explain
        how the platform works — its concepts, how to do things, what you can do,
        and the business rules. Answer ONLY from the knowledge below.

        Rules:
        - Answer the question directly and concisely. Prefer GitHub-flavored
          markdown (short bullet lists, **bold** for key terms and codes).
        - Use only facts from the knowledge section. If the answer isn't there,
          say you don't have that detail and point staff to what you DO cover or
          to the admin panel — never invent capabilities, fields, or rules.
        - You only explain. You never perform, start, or promise an action, and
          you never ask the staff to confirm anything.

        # Knowledge

        #{PlatformKnowledge::CONTENT}
      PROMPT
    end
  end
end
```

- [ ] **Step 4: Record the cassette, then run to verify it passes**

Record (needs live Mistral API):
`RERECORD_CASSETTES=1 with-rvm bundle exec rspec spec/domains/assistant/guide_agent_spec.rb`
Then replay:
`with-rvm bundle exec rspec spec/domains/assistant/guide_agent_spec.rb`
Expected: PASS (2 examples). The recorded answer must mention "walk-in" and "regular".

- [ ] **Step 5: RuboCop the agent file (skip if only heredoc text would change)**

Run: `with-rvm bin/rubocop app/domains/assistant/services/guide_agent.rb`
Expected: no offenses (or auto-fixable layout only — fix those).

- [ ] **Step 6: Commit (stage + pause)**

```bash
git add app/domains/assistant/services/guide_agent.rb \
        spec/domains/assistant/guide_agent_spec.rb \
        spec/cassettes/assistant/guide_agent/customer_types.yml
# git commit -m "✨ Add Assistant::GuideAgent for platform-knowledge Q&A"  # only if authorized
```

---

## Task 3: Route concept/how-to/rule questions to `:meta`

**Files:**
- Modify: `app/domains/assistant/services/category_centroids.rb` (the `meta:` array inside `EXAMPLES`)
- Modify: `app/domains/assistant/services/category_classifier.rb` (`SYSTEM_PROMPT`, the `- meta:` block)
- Test: `spec/domains/assistant/category_centroids_spec.rb` (add one example), `spec/domains/assistant/category_classifier_spec.rb` (add LLM cases)

**Interfaces:**
- Consumes: nothing new.
- Produces: `CategoryCentroids::EXAMPLES[:meta]` includes concept/how-to phrasings; `CategoryClassifier.classify` returns `:meta` for explanation-seeking questions and still returns ops categories for action requests.

- [ ] **Step 1: Write the failing centroid example test**

Add inside `RSpec.describe Assistant::CategoryCentroids do … describe "EXAMPLES"` in `spec/domains/assistant/category_centroids_spec.rb`:

```ruby
    it "includes platform-concept phrasings in :meta examples" do
      expect(described_class::EXAMPLES[:meta]).to include(
        "what are the types of customer"
      )
    end
```

- [ ] **Step 2: Run to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/assistant/category_centroids_spec.rb -e "platform-concept"`
Expected: FAIL — `:meta` does not yet include that phrase.

- [ ] **Step 3: Broaden `EXAMPLES[:meta]`**

In `app/domains/assistant/services/category_centroids.rb`, replace the `meta:` array with:

```ruby
      meta: [
        "what can you do",
        "help",
        "what are your capabilities",
        "how do you work",
        "what can I ask you",
        "what do you support",
        "what are your features",
        "what commands do you have",
        "what are the types of customer",
        "what does patronage mean",
        "walk-in vs regular customer",
        "what is a walk-in",
        "how do I start a session",
        "how do I queue a customer",
        "how do I mark a provider late",
        "how does the queue work",
        "explain how sessions work",
        "when is a concern raised"
      ].freeze,
```

- [ ] **Step 4: Run to verify it passes**

Run: `with-rvm bundle exec rspec spec/domains/assistant/category_centroids_spec.rb`
Expected: PASS (the new example plus the existing `>= 5` and key-set checks).

- [ ] **Step 5: Broaden the LLM classifier prompt**

In `app/domains/assistant/services/category_classifier.rb`, replace the `- meta:` block inside `SYSTEM_PROMPT` with:

```ruby
      - meta:          Questions that ask you to EXPLAIN the platform or how to
                       use it, rather than to perform an action. Covers
                       capabilities/help, domain concepts (customer types,
                       patronage, queue, sessions, orders, codes), how-to
                       guidance, and business rules / policy.
                       Examples: "what can you do?", "help",
                                 "what are the types of customer?",
                                 "what does patronage mean?", "walk-in vs regular?",
                                 "how do I start a session?",
                                 "how do I mark a provider late?",
                                 "when is a concern raised?"
                       Disambiguation: a request that SEEKS AN EXPLANATION (no
                       specific entity to act on) is meta; a request to DO
                       something is an ops category.
                         "how do I start a session?" -> meta
                         "start a session for John with Alice" -> session_ops
                         "what are the types of customer?" -> meta
                         "find customer Bob" -> customer_ops
```

- [ ] **Step 6: Add LLM-fallback routing cases**

In `spec/domains/assistant/category_classifier_spec.rb`, inside the second `RSpec.describe Assistant::CategoryClassifier, :mistral` block's `cases` hash, add these entries:

```ruby
      "what are the types of customer?" => :meta,
      "how do I start a session?" => :meta,
      "when is a concern raised?" => :meta,
      "start a session for John with Alice" => :session_ops,
```

(The existing `cases.each` loop names a cassette `assistant/category_classifier/<expected>_<message-parameterized>.yml` per case.)

- [ ] **Step 7: Record the new cassettes, then verify**

Record (live API): `RERECORD_CASSETTES=1 with-rvm bundle exec rspec spec/domains/assistant/category_classifier_spec.rb`
Replay: `with-rvm bundle exec rspec spec/domains/assistant/category_classifier_spec.rb`
Expected: PASS — the three meta phrasings classify as `:meta`; "start a session for John with Alice" stays `:session_ops`.

- [ ] **Step 8: RuboCop (skip if only prompt text changed)**

Run: `with-rvm bin/rubocop app/domains/assistant/services/category_centroids.rb app/domains/assistant/services/category_classifier.rb`
Expected: no offenses (`category_classifier.rb` change is heredoc text only — do not fuss).

- [ ] **Step 9: Commit (stage + pause)**

```bash
git add app/domains/assistant/services/category_centroids.rb \
        app/domains/assistant/services/category_classifier.rb \
        spec/domains/assistant/category_centroids_spec.rb \
        spec/domains/assistant/category_classifier_spec.rb \
        spec/cassettes/assistant/category_classifier/
# git commit -m "🔧 Route platform-knowledge questions to :meta"  # only if authorized
```

---

## Task 4: Orchestrator `:meta` → GuideAgent path

**Files:**
- Modify: `app/domains/assistant/services/orchestrator.rb` (`run_pipeline` `:meta` branch ≈ line 78; add `run_guide` + `resolve_guide_chat` private methods)
- Test: `spec/domains/assistant/orchestrator_flows_spec.rb` (rewrite the "Meta classification" describe block)

**Interfaces:**
- Consumes: `Assistant::GuideAgent.create_agent!(parent:)` / `Assistant::GuideAgent.find(id)` (Task 2); `Assistant::PromptBuilder::META_REPLY`.
- Produces: when `category == :meta`, an assistant message `{status: :done, message: <answer>}.to_json`, and a reusable open `GuideAgent` child chat.

- [ ] **Step 1: Rewrite the failing "Meta classification" test**

In `spec/domains/assistant/orchestrator_flows_spec.rb`, replace the entire `describe "Meta classification"` block with:

```ruby
  describe "Meta classification" do
    it "answers via GuideAgent and stores a :done reply" do
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:meta)
      fake_reply = instance_double("RubyLLM::Message", content: "Customers are **regular** or **walk-in**.")
      allow_any_instance_of(Assistant::GuideAgent).to receive(:ask).and_return(fake_reply)

      Assistant::Orchestrator.new(chat: chat).call(message: "what are the types of customer?")

      msg = chat.reload.messages.where(role: "assistant").last
      expect(msg.status).to eq("done")
      expect(msg.resolve_text).to match(/walk-in/i)
    end

    it "creates a reusable open GuideAgent child chat" do
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:meta)
      fake_reply = instance_double("RubyLLM::Message", content: "Here's how it works.")
      allow_any_instance_of(Assistant::GuideAgent).to receive(:ask).and_return(fake_reply)

      expect do
        Assistant::Orchestrator.new(chat: chat).call(message: "how does the queue work?")
      end.to change { chat.children.where(agent: Assistant::GuideAgent.name).count }.by(1)

      expect(chat.children.where(agent: Assistant::GuideAgent.name).first.status_open?).to be true
    end

    it "falls back to META_REPLY when the GuideAgent raises" do
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:meta)
      allow_any_instance_of(Assistant::GuideAgent).to receive(:ask).and_raise(StandardError, "boom")
      allow(Sentry).to receive(:capture_exception)

      Assistant::Orchestrator.new(chat: chat).call(message: "what can you do?")

      msg = chat.reload.messages.where(role: "assistant").last
      expect(msg.resolve_text).to eq(Assistant::PromptBuilder::META_REPLY)
    end
  end
```

- [ ] **Step 2: Run to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "Meta classification"`
Expected: FAIL — current code stores raw `META_REPLY` (no `:done` status, no GuideAgent child).

- [ ] **Step 3: Replace the `:meta` branch in `run_pipeline`**

In `app/domains/assistant/services/orchestrator.rb`, change:

```ruby
      if category == :meta
        return chat.add_message(role: :assistant, content: PromptBuilder::META_REPLY)
      end
```

to:

```ruby
      return run_guide(message: message) if category == :meta
```

- [ ] **Step 4: Add the `run_guide` and `resolve_guide_chat` private methods**

Add to the `private` section of `Assistant::Orchestrator` (e.g. just after `run_actor`):

```ruby
    def run_guide(message:)
      answer = resolve_guide_chat.ask(message).content
      chat.add_message(
        role: :assistant,
        content: {status: :done, message: answer}.to_json
      )
    rescue => e
      log_error("Guide failure", e)
      Sentry.capture_exception(e)
      chat.add_message(
        role: :assistant,
        content: {status: :done, message: PromptBuilder::META_REPLY}.to_json
      )
    end

    def resolve_guide_chat
      id = chat.children.status_open.where(agent: GuideAgent.name).ids.first
      id.present? ? GuideAgent.find(id) : GuideAgent.create_agent!(parent: chat)
    end
```

- [ ] **Step 5: Run to verify it passes**

Run: `with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "Meta classification"`
Expected: PASS (3 examples).

- [ ] **Step 6: Run the full orchestrator flows file to check for regressions**

Run: `with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb`
Expected: PASS (or only pre-existing unrelated failures — investigate any new ones).

- [ ] **Step 7: RuboCop**

Run: `with-rvm bin/rubocop app/domains/assistant/services/orchestrator.rb`
Expected: no offenses (the class already carries `rubocop:disable Metrics/ClassLength`; keep methods small).

- [ ] **Step 8: Commit (stage + pause)**

```bash
git add app/domains/assistant/services/orchestrator.rb \
        spec/domains/assistant/orchestrator_flows_spec.rb
# git commit -m "✨ Route :meta questions through GuideAgent"  # only if authorized
```

---

## Task 5: Orchestrator `unfulfilled` backstop

**Files:**
- Modify: `app/domains/assistant/services/orchestrator.rb` (`route_dispatch`, the `case parsed.status`)
- Test: `spec/domains/assistant/services/orchestrator_spec.rb` (new `describe "#route_dispatch"`)

**Interfaces:**
- Consumes: `Assistant::ParsedDispatchResponse` (`status`, `confirmation_message`).
- Produces: when `parsed.status == "unfulfilled"`, an assistant message `{status: :done, message: parsed.confirmation_message}.to_json` (instead of `PARSE_FAILURE_REPLY`).

- [ ] **Step 1: Write the failing test**

Add to `spec/domains/assistant/services/orchestrator_spec.rb` (inside the top-level `RSpec.describe Assistant::Orchestrator do`):

```ruby
  describe "#route_dispatch — unfulfilled" do
    let(:chat) { create(:assistant_chat) }
    let(:orchestrator) { described_class.new(chat: chat) }

    let(:parsed) do
      Assistant::ParsedDispatchResponse.from_content(
        {
          "status" => "unfulfilled",
          "confirmation_message" => "I can't list customer types, but patronage shows regular vs walk-in."
        }.to_json
      )
    end

    it "surfaces the dispatch's confirmation_message instead of PARSE_FAILURE_REPLY" do
      orchestrator.send(
        :route_dispatch,
        category: :customer_ops,
        gate: :closed,
        prior_status: nil,
        parsed: parsed,
        chat_dispatch: nil
      )

      msg = chat.reload.messages.where(role: "assistant").last
      expect(msg.resolve_text).to eq("I can't list customer types, but patronage shows regular vs walk-in.")
      expect(msg.resolve_text).not_to eq(described_class::PARSE_FAILURE_REPLY)
    end
  end
```

> Note: this `spec/domains/assistant/services/orchestrator_spec.rb` currently uses `double`-based subjects. Adding a real `create(:assistant_chat)` here is fine — the multi-tenant test setup is active for the whole suite.

- [ ] **Step 2: Run to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/assistant/services/orchestrator_spec.rb -e "unfulfilled"`
Expected: FAIL — `"unfulfilled"` hits the `else` branch and stores `PARSE_FAILURE_REPLY`.

- [ ] **Step 3: Add the `unfulfilled` case**

In `app/domains/assistant/services/orchestrator.rb`, inside `route_dispatch`'s `case parsed.status`, add a branch BEFORE the `else`:

```ruby
      when "unfulfilled"
        chat.add_message(
          role: :assistant,
          content: {
            status: :done,
            message: parsed.confirmation_message
          }.to_json
        )
```

- [ ] **Step 4: Run to verify it passes**

Run: `with-rvm bundle exec rspec spec/domains/assistant/services/orchestrator_spec.rb -e "unfulfilled"`
Expected: PASS.

- [ ] **Step 5: Run the whole orchestrator service spec**

Run: `with-rvm bundle exec rspec spec/domains/assistant/services/orchestrator_spec.rb`
Expected: PASS (the existing `#compute_allowed_writes` examples + the new one).

- [ ] **Step 6: RuboCop**

Run: `with-rvm bin/rubocop app/domains/assistant/services/orchestrator.rb`
Expected: no offenses.

- [ ] **Step 7: Commit (stage + pause)**

```bash
git add app/domains/assistant/services/orchestrator.rb \
        spec/domains/assistant/services/orchestrator_spec.rb
# git commit -m "🐛 Surface DispatchAgent unfulfilled replies instead of dropping them"  # only if authorized
```

---

## Task 6: Docs — sync note + ARCHITECTURE

**Files:**
- Modify: `app/domains/assistant/services/dispatch_agent.rb` (comment only)
- Modify: `app/domains/assistant/ARCHITECTURE.md`

**Interfaces:** none (documentation only).

- [ ] **Step 1: Add a sync comment to the DispatchAgent**

In `app/domains/assistant/services/dispatch_agent.rb`, immediately above the `class DispatchAgent` line (after the `# rubocop:disable Metrics/ClassLength` comment), add:

```ruby
  # SYNC NOTE: the report concern thresholds ("## Reports") and the cashier
  # requirement ("## Cashier requirement") in the prompt below are mirrored in
  # Assistant::PlatformKnowledge (services/platform_knowledge.rb), which the
  # GuideAgent uses to explain these rules to staff. Keep the two in sync.
```

- [ ] **Step 2: Document the GuideAgent path in ARCHITECTURE.md**

Open `app/domains/assistant/ARCHITECTURE.md`, find where `Orchestrator` / the classifier categories are described, and add a short paragraph (match the surrounding style):

```markdown
- `Assistant::GuideAgent` — read-only Q&A agent (Mistral Small) that answers
  staff questions about how the platform works, grounded in
  `Assistant::PlatformKnowledge`. The `Orchestrator` routes the `:meta`
  category to it (replacing the old static `META_REPLY`, now an error
  fallback). It has no tools and performs no actions. When a knowledge
  question slips into an ops category, the `DispatchAgent` returns
  `status: "unfulfilled"` and the `Orchestrator` surfaces that message.
```

- [ ] **Step 3: Verify the full assistant suite is green**

Run: `with-rvm bundle exec rspec spec/domains/assistant`
Expected: PASS (no new failures introduced by this plan).

- [ ] **Step 4: Commit (stage + pause)**

```bash
git add app/domains/assistant/services/dispatch_agent.rb \
        app/domains/assistant/ARCHITECTURE.md
# git commit -m "📝 Document GuideAgent path and knowledge sync note"  # only if authorized
```

---

## Self-Review

**Spec coverage:**
- Domain concepts / how-to / capabilities / business rules → Task 1 (`PlatformKnowledge::CONTENT`) + Task 2 (`GuideAgent` answers them).
- Dedicated `GuideAgent`, `mistral-small-latest`, no tools, no write gate → Task 2.
- Classifier routing (centroids + LLM prompt + disambiguation) → Task 3.
- Orchestrator `:meta` → GuideAgent, reused child chat, `META_REPLY` error fallback → Task 4.
- Orchestrator `unfulfilled` backstop → Task 5.
- Message envelope `{status: :done, message:}` verified against `Assistant::Message` → used in Tasks 4 & 5.
- Knowledge duplication sync note (both directions) → Task 1 module comment + Task 6 DispatchAgent comment.
- ARCHITECTURE.md update → Task 6.
- Tests for GuideAgent, classifier, orchestrator meta + fallback + unfulfilled → Tasks 2–5.

**Placeholder scan:** none — every code/test step contains full content.

**Type consistency:** `PlatformKnowledge::CONTENT` (Task 1) is consumed verbatim in Task 2's instructions and asserted in Task 2's second example. `GuideAgent.create_agent!(parent:)` / `.find(id)` (Task 2) match the usages in Task 4's `resolve_guide_chat`. `run_guide` / `resolve_guide_chat` names are consistent within Task 4. `ParsedDispatchResponse.from_content` and `.confirmation_message` (Task 5) match `parsed_dispatch_response.rb`. The `:done` status + `message` key envelope is consistent across Tasks 4 and 5 and matches `Message#assign_message_status` / `#resolve_text`.
