---
name: ChatChannel broadcast_to test pattern
description: How to stub and capture broadcast payloads in assistant job specs
type: reference
---

`broadcast_to` in assistant jobs is delegated from `BaseJob` to `ChatChannel`. Stub at the `ChatChannel` class level:

```ruby
# To assert it's called
expect(ChatChannel).to receive(:broadcast_to).with(Organization.current, anything)

# To capture the payload
broadcast_payload = nil
allow(ChatChannel).to receive(:broadcast_to) { |_tenant, payload| broadcast_payload = payload }
described_class.new.perform
expect(broadcast_payload).to have_key(:some_key)
```

`current_tenant` in BaseJob returns `Organization.current`.
`SendBookingsTodayJob` uses `account.current_tenant` instead (account's first affiliation's org).
