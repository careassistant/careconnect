# ADR 0008 — GoodJob for Background Job Processing

## Status

Accepted

## Context

The application has several async workloads:
- Processing incoming Messenger webhook messages (reply must be sent asynchronously
  to avoid Messenger's 5-second webhook timeout).
- Archiving expired conversations from Redis to PostgreSQL.
- Potential future cron tasks (e.g. cleanup, reminders).

Options evaluated:

| Option    | Backend    | Notes                                              |
|-----------|------------|----------------------------------------------------|
| Sidekiq   | Redis      | Mature, but requires a separate Redis-backed worker|
| Resque    | Redis      | Older, less maintained                             |
| GoodJob   | PostgreSQL | Single-DB, built for Rails, web dashboard included |
| Solid Queue| PostgreSQL | New Rails default, less mature at decision time    |

The application already requires PostgreSQL and Redis (for conversation state).
However, using Redis as the job queue backend (Sidekiq) would add a second critical
Redis dependency alongside the already-required conversation Redis.

## Decision

Use **GoodJob** with PostgreSQL as the job backend.

GoodJob runs in `:async` execution mode (threads within the Rails Puma process),
eliminating the need to run a separate worker process in production. Configuration:

- `max_threads: 5` — sufficient for the current workload
- `poll_interval: 30s` — balanced between latency and DB polling overhead
- `preserve_job_records: true` — keeps completed job records for the GoodJob dashboard
- Cron enabled via `enable_cron: true` with jobs defined in `config/recurring.yml`
- `GoodJob::*` models excluded from Apartment tenant scoping (live in public schema)

The GoodJob web dashboard is mounted under `/administration/good_job` for operational
visibility.

## Consequences

**Positive**
- Single PostgreSQL database handles both application data and job queue — simpler
  infrastructure, one less service to operate.
- GoodJob's `reschedule_or_perform_later` supports debounce patterns (used in
  `Conversation::RecordArchiveJob`).
- Web dashboard provides job visibility without additional tooling.
- Cron scheduling via `config/recurring.yml` is version-controlled alongside the app.

**Negative / Trade-offs**
- Running jobs in-process (`:async` mode) means a slow or stuck job can affect web
  request throughput. The `shutdown_timeout: 25s` mitigates long-running job
  accumulation on deploys.
- PostgreSQL-backed queues have higher latency than Redis-backed queues for
  high-throughput workloads. This is acceptable for the current message volume.
- GoodJob must be started explicitly in development: `bundle exec good_job start`.
  The `Procfile.dev` handles this via `bin/dev`.
