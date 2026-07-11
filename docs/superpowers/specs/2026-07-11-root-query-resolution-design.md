# Root query resolution — design

Date: 2026-07-11
Status: approved
Depends on: `2026-07-11-query-model-classes-design.md` (the `columns:` API)
Context: root runs `deepseek-v4-pro` (adopted 2026-07-11 after a four-way
live comparison; see the comment above `AssistantAgent`'s `model`
declaration and the `mistral-small-prompt-sensitivity` project memory).

## Problem

Every ACTION request naming a person costs a full clerk delegation (child
chat spawn, 2–3 LLM calls) purely to map names to codes, and a multi-match
costs three (clerk finishes with the question → root relays via ask_user →
re-delegate to clerk). The root's resolution rule is also the most
conditional text in the tree — customers via clerk always; provider names
via clerk for session but passed through for booking; never swap a given
code back to a name — and conditional routing rules are where this week's
prompt regressions came from.

## Decision

The root resolves names itself with a **column-scoped** query tool;
delegation remains the only way anything is booked, queued, written, or
answered.

### Toolset

```ruby
# AssistantAgent
tool Tools::Query.new(models: [
  Tools::Query::Models::Customers.new(columns: %i[code full_name]),
  Tools::Query::Models::Providers.new(columns: %i[code full_name availability next_free_at])
])
```

The customers view is the capability boundary: no `phone`/`email`/
`patronage` — a staff lookup question is structurally unanswerable at the
root and must route. The providers view keeps `availability`/`next_free_at`
because the busy-provider conflict trigger reads them from the root's own
lookup.

`BookingAgent` drops back to `Tools::Query.new(models: %w[sessions])`; its
role loses the provider-name-resolution guidance (the calling agent gives
it codes again). It keeps `list_available_providers`/`list_available_slots`
for conflict handling and no-provider-named requests.

### Root prompt rework

One uniform resolution rule replaces the conditional split:

> Before delegating an ACTION request, resolve every customer and provider
> name to a code with your query tool (`op:"in"` for several people). Codes
> the staff member gave pass through untouched.

Sub-rules:

- **Multi-match** → call `ask_user` directly, listing every row's full name
  and code verbatim. (The relay-through-clerk protocol for resolution
  retires; relaying stays for questions specialists raise from their own
  domains.)
- **Customer no-match on an action** → delegate to clerk to CREATE the
  customer, then proceed with the returned code. Never create for a
  read-only question. (Clerk's create-if-missing framing in its sub_agent
  description narrows to creation.)
- **Restraint (absolute)** — the query tool exists only to resolve names
  and to see whether a provider is busy. Every staff QUESTION about a
  person — contact details, availability, history — routes to its
  specialist, even when the root's own rows could answer it.

The conflict trigger becomes "if YOUR provider lookup shows the named
provider is busy or off_today" (clerk's report drops out of the trigger);
step 3's "codes you already resolved" refers to the root's own query
results. The identity axiom softens by one clause: resolution is the one
thing the root does itself.

**Unchanged:** ask budget 2, `max_steps 8` (worst-case conflict path drops
6 → 5 actions — resolution is a tool call, not a delegation), elicitation
prompt, all gates, session/clerk/analytics toolsets and roles (clerk's
sub_agent description reframes; its own role keeps lookup duties for staff
questions).

### Flow deltas

| Flow | Today | After |
| --- | --- | --- |
| Action, existing person | clerk delegation → action delegation | query call → action delegation |
| Multi-match | clerk → relay ask → clerk again → action | query → ask_user → action |
| Action, new customer | clerk (resolve+create) → action | query (no match) → clerk create → action (neutral) |
| Staff lookup question | clerk | clerk (unchanged, structurally forced) |
| Conflict trigger | clerk's busy report | root's own query rows |

## Testing

### Unit

- `assistant_agent_spec`: tools = `ask_user`, `query`, 4 delegations; a
  capability-boundary guard asserting the root query instance exposes
  exactly `customers(code, full_name)` and
  `providers(code, full_name, availability, next_free_at)`.
- `booking_agent_spec`: query scope back to sessions-only.

### Smoke reshaping

Root smokes asserting a clerk-resolution child change shape: walk-in/
conflict/elicitation trees lose the `ClerkAgent` entry (`[Clerk, Session]`
→ `[Session]`); the Jamie disambiguation asserts `sub_chats` empty before
the ask; the booking-name smoke asserts `[BookingAgent]` with the root's
own query resolving. The outcome-based no-alternative conflict example
carries over as-is.

Two new smokes:

1. **Create path** — an action naming a brand-new customer produces exactly
   one clerk delegation (the create), then the action delegation.
2. **Restraint** — a direct lookup question ("what's Jamie's phone
   number?") routes to clerk, and the answer contains data the root's own
   view does not hold.

### Live measurement gate (before pinning any cassette)

Same discipline as the deepseek adoption: 3× ambiguous ask_user (query +
ask_user is the one new toolset interaction), 3× existing-customer action
(no clerk child), 3× new-customer create path, 1–2× full conflict flow,
1× restraint smoke. Any <3/3 on the first three stops the adoption for
prompt iteration before recordings are pinned.

## Re-record scope

All ~26 root-driving integration examples (root request bodies change; the
root's query CSV observations embed ticking-clock timestamps, so the
family's prevailing method+uri matching is required, not merely tolerated).
Booking's leaf smokes re-record too (description pinning changes with the
scope drop). Session/clerk/analytics leaf smokes stay untouched.

## Docs & memory

ARCHITECTURE.md: agent tree annotation and the resolution-split paragraph
rewritten to the uniform rule; query-section consumer list updated
(root scoped views, booking sessions-only). Project memory records the
measurement outcome.

## Out of scope

- `create_customer` (or any write) at the root.
- Making the availability virtual filter working-schedule-aware so the root
  could skip the list-available-providers delegation in conflicts —
  possible follow-up, deliberately not bundled.
- Mechanical (non-LLM) pre-resolution of names.
