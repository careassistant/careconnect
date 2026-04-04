---
name: ChatAskJob stub targets
description: Which class to stub when testing ChatAskJob — ChatAI returns a Chat record
type: reference
---

`ChatAI.find_or_create_by!` returns an `Assistant::Chat` ActiveRecord instance (not a ChatAI object).
`idle_chat?`, `status_closed!`, `status_error!`, and `ask` all live on `Assistant::Chat`.

When stubbing in ChatAskJob specs, target `Assistant::Chat`:

```ruby
allow_any_instance_of(Assistant::Chat).to receive(:idle_chat?).and_return(false)
allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(double("reply"))
allow_any_instance_of(Assistant::Chat).to receive(:status_closed!)
```

For `idle_chat?` with keyword args, use `hash_including` to avoid timestamp drift:
```ruby
allow_any_instance_of(Assistant::Chat)
  .to receive(:idle_chat?).with(hash_including(:since)).and_return(true)
```
