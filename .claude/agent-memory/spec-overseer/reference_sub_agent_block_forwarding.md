---
name: SubAgentTool find_sub_agent Block Forwarding
description: SubAgentTool#find_sub_agent uses Ruby 3.1 anonymous block forwarding — must pass a block (even empty) when calling directly in tests
type: reference
---

`Calendar::SubAgentTool#find_sub_agent` uses Ruby 3.1 anonymous block forwarding syntax (`def find_sub_agent(&)`). Calling it without a block raises `LocalJumpError: no block given (yield)` because of `agent.tap(&)`.

In specs, always call with an empty block: `tool.find_sub_agent {}` and suppress `Lint/EmptyBlock` with `# rubocop:disable Lint/EmptyBlock`.

Additionally: `reset_sub_agent!` accesses `@sub_agent` instance variable directly, NOT via the `sub_agent` method. When stubbing `tool.sub_agent` with `allow(tool).to receive(:sub_agent).and_return(...)`, `@sub_agent` remains nil. Use `tool.instance_variable_set(:@sub_agent, sub_agent_record)` to ensure `reset_sub_agent!` works correctly in error-path tests.
