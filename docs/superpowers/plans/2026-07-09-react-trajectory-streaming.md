# ReAct Trajectory Step Streaming Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stream the assistant's per-turn reasoning trajectory (thought → action → observation) to the chat UI as an ephemeral live trace, and broadcast the final answer as a persisted reply that clears the trace.

**Architecture:** The ReAct engine already fires a best-effort `on_turn` listener once per completed turn (`RunAgent#emit`). We enrich its payload from bare `chat` to the turn's cumulative trajectory `steps` (raw domain `Step` structs). `ReAct::ChatJob` — which owns the `on_turn` block — serializes those steps to neutral hashes and broadcasts an **ephemeral** `reply` over `Assistant::ChatChannel` per turn, then broadcasts a **non-ephemeral** final-answer `reply` after the run completes. The frontend rides the existing ephemeral `reply` seam: `CareAppContext` already routes ephemeral replies to `setEphemeralMsg` and clears on the next non-ephemeral reply, and `Conversation#addMessage` already skips ephemeral replies from history — so the only frontend change is teaching `EphemeralMessage` to render a steps list.

**Tech Stack:** Rails 8 / Ruby 3.3.7 (RVM — prefix Ruby commands with `with-rvm`), dry-monads/dry-container (ReAct engine), ActionCable (`Assistant::ChatChannel`), RSpec + FactoryBot, React + jest + React Testing Library.

## Global Constraints

- Ruby commands MUST be prefixed with `with-rvm` (RVM is not auto-sourced in non-interactive shells).
- Do NOT run rubocop after AI-prompt/text-only changes; DO run rubocop on changed Ruby code files and fix offenses.
- Freeze constant values; prefer symbols for hash keys/defaults.
- Broadcasts target `Organization.current` (the tenant set inside `ChatJob#perform`'s `organization.switch`), matching `ReAct::Broadcaster`.
- The trace is **ephemeral** (broadcast-only, never persisted) and **per-turn batch** (rides `on_turn`, cumulative each turn). FinalAnswer is **excluded** from the trace — it is the separate final reply.
- Reply wire shape (from `Assistant::Message#message_record["reply"]`): `{id, role, content, text, time}`. The frontend renders assistant messages when `role === "assistant"`; `AIMessage` renders `message.text` as Markdown and reads `message.content?.status`. Ephemeral routing keys on `reply.content.status === "ephemeral"`.
- Frontend single-file test run: `npx jest --config jest/jest.config.cjs <path>`.
- Ruby single-file test run: `with-rvm bundle exec rspec <path>`.
- Commit permission is granted for this session. Use gitmoji commit messages (repo convention). Do NOT add `Co-Authored-By` trailers.

---

## File Structure

- **Modify** `app/domains/re_act/services/application/run_agent.rb` — `emit` passes `projection.from(chat).steps`; `NOOP_LISTENER` arity → 1 (`steps`).
- **Modify** `spec/domains/re_act/application/run_agent_spec.rb` — update the 3 `on_turn` tests to the new arity/payload.
- **Modify** `app/domains/re_act/jobs/chat_job.rb` — `on_turn` block serializes + broadcasts the ephemeral trace; add `broadcast_final_answer` after `ReAct.run`.
- **Modify** `spec/domains/re_act/jobs/chat_job_spec.rb` — trace-broadcast test, final-answer-broadcast test, fix the existing per-turn-flush test's `on_turn` arity.
- **Modify** `app/frontend/features/Chat/Conversation/EphemeralMessage.jsx` — render `content.steps` list, fall back to `text`.
- **Modify** `app/frontend/features/Chat/Conversation/__tests__/EphemeralMessage.test.jsx` — steps-list render + text fallback tests.

No new files: every change extends an existing focused unit.

---

### Task 1: Enrich `on_turn` payload with the turn's steps (engine)

**Files:**
- Modify: `app/domains/re_act/services/application/run_agent.rb:23` (NOOP_LISTENER) and `:99-103` (`emit`)
- Test: `spec/domains/re_act/application/run_agent_spec.rb:453-495`

**Interfaces:**
- Consumes: `projection` (already injected via `ReAct::Import`); `projection.from(chat)` returns a `Domain::Trajectory` whose `.steps` is an `Array` of `Domain::Steps::{Thought,Action,Observation,FinalAnswer}`.
- Produces: the `on_turn` contract — the listener is now called as `on_turn.call(steps)` where `steps` is that cumulative `Array` of `Step` structs (arity 1). `ReAct.run` forwards `&on_turn` unchanged.

- [ ] **Step 1: Update the failing `on_turn` tests to the new payload**

In `spec/domains/re_act/application/run_agent_spec.rb`, replace the three `on_turn` examples (lines 459-495) so the listener receives step arrays instead of `chat`:

```ruby
    it "invokes the listener once per completed turn with the turn's steps" do
      seen = []
      run_with_listener(
        [
          lambda {
            world.steps.push(thought, act_step, obs)
            Success()
          },
          lambda {
            world.steps.push(final)
            Success()
          }
        ],
        ->(steps) { seen << steps }
      )
      expect(seen).to eq(
        [
          [thought, act_step, obs],
          [thought, act_step, obs, final]
        ]
      )
    end

    it "does not invoke the listener for a turn whose heartbeat fails" do
      seen = []
      run_with_listener([-> { Failure[:llm_error, "boom"] }], ->(steps) { seen << steps })
      expect(seen).to be_empty
    end

    it "isolates a raising listener so the run still completes" do
      result = run_with_listener(
        [
          lambda {
            world.steps.push(final)
            Success()
          }
        ],
        ->(_steps) { raise "listener boom" }
      )
      expect(result).to be_success
      expect(chat.status).to eq("completed")
```

(Leave the block's trailing assertions after line 494 — `expect(chat.status)...` — unchanged; only the lambda arity and the first example's assertion change.)

- [ ] **Step 2: Run the tests to verify they fail**

Run: `with-rvm bundle exec rspec spec/domains/re_act/application/run_agent_spec.rb -e "per-turn listener"`
Expected: FAIL — the first example gets `[chat, chat]` (or a `wrong number of arguments`) instead of the step arrays, because `emit` still calls `on_turn.call(chat)`.

- [ ] **Step 3: Change `emit` to pass steps, and fix `NOOP_LISTENER` arity**

In `app/domains/re_act/services/application/run_agent.rb`, change the constant (line 23):

```ruby
      # Hosts that don't want per-turn notifications pass nothing.
      NOOP_LISTENER    = ->(_steps) {}
```

And change `emit` (lines 99-103):

```ruby
      # Best-effort per-turn notification for the host (UI progress): the turn's
      # cumulative trajectory steps. A broken listener must never abort a specced
      # run, so failures are reported and swallowed rather than propagated.
      def emit(on_turn, chat)
        on_turn.call(projection.from(chat).steps)
      rescue => e
        Rails.error.report(e)
      end
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `with-rvm bundle exec rspec spec/domains/re_act/application/run_agent_spec.rb`
Expected: PASS (all examples green — the full file, to confirm no other `on_turn` caller broke).

- [ ] **Step 5: Run rubocop on the changed Ruby file**

Run: `with-rvm bundle exec rubocop app/domains/re_act/services/application/run_agent.rb`
Expected: no offenses (the `emit` body stays one line; no length changes).

- [ ] **Step 6: Commit**

```bash
git add app/domains/re_act/services/application/run_agent.rb spec/domains/re_act/application/run_agent_spec.rb
git commit -m "✨ RunAgent#emit hands the turn's steps to on_turn listeners"
```

---

### Task 2: Broadcast the ephemeral per-turn trace (host serialization)

**Files:**
- Modify: `app/domains/re_act/jobs/chat_job.rb:33` (the `on_turn` block) and add private methods
- Test: `spec/domains/re_act/jobs/chat_job_spec.rb:62-73` (fix existing) + new example

**Interfaces:**
- Consumes: `on_turn.call(steps)` from Task 1 — `steps` is an `Array` of `Step` structs.
- Produces: an `Assistant::ChatChannel` broadcast to `Organization.current` of shape `{reply: {role: "assistant", content: {status: "ephemeral", steps: [<entry>, ...]}}}`, where each `<entry>` is one of:
  - `{type: "thought", text:}`
  - `{type: "action", tool:, arguments:}`
  - `{type: "observation", content:, success:}`
  (FinalAnswer produces no entry.)

- [ ] **Step 1: Fix the existing per-turn-flush test for the new block arity**

In `spec/domains/re_act/jobs/chat_job_spec.rb`, the existing example (lines 62-73) drives `on_turn.call(nil)`. The block now calls `broadcast_trace(steps)`, so pass an empty array instead of `nil`:

```ruby
  it "flushes the per-turn broadcaster on each turn ReAct.run reports" do
    allow(ReAct::Broadcaster).to receive(:push)
    allow(ReAct).to receive(:run) do |**_kwargs, &on_turn|
      on_turn.call([])
      on_turn.call([])
      {status: :completed}
    end

    described_class.new.perform(account.id, {"message" => "queue Carl"})

    expect(ReAct::Broadcaster).to have_received(:push).twice
  end
```

- [ ] **Step 2: Write the failing ephemeral-trace test**

Add this example to `spec/domains/re_act/jobs/chat_job_spec.rb` (inside the top-level `describe`, after the flush test):

```ruby
  it "broadcasts the turn's steps as an ephemeral trace, excluding the final answer" do
    organization = account.current_tenant
    steps = [
      ReAct::Domain::Steps::Thought.new(text: "Checking the queue"),
      ReAct::Domain::Steps::Action.new(tool_name: "list_queue", arguments: {}),
      ReAct::Domain::Steps::Observation.new(content: "1 waiting", success: true),
      ReAct::Domain::Steps::FinalAnswer.new(text: "Carl is next")
    ]
    allow(ReAct).to receive(:run) do |**_kwargs, &on_turn|
      on_turn.call(steps)
      {status: :completed}
    end

    expect { described_class.new.perform(account.id, {"message" => "queue Carl"}) }
      .to have_broadcasted_to(organization)
      .from_channel(Assistant::ChatChannel)
      .with(
        a_hash_including(
          "reply" => a_hash_including(
            "content" => a_hash_including(
              "status" => "ephemeral",
              "steps" => [
                a_hash_including("type" => "thought", "text" => "Checking the queue"),
                a_hash_including("type" => "action", "tool" => "list_queue"),
                a_hash_including("type" => "observation", "content" => "1 waiting", "success" => true)
              ]
            )
          )
        )
      )
  end
```

- [ ] **Step 3: Run the test to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/re_act/jobs/chat_job_spec.rb -e "ephemeral trace"`
Expected: FAIL — no ephemeral `reply` is broadcast (the block only calls `Broadcaster.push`).

- [ ] **Step 4: Implement the trace broadcast in ChatJob**

In `app/domains/re_act/jobs/chat_job.rb`, change the `on_turn` block (line 33) to also broadcast the trace:

```ruby
        # Flush the turn's touched records to the live UI as each turn
        # completes (ReAct::Broadcaster#push), and stream the turn's reasoning
        # trajectory as an ephemeral trace (broadcast-only, cleared when the
        # final answer lands).
        envelope = ReAct.run(chat:, run_at: Time.zone.now, message:) do |steps|
          Broadcaster.push
          broadcast_trace(steps)
        end
```

Then add these private methods (place them after `clear_fence`, before `resume_or_spawn`):

```ruby
    # Ephemeral per-turn trajectory trace. Rides the existing ephemeral `reply`
    # seam: the frontend routes `content.status == "ephemeral"` to a live
    # preview and never appends it to history. Cumulative each turn — the
    # preview grows as the run progresses. The FinalAnswer is not part of the
    # trace; it arrives as the real reply (broadcast_final_answer).
    def broadcast_trace(steps)
      entries = steps.filter_map { |step| trace_entry(step) }
      return if entries.empty?

      Assistant::ChatChannel.broadcast_to(
        Organization.current,
        reply: {role: "assistant", content: {status: :ephemeral, steps: entries}}
      )
    end

    def trace_entry(step)
      case step
      when ReAct::Domain::Steps::Thought
        {type: :thought, text: step.text}
      when ReAct::Domain::Steps::Action
        {type: :action, tool: step.tool_name, arguments: step.arguments}
      when ReAct::Domain::Steps::Observation
        {type: :observation, content: step.content, success: step.success}
      end
    end
```

- [ ] **Step 5: Run both tests to verify they pass**

Run: `with-rvm bundle exec rspec spec/domains/re_act/jobs/chat_job_spec.rb`
Expected: PASS (the new ephemeral-trace example and the fixed flush example, plus all pre-existing examples).

- [ ] **Step 6: Run rubocop on the changed Ruby file**

Run: `with-rvm bundle exec rubocop app/domains/re_act/jobs/chat_job.rb`
Expected: no offenses.

- [ ] **Step 7: Commit**

```bash
git add app/domains/re_act/jobs/chat_job.rb spec/domains/re_act/jobs/chat_job_spec.rb
git commit -m "✨ ReAct::ChatJob streams the per-turn trajectory as an ephemeral trace"
```

---

### Task 3: Broadcast the final answer on completion (host)

**Files:**
- Modify: `app/domains/re_act/jobs/chat_job.rb` (`perform` + private methods)
- Test: `spec/domains/re_act/jobs/chat_job_spec.rb` (new example)

**Interfaces:**
- Consumes: `envelope` returned by `ReAct.run` — a Hash with `:status` and (on completion) `:message` (the final answer text).
- Produces: an `Assistant::ChatChannel` broadcast to `Organization.current` of shape `{reply: {id:, role: "assistant", content: {}, text: <final answer>, time:}}` — a **non-ephemeral** reply (no `content.status == "ephemeral"`), which clears the trace frontend-side and appends the answer to the conversation.

- [ ] **Step 1: Write the failing final-answer test**

Add this example to `spec/domains/re_act/jobs/chat_job_spec.rb`:

```ruby
  it "broadcasts the final answer as a non-ephemeral reply on completion" do
    organization = account.current_tenant
    allow(ReAct).to receive(:run).and_return({status: :completed, message: "Carl is queued."})

    expect { described_class.new.perform(account.id, {"message" => "queue Carl"}) }
      .to have_broadcasted_to(organization)
      .from_channel(Assistant::ChatChannel)
      .with(
        a_hash_including(
          "reply" => a_hash_including("role" => "assistant", "text" => "Carl is queued.")
        )
      )
  end

  it "does not broadcast a final reply when the run did not complete" do
    organization = account.current_tenant
    allow(ReAct).to receive(:run).and_return({status: :awaiting_confirmation, message: "Approve?"})

    expect { described_class.new.perform(account.id, {"message" => "queue Carl"}) }
      .not_to have_broadcasted_to(organization).from_channel(Assistant::ChatChannel)
  end
```

Note: with `ReAct.run` stubbed, no real assistant message is persisted, so `final_answer_message` returns `nil` and the reply carries `id: nil` / a synthesized `time` — acceptable here; real completed runs always persist the final assistant message.

- [ ] **Step 2: Run the test to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/re_act/jobs/chat_job_spec.rb -e "final answer"`
Expected: FAIL — no `reply` with that text is broadcast (nothing calls a final-answer broadcast yet).

- [ ] **Step 3: Implement the final-answer broadcast**

In `app/domains/re_act/jobs/chat_job.rb`, call it in `perform` right after `ReAct.run` returns (the `envelope = ReAct.run(...) do ... end` assignment from Task 2), before `clear_fence`:

```ruby
        broadcast_final_answer(chat, envelope)
        clear_fence(chat, envelope)
```

Add these private methods (after `broadcast_trace`/`trace_entry`):

```ruby
    # The completed run's answer, pushed as a normal (non-ephemeral) reply so
    # the frontend clears the ephemeral trace (setEphemeralMsg(null)) and
    # appends the answer to the conversation. Only completed runs carry an
    # answer here; suspensions keep their own persistence path (re_act.rb).
    def broadcast_final_answer(chat, envelope)
      return unless envelope[:status] == :completed
      return if envelope[:message].blank?

      Assistant::ChatChannel.broadcast_to(Organization.current, reply: final_reply_for(chat, envelope))
    end

    def final_reply_for(chat, envelope)
      message = final_answer_message(chat)
      {
        id: message&.id,
        role: "assistant",
        content: {},
        text: envelope[:message],
        time: ((message&.created_at || Time.zone.now).to_f * 1000).to_i
      }
    end

    def final_answer_message(chat)
      chat.root.messages.by(:assistant).untagged.order(:created_at, :id).last
    end
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `with-rvm bundle exec rspec spec/domains/re_act/jobs/chat_job_spec.rb`
Expected: PASS — the two new final-answer examples plus all earlier examples. (The pre-existing examples stub `ReAct.run` to return `{status: :completed}` with no `:message`, so `broadcast_final_answer` returns early and does not disturb them.)

- [ ] **Step 5: Run rubocop on the changed Ruby file**

Run: `with-rvm bundle exec rubocop app/domains/re_act/jobs/chat_job.rb`
Expected: no offenses.

- [ ] **Step 6: Commit**

```bash
git add app/domains/re_act/jobs/chat_job.rb spec/domains/re_act/jobs/chat_job_spec.rb
git commit -m "✨ ReAct::ChatJob broadcasts the final answer as a reply on completion"
```

---

### Task 4: Render the ephemeral trace as a steps list (frontend)

**Files:**
- Modify: `app/frontend/features/Chat/Conversation/EphemeralMessage.jsx`
- Test: `app/frontend/features/Chat/Conversation/__tests__/EphemeralMessage.test.jsx`

**Interfaces:**
- Consumes: the ephemeral `reply` from Task 2 — `message.content.steps` is an array of `{type, ...}` entries (`thought`/`action`/`observation`). `message.text` remains the fallback for the existing single-line ephemeral use (e.g. "Processing…").
- Produces: no exported API change — `EphemeralMessage` still takes a single `message` prop.

- [ ] **Step 1: Write the failing tests**

In `app/frontend/features/Chat/Conversation/__tests__/EphemeralMessage.test.jsx`, add a helper and two examples (keep the existing three examples unchanged):

```jsx
  const makeStepsMessage = (steps) => ({
    id: "ephemeral-steps",
    content: { status: "ephemeral", steps },
    time: Date.now(),
  });

  it("renders each trajectory step when content.steps is present", () => {
    render(
      <EphemeralMessage
        message={makeStepsMessage([
          { type: "thought", text: "Checking the queue" },
          { type: "action", tool: "list_queue", arguments: {} },
          { type: "observation", content: "1 waiting", success: true },
        ])}
      />
    );
    expect(screen.getByText("Checking the queue")).toBeInTheDocument();
    expect(screen.getByText("list_queue")).toBeInTheDocument();
  });

  it("falls back to message.text when there are no steps", () => {
    render(<EphemeralMessage message={makeMessage("Processing...")} />);
    expect(screen.getByText("Processing...")).toBeInTheDocument();
  });
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Conversation/__tests__/EphemeralMessage.test.jsx`
Expected: FAIL — "Checking the queue" / "list_queue" are not found (the component only renders `message.text` today).

- [ ] **Step 3: Implement the steps-list render**

Replace `app/frontend/features/Chat/Conversation/EphemeralMessage.jsx` with:

```jsx
function TraceStep({ step }) {
  if (step.type === "thought") return <li className="not-prose">💭 {step.text}</li>;
  if (step.type === "action")
    return <li className="not-prose">🔧 {step.tool}</li>;
  if (step.type === "observation")
    return <li className="not-prose">{step.success ? "✓" : "✗"} {step.content}</li>;
  return null;
}

export function EphemeralMessage({ message }) {
  const steps = message.content?.steps;
  return (
    <div className="flex items-end gap-2">
      <div className="overflow-hidden rounded-2xl rounded-bl-sm xbg-white/60 px-4 py-2.5 shadow-sm ring-1 ring-dashed ring-zinc-300 xdark:bg-zinc-800/60 dark:ring-zinc-600 min-w-[30%] max-w-[50%]">
        {steps?.length ? (
          <ul className="animate-shimmer-text animate-pulse space-y-0.5 text-sm italic text-zinc-500 dark:text-zinc-400 not-prose">
            {steps.map((step, i) => (
              <TraceStep key={i} step={step} />
            ))}
          </ul>
        ) : (
          <p className="animate-shimmer-text animate-pulse text-sm italic text-zinc-500 dark:text-zinc-400 not-prose">
            {message.text}
          </p>
        )}
      </div>
    </div>
  );
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `npx jest --config jest/jest.config.cjs app/frontend/features/Chat/Conversation/__tests__/EphemeralMessage.test.jsx`
Expected: PASS — all five examples (the three original + the two new). The original `animate-pulse` / no-`<time>` assertions still hold (fallback path keeps the `<p>` with `animate-pulse`).

- [ ] **Step 5: Lint the changed JS file**

Run: `npx eslint app/frontend/features/Chat/Conversation/EphemeralMessage.jsx`
Expected: no errors.

- [ ] **Step 6: Commit**

```bash
git add app/frontend/features/Chat/Conversation/EphemeralMessage.jsx app/frontend/features/Chat/Conversation/__tests__/EphemeralMessage.test.jsx
git commit -m "✨ EphemeralMessage renders the ReAct trajectory as a live steps list"
```

---

## Post-Implementation

- [ ] Run `graphify update .` to refresh the knowledge graph after the code changes.
- [ ] Update the ReAct domain doc if the trace/broadcast contract warrants it: `app/domains/re_act/ARCHITECTURE.md` (the host-integration / broadcast section) — add a short note that `ChatJob` streams an ephemeral per-turn trace and a final-answer reply over `Assistant::ChatChannel`.

---

## Self-Review Notes

- **Spec coverage:** design §Architecture items 1–4 map to Tasks 1 (engine emit), 2 (ephemeral trace + serialization), 3 (final-answer broadcast), 4 (frontend steps list). §Testing maps to the per-task test steps. §"final-answer in scope" → Task 3.
- **Type consistency:** `on_turn.call(steps)` (Task 1 produces) == the block `|steps|` and `broadcast_trace(steps)` (Task 2 consumes). Trace entry keys (`type`/`tool`/`arguments`/`content`/`success`) are produced in Task 2 and asserted in Tasks 2 & 4. Reply shape (`role`/`content`/`text`/`time`/`id`) is consistent across Tasks 2–3 and the frontend contract.
- **Placeholder scan:** none — every step carries concrete code and exact commands.
