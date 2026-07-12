# ReAct `ChatJob` Reset — Design

**Date:** 2026-07-12
**Status:** Approved
**Related:** `app/domains/assistant/services/orchestrator.rb` (the reference implementation this
design ports — the v3 `Orchestrator#call`'s `ConfirmGate.reset?` short-circuit),
`app/domains/assistant/services/confirm_gate.rb` (`.reset?`'s exact-match semantics),
`app/domains/re_act/jobs/chat_job.rb` (host job this design extends — already mirrors
`ConfirmGate::AFFIRMATIVE` locally rather than depending on it, see `AFFIRMATIVE`'s own
comment), `app/domains/re_act/services/infrastructure/signals/redis_fence_signal.rb` (the
halt/fence primitive this design reuses), `app/domains/re_act/models/chat.rb` (`#close!`,
already recursive over `#tree`).

## 1. Problem

The v3 `Assistant::Orchestrator` has a deterministic "reset" escape hatch: staff can type
`reset` at any point to abandon the current chat entirely — cancel whatever's pending, close
the dispatch, and start clean next turn. `ReAct::ChatJob` (the host job driving the new
ReAct-based staff chat) has no equivalent. There is currently no way for staff to bail out of
a stuck or unwanted ReAct conversation short of waiting out `IDLE_AFTER` (6 hours) or an
operator manually closing the chat in a console.

## 2. Decision summary (user-approved)

- **Host-level, not engine-level.** Lives entirely in `ReAct::ChatJob#perform`, as an early
  short-circuit — the same position the old system's reset check occupies in
  `Orchestrator#call` (right after the user's message is recorded, before the rest of the
  pipeline runs). `ReAct.run` and the engine facade (`re_act.rb`) are untouched. This matches
  ChatJob's own existing precedent: `AFFIRMATIVE` is already duplicated locally instead of
  calling into `Assistant::ConfirmGate`, specifically to keep trigger-word policy a host
  concern, not an engine one.
- **Trigger: `reset` / `restart` / `start over`, bare and anchored.** Deterministic
  regex-only, never semantic/LLM-decided — the same rule `AFFIRMATIVE`/`NEGATIVE` already
  state explicitly. Anchored so a real request like "reset Bob's appointment" never misfires.
- **No-op case is idempotent.** If there's no engaged chat to reset (first message ever, or
  already closed), reply with the exact same confirmation text rather than a different
  "nothing to do" message — the desired end state (no active chat) already holds either way.
- **Persisted, not broadcast-only.** The confirmation is a real `ReAct::Message`, so it
  survives page reload/history-scroll through the `Assistant::Message` boundary (the same
  cross-system read path the 2026-07-11 chart-persistence fix proved out).
- **Built on ReAct's own primitives, not a port of the old mechanism.** The old system's
  `force_abort!`/`interrupt_on_updated_instructions!` is a hand-rolled `Rails.cache`
  polling scheme. ReAct already has a strictly better equivalent: `RedisFenceSignal`'s
  `:halt` intent, checked at the top of every `RunAgent#advance` loop iteration as a
  first-class part of the main loop. Reset uses that plus the already-recursive
  `Chat#close!`, not a new interrupt mechanism.

## 3. File layout

```
app/domains/re_act/jobs/chat_job.rb   # MODIFIED — RESET constant, reset?/reset_chat, perform branch
spec/domains/re_act/jobs/chat_job_spec.rb   # MODIFIED — new "reset" describe block
```

No new files. No engine (`Domain`/`Application`/`Infrastructure`) changes — this is entirely
host/`ChatJob` policy, same layering as `AFFIRMATIVE`/`CONFIRM_OPTIONS`/`SUSPENSION_STATUSES`.

## 4. `ChatJob` changes

### 4.1 New constant

```ruby
# Deterministic "abandon this chat" escape hatch — mirrors
# Assistant::ConfirmGate.reset?'s exact-match check (message.strip == 'reset'), widened to
# a couple of common synonyms. Anchored so "reset Bob's appointment" (a real request) never
# matches — same anchoring rationale as AFFIRMATIVE above. ReAct keeps this regex-matched,
# never semantic/LLM-decided, same rule as every other deterministic gate in this job.
RESET = /\A\s*(reset|restart|start over)\s*[.!]?\s*\z/i
```

Placed alongside `AFFIRMATIVE` near the top of the class.

### 4.2 `perform` branch

```ruby
def perform(account_id, data)
  account              = Account.find(account_id)
  organization         = account.current_tenant
  Current.account      = account
  Current.organization = organization

  organization.switch do
    message = extract_message(data)
    broadcast_user_echo(message)

    if reset?(message)
      reset_chat(account)
    else
      chat    = resume_or_spawn(account:)
      message = normalize_decision(chat, message)

      set_sentry_context(chat, message)
      envelope = ReAct.run(chat:, run_at: Time.zone.now, message:) do |steps|
        Broadcaster.push
        broadcast_trace(steps)
      end
      broadcast_outcome(chat, envelope)
      clear_fence(chat, envelope)
    end
  end
end
```

The existing body (everything from `chat = resume_or_spawn(account:)` down) moves into the
`else` branch unchanged — no reordering of the existing turn logic, just wrapped.

### 4.3 `reset?` / `reset_chat`

```ruby
private

def reset?(message)
  RESET.match?(message.to_s)
end

# Mirrors Orchestrator#call's reset short-circuit (cancel_pending! -> add message ->
# close), rebuilt on ReAct's own primitives:
#   1. Signal any in-flight run to stop at its next loop checkpoint (RedisFenceSignal's
#      :halt intent — checked every RunAgent#advance iteration, unlike the old system's
#      Rails.cache polling this replaces).
#   2. Persist the confirmation as a real message BEFORE closing, so it's the true last
#      item in the transcript.
#   3. Close!, which is already recursive over the whole tree (spec §5.2) — no manual
#      sub-chat walk needed, unlike Orchestrator's close_dispatch!.
#   4. Clear the fence/signal keys, same cleanup #clear_fence already does on a normal
#      completion, so nothing lingers for whatever chat spawns next.
# Best-effort like the mechanism it replaces: an LLM call already in flight can't be
# cancelled mid-request either way — only the step after it notices the halt.
def reset_chat(account)
  chat = ReAct::AssistantAgent.find_chat(account:)
  message_row = nil

  if chat
    ReAct::Infrastructure::Signals::RedisFenceSignal.signal!(chat.id, :halt)
    message_row = chat.messages.create!(role: "assistant", content: RESET_REPLY)
    chat.close!
    ReAct::Infrastructure::Signals::RedisFenceSignal.clear!(chat.id)
  end

  Assistant::ChatChannel.broadcast_to(
    Organization.current,
    thinking: false,
    reply: {
      id: message_row&.id,
      role: "assistant",
      content: {},
      text: RESET_REPLY,
      time: ((message_row&.created_at || Time.zone.now).to_f * 1000).to_i
    }
  )
end
```

`RESET_REPLY = "Reset — closed."` as a class constant alongside `NEGATIVE_REPLY`-equivalent
strings elsewhere in the job (there is no direct equivalent constant today — `ChatJob` has no
fixed reply strings currently, so this introduces the first one; `IDLE_AFTER`/`AFFIRMATIVE`
are the nearest precedent for a small named constant at the top of the class).

## 5. Known trade-off: best-effort halt

Signaling `:halt` does not abort an LLM HTTP request already in flight — `RunAgent#advance`
only checks `signal.status` at the top of each loop iteration, between tool-call round trips.
A single already-started `@chat.complete`/`@chat.ask` call will finish and may write one more
message/tool_call before the loop notices the halt and exits. This is the same class of race
the old system's own `force_abort!`/`interrupt_on_updated_instructions!` accepts (it also only
intercepts the step *after* an in-flight call returns) — not a regression, not solved by
either implementation, and not a blocker here.

## 6. Testing plan

Unit-level only, no LLM/VCR — mirrors `chat_job_spec.rb`'s existing "chart attachment"
describe block's style (build the DB state directly, `perform`, assert on broadcasts/DB).

- `RESET` matches bare `"reset"`, `"restart"`, `"start over"` (with trailing punctuation/
  whitespace); does NOT match `"reset Bob's appointment"`, `"can you reset"`.
- With an engaged chat (including one with a delegation in flight, mirroring
  `analytics_delegation`'s helper): `perform(account.id, {"message" => "reset"})` —
  - broadcasts `thinking: false` and a `role: "assistant"` reply with `text: "Reset — closed."`
  - the chat and its whole tree end up `status: "closed"`
  - a real message with that text is persisted on the chat (survives via
    `Assistant::Message#message_record` too, same boundary as the chart-persistence spec)
  - `RedisFenceSignal.signal!`/`.clear!` were called with the chat's id (stubbed/verified,
    not a real Redis integration test — mirrors how `RedisFenceSignal` itself isn't
    integration-tested elsewhere in this suite)
- With no engaged chat (fresh account, nothing spawned yet): `perform` still broadcasts the
  same `"Reset — closed."` reply, no `ReAct::Chat`/`ReAct::Message` rows are created, no
  `RedisFenceSignal` calls happen.
- A non-reset message (`"reset Bob's appointment"`, ordinary turn text) takes the existing
  `else` branch unchanged — the full existing `chat_job_spec.rb` suite already covers this
  path and must stay green.

## 7. Out of scope for this pass

- Any change to `ReAct.run`/the engine facade — reset is pure host policy, per §2.
- A generalized "any future host gets reset for free" primitive — not needed until a second
  host integrates ReAct; revisit then per YAGNI.
- Solving the best-effort halt race more precisely (e.g. an atomic abort-before-persist) —
  matches the old system's own accepted tradeoff, not attempted here (§5).
