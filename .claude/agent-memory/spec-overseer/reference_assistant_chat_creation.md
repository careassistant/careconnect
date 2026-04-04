---
name: Assistant::Chat creation pattern in specs
description: How to create Assistant::Chat records in specs without triggering ModelNotFoundError
type: reference
---

Always create `Assistant::Chat` with an explicit `assistant_ai_model:` association:

```ruby
let!(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
let!(:chat) { Assistant::Chat.create!(assistant_ai_model: ai_model, account: account) }
```

Without the model, RubyLLM raises `RubyLLM::ModelNotFoundError: Unknown model: mistral-large-latest` because it tries to resolve the model from env config.

Chat messages are created via:
```ruby
chat.assistant_messages.create!(role: :user, content: "Hello")
chat.assistant_messages.create!(role: :assistant, content: "Reply")
```
