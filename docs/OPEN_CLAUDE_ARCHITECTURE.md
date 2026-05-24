# AI Agent Architecture in OpenClaude

OpenClaude is a Claude Code–compatible terminal agent. The "agent" isn't one module — it's a layered runtime. Here's the architecture, top to bottom.

## 1. The core agent loop — `QueryEngine`

`src/QueryEngine.ts` (~1,276 lines) and `src/query.ts` (~75 KB) are the heart. `QueryEngine` is a class that holds session config, file/state caches, hooks, and drives the agent turn:

- assembles the system prompt (`fetchSystemPromptParts`)
- streams a request to the active LLM
- parses tool-use blocks → dispatches to `Tool` implementations
- streams results back via `SDKMessage` events
- handles compaction, retries, permission denials, usage accounting, hooks

It's a classic ReAct-style loop with extras: streaming, structured-output enforcement, prompt-cache awareness, plan-mode/worktree-mode side states, and SDK-style emit events for the Ink-based UI.

## 2. Tool plane — `src/tools/*`

49 tool directories under `src/tools/`, each self-contained:

- `prompt.ts` — the model-facing tool description
- `<Name>Tool.ts(x)` — schema, permission check (`useCanUseTool`), execution, UI renderer
- `constants.ts` — tool name (used for cross-references)

Aggregator: `src/tools.ts` wires every tool, gated by `feature(...)` flags from `bun:bundle` and by env. Tool schemas can be deferred and surfaced through `ToolSearchTool` to keep the prompt slim.

Categories visible in the tree:
- **Filesystem/code**: FileRead/Edit/Write, Glob, Grep, NotebookEdit, LSP
- **Shell/process**: Bash, PowerShell, REPL, Sleep, Monitor
- **Agents/coordination**: AgentTool, SendMessage, TeamCreate/Delete, SyntheticOutput, TaskCreate/Update/Get/List/Stop/Output
- **Planning/state**: EnterPlanMode/Exit, EnterWorktree/Exit, VerifyPlanExecution, TodoWrite, Workflow
- **External**: WebFetch, WebSearch, MCPTool, ListMcpResources, ReadMcpResource, McpAuth
- **Misc**: Skill, AskUserQuestion, Brief, Config, ScheduleCron, RemoteTrigger, Tungsten

## 3. Subagent / "Agent" system — `src/tools/AgentTool/`

This is what the project calls "agents." Architecture:

- **AgentTool.tsx** — entry point that spawns a subagent (a separate `QueryEngine` invocation with its own context, tools, and system prompt).
- **runAgent.ts / resumeAgent.ts** — lifecycle: cold start vs. resume via `SendMessage`.
- **loadAgentsDir.ts** — discovers agent definitions from filesystem (`.claude/agents/`), each with frontmatter (`agentType`, `whenToUse`, `tools`, `disallowedTools`, `model`).
- **builtInAgents.ts** — ships defaults (e.g. `general-purpose`, `Explore`, `Plan`, `statusline-setup`).
- **forkSubagent.ts** — a *fork* variant where the subagent inherits the parent's full conversation (shares prompt cache) instead of starting fresh. Toggled by `isForkSubagentEnabled()`.
- **agentMemory.ts / agentMemorySnapshot.ts** — per-agent memory persistence.
- **prompt.ts** — dynamically composes the AgentTool description; the agent list can live inline or be injected as a separate `agent_listing_delta` attachment (gate `tengu_agent_list_attach`) so adding/removing agents doesn't bust the tool-schema cache.

So "agents" = recursive `QueryEngine` runs with their own tool filter and prompt, addressable by name, with three flavors: fresh subagent, fork (context-sharing), or isolated (worktree/remote sandbox).

## 4. Coordinator mode — `src/coordinator/`

A higher-order orchestration layer (gated by `CLAUDE_CODE_COORDINATOR_MODE` + `feature('COORDINATOR_MODE')`). When on:

- the main session gets a slimmer prompt focused on dispatching
- worker subagents get a fixed tool whitelist (`ASYNC_AGENT_ALLOWED_TOOLS` minus internal-only tools like `TeamCreate`, `SendMessage`, `SyntheticOutput`)
- adds a scratchpad directory for inter-agent file passing

Effectively a manager/worker split on top of the same agent primitive.

## 5. Skills — `src/tools/SkillTool/` + `src/skills/`

Skills are markdown files with frontmatter (`name`, `description`, optional `metadata.type`) discovered from `~/.claude/skills/`, plugins, and the bundled set. The `SkillTool` loads a skill on demand and injects its content as guidance — a lazy-loaded prompt-fragment mechanism rather than a code plugin. The `using-superpowers` skill is the bootstrap that teaches the model to invoke other skills first.

## 6. Provider/model abstraction — `src/integrations/`

Documented in `docs/architecture/integrations.md`. Descriptor-first design:

- **descriptors** (`src/integrations/descriptors.ts`, gateway/vendor/model files) declare capabilities, catalogs, auth, transport kind
- **registry** (`index.ts`, `registry.ts`) loads them
- **routeMetadata.ts** resolves which descriptor is active given env/profile
- **runtimeMetadata.ts** derives per-request OpenAI-shim behavior
- **transport** layer executes: native Anthropic, Gemini, OpenAI-compatible shim, Bedrock, Vertex, Foundry, GitHub Copilot dual-mode, etc.
- **compatibility bridges** (`compatibility.ts`, `profileResolver.ts`, `providerFlag.ts`) keep legacy env contracts like `CLAUDE_CODE_USE_*` working

This is the cross-provider substrate; the agent loop is provider-agnostic and asks the runtime metadata layer how to shape a request.

## 7. Supporting subsystems

- `src/services/` — analytics (GrowthBook gates everywhere), MCP client mgmt, OAuth, plugins, settings sync, rate-limits, voice, token estimation
- `src/hooks/` — `useCanUseTool` and friends; central permission/policy chokepoint
- `src/memdir/` — long-lived memory (`MEMORY.md` + per-memory files), distinct from agent memory
- `src/state/AppState.ts` — central app state for UI + engine
- `src/entrypoints/` — CLI, SDK, and headless runners that all construct a `QueryEngine`
- `src/ink/` + `src/screens/` + `src/components/` — Ink (React-in-terminal) UI rendering streamed events from the engine
- `src/bridge/`, `src/grpc/`, `src/remote/` — multi-process and remote-agent transports
- `src/upstreamproxy/` — request mediation

## In one diagram

```
CLI / SDK / Ink UI
        │
        ▼
   QueryEngine ──► systemPrompt + tools + hooks
        │              │
   stream LLM ◄────────┘   (provider chosen by integrations/runtimeMetadata)
        │
   parse tool_use ──► Tool.execute
                         │
              ┌──────────┼─────────────────────┐
              ▼          ▼                     ▼
       FS/Bash/etc   AgentTool ──►  recursive QueryEngine (subagent / fork)
                         │
                         └─► CoordinatorMode: manager + workers + scratchpad
```

## Notable design choices

- **Single agent primitive, three modes.** Subagent, fork, coordinator-worker — all run the same `QueryEngine`, just with different prompts, tool filters, and isolation (worktree/remote).
- **Cache-aware prompt assembly.** The agent listing and tool schemas are deliberately moved to attachments / deferred (`ToolSearch`) to keep the tools-block cacheable across MCP/plugin churn.
- **Filesystem-discovered extensibility.** Agents, skills, commands, plugins, and MCP servers are all discovered from disk — no hardcoded registry edits needed to extend the agent.
- **Descriptor-first providers.** Provider behavior is data, not code branches, with explicit documented exceptions (Bedrock/Vertex/Foundry/Gemini/Mistral/Azure) where the external API genuinely diverges.
- **Permissions live in one hook layer**, not scattered in each tool — `useCanUseTool` is the chokepoint that respects plan mode, worktree mode, and user policy.

Want me to drill into any one layer (the run-loop in `query.ts`, the fork-subagent flow, coordinator wiring, or the provider descriptor pipeline)?
