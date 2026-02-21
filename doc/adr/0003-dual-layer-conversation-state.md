# ADR 0003 — Dual-Layer Conversation State (Redis + PostgreSQL)

## Status

Accepted

## Context

AI conversations require fast, low-latency read/write access to the LLM message
history during an active session (every tool call appends a message). At the same
time, completed conversations must be persisted durably for audit, replay, and
compliance purposes.

Storing every intermediate message in PostgreSQL during an active session would
generate excessive write load and slow down the response loop. Storing everything
only in Redis risks data loss on restart and provides no queryable history.

## Decision

Use a **two-layer approach**:

**Layer 1 — Redis (hot, ephemeral)**
`Conversation::Record` uses `redis-objects` sorted sets keyed by tenant + hashid:

| Key               | TTL    | Purpose                                   |
|-------------------|--------|-------------------------------------------|
| `queued_messages` | 5 days | Incoming user messages awaiting processing|
| `llm_messages`    | 5 days | Full LLM message history (YAML-serialized)|
| `failed_messages` | 3 days | Messages that failed to process           |

During an active conversation, all LLM messages are appended to `llm_messages` as
JSON containing an ISO8601 timestamp and a YAML dump of the message object.

**Layer 2 — PostgreSQL (cold, durable)**
`Conversation::Thread` records are written in bulk when a conversation is archived.
The `Conversation::Record#commit_llm_messages` method flushes `llm_messages` from
Redis into `conversation_threads` rows in 50-message batches within a transaction.

A cron job triggers `Conversation::RecordArchiveJob` (debounced via GoodJob's
`reschedule_or_perform_later`) 1 day after the last message to archive inactive
conversations automatically.

**Message rehydration**
On the next request to an existing conversation, `llm_message_rehydrate` re-loads
the last 50 messages from Redis into the in-memory LangchainRb assistant, filtering
out tool calls older than 1 hour (to avoid stale tool result errors).

## Consequences

**Positive**
- Redis writes are non-blocking and sub-millisecond; the assistant message loop stays
  fast regardless of conversation length.
- PostgreSQL retains a permanent, queryable audit trail after archiving.
- The debounce pattern on the archive job avoids redundant DB writes during active
  sessions.

**Negative / Trade-offs**
- Redis is a required infrastructure dependency; losing Redis before archiving means
  losing recent conversation history.
- YAML serialization of LLM message objects couples the storage format to the
  LangchainRb message class — a gem upgrade that changes the message structure
  requires a migration of stored YAML.
- The 1-hour tool-call expiry is a heuristic; very long conversations with slow tool
  calls could still hit stale-reference errors.
