# ReactAgent Delegate Plugin System — Design

Date: 2026-07-03
Status: draft — pending user review
Scope: the plugin system only. The first two real consumers — an
inventory/product specialist and a booking/calendar specialist — are
follow-up specs of their own (see Out of scope).

## Context

`Assistant::ReactAgent` can hand a step to a sub-agent instead of a tool,
but exactly one such delegation exists — `ask_desk` — and it is hard-wired
in four places:

1. the `ASK_DESK` constant, its `ACTIONS` entry, and the special-case
   branch at the top of `act`;
2. the `DeskDelegation` concern (resolve → ask → post-process, plus the
   `@desk_options`/`@desk_charts` ivars `finalize` reads);
3. a hand-written `### ask_desk` section in `Prompt.build`, while tools get
   auto-generated descriptions from `TOOLBOX`;
4. `finalize` reading the desk-specific ivars by name.

Goal: **adding an agent = one delegate file + one registry entry.**

Decisions made during brainstorming (all user-confirmed):

- Support **both** read-only (Desk-like) and **write-capable** delegates.
- Write gating is **fine-grained**: the sub-agent suspends mid-loop at each
  untrusted write, staff confirms through the parent, the sub-agent
  resumes.
- Architecture: **Pure A** — a delegate registry plus a purpose-built mini
  loop for steppable delegates; the live `ReactAgent` loop is left
  untouched. The trade-off vs. sharing one loop (approach C / hybrid
  extraction) was presented and knowingly accepted: lowest risk to the
  live agent, at the cost of loop guardrails existing in two places.

---

## Slice 1: plugin surface — registry + `Delegates::Base` + Desk migration

### Registry

On `ReactAgent`, next to `TOOLBOX` (delegates are ReactAgent-only, unlike
`ToolRegistry`, which Orchestrator shares — so no separate registry file):

```ruby
# Delegation registry — sub-agents the loop can hand a step to.
# Adding an agent = one Delegates:: subclass + one entry here.
DELEGATES = {ask_desk: Delegates::Desk}.freeze
ACTIONS   = (TOOLBOX.keys.map(&:to_s) + DELEGATES.keys.map(&:to_s) + [FINAL_ANSWER]).freeze
```

The `ASK_DESK` constant is deleted.

### `Delegates::Base` (`react_agent/delegates/base.rb`, new)

The whole plugin contract:

- `DESCRIPTION` — frozen heredoc per subclass; becomes the `### <name>`
  prompt section (must include an `Arguments:` line).
  `def self.description = self::DESCRIPTION`.
- `initialize(chat:)` — receives the ROOT chat.
- `#call(action_input)` → Hash with `:message` and `:status` (+ optional
  `:options`/`:charts`, which ride the turn's final envelope, and `:error`,
  which feeds the FailureBreaker). `NotImplementedError` in Base.
- Private `query_from(action_input)` (Hash `"query"` key or `to_s`).

### `Delegation` concern (`concerns/react_agent/delegation.rb`, new)

Generic replacement for `DeskDelegation` (deleted):

```ruby
def delegate?(step) = DELEGATES.key?(step.action.to_sym)

# Returns an Observation hash — or the Suspension untouched, which the
# drive loop turns into the confirmation envelope (see below).
def delegate(step)
  result = DELEGATES.fetch(step.action.to_sym).new(chat: chat).call(step.action_input)
  return result if result.is_a?(Delegates::Suspension)

  @delegate_options = result[:options] if result[:options].present?
  @delegate_charts  = result[:charts] if result[:charts].present?
  result.slice(:message, :status, :error).compact # options/charts are noise in the reasoning trail
end
```

### `ReactAgent` changes (minimal, surgical)

- `include Delegation` replaces `include DeskDelegation`.
- `act`'s head routes delegates exactly where `ask_desk` sits today —
  `return delegate(step) if delegate?(step)`, **before** the transaction
  block (delegates run their own LLM calls and must never hold a DB
  savepoint). So `act` now returns either an Observation hash or a
  `Suspension`.
- `drive` distinguishes the two right after `observation = act(step)`:

  ```ruby
  return request_delegate_confirmation(observation) if observation.is_a?(Delegates::Suspension)
  ```

  A `Suspension` ENDS the parent turn with the confirmation envelope
  (like `gated?` returns out of the loop today); everything else feeds
  back as the Observation as usual. The Suspension carries the pending
  step and delegate name, so `request_delegate_confirmation(suspension)`
  needs no other arguments.
- `finalize` reads `@delegate_options`/`@delegate_charts` (renamed from
  `@desk_options`/`@desk_charts`).

### Prompt generation (`react_agent/prompt.rb`)

The hand-written `### ask_desk` block becomes `#{delegate_descriptions}`:

```ruby
def delegate_descriptions
  DELEGATES.map { |name, klass| "### #{name}\n#{klass.description}" }.join("\n\n")
end
```

**Hard constraint:** `Prompt.build` output is byte-identical before/after
(console diff during implementation) so existing VCR-recorded model
behavior stays valid. `Delegates::Desk::DESCRIPTION` is therefore the
current prompt text verbatim.

### Desk migration (`react_agent/delegates/desk.rb`, new)

`DeskDelegation#ask_desk`'s body moves verbatim — `DeskAgent.resolve_for`,
baseline message id, `desk.ask(query).content`, `DeskAgent.attach_charts!`
— returning `{message:, status:, options:, charts:}.compact`.

---

## Slice 2: write-capable delegates — `Delegates::Steppable` + suspend/resume

### `Delegates::Steppable` (`react_agent/delegates/steppable.rb`, new)

A purpose-built mini ReAct loop, `< Delegates::Base`:

- Subclass declarations: `toolbox` (scoped `{name: ToolClass}` hash),
  `instructions` (its prompt text), `model` (default
  `"mistral-small-latest"`). Frozen values.
- **Own persisted child chat**, keyed per delegate name (same pattern as
  `StepChat`, distinct label from the parent's step chat). The chat IS the
  suspend/resume state — nothing else is persisted.
- Steps reuse `StepTurn` + `StepSchema` unchanged; think = one
  structured-output ask on the delegate chat.
- **Reused concerns, not reimplemented:** `FailureBreaker` and `Interrupt`
  are included — Steppable provides the method surface they depend on
  (`think`, result building, a `close_step_chat!` analogue, `chat` for the
  abort cache key, `REPEAT_FAILURE_LIMIT`). The genuinely new code is the
  drive-loop body and the gating behavior.
- **Gating:** a step whose tool is `write? && !trusted?` is NOT executed —
  `#call` returns a `Delegates::Suspension` (small value object: pending
  step + delegate name + human confirm message).
- Executed writes (trusted, or resumed-approved) use the same
  `transaction(requires_new: true)` + `raise_abort! if force_abort?`
  pattern as `ReactAgent#act`.
- `#resume(pending_step)` — executes the approved step, feeds the
  observation into its chat, continues its loop; returns a final result
  hash or another `Suspension`.

### Parent routing (in `Delegation` + a small `Confirmation` extension)

- On `Suspension`: persist
  `chat.ai_session = {"awaiting" => "react_confirm", "react" => {"delegate" => name, "step" => step.to_h}}`
  — the same one-turn-sticky slot the parent's own gate uses — return the
  yes/no confirmation envelope; the parent turn ends.
- Next staff message, `resolve_pending` sees the `"delegate"` key and
  routes, matching the parent gate's existing semantics:
  - **negative** → close the delegate's chat, `envelope(:abort, NEGATIVE_REPLY)`.
  - **affirmative** → re-instantiate the delegate, `#resume`; a final
    result feeds back into the parent loop as an Observation
    (`drive(observation_prompt(...))`); another `Suspension` persists again
    and re-asks.
  - **neither** → drop pending, close delegate chat, treat as a fresh
    request.

---

## Cross-cutting

- **No new LLM providers/models.** Steppable delegates default to the same
  Mistral Small the parent loop uses.
- **No `ai_session` schema changes** — the delegate pending state reuses
  the existing `react_confirm` slot with one extra `"delegate"` key.
- **Testing:** deterministic-first. Existing
  `react_agent_flows_spec.rb` desk flows must stay green on unchanged
  cassettes. New `spec/domains/assistant/react_agent/delegates_spec.rb`
  proves the plugin point with fake delegates via
  `stub_const("Assistant::ReactAgent::DELEGATES", ...)`: registry routing,
  prompt auto-generation, options/charts on the final envelope, `:error`
  observations feeding the FailureBreaker, and the full steppable arc
  (suspend → confirm envelope; yes → resume → completed write; no →
  cancel; neither → fresh request; abort rollback; breaker tripping inside
  a delegate).
- **Docs:** `docs/assistant/react-agent-feature.md` §11 rewrite (ask_desk →
  delegate registry) + a new steppable section; `ARCHITECTURE.md` code-map
  update.
- **Rubocop** on every changed file.

## Out of scope (deferred)

- **Inventory/product specialist** and **booking/calendar specialist** —
  each its own spec → plan → implementation cycle; booking additionally
  needs new calendar write tools. This spec's delegate interface was
  designed against them as the known consumers.
- Per-delegate structured action-input schemas — the free-form `query`
  convention stays; a delegate needing richer input parses its own.
- Nested delegation (a delegate calling another delegate).
- Any change to Orchestrator.
