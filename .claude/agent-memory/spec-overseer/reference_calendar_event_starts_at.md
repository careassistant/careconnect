---
name: Calendar Event starts_at for in-session tests
description: Calendar::Event finish-session validates ends_at > starts_at; use starts_at in the past for in-session events
type: reference
---

`Calendar::Event` validates `ends_at > starts_at`. The `:in_session_customer` factory trait creates events with `starts_at: 1.hour.from_now` (default `booked_date`). When finishing a session, `ends_at = Time.zone.now` which is BEFORE `starts_at`, causing validation failure.

For finish-session specs, use `:queued_customer` with explicit `starts_at: 2.minutes.ago` and manually transition:
```ruby
create(:calendar_event, :queued_customer, owner: pro, starts_at: 2.minutes.ago)
  .tap(&:status_in_session!)
```

The `:in_session_customer` factory trait is fine for start-session tests (checking "provider already in session") since we never call finish on those.
