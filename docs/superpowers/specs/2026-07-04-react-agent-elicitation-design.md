# ReactAgent Elicitation (Few-Shot Worked Examples) — Design

## Context

`docs/assistant/react-agent-feature.md` §1.3 (added this session, researching
[arXiv:2210.03629](https://arxiv.org/abs/2210.03629)) established that
`ReactAgent` currently elicits its Thought/Action/Observation loop via
zero-shot instructions + a `StepSchema` JSON-schema constraint — never via
the paper's actual technique, few-shot in-context worked examples. This spec
adds that missing elicitation technique to `Prompt.build`.

The central constraint that shapes every decision below: `Prompt.build` is
`StepAgent`'s `instructions`, resent on **every** `think()` call — up to
`MAX_ITERATIONS = 8` times per single user request. Unlike `DispatchAgent`,
which pays for its own few-shot examples once per turn, anything added here
recurs. Every design choice below optimizes for that.

## Goals

- Add a small set of worked examples that teach cross-cutting reasoning
  *patterns* (confirmation cadence, code-prefix disambiguation, stop-and-ask,
  error handling, multi-step continuation, delegation) — not exhaustive tool
  coverage. §11.1's existing "adding a delegate = one class + one registry
  entry" invariant extends to elicitation: a delegate's own worked example
  lives on its class, not hand-written centrally.
- Keep the net token addition small by trimming prose the new examples make
  redundant, not just appending on top of it.

## Non-Goals

- A feature toggle to disable the section — ship directly; roll back via git
  if the empirical comparison (below) doesn't pan out.
- Per-`Tool`-class elicitation constants — tool-pattern exemplars are
  cross-cutting (they don't belong to any one tool's semantics) and stay
  centralized in `Prompt.build`.
- Elicitation for delegates other than `Desk` — `DELEGATES` only registers
  one today; inventory/booking delegates are separately deferred work and
  can each add their own `ELICITATION` independently, whenever they land.
- Proving the quality claim inside the permanent test suite — that's a
  one-time empirical exercise (see Validation), not a standing CI gate.

## Design

### 1. `Delegates::Base` — optional elicitation accessor

```ruby
def self.elicitation = const_defined?(:ELICITATION) ? self::ELICITATION : nil
```

Deliberately defensive, unlike `self.description = self::DESCRIPTION` —
`elicitation` must be optional per delegate (some may never need one), and
the unconditional-constant pattern `description` uses is the exact
`NameError`-on-missing-constant trap flagged as a Minor finding in the
delegate-plugin-system's final review. Don't repeat it here.

### 2. `Delegates::Desk` — one `ELICITATION` constant

The only delegate registered today. Its worked example must show the one
thing about delegates a tool-pattern exemplar can't: the input shape is
always a free-text `query`, never structured args, and the reasoning that
picks `ask_desk` over composing tools yourself.

```ruby
ELICITATION = <<~EX
  Example — delegating an open-ended analytics question (free-text query, not structured args):
  Request: how's business been trending this month compared to last?
  {"thought": "Open-ended, multi-metric comparison — needs analysis, not a single tool.", "action": "ask_desk", "action_input": {"query": "How has business trended this month compared to last month?"}, "answer": ""}
  Observation: {"message": "Revenue is up 12% month-over-month, driven mainly by...", "status": "done"}
  {"thought": "Desk answered fully.", "action": "final_answer", "action_input": "", "answer": "Revenue is up 12% month-over-month, driven mainly by..."}
EX
```

### 3. `Prompt` — `delegate_elicitations` + a new `## Worked examples` section

```ruby
def delegate_elicitations(delegates = DELEGATES)
  delegates.filter_map { |_name, klass| klass.elicitation&.strip }.join("\n\n")
end
```

`filter_map` silently skips any delegate without an `ELICITATION` constant —
same derivation pattern as `delegate_descriptions`. `Prompt.build` gains a
`## Worked examples` section positioned after `#{delegate_descriptions}` and
before `## Code identification`:

```
## Worked examples

Delegates take a single free-text "query" — never structured arguments like a tool.

#{delegate_elicitations}

<the 5 generic exemplars, §4 below, as plain prose>
```

### 4. The 5 generic exemplars (final text)

Same `Request:` / JSON-step / `Observation:` shape `StepSchema` already
produces (`thought`, `action`, `action_input`, `answer` fields, verbatim).

**Write-confirmation cadence:**
```
Example — a write completing vs. being cancelled:
Request: update Bob's phone to +639171234567
{"thought": "Need Bob's code before writing.", "action": "find_customer", "action_input": {"query": "Bob"}, "answer": ""}
Observation: {"matches": [{"code": "CQ3X1", "full_name": "Bob Reyes"}]}
{"thought": "One match. Propose the write.", "action": "update_customer", "action_input": {"customer_code": "CQ3X1", "phone": "+639171234567"}, "answer": ""}
Observation: {"status": "done", "message": "Updated."}
{"thought": "Observation confirms it ran.", "action": "final_answer", "action_input": "", "answer": "Updated Bob's (CQ3X1) phone number."}
If instead the next message is a new "Request: ..." with no Observation in between, the write was cancelled — do not say it succeeded or retry it silently.
```

**Code-prefix disambiguation (O vs C):**
```
Example — an O-code is always an order, never a customer, even with a name beside it:
Request: add product Hair Gel #SKU-00001 x 1 to Qen Empaces #ON9G4
{"thought": "ON9G4 starts with O -> order code, use directly. SKU-00001 is a SKU, use verbatim. No customer lookup needed.", "action": "add_item_to_order", "action_input": {"order_code": "ON9G4", "product_codes": ["SKU-00001"], "unit_qty": 1}, "answer": ""}
Observation: {"status": "done", "message": "Added."}
{"thought": "Done.", "action": "final_answer", "action_input": "", "answer": "Added Hair Gel x1 to order ON9G4."}
```

**Stop-and-ask on multiple matches:**
```
Example — ambiguous match, stop and ask instead of guessing:
Request: queue John
{"thought": "Look up John.", "action": "find_customer", "action_input": {"query": "John"}, "answer": ""}
Observation: {"matches": [{"code": "CAAA1", "full_name": "John Smith"}, {"code": "CBBB2", "full_name": "John Doe"}]}
{"thought": "Two matches — do not guess. Ask.", "action": "final_answer", "action_input": "", "answer": "I found multiple matches for John. Which one?\n1. John Smith — CAAA1\n2. John Doe — CBBB2\n3. Add as new walk-in"}
```

**Don't retry on error:**
```
Example — an error observation is not a signal to retry the same input:
Request: find provider Alise
{"thought": "Look up the provider.", "action": "find_provider", "action_input": {"query": "Alise"}, "answer": ""}
Observation: {"error": "not_found", "message": "No provider matched 'Alise'."}
{"thought": "No match. Widen the search once rather than repeating the same query.", "action": "find_provider", "action_input": {"query": "Al"}, "answer": ""}
Observation: {"matches": [{"code": "P9N1Q", "full_name": "Alice Cruz"}]}
{"thought": "Found a plausible match after widening once.", "action": "final_answer", "action_input": "", "answer": "Did you mean Alice Cruz (P9N1Q)? No exact match for 'Alise'."}
```

**Multi-step chain continuation:**
```
Example — an Observation is just your next prompt; keep going without re-asking the staff:
Request: queue Carl for Alice
{"thought": "Resolve both codes first.", "action": "find_customer", "action_input": {"query": "Carl"}, "answer": ""}
Observation: {"matches": [{"code": "CAAA1", "full_name": "Carl Reyes"}]}
{"thought": "One match. Resolve the provider next.", "action": "find_provider", "action_input": {"query": "Alice"}, "answer": ""}
Observation: {"matches": [{"code": "P9N1Q", "full_name": "Alice Cruz", "currently_busy": false}]}
{"thought": "Both resolved, provider free. Queue.", "action": "queue_customer", "action_input": {"customer_code": "CAAA1", "provider_code": "P9N1Q"}, "answer": ""}
Observation: {"status": "done", "session_code": "Qabc1"}
{"thought": "Queued.", "action": "final_answer", "action_input": "", "answer": "Queued Carl (CAAA1) for Alice (P9N1Q)."}
```

### 5. Prose trims (offset the addition, not purely additive)

All in `react_agent/prompt.rb`'s `Prompt.build` heredoc:

- **Confirmation cadence** — collapse the current two bullets:
  > "Do NOT ask the staff for confirmation yourself — the system pauses and
  > confirms risky writes deterministically before they run. If an
  > Observation for a write appears in the trail, it already happened."
  > "If a new "Request: …" arrives right after you proposed an action but no
  > Observation followed, that action was cancelled by staff — do not
  > assume it ran."

  into one line:
  > "Confirmation is handled deterministically outside your reasoning —
  > never ask for it yourself (see worked example)."

- **Code identification** — delete the standalone `CRITICAL — O codes vs C
  codes` paragraph (the 4-line block starting "a code starting with O is
  ALWAYS an order code..."). The worked example now carries this lesson.
  **Do not touch** the prefix table (C/P/O/I/Q/SVC-/PRD-/SKU-) or the
  receipt-number note — those are domain facts, not elicitation-redundant.

- **Error-retry** — shorten:
  > "If an observation contains an `error` key, do not blindly retry the
  > same input. Either adjust once (e.g. widen a search) or finish with a
  > clear explanation of the problem."

  to:
  > "If an observation contains an `error` key, do not blindly retry the
  > same input (see worked example)."

- **`ask_desk` boundary** — shorten:
  > "Reports and stats are read-only. For a platform-FAQ question or an
  > open-ended/multi-metric analytics request, use ask_desk instead of
  > composing tools yourself. Never invent numbers."

  to:
  > "Reports and stats are read-only. Never invent numbers — for
  > open-ended analytics or platform-FAQ questions, delegate instead (see
  > worked example)."

- **Not touched:** the `## Session start rules` numbered list (rules 1-7) —
  real business logic, not elicitation-technique content; an exemplar can't
  safely replace it.

## Validation

Two distinct kinds of claim, validated differently:

**Wiring correctness (deterministic, permanent specs):**
- `Prompt.build` output contains `Delegates::Desk::ELICITATION`'s text.
- `Delegates::Base.elicitation` returns `nil` for a delegate class with no
  `ELICITATION` constant (no `NameError`).
- `Prompt.delegate_elicitations` skips delegates without one and joins
  correctly when more than one delegate defines it (`stub_const` a second
  fake delegate with and without the constant).
- The trimmed prose lines are actually gone / the new section is present —
  a substring assertion against `Prompt.build`'s output.

**Model-quality claim (one-time, manual, not a CI gate):** re-record the
existing live-VCR cassettes in `react_agent_flows_spec.rb` twice — once
against the current prompt, once against the new one — and diff pass rates,
particularly on cases §7.2-§7.4 already flag as weak for `mistral-small`
(confirmation self-approval, disambiguation reuse). Document the before/after
result as a finding in the implementation plan's final verification step.
This is explicitly not repeated on every future change — it's a one-time
check that this specific addition earned its recurring token cost.

## Files

- Modify: `app/domains/assistant/services/react_agent/delegates/base.rb`
  (`self.elicitation`)
- Modify: `app/domains/assistant/services/react_agent/delegates/desk.rb`
  (`ELICITATION` constant)
- Modify: `app/domains/assistant/services/react_agent/prompt.rb`
  (`delegate_elicitations`, `## Worked examples` section, the 4 prose trims)
- Modify: `docs/assistant/react-agent-feature.md` — document the new
  section (§6 Prompt design is the natural home)
- Test: `spec/domains/assistant/react_agent/delegates_spec.rb` — it already
  has a "Prompt.delegate_descriptions" describe block (line 76) testing the
  same kind of derivation; the elicitation wiring assertions belong
  alongside it, no new spec file needed.
