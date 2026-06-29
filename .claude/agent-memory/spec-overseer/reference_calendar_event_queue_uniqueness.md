---
name: reference_calendar_event_queue_uniqueness
description: Calendar::Event queue context validates customer uniqueness today — orphan event tests must use a distinct customer
metadata:
  type: reference
---

`Calendar::Event.save!(context: :queue)` runs `verify_customer_uniqueness`, which rejects a
second queue event for the same customer on the same day. When writing tests that need to create
a temporary event (e.g., to get a hashid for a non-existent record), always use a fresh customer:

```ruby
orphan_customer = create(:customer_record, name: "Orphan Person")
orphan = Calendar::Event.new(customer: orphan_customer, owner: Organization.current, starts_at: Time.current)
orphan.queue_with_details(title: "Orphan appointment")
orphan.save!(context: :queue)
orphan_code = orphan.hashid
orphan.destroy!
```

Reusing an existing test customer that already has an upcoming event today will raise
`ActiveRecord::RecordInvalid: Customer X is currently Upcoming`.

**Related:** [[reference_calendar_event_starts_at]]
