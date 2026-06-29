# Memory Index

- [reference_assistant_chat_creation.md](reference_assistant_chat_creation.md) — Always pass `assistant_ai_model:` when creating `Assistant::Chat` in specs or RubyLLM raises ModelNotFoundError
- [reference_broadcast_pattern.md](reference_broadcast_pattern.md) — Stub `ChatChannel.broadcast_to` at class level to capture payload; `current_tenant` = `Organization.current`
- [reference_chatai_stubs.md](reference_chatai_stubs.md) — Stub `Assistant::Chat` (not `ChatAI`) for idle_chat?/ask/status_* — ChatAI.find_or_create_by! returns a Chat record
- [reference_send_order_today_job_quirks.md](reference_send_order_today_job_quirks.md) — SendOrderTodayJob: filename/class mismatch (use Kernel.load) + Commerce::Order missing #code column
- [reference_commerce_order_factory_state.md](reference_commerce_order_factory_state.md) — Commerce::Order non-draft factory patterns: use update_column or step through transitions; :with_service_item always required
- [reference_commerce_chatagent_autoload.md](reference_commerce_chatagent_autoload.md) — Commerce::ChatAgent not autoloaded (missing commerce/ subdir); pre-define namespace + Kernel.load in specs
- [reference_react_router_dom_textencoderfix.md](reference_react_router_dom_textencoderfix.md) — Components using react-router-dom (useParams/useNavigate) cause TextEncoder error in jsdom; fix with jest.mock at test file level
- [reference_order_data_field_naming.md](reference_order_data_field_naming.md) — Order/provider/booking data uses snake_case field keys (name, customer_full_name, service, position, etc.) after recent refactor; old CamelCase keys are stale
- [reference_calendar_tool_return_types.md](reference_calendar_tool_return_types.md) — Calendar tools return Halt objects for terminal responses; use result.content; Queue customer-not-found returns plain String
- [reference_sub_agent_block_forwarding.md](reference_sub_agent_block_forwarding.md) — find_sub_agent requires a block (Ruby 3.1 &); use `find_sub_agent {}` + instance_variable_set for reset_sub_agent! to work
- [reference_calendar_event_starts_at.md](reference_calendar_event_starts_at.md) — FinishSession validates ends_at > starts_at; use starts_at: 2.minutes.ago + tap(&:status_in_session!) for finish-session specs
- [reference_transient_instructions_testing.md](reference_transient_instructions_testing.md) — Testing ChatAI::TransientInstructions: reset TransientSystemMessage, stub collections as arrays of doubles with to_string_hash_chat, use `**` for unused kwarg blocks
- [reference_tz_date_grouping.md](reference_tz_date_grouping.md) — App=Asia/Manila, DB=UTC: DATE(created_at) extracts UTC date; freeze at noon UTC with travel_to to align dates; never nest travel_to blocks
- [reference_chatbox_holdgesture_testing.md](reference_chatbox_holdgesture_testing.md) — HoldGesture RAF queue setup, SuggestionButton onPointerDown conditions, stale isTouch/queue-new-customer tests, available_providers vs all_providers split
- [reference_calendar_event_queue_uniqueness.md](reference_calendar_event_queue_uniqueness.md) — queue context validates customer uniqueness today; orphan-event tests must use a distinct customer
- [reference_hashid_find_by_hashid.md](reference_hashid_find_by_hashid.md) — Calendar::Event.find_by_hashid: ArgumentError on non-charset chars, RecordNotFound on missing ID, Array on multi-value input
