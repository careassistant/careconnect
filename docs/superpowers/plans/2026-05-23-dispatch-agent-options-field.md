# DispatchAgent Options Field + Markdown Formatting Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a structured `options: Array<{label, value}>` field to DispatchAgent's response schema and instruct the LLM to format `confirmation_message` with GitHub-flavored markdown when it adds clarity.

**Architecture:** Schema gains a fifth field; `ParsedDispatchResponse` Struct grows accordingly with defensive coercion. The dispatch prompt gets three new sections (confirmation formatting, choice options, customer disambiguation), a rewritten busy-provider rule, and two new examples. No orchestrator control-flow change — picks continue to be interpreted by DispatchAgent on the next turn via conversation history. Existing busy-provider e2e gets its assertions updated for the markdown menu format; new customer-disambiguation e2e covers the new rule.

**Tech Stack:** Rails 8 + `ros-apartment`, `ruby_llm` 1.14.1, `ruby_llm-schema` 0.3.0 (confirmed supports `array do object do ... end end` for arrays of object structs via `collect_schemas_from_block`), DeepSeek + Mistral via `ruby_llm`, RSpec + VCR.

**Spec:** `docs/superpowers/specs/2026-05-23-dispatch-agent-options-field-design.md`

---

## File map

| Path | Action | Responsibility |
|---|---|---|
| `app/domains/assistant/services/assistant/parsed_dispatch_response.rb` | modify | Add `:options` to Struct + `coerce_options` helper + update `empty` singleton |
| `spec/domains/assistant/services/assistant/parsed_dispatch_response_spec.rb` | modify | Add 5 examples for the new field |
| `app/domains/assistant/services/assistant/dispatch_agent.rb` | modify | Schema gains `:options` array-of-object; prompt gains formatting + choice + disambiguation sections + Examples 8/9; busy-provider rule rewritten |
| `spec/domains/assistant/orchestrator_flows_spec.rb` | modify | Update busy-provider assertions for markdown menu; add new customer-disambiguation describe block |
| `spec/cassettes/features/assistant/v3_walk_in_busy.yml` | rerecord | New schema field + new prompt sections change request body shape |
| `spec/cassettes/features/assistant/v3_customer_disambiguation.yml` | **create** | New e2e scenario cassette |

---

## Conventions

- **Ruby commands:** always prefix with `with-rvm` (per `~/.claude/RVM.md`).
- **Multi-tenancy:** `acme-test-01` tenant is auto-active in tests.
- **VCR:** `RERECORD_CASSETTES=1` triggers re-recording. Real API keys load automatically from `.env.test.local` via dotenv-rails.
- **Commit style:** gitmoji prefix (✨ feature, ♻️ refactor, 🐛 fix, ✅ tests, 📝 docs). Single-line subject. No `Co-Authored-By` line per user preference.
- **Commit policy:** User has granted session-level commit permission. RUN `git commit` after staging — do not stop at staging.
- **Rubocop:** run `with-rvm bin/rubocop <changed files>` after each implementation step.

---

## Task 1: Extend `ParsedDispatchResponse` with `:options` field (TDD)

**Files:**
- Modify: `app/domains/assistant/services/assistant/parsed_dispatch_response.rb`
- Modify: `spec/domains/assistant/services/assistant/parsed_dispatch_response_spec.rb`

The Struct currently has 4 fields (`status, confirmation_message, prompt, tool_names`). We add a 5th, `options`, holding an array of `{label:, value:}` Hashes. Malformed entries are silently dropped.

- [ ] **Step 1: Write the failing tests**

Open `spec/domains/assistant/services/assistant/parsed_dispatch_response_spec.rb` and add the following new examples inside the existing `describe ".from_content"` block (after the existing examples, before the `describe ".empty"` block):

```ruby
    it "parses a well-formed options array" do
      result = described_class.from_content(
        "status" => "pending",
        "options" => [
          {"label" => "Option A", "value" => "1"},
          {"label" => "Option B", "value" => "2"}
        ]
      )

      expect(result.options).to eq([
        {label: "Option A", value: "1"},
        {label: "Option B", value: "2"}
      ])
    end

    it "drops malformed options entries (missing label, missing value, non-Hash)" do
      result = described_class.from_content(
        "options" => [
          {"label" => "Good", "value" => "1"},
          {"label" => "Missing value"},
          {"value" => "no label"},
          "not a hash",
          nil,
          {"label" => "", "value" => "3"},
          {"label" => "Empty value", "value" => ""}
        ]
      )

      expect(result.options).to eq([{label: "Good", value: "1"}])
    end

    it "defaults options to an empty array when absent" do
      result = described_class.from_content("status" => "done")

      expect(result.options).to eq([])
    end

    it "coerces symbol-keyed option Hashes via with_indifferent_access" do
      result = described_class.from_content(
        options: [{label: "Sym", value: "1"}]
      )

      expect(result.options).to eq([{label: "Sym", value: "1"}])
    end

    it "coerces non-string option values to strings" do
      result = described_class.from_content(
        "options" => [{"label" => :tag, "value" => 1}]
      )

      expect(result.options).to eq([{label: "tag", value: "1"}])
    end
```

Also add to the existing `describe ".empty"` block:

```ruby
    it "freezes the options array so callers cannot mutate the singleton" do
      expect { described_class.empty.options << {label: "x", value: "y"} }.to raise_error(FrozenError)
    end
```

- [ ] **Step 2: Run tests to verify they fail**

```bash
with-rvm bundle exec rspec spec/domains/assistant/services/assistant/parsed_dispatch_response_spec.rb
```

Expected: FAIL — `NoMethodError: undefined method 'options'` (the Struct doesn't have that field yet) for the new examples; existing 11 still pass.

- [ ] **Step 3: Implement the change**

Open `app/domains/assistant/services/assistant/parsed_dispatch_response.rb`. Replace the entire file body with:

```ruby
# frozen_string_literal: true

module Assistant
  ParsedDispatchResponse = Struct.new(:status, :confirmation_message, :prompt, :tool_names, :options) do
    def self.empty
      @empty ||= new(nil, "", "", [].freeze, [].freeze).freeze
    end

    def self.from(response)
      from_content(response&.content)
    end

    def self.from_content(content)
      raw = case content
            when Hash   then content
            when String then safe_parse(content)
            end
      return empty unless raw.is_a?(Hash)

      h = raw.with_indifferent_access
      new(
        h["status"].presence,
        h["confirmation_message"].to_s,
        h["prompt"].to_s,
        Array(h["tool_names"]).map(&:to_s),
        coerce_options(h["options"])
      )
    end

    def self.coerce_options(raw)
      Array(raw).filter_map do |o|
        next unless o.is_a?(Hash)

        h = o.with_indifferent_access
        label = h["label"].to_s
        value = h["value"].to_s
        next if label.empty? || value.empty?

        {label: label, value: value}
      end
    end

    def self.safe_parse(string)
      JSON.parse(string)
    rescue JSON::ParserError
      nil
    end
  end
end
```

Key changes:
- 5th Struct field `:options`
- `empty` singleton holds `[].freeze` for the options slot
- `coerce_options` extracts `label`/`value`, drops malformed entries, coerces values to strings
- `from_content` adds `coerce_options(h["options"])` as the 5th constructor arg

- [ ] **Step 4: Run tests to verify they pass**

```bash
with-rvm bundle exec rspec spec/domains/assistant/services/assistant/parsed_dispatch_response_spec.rb
```

Expected: 17 examples (11 existing + 6 new), 0 failures.

- [ ] **Step 5: Rubocop**

```bash
with-rvm bin/rubocop app/domains/assistant/services/assistant/parsed_dispatch_response.rb spec/domains/assistant/services/assistant/parsed_dispatch_response_spec.rb
```

Expected: no offenses.

- [ ] **Step 6: Commit**

```bash
git add app/domains/assistant/services/assistant/parsed_dispatch_response.rb \
        spec/domains/assistant/services/assistant/parsed_dispatch_response_spec.rb
git commit -m "✨ ParsedDispatchResponse: add options field with defensive coercion"
```

---

## Task 2: Add `:options` to DispatchAgent's JSON schema

**Files:**
- Modify: `app/domains/assistant/services/assistant/dispatch_agent.rb` (the `schema do ... end` block, currently lines 15–22)

`ruby_llm-schema` 0.3.0's `collect_schemas_from_block` supports nested `array do object do ... end end` — verified by reading the gem source. We use that DSL to express the array-of-objects shape.

- [ ] **Step 1: Update the schema block**

Open `app/domains/assistant/services/assistant/dispatch_agent.rb`. Replace the existing schema block (currently lines 15–22):

```ruby
    schema do
      string :status, description: "status: pending, confirmation, auto, done"
      string :prompt, description: "LLM Prompt for ActorAgent"
      string :confirmation_message, description: "User-facing message shown to staff"
      array :tool_names,
        of: :string,
        description: "Tool names ActorAgent should be allowed to call (e.g. ['queue_customer','start_queued_session'])"
    end
```

with:

```ruby
    schema do
      string :status, description: "status: pending, confirmation, auto, done"
      string :prompt, description: "LLM Prompt for ActorAgent"
      string :confirmation_message, description: "User-facing message shown to staff"
      array :tool_names,
        of: :string,
        description: "Tool names ActorAgent should be allowed to call (e.g. ['queue_customer','start_queued_session'])"
      array :options, description: "Optional choice menu — array of {label, value} objects when staff must pick from discrete options. Empty/omitted on status auto/done." do
        object do
          string :label, description: "Human-readable option text shown to staff"
          string :value, description: "Token staff types/picks to choose this option (e.g. '1', '2', 'yes', 'cancel')"
        end
      end
    end
```

- [ ] **Step 2: Verify autoload**

```bash
with-rvm bin/rails runner 'Rails.application.eager_load!; puts Assistant::DispatchAgent.name'
```

Expected: prints `Assistant::DispatchAgent`. If a pre-existing `Middleware::ViteDevtoolsProxy` autoload error fires, fall back to a syntax check:

```bash
with-rvm ruby -c app/domains/assistant/services/assistant/dispatch_agent.rb
```

Expected: `Syntax OK`.

- [ ] **Step 3: Rubocop**

```bash
with-rvm bin/rubocop app/domains/assistant/services/assistant/dispatch_agent.rb
```

Expected: no offenses (the file already has a `Metrics/ClassLength` disable comment).

- [ ] **Step 4: Commit**

```bash
git add app/domains/assistant/services/assistant/dispatch_agent.rb
git commit -m "✨ DispatchAgent: add options array-of-object to response schema"
```

---

## Task 3: DispatchAgent prompt — markdown formatting + choice options + disambiguation + examples

**Files:**
- Modify: `app/domains/assistant/services/assistant/dispatch_agent.rb` (the `instructions do <<~PROMPT ... PROMPT end` block)

All five prompt edits land in one commit since they are coordinated and share the same file. Make every edit; verify the heredoc is well-formed; commit once.

- [ ] **Step 1: Add "## Confirmation message formatting" section**

In the `instructions do <<~PROMPT ... PROMPT end` block, locate the line that begins:

```
        ## Output schema
```

(in the current file, around line 66). Immediately **before** that `## Output schema` line, insert the following section:

```
        ## Confirmation message formatting

        confirmation_message is shown to staff verbatim. When possible, format it
        using GitHub-flavored markdown so UI clients render it richly; plain-text
        channels (Messenger, console) will still show the source markdown as text,
        which is generally readable.

        Use markdown when it adds clarity:
          - **bold** for codes and entity names: **C-AAA1**, **Alice (P9N1Q)**, **SVC-HRCT**
          - numbered lists (`1.`, `2.`, `3.`) for choice menus instead of inline "(1) ... (2)"
          - `inline code` for tool names if you must mention one
          - tables for tabular data (the report rules already use this — see "## Reports")

        Skip markdown when the message is a single short sentence ("Okay, cancelled.",
        "Confirm? (yes/no)") — formatting that just wraps one phrase reads as noise.

        Examples:

          Plain confirmation (no markdown needed):
            "Confirm? (yes/no)"

          Bold codes + numbered list for a busy-provider menu:
            "**Alice (P9N1Q)** is mid-session right now. Pick one:

             1. Queue for Alice anyway
             2. Queue for the next available provider
             3. Cancel"

          Bold codes in a write-confirmation narration:
            "Carl (**C-AAA1**) is coming in now — I'll get them queued for a Haircut
            (**SVC-HRCT**) with Carman (**P9N1Q**) and kick the session off straight
            away. Confirm? (yes/no)"

```

- [ ] **Step 2: Add "## Choice options" section**

In the same `instructions do` block, locate the existing line:

```
        ## Tool catalog
```

(in the current file, around line 89). Immediately **before** that line, insert:

```
        ## Choice options

        When you need staff to pick from a discrete set of choices (busy-provider
        fallback, ambiguous customer match, etc.), populate the `options` field with
        an array of {label, value} objects. Use options ONLY with status "pending" or
        "confirmation" — never with "auto" or "done".

        Schema:
          "options": [
            {"label": "Queue for Carman (P9N1Q)",     "value": "1"},
            {"label": "Queue for next available",      "value": "2"},
            {"label": "Cancel",                        "value": "3"}
          ]

        Rules:
          - ALWAYS include the numbered menu inline in confirmation_message too. The
            label text must match between options and the inline list. Plain-text
            channels (Messenger, console) render confirmation_message; UI clients
            may render options as buttons.
          - `value` is what staff will type. Use "1", "2", "3" for numbered menus.
            For yes/no-style menus, use the literal words ("yes", "no").
          - Options is OPTIONAL. A plain "Confirm? (yes/no)" turn for a write tool
            does NOT need options — the inline text is enough.
          - When staff replies with a value matching one of your options, treat the
            pick as their choice on the next turn. If they freeform reply ("actually
            try Sarah"), interpret that normally. Options is a suggestion, not a
            constraint.

```

- [ ] **Step 3: Rewrite the "Provider busy" rule (step 6 of session start rules)**

Locate the existing "6. Provider busy" rule (currently around lines 168–177 of the file — the block beginning `6. Provider busy — if the provider is currently_busy, return status`). Replace the entire rule block (from `6. Provider busy —` through the closing line ending in `again. tool_names should be ["queue_customer"] for options 1 and 2.`) with:

```
        6. Provider busy — if the provider is currently_busy, return status
           "confirmation" with the numbered menu in BOTH confirmation_message AND
           the options field. Use markdown bold for the provider code and a numbered
           list for the menu:

             confirmation_message: short narration + inline numbered list, e.g.
               "**Alice (P9N1Q)** is mid-session right now. Pick one:

                1. Queue for Alice anyway
                2. Queue for the next available provider
                3. Cancel"

             options: [
               {"label": "Queue for Alice (P9N1Q)",     "value": "1"},
               {"label": "Queue for next available",     "value": "2"},
               {"label": "Cancel",                       "value": "3"}
             ]

             prompt: empty, tool_names: empty

           When staff replies "1" or "2", that pick IS implicit confirmation —
           go directly to status "auto" with tool_names = ["queue_customer"].
           DO NOT ask "Confirm? (yes/no)" again. "3" → status "pending" with
           a brief "Okay, cancelled." style message.
```

- [ ] **Step 4: Add "## Customer disambiguation" section**

Locate the existing `## Code identification` section and the section that follows it (`## Queue-only requests`). Between those two sections, insert:

```
        ## Customer disambiguation

        When find_customer returns more than one match for an ambiguous name
        (e.g. "John" matches "John Smith" and "John Doe"), do NOT pick one —
        ask staff to clarify with options. Use markdown for the inline menu
        (bold the codes, numbered list for the picks):

          status: "pending"
          confirmation_message: "I found multiple matches for John. Which one?

                                  1. John Smith — **C-AAA1**
                                  2. John Doe — **C-BBB2**
                                  3. None of these — add as a new walk-in"
          options: [
            {"label": "John Smith — C-AAA1",     "value": "1"},
            {"label": "John Doe — C-BBB2",       "value": "2"},
            {"label": "Add as new walk-in",      "value": "3"}
          ]
          prompt: empty, tool_names: empty

        On the next turn, staff's pick (e.g. "1") tells you which customer code
        to use. Proceed to the appropriate auto/confirmation status based on the
        original action. If staff picks "Add as new walk-in", the flow becomes a
        create_customer + queue/start chain.

        A C-code in the original message (e.g. #C-AAA1) bypasses disambiguation —
        it identifies the customer uniquely.

```

- [ ] **Step 5: Add EXAMPLE 8 and EXAMPLE 9 to the "## Examples" section**

Locate the end of EXAMPLE 7 (which ends with `}` followed by the closing `PROMPT` heredoc marker). Immediately after EXAMPLE 7's closing `}` and before the `PROMPT` line, insert:

```

        EXAMPLE 8 — busy provider with structured options + markdown:
        Input: "walk-in John with Alice for haircut"
        Resolved: John → C-AAA1, Alice → P9N1Q (currently_busy), haircut → SVC-HRCT.
        Output:
        {
          "status": "confirmation",
          "confirmation_message": "**Alice (P9N1Q)** is mid-session right now. Pick one:\\n\\n1. Queue John for Alice anyway\\n2. Queue John for the next available provider\\n3. Cancel",
          "tool_names": [],
          "prompt": "",
          "options": [
            {"label": "Queue for Alice (P9N1Q)",     "value": "1"},
            {"label": "Queue for next available",     "value": "2"},
            {"label": "Cancel",                       "value": "3"}
          ]
        }

        EXAMPLE 9 — ambiguous customer match with markdown:
        Input: "queue John"
        find_customer("John") → [{code: "C-AAA1", name: "John Smith"}, {code: "C-BBB2", name: "John Doe"}]
        Output:
        {
          "status": "pending",
          "confirmation_message": "I found multiple matches for John. Which one?\\n\\n1. John Smith — **C-AAA1**\\n2. John Doe — **C-BBB2**\\n3. None of these — add as a new walk-in",
          "tool_names": [],
          "prompt": "",
          "options": [
            {"label": "John Smith — C-AAA1",     "value": "1"},
            {"label": "John Doe — C-BBB2",       "value": "2"},
            {"label": "Add as new walk-in",      "value": "3"}
          ]
        }
```

> Note the doubled backslash `\\n` in the heredoc — this produces a literal `\n` in the LLM's view of the prompt (so the LLM emits actual newline characters in its JSON output, not a literal "\n" string).

- [ ] **Step 6: Verify the heredoc is well-formed**

```bash
with-rvm ruby -c app/domains/assistant/services/assistant/dispatch_agent.rb
```

Expected: `Syntax OK`. If syntax error, inspect the heredoc terminator and the embedded `}` braces.

- [ ] **Step 7: Rubocop**

```bash
with-rvm bin/rubocop app/domains/assistant/services/assistant/dispatch_agent.rb
```

Expected: no offenses (the file already has a `Metrics/ClassLength` disable comment scoped to the whole class).

- [ ] **Step 8: Commit**

```bash
git add app/domains/assistant/services/assistant/dispatch_agent.rb
git commit -m "✨ DispatchAgent: markdown formatting + choice options + disambiguation rules"
```

---

## Task 4: Rerecord existing busy-provider e2e + update assertions for markdown menu

**Files:**
- Modify: `spec/domains/assistant/orchestrator_flows_spec.rb` (the "Walk-in with busy provider end-to-end" describe block, around lines 43–91)
- Modify: `spec/cassettes/features/assistant/v3_walk_in_busy.yml` (rerecord)

The existing assertion uses `expect(reply_after_turn1).to include("(1)")` and `include("(3)")`. With the markdown rewrite, the LLM should emit `1.` and `3.` style instead. We tighten both assertions semantically and structurally.

- [ ] **Step 1: Update the assertions**

Open `spec/domains/assistant/orchestrator_flows_spec.rb`. Find the lines:

```ruby
      reply_after_turn1 = chat.reload.assistant_messages.where(role: "assistant").last.content
      expect(reply_after_turn1).to include("(1)")
      expect(reply_after_turn1).to include("(3)")
```

(around lines 73–75). Replace with:

```ruby
      reply_after_turn1 = chat.reload.assistant_messages.where(role: "assistant").last.content
      expect(reply_after_turn1).to match(/^\s*1\./m)
      expect(reply_after_turn1).to match(/^\s*3\./m)

      # Also assert the structured options field is populated on the dispatch child.
      dispatch_child = chat.children.where(agent: "Assistant::DispatchAgent").order(:created_at).last
      dispatch_last  = dispatch_child.assistant_messages.where(role: "assistant").order(:created_at).last
      options        = dispatch_last.content_raw["options"]
      expect(options).to be_an(Array)
      expect(options.size).to eq(3)
      expect(options.map { |o| o["value"] }).to eq(%w[1 2 3])
      expect(options.first["label"]).to be_present
```

- [ ] **Step 2: Rerecord the cassette**

```bash
RERECORD_CASSETTES=1 with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "two-turn busy fallback"
```

> The cassette filename is `features/assistant/v3_walk_in_busy.yml` (existing, ~154K). The rerecord will overwrite it. Real DeepSeek + Mistral API access is required; keys auto-load from `.env.test.local`.

- [ ] **Step 3: Replay to confirm pass**

```bash
with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "two-turn busy fallback"
```

Expected: 1 example, 0 failures.

If the assertion `options.map { |o| o["value"] }).to eq(%w[1 2 3])` fails because the LLM picked different values, inspect the cassette's response payload and adjust the expectation OR strengthen the dispatch prompt. The intent is "three numbered options labeled `1`, `2`, `3`" — if the LLM consistently uses different tokens, surface the deviation.

- [ ] **Step 4: Rubocop**

```bash
with-rvm bin/rubocop spec/domains/assistant/orchestrator_flows_spec.rb
```

- [ ] **Step 5: Commit**

```bash
git add spec/domains/assistant/orchestrator_flows_spec.rb spec/cassettes/features/assistant/v3_walk_in_busy.yml
git commit -m "✅ Busy-provider e2e: assert markdown menu + structured options field"
```

---

## Task 5: New customer-disambiguation e2e + cassette

**Files:**
- Modify: `spec/domains/assistant/orchestrator_flows_spec.rb`
- Create: `spec/cassettes/features/assistant/v3_customer_disambiguation.yml`

Two-turn scenario: turn 1 sends `"queue John"` with two matching customers; turn 2 picks `"1"` to proceed with the first match.

- [ ] **Step 1: Add the describe block**

Append the following describe block to `spec/domains/assistant/orchestrator_flows_spec.rb` before the final `end`:

```ruby
  describe "Customer disambiguation on ambiguous find_customer match" do
    let!(:john_smith) { create(:customer_record, name: "John Smith") }
    let!(:john_doe)   { create(:customer_record, name: "John Doe") }

    it "asks for clarification on turn 1, queues John Smith on turn 2 pick '1'",
      vcr: {
        cassette_name: "features/assistant/v3_customer_disambiguation",
        match_requests_on: %i[method uri]
      } do
      # find_customer returns multiple by-name matches; stub id-based lookups to
      # consistently resolve to john_smith for the post-pick path.
      allow(Customer::Record).to receive(:find_by).and_wrap_original do |orig, **args|
        args[:id].present? ? john_smith : orig.call(**args)
      end

      # Turn 1: ambiguous request.
      Assistant::Orchestrator.call(chat: chat, message: "queue John")

      reply1 = chat.reload.assistant_messages.where(role: "assistant").last.content
      expect(reply1).to match(/John Smith/i)
      expect(reply1).to match(/John Doe/i)

      dispatch_child = chat.children.where(agent: "Assistant::DispatchAgent").order(:created_at).last
      dispatch_last1 = dispatch_child.assistant_messages.where(role: "assistant").order(:created_at).last
      options1       = dispatch_last1.content_raw["options"]
      expect(options1).to be_an(Array)
      expect(options1.size).to eq(3)
      expect(options1.map { |o| o["value"] }).to eq(%w[1 2 3])

      # Turn 2: pick option 1 → proceed with John Smith.
      expect do
        Assistant::Orchestrator.call(chat: chat, message: "1")
      end.to change(Calendar::Event.status_upcoming, :count).by(1)

      queued_event = Calendar::Event.status_upcoming.order(:created_at).last
      expect(queued_event.customer_id).to eq(john_smith.id)
    end
  end
```

- [ ] **Step 2: Record the cassette**

```bash
RERECORD_CASSETTES=1 with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "Customer disambiguation"
```

- [ ] **Step 3: Replay to confirm pass**

```bash
with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "Customer disambiguation"
```

Expected: 1 example, 0 failures.

If the LLM picks one of the Johns instead of asking for clarification (i.e. status returns "auto" or "done" on turn 1), the disambiguation prompt isn't strong enough. Investigate by reading the dispatch child's raw response; if the LLM is short-circuiting, strengthen the "## Customer disambiguation" section in the DispatchAgent prompt with a hard rule like "NEVER pick a customer when find_customer returns 2+ matches — ALWAYS surface options".

- [ ] **Step 4: Rubocop**

```bash
with-rvm bin/rubocop spec/domains/assistant/orchestrator_flows_spec.rb
```

- [ ] **Step 5: Commit**

```bash
git add spec/domains/assistant/orchestrator_flows_spec.rb spec/cassettes/features/assistant/v3_customer_disambiguation.yml
git commit -m "✅ e2e: customer disambiguation via structured options"
```

---

## Task 6: Final verification

**Files:** None — verification only.

- [ ] **Step 1: Run the full orchestrator flows spec**

```bash
with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb
```

Expected: 17 examples, 0 failures (15 from prior plan + 1 disambiguation + 1 busy-provider that was already counted).

> Adjust the expected count if reality differs — the goal is "everything passes", not a specific number.

- [ ] **Step 2: Run the unit specs**

```bash
with-rvm bundle exec rspec spec/domains/assistant/services/assistant/parsed_dispatch_response_spec.rb \
                            spec/domains/assistant/services/assistant/orchestrator_spec.rb
```

Expected: green, ~23 examples (17 ParsedDispatchResponse + 6 Orchestrator compute_allowed_writes).

- [ ] **Step 3: Run the full assistant domain spec**

```bash
with-rvm bundle exec rspec spec/domains/assistant/
```

Expected: all green. If any unrelated spec fails (e.g. a spec asserting on the OLD `(1)` menu format somewhere outside the busy-provider scenario), inspect and either update it or report the regression.

- [ ] **Step 4: Rubocop on all changed files**

```bash
with-rvm bin/rubocop \
  app/domains/assistant/services/assistant/parsed_dispatch_response.rb \
  app/domains/assistant/services/assistant/dispatch_agent.rb \
  spec/domains/assistant/services/assistant/parsed_dispatch_response_spec.rb \
  spec/domains/assistant/orchestrator_flows_spec.rb
```

Expected: no offenses.

- [ ] **Step 5: Commit any final cleanup (only if needed)**

If verification surfaced any small fix:

```bash
git add -p   # review and stage piece by piece
git commit -m "🚨 Rubocop + cleanup after options + markdown work"
```

If everything was already green, no final commit needed.

---

## Out of scope (deferred)

- **Persisting `options` to `Assistant::Message`** for direct broadcast to the frontend. Currently options lives in the dispatch child's `content_raw`; the parent broadcast message is text only. When a UI client requests button rendering, add a JSONB `metadata` column to `Assistant::Message` and surface options there.
- **Orchestrator-side pick resolution / short-circuit execution.** Picks continue to flow through DispatchAgent on the next turn via conversation history.
- **Migrating yes/no confirmations to use options.** Plain `"Confirm? (yes/no)"` flow is fine without structured options.
- **Renderer abstraction.** LLM writes the inline text directly; no server-side composition layer.
- **Multi-match cap for disambiguation.** If `find_customer` returns 5+ matches, the menu grows. Defer until real usage shows it.

---

## Self-review notes

- **Spec coverage:** Goal 1 (schema field) → Task 2. Goal 2 (busy-provider migration) → Task 3 step 3 + Task 4. Goal 3 (customer disambiguation rule) → Task 3 step 4 + Task 5. Goal 4 (defensive parsing) → Task 1. Goal 5 (no orchestrator change) → confirmed (no orchestrator.rb edits in the file map). Goal 6 (markdown formatting guidance) → Task 3 step 1 + step 5 (examples).
- **No placeholders:** Every step has either complete code, an exact command, or a verifiable check. The cassette rerecord steps require API access — that's a runtime requirement, not a placeholder.
- **Type consistency:** `options` is `Array<{label: String, value: String}>` end to end. `ParsedDispatchResponse.options` (Task 1) → `coerce_options` shape → e2e assertions in Task 4/5 use `options.map { |o| o["value"] }` against String-keyed Hash, matching `content_raw["options"]` (JSONB stores string keys).
