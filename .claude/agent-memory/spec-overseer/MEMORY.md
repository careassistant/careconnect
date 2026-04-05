# Memory Index

- [reference_assistant_chat_creation.md](reference_assistant_chat_creation.md) — Always pass `assistant_ai_model:` when creating `Assistant::Chat` in specs or RubyLLM raises ModelNotFoundError
- [reference_broadcast_pattern.md](reference_broadcast_pattern.md) — Stub `ChatChannel.broadcast_to` at class level to capture payload; `current_tenant` = `Organization.current`
- [reference_chatai_stubs.md](reference_chatai_stubs.md) — Stub `Assistant::Chat` (not `ChatAI`) for idle_chat?/ask/status_* — ChatAI.find_or_create_by! returns a Chat record
- [reference_send_order_today_job_quirks.md](reference_send_order_today_job_quirks.md) — SendOrderTodayJob: filename/class mismatch (use Kernel.load) + Commerce::Order missing #code column
- [reference_commerce_order_factory_state.md](reference_commerce_order_factory_state.md) — Commerce::Order non-draft factory patterns: use update_column or step through transitions; :with_service_item always required
- [reference_commerce_chatagent_autoload.md](reference_commerce_chatagent_autoload.md) — Commerce::ChatAgent not autoloaded (missing commerce/ subdir); pre-define namespace + Kernel.load in specs
