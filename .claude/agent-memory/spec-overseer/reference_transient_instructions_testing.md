---
name: reference_transient_instructions_testing
description: How to test ChatAI::TransientInstructions — stub collections, reset CurrentAttributes, handle .system scope, stubbing to_string_hash_chat
type: reference
---

## Testing `ChatAI::TransientInstructions`

### Key facts about the implementation
- `TransientSystemMessage` extends `ActiveSupport::CurrentAttributes` — values persist across examples unless `reset` is called. Always put `Assistant::TransientSystemMessage.reset` in an `after` block.
- `@transient_messages` is a class-level instance variable on `ChatAI` set by `.apply_transient_messages`. Reset it with `Assistant::ChatAI.instance_variable_set(:@transient_messages, nil)` in `before`.
- `TransientSystemMessage` attributes are set via `||=` (memoized) — they are re-populated on every `find_or_create_by!` call, even when `previously_new_record?` is false. Only `with_instructions` is gated by `previously_new_record?`.
- Customer lists are grouped: if EITHER `:customer_in_session_list` OR `:customer_waiting_list` is in `transient_messages`, BOTH `TransientSystemMessage` attributes are set.
- `acts_as_chat` uses `messages: :assistant_messages`, so use `chat.assistant_messages.where(role: :system)` — `.system` is a private scope on the association.

### LLM stubbing for `find_or_create_by!`
Follow the same pattern as `spec/ai_agents/assistant/chat_ai_spec.rb`:
```ruby
let(:llm_chat) { instance_double(RubyLLM::Chat) }
before do
  allow(RubyLLM).to receive(:chat).and_return(llm_chat)
  allow(llm_chat).to receive_messages(
    with_model: llm_chat, with_instructions: llm_chat,
    with_tools: llm_chat, with_temperature: llm_chat,
    with_schema: llm_chat, with_context: llm_chat,
    with_thinking: llm_chat, with_params: llm_chat,
    with_headers: llm_chat, reset_messages!: nil,
    on_new_message: llm_chat, on_end_message: llm_chat,
    add_message: nil
  )
end
```
Also create an `Assistant::AIModel` with `model_id: "mistral-small-latest"` and `provider: "mistral"` so `resolve_model_from_strings` finds it (no API call with `assume_exists: true`).

### Collection stubbing
Stub `Provider.available_today`, `Calendar.in_session_list`, `Calendar.waiting_list`, and `Calendar::Event.list_today` with arrays of `instance_double`s that respond to `to_string_hash_chat`. Arrays respond to both `count` and `map` naturally.
```ruby
def build_providers(count)
  Array.new(count) do |i|
    instance_double("Provider::Profile",
      to_string_hash_chat: {"code" => "P#{i.to_s.rjust(4, '0')}", "name" => "Provider #{i}"})
  end
end
```

### Testing `ApplySystemPrompt` in isolation
Instantiate directly: `described_class.new(transient_messages: [...], **collections)`. Pass all collection options explicitly to bypass the default lambdas. Stub `chat.previously_new_record?` and `chat.with_instructions` on a `build`-ed (unsaved) Chat record.

### `have_received` blocks with keyword arguments
When using `have_received(:with_instructions) do |json_string, **|`, use `**` for unused keyword arguments — renaming the keyword (e.g., `append:` to `_append:`) changes the expected keyword name and causes `ArgumentError: missing keyword`.
