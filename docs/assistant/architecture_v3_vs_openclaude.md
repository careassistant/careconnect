# OpenClaude vs Assistant v3 — Architecture Comparison

Both are AI-agent systems, but they sit at opposite ends of the design spectrum: OpenClaude is a **general-purpose, extensible coding agent runtime**, while Assistant v3 is a **narrow, safety-critical business workflow agent**. The contrast is instructive.

## 1. Core agent loop

|             | OpenClaude                                                            | Assistant v3                                                                                                                      |
| ----------- | --------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------- |
| Heart       | `QueryEngine` — one class drives every turn (~1,276 LOC)              | `Orchestrator` — a 10-step deterministic Ruby pipeline                                                                            |
| Loop style  | Classic ReAct: stream → parse tool_use → dispatch → repeat            | **Two-stage**: planner LLM (DispatchAgent/DeepSeek) → executor LLM (ActorAgent/Mistral); orchestrator itself makes zero LLM calls |
| Determinism | LLM-driven; the loop continues until the model stops asking for tools | Outer flow is pure Ruby + one DB transaction; only `classify`, `dispatch.ask`, and `actor.ask` are non-deterministic              |

OpenClaude trusts the model to drive. Assistant v3 deliberately *doesn't* — it sandwiches LLM calls between hard Ruby checks.

## 2. Tool plane

|                     | OpenClaude                                                                   | Assistant v3                                                                                                                                                 |
| ------------------- | ---------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Count               | 49 tool directories, broad categories (FS, shell, web, MCP, planning)        | 16 tools (10 read + 6 write), all `Assistant::Tools::*`                                                                                                      |
| Gating              | `feature(...)` flags, env, `useCanUseTool` hook                              | `ToolRegistry.for(category:, gate:)` + `compute_allowed_writes` intersection                                                                                 |
| Discovery           | Filesystem-discovered (skills, agents, plugins, MCP) — no hardcoded registry | Static map: `CATEGORY_TOOLS × TOOL_CLASSES`                                                                                                                  |
| Write authorization | Per-tool permission check at call time                                       | **Single chokepoint** — the actor's `tool_whitelist` is computed once per turn as `named ∩ category ∩ {write? ⇒ gate==:open ∧ prior_status=="confirmation"}` |

OpenClaude optimizes for extensibility; v3 optimizes for "writes cannot fire without a regex-matched confirmation."

## 3. Subagents / multi-agent split

|                      | OpenClaude                                                                                                                         | Assistant v3                                                                                                     |
| -------------------- | ---------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------- |
| Primitive            | `AgentTool` spawns a recursive `QueryEngine` — three flavors: fresh subagent, fork (shared context), or isolated (worktree/remote) | Two fixed agent classes — `DispatchAgent` (planner) and `ActorAgent` (executor), each backed by a child chat row |
| Coordination         | `CoordinatorMode` — manager dispatches to workers with scratchpad files                                                            | Hardcoded pipeline; the open dispatch child chat *is* the pending state                                          |
| Filesystem discovery | `.claude/agents/` frontmatter defines agents at runtime                                                                            | Agents are Ruby classes; no dynamic discovery                                                                    |

OpenClaude's "agents" are a *recursion primitive*. v3's "agents" are *two specific roles* with different models (DeepSeek for planning, Mistral for acting).

## 4. Safety model

This is the sharpest contrast.

- **OpenClaude**: permissions live in one hook layer (`useCanUseTool`), respecting plan mode, worktree mode, and user policy. Plan mode is the main "don't actually do things" mode.
- **Assistant v3**: **7-layer defense in depth** (§6.2) — regex floor, prior-turn rule, category gating, parse failure short-circuit, planner-is-read-only, iteration cap, DB transaction. The crucial property: *both* inputs to the write gate (regex match on bare affirmative + structured `"confirmation"` from prior turn) are **not LLM-controlled**. A jailbroken DispatchAgent cannot produce them.

OpenClaude assumes a cooperative user. v3 assumes adversarial input and proves writes are mathematically gated.

## 5. Provider abstraction

|          | OpenClaude                                                                                                                                                          | Assistant v3                                                                                           |
| -------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------ |
| Approach | Descriptor-first: providers are data (`src/integrations/*`), runtime resolves transport (Anthropic native, Gemini, OpenAI-shim, Bedrock, Vertex, Foundry, Copilot…) | Two providers, hardcoded: Mistral Small (classify/act/compact) + DeepSeek v4 Pro (plan) via `ruby_llm` |
| Why      | Cross-provider substrate is a product requirement                                                                                                                   | Cost/latency optimization — cheap model for the hot path, smart model only for planning                |

## 6. State / memory

|               | OpenClaude                                                              | Assistant v3                                                                          |
| ------------- | ----------------------------------------------------------------------- | ------------------------------------------------------------------------------------- |
| Long-term     | `src/memdir/` — `MEMORY.md` index + per-memory files (this very system) | `Assistant::Chat` with sliding window (40 msgs) + compaction (>100 → Mistral summary) |
| Per-agent     | `agentMemory.ts` snapshots                                              | `ai_session` JSON column on dispatch children stores `{category}`                     |
| Pending state | Plan mode + worktree mode flags on the engine                           | "Open dispatch child chat exists" — no separate `pending_action` column               |

## 7. Extensibility philosophy

- **OpenClaude**: *everything* is discoverable — agents, skills, commands, plugins, MCP servers — all from disk. Cache-aware prompt assembly (deferred tool schemas via `ToolSearch`, agent listings as attachments) so adding tools doesn't bust caches.
- **Assistant v3**: closed set. Adding a new tool means editing `ToolRegistry`, the category map, and the dispatch prompt. The categories themselves (`customer_ops`, `session_ops`, `report`, `multi`, `out_of_scope`) are an enum.

## 8. UI / transport

- **OpenClaude**: Ink-based terminal UI (React-in-terminal), CLI/SDK/headless entrypoints, gRPC/remote bridges, upstream proxy.
- **Assistant v3**: React chat UI ↔ ActionCable ↔ GoodJob ↔ Orchestrator. Single transport, single UI, broadcast guard on `parent_chat?` so internal child chats stay invisible.

---

## The one-line summary

**OpenClaude is a kernel** — a general agent runtime with hot-pluggable tools, agents, skills, and providers, optimized for being a coding assistant where the user can override anything.

**Assistant v3 is an appliance** — a tight, opinionated pipeline with two LLM agents wired into specific roles, optimized for one property: "no AR row mutates unless a human typed a bare `yes` after a structured confirmation prompt."

They share the *idea* of "two LLM tiers" (OpenClaude's coordinator/worker ↔ v3's dispatch/actor) and "filesystem/registry of tools," but v3 trades all of OpenClaude's flexibility for verifiable safety on a fixed action set. Worth noting: v3's doc even cites OpenClaude's coordinator mode as a reference (line 761), so the influence is explicit.
