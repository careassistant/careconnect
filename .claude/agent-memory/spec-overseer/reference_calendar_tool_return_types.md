---
name: Calendar Tool Return Type Patterns
description: Calendar AI tools return RubyLLM::Tool::Halt objects (not plain strings) for terminal responses; use result.content to inspect payload
type: reference
---

Calendar tool execute methods return `RubyLLM::Tool::Halt` (via `halt(json)`) for terminal outcomes. Plain String returns only happen in the `rescue ActiveRecord::RecordNotFound` branch of `Queue#execute` for customer-not-found. Key patterns:

- `Queue#execute` — success returns plain JSON String; validation failure returns Halt; customer-not-found returns plain String; `rescue => e` returns Halt
- `StartSession#execute` — all terminal paths return Halt (use `result.content`)
- `FinishSession#execute` — all terminal paths return Halt (use `result.content`)
- When `find_by_hashid` returns `[]` (empty array for invalid hash), `[].blank?` is true but `halt(...)` inside `if event.blank?` does NOT stop execution (no `return`). The `rescue => e` at the end catches the Array method error.
- Always use `result.content` or `JSON.parse(result.content)` to inspect Halt payloads in specs
- `persist_session` and `persist_finish` both end with `halt({status: :done, ...})` returning a Halt
