# ReactAgent Delegate Plugin System — Design (Recursive)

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

Goal: **adding an agent = one file + one registry entry.**

Decisions made during brainstorming (all user-confirmed):

- Support **both** read-only (Desk-like) and **write-capable** delegates.
- Write gating is **fine-grained**: a delegate suspends at each untrusted
  write, staff confirms through the root agent, the delegate resumes.
- Architecture: **recursive ReactAgents (option C)** — a delegate IS a
  `ReactAgent` subclass with a scoped toolbox and its own prompt, running
  on its own child chat. One loop maintained once: the confirm gate,
  FailureBreaker, Interrupt, disambiguation, and every future loop fix
  apply at every depth automatically.
- **Hard recursion depth limit: `MAX_DEPTH = 2`** (root is depth 0, its
  delegates depth 1; specialists may delegate one level further). Also
  bounds accidental delegation cycles.

The key enabler: `Confirmation` already persists its pending state
per-chat (`chat.ai_session`). A nested agent on its own chat therefore
already has a working "suspend" primitive — this design adds only the
routing between levels, not new gate machinery.

---

## Slice 1: plugin surface — registry + `Delegates::Base` + Desk migration

### Registry

On `ReactAgent`, next to `TOOLBOX`:

```ruby
# Delegation registry — sub-agents the loop can hand a step to.
# Two kinds of entry: Delegates::Base subclasses (self-contained, e.g.
# Desk) and ReactAgent subclasses (recursive agent delegates).
# Adding an agent = one class + one entry here.
DELEGATES = {ask_desk: Delegates::Desk}.freeze
ACTIONS   = (TOOLBOX.keys.map(&:to_s) + DELEGATES.keys.map(&:to_s) + [FINAL_ANSWER]).freeze
```

The `ASK_DESK` constant is deleted.

### `Delegates::Base` (`react_agent/delegates/base.rb`, new)

Contract for self-contained delegates:

- `DESCRIPTION` — frozen heredoc per subclass; becomes the `### <name>`
  prompt section (must include an `Arguments:` line).
  `def self.description = self::DESCRIPTION`. (ReactAgent-subclass
  delegates carry the same `DESCRIPTION` convention.)
- `initialize(chat:)` — receives the calling agent's chat.
- `#call(action_input)` → Hash with `:message` and `:status` (+ optional
  `:options`/`:charts`, which ride the turn's final envelope, and `:error`,
  which feeds the FailureBreaker). `NotImplementedError` in Base.
- Private `query_from(action_input)` (Hash `"query"` key or `to_s`).

### Prompt generation (`react_agent/prompt.rb`)

The hand-written `### ask_desk` block becomes `#{delegate_descriptions}`,
generated from the registry the same way `tool_descriptions` derives from
the toolbox:

```ruby
def delegate_descriptions
  DELEGATES.map { |name, klass| "### #{name}\n#{klass.description}" }.join("\n\n")
end
```

**Hard constraint:** root `Prompt.build` output is byte-identical
before/after (console diff during implementation) so existing VCR-recorded
model behavior stays valid. `Delegates::Desk::DESCRIPTION` is therefore the
current prompt text verbatim.

### Desk migration (`react_agent/delegates/desk.rb`, new)

`DeskDelegation#ask_desk`'s body moves verbatim — `DeskAgent.resolve_for`,
baseline message id, `desk.ask(query).content`, `DeskAgent.attach_charts!`
— returning `{message:, status:, options:, charts:}.compact`.
`concerns/react_agent/desk_delegation.rb` is deleted; `finalize` reads
`@delegate_options`/`@delegate_charts` (renamed from `@desk_*`), which the
new `Delegation` concern populates generically.

---

## Slice 2: recursive agent delegates

### ReactAgent becomes subclass-configurable

Constant references move behind overridable class methods whose root
defaults return exactly today's values (byte-identical prompt, zero
behavior change for the live agent):

```ruby
class << self
  def toolbox      = TOOLBOX
  def instructions = Prompt.build
  def model        = MODEL
  def delegates    = DELEGATES
  # Derived, so subclasses never restate it; for the root this returns
  # exactly the current ACTIONS value.
  def actions      = (toolbox.keys.map(&:to_s) + delegates.keys.map(&:to_s) + [FINAL_ANSWER]).freeze
end
```

(The root's `ACTIONS` constant is replaced by `self.actions`; the slice-1
registry snippet's `ACTIONS` line is superseded by this derivation.)

Instance code (`act`, `gated?`, step-chat creation, prompt/action wiring)
reads these instead of the constants. A future specialist is one file:

```ruby
class BookingAgent < ReactAgent
  DESCRIPTION = <<~DESC.freeze
    Delegate booking/calendar requests… Arguments: query: string.
  DESC

  def self.toolbox      = BOOKING_TOOLS   # scoped {name: ToolClass}, frozen
  def self.instructions = BookingPrompt.build
end
```

plus a `DELEGATES` entry. (`Prompt` gains parameterized helpers so
specialist prompts can reuse `tool_descriptions` for their own toolbox.)

### Nesting is symmetric

- A delegate runs on a **persisted child chat of the parent's chat**,
  keyed per delegate name (same resolve-or-create pattern as `step_chat`,
  distinct label). Its own step chat nests under that chat. Chats
  therefore nest root chat → delegate chat → delegate step chat
  (implementation-time check: confirm `Assistant::Chat` parent/child
  supports grandchildren).
- `option :depth, default: 0`; `option :root_chat, default: -> { chat }`.
  Delegates instantiate with `depth: depth + 1, root_chat: root_chat`.
- New public entry `#delegate_call(message)` — `#call` minus the
  root-only turn concerns (`ConfirmGate.reset?` handling, discourse
  continuity / `maybe_reset_step_chat!`, `session_start?`), still
  persisting the dialogue on the delegate's own chat, and returning the
  envelope **Hash** to the caller instead of only persisting JSON.
  `#call(message:)` remains the root/staff entry. Two entry points — no
  `nested?` conditionals inside the loop.
- Every level gets the same loop verbatim: confirm gate, FailureBreaker,
  DisambiguationGuard, parse-failure handling, iteration cap.

### `Delegation` concern (`concerns/react_agent/delegation.rb`, new)

Replaces `DeskDelegation`. Routed at the head of `act`, before the
transaction block (delegates run their own LLM calls; never hold a DB
savepoint across one):

- `delegate?(step)` — action is a `delegates` key.
- Depth guard first: if `depth + 1 > MAX_DEPTH`, return
  `{error: :max_depth_reached, message: "Delegation limit reached — answer with your own tools."}`
  as the Observation (no delegation attempted).
- `Delegates::Base` entry → `klass.new(chat: chat).call(action_input)`;
  result handled as today (options/charts remembered for `finalize`,
  `message/status/error` returned as the Observation).
- `ReactAgent` entry → resolve the delegate's child chat,
  `klass.new(chat: delegate_chat, depth: depth + 1, root_chat: root_chat)
  .delegate_call(message)` where message is the `query` text. The returned
  envelope is inspected by status:
  - `:confirmation` → **bubble up**: persist
    `{"awaiting" => "react_confirm", "react" => {"delegate" => name}}` on
    THIS agent's chat and return the confirmation envelope out of the
    loop (same exit shape as `gated?` today). At the root this reaches
    staff as the yes/no prompt.
  - anything else (`:done`, `:failure`, `:abort`) → feed
    `{message:, status:, error:}` back as the Observation; remember
    options/charts.

### Confirmation routing down the chain

`resolve_pending` gains one branch: when the pending state carries a
`"delegate"` key —

- `ConfirmGate.negative?` / `ConfirmGate.affirmative?` → forward the
  message into the delegate (`delegate_call`-side resume: the delegate's
  own `pending_confirmation?` is true on its chat, so its existing
  `resolve_pending` executes-or-cancels and continues its own loop). The
  envelope that comes back is handled exactly as above (another
  `:confirmation` re-persists and re-asks; a finished envelope feeds the
  parent loop as an Observation via `drive(observation_prompt(...))`;
  the delegate's own `:abort` "Okay, cancelled." feeds back as an
  Observation so the parent LLM narrates or continues).
- **neither yes nor no** → the staff moved on: clear pending on this chat
  AND on the delegate chain (each level's `SessionStore.clear` + child
  chat close), then treat the message as a fresh request — matching
  today's semantics.

This branch works identically at every depth because each level runs the
same code.

### Interrupt stays root-scoped

`Interrupt#abort_cache_key` derives from `root_chat` (not `chat`), so one
staff cancel/abort kills the whole delegation tree and every level's
in-flight write rolls back through the existing
`transaction(requires_new: true)` + `raise_abort!` pattern, unchanged.

---

## Cross-cutting

- **No new LLM providers/models.** Agent delegates default to the same
  Mistral Small (`self.model` override available per subclass).
- **No `ai_session` schema changes** — the delegate pending state reuses
  the existing `react_confirm` slot with one extra `"delegate"` key, at
  each level's own chat.
- **Constants:** `MAX_DEPTH = 2`, frozen, on `ReactAgent`.
- **Testing:** deterministic-first. Existing
  `react_agent_flows_spec.rb` desk flows stay green on unchanged
  cassettes. New `spec/domains/assistant/react_agent/delegates_spec.rb`
  with a fake `ReactAgent` subclass + fake write tool, registered via
  `stub_const`: registry routing (both entry kinds), prompt
  auto-generation, options/charts on the final envelope, the full
  confirm arc (delegate gate fires → root emits yes/no; yes → delegate
  write executes and its answer feeds the root loop; no → delegate
  cancels; neither → whole chain cleared, fresh request), depth-limit
  refusal at `MAX_DEPTH`, root-scoped abort rollback from inside a
  delegate, and the FailureBreaker tripping inside a delegate.
- **Docs:** `docs/assistant/react-agent-feature.md` §11 rewrite (ask_desk →
  delegate registry) + a new recursion section (depth, confirmation
  bubbling, abort scope); `ARCHITECTURE.md` code-map update.
- **Rubocop** on every changed file.

## Out of scope (deferred)

- **Inventory/product specialist** and **booking/calendar specialist** —
  each its own spec → plan → implementation cycle; booking additionally
  needs new calendar write tools. This spec's interface was designed
  against them as the known consumers.
- Per-delegate structured action-input schemas — the free-form `query`
  convention stays; a delegate needing richer input parses its own.
- Rewriting Desk as a ReactAgent — it stays a self-contained
  `Delegates::Base` delegate (RubyLLM internal loop, zero behavior change).
- Any change to Orchestrator.
