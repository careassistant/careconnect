# Generic delegate → envelope passback

**Date:** 2026-07-04
**Status:** Approved, pending implementation plan

## Problem

`ReactAgent#envelope(status, message, options: nil, charts: nil)` hardcodes
two named optional fields. The mechanism that lets a delegate (`Delegates::Base`
subclass or a recursive `ReactAgent` delegate) attach extra data to the turn's
final envelope is threaded through three layers, each of which names
`options`/`charts` explicitly:

1. `Delegates::Base` contract docs — `#call` returns a Hash with optional
   `:options`/`:charts`.
2. `Delegation#remember_delegate_extras`/`#remember_agent_extras` — pull
   `result[:options]`/`result[:charts]` (or their string-keyed equivalents)
   into two separate ivars, `@delegate_options`/`@delegate_charts`.
3. `ReactAgent#envelope`/`#finalize` — named kwargs `options:`/`charts:`.

`Delegates::Desk#call` also hand-picks `options:`/`charts:` out of
`DeskAgent`'s reply hash rather than forwarding it.

Any future delegate capability that wants to surface something else on the
final envelope (a table, an attachment link, a suggested next action) would
require touching all three layers and inventing a new ivar. That's the
coupling this change removes.

Note: `options`/`charts` as *envelope fields* are not going away — they
mirror `Orchestrator`'s own envelope contract, and the frontend
(`AIMessage.jsx`) reads `message.content.charts`/`.options` directly. This
change is about the *plumbing* that gets a delegate's data onto the envelope,
not the envelope's existing field names.

## Design

### Reserved control keys

`:message`, `:status`, `:error` (string-keyed equivalents for recursive agent
delegate replies) are the only keys the ReAct loop itself inspects —
`message`/`status` feed the Observation given back to the LLM, `error` feeds
`FailureBreaker#record_step_failure`.

**Everything else in a delegate's returned Hash is opaque passback data** —
no name allowlist. A `Delegates::Base` subclass, or a recursive `ReactAgent`
delegate's finished reply, can include any additional key and it rides
untouched onto the turn's final envelope. Adding a new passback field to an
existing delegate requires zero changes to `Delegation` or `ReactAgent`.

### Data flow

`Delegation` holds one `@delegate_extras` Hash (default `{}`), accumulated
across a turn's delegate calls, replacing the two named ivars
(`@delegate_options`, `@delegate_charts`).

On each delegate reply:
- `control = reply.slice(*RESERVED_KEYS)` → the Observation fed back into the
  reasoning trail (unchanged shape/behavior).
- `extras = reply.except(*RESERVED_KEYS)` → merged into `@delegate_extras`,
  skipping blank values so a later delegate call with no extras doesn't
  clobber an earlier one's (same last-write-wins-if-present semantics the two
  ivars had).

`ReactAgent#envelope(status, message, **fields)` takes a generic keyword
splat instead of named `options:`/`charts:` params. Existing call sites that
pass `options:` explicitly (confirm gate, disambiguation guard, bubbled
confirmation) are unaffected — `options:` just becomes one of many possible
`**fields`.

`finalize(text)` becomes `envelope(:done, text, **(@delegate_extras || {}))`.

### Per-file changes

**`react_agent/delegates/base.rb`** — contract doc comment updated:
> `#call(action_input)` — returns a Hash with `:message` and `:status` (+
> optional `:error`, read by `FailureBreaker`). Any other key is opaque
> passback data, merged onto the turn's final envelope untouched — see
> `Delegation`.

**`concerns/react_agent/delegation.rb`**:
```ruby
RESERVED_KEYS = %i[message status error].freeze

def remember_delegate_extras(result)
  merge_delegate_extras!(result.except(*RESERVED_KEYS))
  result.slice(*RESERVED_KEYS).compact
end

def remember_agent_extras(reply)
  extras = reply.except(*RESERVED_KEYS.map(&:to_s)).symbolize_keys
  merge_delegate_extras!(extras)
  {message: reply["message"], status: reply["status"], error: reply["error"]}.compact
end

def merge_delegate_extras!(extras)
  @delegate_extras = (@delegate_extras || {}).merge(extras.compact)
end
```

**`react_agent.rb`**:
```ruby
def envelope(status, message, **fields)
  {status: status, message: message, **fields}.compact.to_json
end

def finalize(text)
  envelope(:done, text, **(@delegate_extras || {}))
end
```
The preceding comment block, which currently narrates "options/charts"
specifically, is reworded to describe the generic mechanism.

**`react_agent/delegates/desk.rb`** — blanket-forward instead of naming
`options:`/`charts:`:
```ruby
def call(action_input)
  query    = query_from(action_input)
  desk     = DeskAgent.resolve_for(chat)
  baseline = desk.messages.maximum(:id).to_i
  reply    = desk.ask(query).content
  DeskAgent.attach_charts!(reply, desk: desk, since_id: baseline)

  reply.is_a?(Hash) ? reply.symbolize_keys.compact : {message: reply.to_s, status: "done"}
end
```
Whatever keys `DeskAgent`'s reply happens to carry (today: `message`,
`status`, `options?`, `charts?`) ride straight through — Desk no longer needs
to know their names.

## Alternative considered

**Nest passback under an explicit `extras:` key** — delegates return
`{message:, status:, error:, extras: {...}}` instead of flattening. More
self-documenting (no risk of a typo'd key silently being treated as
"extra"), but it fights the blanket-forward decision below: Desk would have
to explicitly carve `DeskAgent`'s reply into
`{message:, status:, extras: reply.except(...)}` rather than returning the
hash as-is. Rejected in favor of the flattened approach.

## Testing

1. TDD: write a failing test first — a `Delegates::Base` subclass (or a
   `fake_agent_class` recursive delegate, mirroring the existing "carries
   options/charts through" example in `delegates_spec.rb`) that returns a
   brand-new arbitrary key (e.g. `foo: "bar"`) never mentioned in
   `Delegation`/`envelope`, and assert it surfaces on the final envelope.
   This is the test that proves the generalization — it fails against
   today's hardcoded `options`/`charts`-only plumbing.
2. Existing specs (`delegates_spec.rb`'s "carries options/charts through...",
   `react_agent_flows_spec.rb`'s Desk options/charts examples) must keep
   passing unchanged — they assert on the final JSON shape, not on internal
   ivar names.
3. Run the full `react_agent_flows_spec.rb` + `delegates_spec.rb` suites
   after implementation.

## Docs to update

- `docs/assistant/react-agent-feature.md` §11.1 (`Delegates::Base` contract)
  — replace the "optional `:options`/`:charts`" language with the
  reserved-keys/opaque-extras description.
- Same doc, §12 (envelope table) — reword the `finalize` row's "(+
  `options`/`charts` if `ask_desk` returned some)" note to describe the
  generic passthrough instead of naming the two fields specifically.

## Out of scope

No frontend changes. `AIMessage.jsx` already reads
`message.content.charts`/`.options` opportunistically and ignores unknown
keys, so a delegate introducing a new passback key won't render anything
until the frontend is taught to look for it — expected, and a separate
concern from this plumbing change.
