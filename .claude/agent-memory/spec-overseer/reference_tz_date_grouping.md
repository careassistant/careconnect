---
name: reference_tz_date_grouping
description: App is Asia/Manila (+08:00), DB is UTC — DATE(created_at) in PostgreSQL extracts UTC date, not local date; freeze time at noon UTC to align dates in specs
metadata:
  type: reference
---

**The problem:** The application timezone is `Asia/Manila (+08:00)` but PostgreSQL runs in UTC. When using `.group("DATE(created_at)")`, the `DATE()` function extracts the **UTC** date from the stored timestamp. Meanwhile, `Time.zone.today` and `Date.current` return the **local** Manila date. These diverge whenever the local time is past 4pm UTC (midnight+8h Manila — i.e. all morning/afternoon Manila time).

**Symptom:** A spec creates a record, then queries `.group("DATE(created_at)").count`. The hash key is a `Date` representing the UTC date (e.g. `2026-01-14`), but lookups use the local `Date.current` (e.g. `2026-01-15`), so the count returns `0`.

**Fix:** Wrap the spec (or the `around` block) with `travel_to(Time.utc(YYYY, MM, DD, 12, 0, 0))`. Noon UTC means the UTC date and Manila date (`UTC+8 = 20:00`) are the same calendar day. Any `DATE(created_at)` call will produce the same date as `Time.zone.today`.

```ruby
around do |example|
  travel_to(Time.utc(2026, 1, 15, 12, 0, 0)) { example.run }
end
```

**Do NOT nest `travel_to` blocks** — Rails raises `RuntimeError` for nested `travel_to`. Instead, backdate records using `update_column(:created_at, Time.utc(...))` or `update_column(:list_date, Date.new(...))` for multi-date tests.

**Note:** `list_date` on `Calendar::Event` is explicitly set and is NOT affected by this TZ issue. Only timestamp columns grouped with `DATE()` or filtered with `all_day` ranges are affected.

See also: [[reference_commerce_order_factory_state]]
