# ReAct Streaming — Remaining Gaps Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Surface ReAct suspension prompts (confirm/ask) live in the chat UI, clear the ephemeral trace on suspend/fail, and make the trace glyphs screen-reader accessible.

**Architecture:** All backend work lands in `ReAct::ChatJob` (the host) — it normalizes an affirmative confirm reply to the engine's canonical `"approve"` on the way in, and on the way out broadcasts either a final-answer reply, a suspension prompt reply (with options that drive the existing frontend confirm/ask affordances), or a bare trace-clear signal. The engine is untouched. The frontend gains one `clear_trace` branch and `sr-only` labels on the trace steps.

**Tech Stack:** Rails 8 / Ruby 3.3.7 (prefix Ruby commands with `with-rvm`), ActionCable (`Assistant::ChatChannel`), RSpec + FactoryBot, React + jest + React Testing Library.

## Global Constraints

- Ruby commands MUST be prefixed with `with-rvm`. Frontend single-file test: `npx jest --config jest/jest.config.cjs <path>`. Ruby single-file test: `with-rvm bundle exec rspec <path>`.
- Do NOT run rubocop after AI-prompt/text-only changes; DO run it on changed Ruby code files (`with-rvm bundle exec rubocop <file>`) and fix offenses.
- Freeze constant values; prefer symbols for hash keys/defaults.
- Broadcasts target `Organization.current` (the tenant set inside `ChatJob#perform`'s `organization.switch`), via `Assistant::ChatChannel`.
- Confirmation is regex-matched, never semantic/LLM-decided. The affirmative matcher is a ReAct-owned anchored regex, NOT `Assistant::ConfirmGate`'s embedding path.
- The engine approves only on the exact string `"approve"` (`ReAct::Application::ApplyDecision::APPROVE`); the host translates the UI's `"yes"` to it. Only `awaiting_confirmation` replies are normalized; `awaiting_input` answers are free text and pass through untouched.
- Wire shapes: suspension prompt reply = `{thinking: false, reply: {id, role: "assistant", content: {options: [{label, value}]}, text, time}}`; trace-clear = `{thinking: false, clear_trace: true}`. `paused` uses the trace-clear path (not surfaced as a prompt).
- `envelope[:options]` (after `AgentResult#to_h`) is an array of `{label:, value:}` **symbol-keyed** hashes. ActionCable JSON-serializes broadcasts, so specs assert **string** keys.
- Commit permission granted for this session; gitmoji commit messages; no `Co-Authored-By` trailer.

---

## File Structure

- **Modify** `app/domains/re_act/jobs/chat_job.rb` — add `normalize_decision` + `AFFIRMATIVE`/`affirmative?` (Task 1); restructure `broadcast_outcome` + add `outcome_reply`, `suspension_reply_for`, `suspension_message`, `ui_options`, `CONFIRM_OPTIONS`, `SUSPENSION_STATUSES` (Task 2).
- **Modify** `spec/domains/re_act/jobs/chat_job_spec.rb` — normalization tests (Task 1); suspension/clear-trace broadcast tests + repoint one existing negative test (Task 2).
- **Modify** `app/frontend/features/Chat/CareAppContext.jsx` — one `clear_trace` branch in `received` (Task 3).
- **Modify** `app/frontend/features/Chat/__tests__/CareAppContext.test.jsx` — `received` clear_trace test (Task 3).
- **Modify** `app/frontend/features/Chat/Conversation/EphemeralMessage.jsx` — `sr-only` labels in `TraceStep` (Task 4).
- **Modify** `app/frontend/features/Chat/Conversation/__tests__/EphemeralMessage.test.jsx` — sr-only assertions (Task 4).

---

### Task 1: Host decision normalization (yes → approve)

**Files:**
- Modify: `app/domains/re_act/jobs/chat_job.rb` (`perform` + new private `AFFIRMATIVE`, `normalize_decision`, `affirmative?`)
- Test: `spec/domains/re_act/jobs/chat_job_spec.rb`

**Interfaces:**
- Consumes: `chat.root.status` (String, from `enum :status`); `ReAct::Application::ApplyDecision::APPROVE` == `"approve"`.
- Produces: `normalize_decision(chat, message) -> String` — the message `ReAct.run(message:)` receives.

- [ ] **Step 1: Write the failing tests**

Add to `spec/domains/re_act/jobs/chat_job_spec.rb` (inside the top-level `describe`):

```ruby
  describe "confirm-decision normalization" do
    def awaiting_confirmation_chat
      chat = ReAct.spawn(ReAct::AssistantAgent, goal: described_class::ASSISTANT_GOAL, account:)
      chat.messages.create!(role: "assistant", content: "Book Carl?", created_at: 1.minute.ago)
      chat.awaiting_confirmation!
      chat
    end

    it "rewrites an affirmative reply to 'approve' while awaiting confirmation" do
      chat = awaiting_confirmation_chat
      allow(ReAct).to receive(:run).and_return({status: :awaiting_confirmation, message: "Book Carl?"})

      described_class.new.perform(account.id, {"message" => "yes"})

      expect(ReAct).to have_received(:run).with(chat:, run_at: kind_of(Time), message: "approve")
    end

    it "passes a non-affirmative reply through unchanged while awaiting confirmation" do
      chat = awaiting_confirmation_chat
      allow(ReAct).to receive(:run).and_return({status: :awaiting_confirmation, message: "Book Carl?"})

      described_class.new.perform(account.id, {"message" => "no, wrong time"})

      expect(ReAct).to have_received(:run).with(chat:, run_at: kind_of(Time), message: "no, wrong time")
    end

    it "does not rewrite an affirmative-looking answer while awaiting input" do
      chat = ReAct.spawn(ReAct::AssistantAgent, goal: described_class::ASSISTANT_GOAL, account:)
      chat.messages.create!(role: "assistant", content: "Which branch?", created_at: 1.minute.ago)
      chat.awaiting_input!
      allow(ReAct).to receive(:run).and_return({status: :awaiting_input, message: "Which branch?"})

      described_class.new.perform(account.id, {"message" => "yes"})

      expect(ReAct).to have_received(:run).with(chat:, run_at: kind_of(Time), message: "yes")
    end
  end
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `with-rvm bundle exec rspec spec/domains/re_act/jobs/chat_job_spec.rb -e "confirm-decision normalization"`
Expected: FAIL — the first example gets `message: "yes"` (nothing rewrites it to `"approve"` yet).

- [ ] **Step 3: Implement the normalization**

In `app/domains/re_act/jobs/chat_job.rb`, in `perform`, insert the normalization right after the chat is resolved:

```ruby
        message = extract_message(data)
        chat    = resume_or_spawn(account:)
        message = normalize_decision(chat, message)
```

Add these private members (place `AFFIRMATIVE` near the other constants at the top of the class, and the methods in the private section, e.g. just above `extract_message`):

```ruby
    # Anchored affirmatives only — "yes and book Bob" must never match. Mirrors
    # Assistant::ConfirmGate::AFFIRMATIVE's regex fast-path; ReAct keeps
    # confirmation regex-matched, never semantic/LLM-decided.
    AFFIRMATIVE = /\A\s*(yes|y|ok|okay|sure|go|do it|proceed|confirm|sige|oo)\s*[.!]?\s*\z/i
```

```ruby
    # The hold-to-confirm gesture sends "yes"; the engine (ApplyDecision) approves
    # only on the canonical "approve". Translate an affirmative reply to "approve"
    # while the chat awaits confirmation; everything else passes through (the
    # engine denies and keeps the text as the reason). awaiting_input answers are
    # free text and are never rewritten.
    def normalize_decision(chat, message)
      return message unless chat.root.status == "awaiting_confirmation"

      affirmative?(message) ? ReAct::Application::ApplyDecision::APPROVE : message
    end

    def affirmative?(message)
      AFFIRMATIVE.match?(message.to_s.strip)
    end
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `with-rvm bundle exec rspec spec/domains/re_act/jobs/chat_job_spec.rb`
Expected: PASS — the three new examples plus all pre-existing examples (the pre-existing ones spawn fresh/pending chats, never `awaiting_confirmation`, so normalization is a no-op for them).

- [ ] **Step 5: Rubocop the changed Ruby file**

Run: `with-rvm bundle exec rubocop app/domains/re_act/jobs/chat_job.rb`
Expected: no offenses.

- [ ] **Step 6: Commit**

```bash
git add app/domains/re_act/jobs/chat_job.rb spec/domains/re_act/jobs/chat_job_spec.rb
git commit -m "✨ ReAct::ChatJob normalizes an affirmative confirm reply to approve"
```

---

### Task 2: Live suspension broadcast + trace clearing

**Files:**
- Modify: `app/domains/re_act/jobs/chat_job.rb` (`broadcast_outcome` + new private methods/constants)
- Test: `spec/domains/re_act/jobs/chat_job_spec.rb`

**Interfaces:**
- Consumes: the `envelope` hash from `ReAct.run` (`:status`, `:message`, `:options`); `final_reply_for` (existing); `chat.root.messages.by(:assistant).where(kind: "confirmation")`.
- Produces broadcasts: suspension prompt reply `{thinking: false, reply: {id, role: "assistant", content: {options: [{label, value}]}, text, time}}` for `awaiting_confirmation`/`awaiting_input`; `{thinking: false, clear_trace: true}` for every other non-completed outcome (and completed-without-message); the existing completed final-answer reply is unchanged.

- [ ] **Step 1: Repoint the existing negative test, and write the new failing tests**

In `spec/domains/re_act/jobs/chat_job_spec.rb`, the existing example **"does not broadcast a final reply when the run did not complete"** currently stubs `awaiting_confirmation` — which now DOES broadcast a (prompt) reply. Change its stub to a failed run so it still asserts "no reply":

```ruby
  it "does not broadcast a reply when the run fails" do
    organization = account.current_tenant
    allow(ReAct).to receive(:run).and_return({status: :failed, message: "boom"})

    expect { described_class.new.perform(account.id, {"message" => "queue Carl"}) }
      .not_to have_broadcasted_to(organization)
      .from_channel(Assistant::ChatChannel)
      .with(a_hash_including("reply"))
  end
```

Then add these new examples:

```ruby
  it "broadcasts the confirmation prompt with hold-gesture yes/no options" do
    organization = account.current_tenant
    allow(ReAct).to receive(:run).and_return(
      {status: :awaiting_confirmation, message: "Book Carl for 2pm?",
       options: [{label: "Approve", value: "approve"}, {label: "Deny", value: "deny"}]}
    )

    expect { described_class.new.perform(account.id, {"message" => "book carl"}) }
      .to have_broadcasted_to(organization).from_channel(Assistant::ChatChannel)
      .with(
        a_hash_including(
          "thinking" => false,
          "reply" => a_hash_including(
            "text" => "Book Carl for 2pm?",
            "content" => a_hash_including("options" => [
              a_hash_including("label" => "Approve", "value" => "yes"),
              a_hash_including("label" => "Deny", "value" => "no")
            ])
          )
        )
      )
  end

  it "broadcasts the ask_user question with the model's options" do
    organization = account.current_tenant
    allow(ReAct).to receive(:run).and_return(
      {status: :awaiting_input, message: "Which branch?",
       options: [{label: "Downtown", value: "Downtown"}, {label: "Uptown", value: "Uptown"}]}
    )

    expect { described_class.new.perform(account.id, {"message" => "book"}) }
      .to have_broadcasted_to(organization).from_channel(Assistant::ChatChannel)
      .with(
        a_hash_including(
          "reply" => a_hash_including(
            "text" => "Which branch?",
            "content" => a_hash_including("options" => [
              a_hash_including("label" => "Downtown", "value" => "Downtown"),
              a_hash_including("label" => "Uptown", "value" => "Uptown")
            ])
          )
        )
      )
  end

  it "broadcasts a trace-clear (and no reply) when the run fails" do
    organization = account.current_tenant
    allow(ReAct).to receive(:run).and_return({status: :failed, message: "boom"})

    expect { described_class.new.perform(account.id, {"message" => "book"}) }
      .to have_broadcasted_to(organization).from_channel(Assistant::ChatChannel)
      .with(a_hash_including("thinking" => false, "clear_trace" => true))
  end
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `with-rvm bundle exec rspec spec/domains/re_act/jobs/chat_job_spec.rb -e "confirmation prompt" -e "ask_user question" -e "trace-clear"`
Expected: FAIL — `broadcast_outcome` currently broadcasts only `{thinking: false}` (no options, no `clear_trace`) for non-completed runs.

- [ ] **Step 3: Restructure `broadcast_outcome` and add the helpers**

In `app/domains/re_act/jobs/chat_job.rb`, replace the `broadcast_outcome` method with:

```ruby
    # The turn is over: always stop the "thinking…" indicator ChatChannel#ask
    # turned on. A completed run delivers its final answer; a suspension
    # (confirm/ask) delivers its prompt + options; every other outcome just
    # clears the lingering ephemeral trace. Non-ephemeral replies clear the
    # trace on their own; the explicit clear_trace covers the no-reply cases.
    def broadcast_outcome(chat, envelope)
      reply = outcome_reply(chat, envelope)
      if reply
        Assistant::ChatChannel.broadcast_to(Organization.current, thinking: false, reply:)
      else
        Assistant::ChatChannel.broadcast_to(Organization.current, thinking: false, clear_trace: true)
      end
    end

    def outcome_reply(chat, envelope)
      case envelope[:status]
      when :completed
        final_reply_for(chat, envelope) if envelope[:message].present?
      when *SUSPENSION_STATUSES
        suspension_reply_for(chat, envelope)
      end
    end
```

Add the constants near the top of the class (with the other constants):

```ruby
    # Suspension states surfaced live as a prompt reply. paused is NOT here:
    # the engine's route_decision can't resolve a paused resume, so a
    # Resume/Cancel button would be a dead affordance — paused clears the trace.
    SUSPENSION_STATUSES = %i[awaiting_confirmation awaiting_input].freeze

    # Confirm options carry yes/no VALUES so the frontend's hold-to-confirm
    # gesture fires (it keys on value "yes"/"no"); labels stay Approve/Deny.
    CONFIRM_OPTIONS = [
      {label: "Approve", value: "yes"}.freeze,
      {label: "Deny", value: "no"}.freeze
    ].freeze
```

Add the private helpers (place them next to `final_reply_for`):

```ruby
    def suspension_reply_for(chat, envelope)
      message = suspension_message(chat)
      {
        id: message&.id,
        role: "assistant",
        content: {options: ui_options(envelope)},
        text: envelope[:message],
        time: ((message&.created_at || Time.zone.now).to_f * 1000).to_i
      }
    end

    def ui_options(envelope)
      case envelope[:status]
      when :awaiting_confirmation then CONFIRM_OPTIONS
      when :awaiting_input then Array(envelope[:options])
      else []
      end
    end

    def suspension_message(chat)
      chat.root.messages.by(:assistant).where(kind: "confirmation").order(:created_at, :id).last
    end
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `with-rvm bundle exec rspec spec/domains/re_act/jobs/chat_job_spec.rb`
Expected: PASS. In particular the pre-existing **"stops the thinking indicator when the run suspends"** (stubs `awaiting_confirmation`) stays green — the suspension broadcast still includes `thinking: false` — and **"broadcasts the final answer … on completion"** / **"stops the thinking indicator on completion"** are unchanged (completed path preserved).

- [ ] **Step 5: Rubocop the changed Ruby file**

Run: `with-rvm bundle exec rubocop app/domains/re_act/jobs/chat_job.rb`
Expected: no offenses.

- [ ] **Step 6: Commit**

```bash
git add app/domains/re_act/jobs/chat_job.rb spec/domains/re_act/jobs/chat_job_spec.rb
git commit -m "✨ ReAct::ChatJob surfaces suspension prompts live and clears the trace on suspend/fail"
```

---

### Task 3: Frontend — clear the trace on `clear_trace`

**Files:**
- Modify: `app/frontend/features/Chat/CareAppContext.jsx` (the `received(data)` handler)
- Test: `app/frontend/features/Chat/__tests__/CareAppContext.test.jsx`

**Interfaces:**
- Consumes: a broadcast `{clear_trace: true}` (Task 2). Confirm/ask prompt replies already clear the trace via the existing non-ephemeral `reply` branch; this covers the no-reply terminal cases.
- Produces: no API change.

- [ ] **Step 1: Write the failing test**

Add to `app/frontend/features/Chat/__tests__/CareAppContext.test.jsx` a new `describe` block. The file already imports `{ renderHook, act }` and `{ CareAppProvider, useCareApp }` — add one import at the top: `import { mockConsumer } from "@rails/actioncable";` (the same manual mock `ChatPage.integration.test.jsx` uses).

```jsx
describe("CareAppProvider received()", () => {
  const handler = () => mockConsumer.subscriptions.create.mock.calls[0][1];

  beforeEach(() => jest.clearAllMocks());

  it("clears the ephemeral trace on a clear_trace message", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper: CareAppProvider });

    act(() =>
      handler().received({
        reply: {
          role: "assistant",
          content: { status: "ephemeral", steps: [{ type: "thought", text: "Working" }] },
        },
      }),
    );
    expect(result.current.ephemeralMsg).not.toBeNull();

    act(() => handler().received({ clear_trace: true }));
    expect(result.current.ephemeralMsg).toBeNull();
  });
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/__tests__/CareAppContext.test.jsx -t "clears the ephemeral trace"`
Expected: FAIL — after `clear_trace`, `ephemeralMsg` is still the ephemeral reply (no branch handles `clear_trace`).

- [ ] **Step 3: Add the `clear_trace` branch**

In `app/frontend/features/Chat/CareAppContext.jsx`, inside `received(data)`, add the branch right after the existing `reply` handling (after the `if ("reply" in data) { … }` block, before `listenersRef.current.forEach(...)`):

```jsx
      if ("clear_trace" in data) setEphemeralMsg(null);
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/__tests__/CareAppContext.test.jsx`
Expected: PASS — the new example plus all pre-existing pure-function examples.

- [ ] **Step 5: Lint the changed JS file**

Run: `npx eslint app/frontend/features/Chat/CareAppContext.jsx`
Expected: no errors.

- [ ] **Step 6: Commit**

```bash
git add app/frontend/features/Chat/CareAppContext.jsx app/frontend/features/Chat/__tests__/CareAppContext.test.jsx
git commit -m "✨ Clear the ReAct ephemeral trace on a clear_trace broadcast"
```

---

### Task 4: Frontend — accessible trace glyphs (`sr-only` labels)

**Files:**
- Modify: `app/frontend/features/Chat/Conversation/EphemeralMessage.jsx` (`TraceStep`)
- Test: `app/frontend/features/Chat/Conversation/__tests__/EphemeralMessage.test.jsx`

**Interfaces:**
- Consumes: the same `step` entries (`{type, text|tool|content, success}`).
- Produces: no API change; the visible glyph/layout is unchanged, an `sr-only` text alternative is added per step.

- [ ] **Step 1: Write the failing tests**

Add to `app/frontend/features/Chat/Conversation/__tests__/EphemeralMessage.test.jsx` (reuse the existing `makeStepsMessage` helper added in the prior feature):

```jsx
  it("exposes screen-reader labels for step category and observation outcome", () => {
    render(
      <EphemeralMessage
        message={makeStepsMessage([
          { type: "thought", text: "Checking the queue" },
          { type: "action", tool: "list_queue", arguments: {} },
          { type: "observation", content: "1 waiting", success: true },
        ])}
      />,
    );
    expect(screen.getByText("Thinking:")).toBeInTheDocument();
    expect(screen.getByText("Action:")).toBeInTheDocument();
    expect(screen.getByText("Observation succeeded:")).toBeInTheDocument();
  });

  it("labels a failed observation for screen readers", () => {
    render(
      <EphemeralMessage
        message={makeStepsMessage([{ type: "observation", content: "not found", success: false }])}
      />,
    );
    expect(screen.getByText("Observation failed:")).toBeInTheDocument();
  });
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Conversation/__tests__/EphemeralMessage.test.jsx -t "screen-reader"`
Expected: FAIL — "Thinking:" / "Action:" / "Observation succeeded:" are not in the DOM (only `aria-hidden` glyphs exist).

- [ ] **Step 3: Add `sr-only` labels to `TraceStep`**

In `app/frontend/features/Chat/Conversation/EphemeralMessage.jsx`, replace the `TraceStep` component with:

```jsx
function TraceStep({ step }) {
  if (step.type === "thought")
    return (
      <li className="not-prose">
        <span aria-hidden="true">💭 </span>
        <span className="sr-only">Thinking: </span>
        {step.text}
      </li>
    );
  if (step.type === "action")
    return (
      <li className="not-prose">
        <span aria-hidden="true">🔧 </span>
        <span className="sr-only">Action: </span>
        {step.tool}
      </li>
    );
  if (step.type === "observation")
    return (
      <li className="not-prose">
        <span aria-hidden="true">{step.success ? "✓" : "✗"} </span>
        <span className="sr-only">
          {step.success ? "Observation succeeded: " : "Observation failed: "}
        </span>
        {step.content}
      </li>
    );
  return null;
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Conversation/__tests__/EphemeralMessage.test.jsx`
Expected: PASS — the two new examples plus all pre-existing `EphemeralMessage` examples (the visible step text `getByText("Checking the queue")`/`getByText("list_queue")` still resolve to clean text nodes, since the added `sr-only` span is a separate element).

- [ ] **Step 5: Lint the changed JS file**

Run: `npx eslint app/frontend/features/Chat/Conversation/EphemeralMessage.jsx`
Expected: no errors.

- [ ] **Step 6: Commit**

```bash
git add app/frontend/features/Chat/Conversation/EphemeralMessage.jsx app/frontend/features/Chat/Conversation/__tests__/EphemeralMessage.test.jsx
git commit -m "♿ Add screen-reader labels to ReAct trajectory trace steps"
```

---

## Post-Implementation

- [ ] Run `graphify update .` to refresh the knowledge graph.
- [ ] Update `app/domains/re_act/ARCHITECTURE.md`'s "Live UI streaming (host)" section: note that suspension prompts (confirm/ask) now broadcast a prompt reply with options and that non-completed/paused outcomes broadcast `{clear_trace: true}`, and that the host normalizes an affirmative confirm reply to `"approve"`.

---

## Self-Review Notes

- **Spec coverage:** design §Architecture 1 (host normalization) → Task 1; §Architecture 2 (suspension broadcast + trace-clear) → Task 2; §Architecture 3 frontend `clear_trace` → Task 3; §Architecture 3 a11y → Task 4. §Testing rows map to each task's test steps. Out-of-scope items (paused prompt, persisted options, `sending` state, failure text) are intentionally not tasked.
- **Type consistency:** `normalize_decision(chat, message)` (Task 1) feeds `ReAct.run(message:)`; `broadcast_outcome` → `outcome_reply` → `suspension_reply_for`/`final_reply_for` (Task 2). `ui_options` keys (`label`/`value`) match the frontend's `content.options` reads and the Task-2 assertions. `clear_trace` produced in Task 2 is consumed in Task 3. `sr-only` label strings ("Thinking:", "Action:", "Observation succeeded:/failed:") are produced in Task 4 and asserted in Task 4.
- **Placeholder scan:** none — every step carries concrete code and exact commands.
