# Hermes Agent — Architecture

Hermes Agent is a self-improving LLM agent built by Nous Research. This document describes the runtime architecture, component layout, control flow, and data flow as derived from the source layout in this repository.

---

## 1. High-level Overview

Hermes is a **multi-frontend, multi-provider agent runtime** organized around a single conversation loop. It can be driven from:

- a local **TUI / CLI**,
- chat **gateways** (Telegram, Discord, Slack, WhatsApp, Signal),
- an **ACP** (Agent Communication Protocol) server for editor integrations,
- an **MCP** server,
- and a **cron scheduler** for unattended runs.

All frontends ultimately feed messages into the same agent core (`agent/conversation_loop.py`), which orchestrates **prompt construction → model inference → tool execution → state persistence**, while a parallel **curator / memory** subsystem learns from each run.

### Top-level layers

| Layer | Directory / file | Responsibility |
|------|------------------|----------------|
| Entry / CLI | `hermes`, `hermes_cli/` | Command dispatch (`chat`, `gateway`, `cron`, `acp`, `doctor`, …) |
| Bootstrap | `hermes_bootstrap.py`, `hermes_constants.py` | Process init, paths, version, env |
| Agent core | `run_agent.py`, `agent/` | Conversation loop, prompts, tool exec, memory, compression |
| Providers | `providers/` | Model backend adapters & registries |
| Tools | `tools/` | Tool implementations (file, browser, code-exec, delegate, …) |
| Skills | `skills/`, `agent/skill_*` | Skill packs (agentskills.io), self-improving |
| Gateway | `gateway/`, `tui_gateway/` | Chat-platform front-ends |
| ACP | `acp_adapter/`, `acp_registry/` | Editor/agent protocol server |
| MCP | `mcp_serve.py`, `tools/mcp_*` | Model Context Protocol I/O |
| Cron | `cron/`, `hermes_cli/cron.py` | Scheduled jobs |
| State | `hermes_state.py`, `tools/kanban_tools.py` | SQLite session DB, kanban |
| Plugins | `plugins/`, `hermes_cli/plugins*.py` | Pluggable extensions |
| Trajectory / batch | `batch_runner.py`, `trajectory_compressor.py` | Research / training data |
| Web UI | `web/`, `website/`, `hermes_cli/web_server.py` | Optional web dashboard |

---

## 2. Component Architecture

```mermaid
graph TB
    subgraph FE[Frontends]
        TUI[TUI / CLI<br/>hermes_cli/main.py]
        GW[Chat Gateway<br/>gateway/run.py]
        ACP[ACP Server<br/>acp_adapter/server.py]
        MCP[MCP Server<br/>mcp_serve.py]
        CRON[Cron Scheduler<br/>cron/scheduler.py]
        WEB[Web UI<br/>hermes_cli/web_server.py]
    end

    subgraph CORE[Agent Core]
        LOOP[Conversation Loop<br/>agent/conversation_loop.py]
        PB[Prompt Builder<br/>agent/prompt_builder.py]
        TE[Tool Executor<br/>agent/tool_executor.py]
        TG[Tool Guardrails<br/>agent/tool_guardrails.py]
        CC[Context Compressor<br/>agent/context_compressor.py<br/>conversation_compression.py]
        MM[Memory Manager<br/>agent/memory_manager.py]
        CUR[Curator<br/>agent/curator.py]
        TRJ[Trajectory<br/>agent/trajectory.py]
        DISP[Display / Stream<br/>agent/display.py]
    end

    subgraph PROV[Provider Layer]
        PR[Provider Registries<br/>providers/runtime_provider]
        ANT[Anthropic Adapter]
        OAI[OpenAI / Chat Completion]
        GEM[Gemini Native + CloudCode]
        BED[Bedrock Adapter]
        COD[Codex Responses]
        CPL[Copilot ACP Client]
        AUX[Auxiliary / Plugin LLM]
    end

    subgraph TOOLS[Tool Layer]
        REG[Tool Registry<br/>tools/registry.py]
        FILE[File Ops]
        TERM[Terminal / VM]
        BR[Browser - CDP + Camofox]
        CODE[Code Execution]
        DEL[Delegate / Subagent]
        SKILL[Skills Tool]
        MEMT[Memory Tool]
        SEND[Send Message]
        KAN[Kanban Tools]
        MCPT[MCP Tool Bridge]
        TODO[Todo Tool]
        CRNT[Cronjob Tools]
        WEBS[Web Search / Tools]
        SES[Session Search]
        IMG[Vision / Image-gen]
        TTS[TTS / Transcription]
    end

    subgraph STATE[Persistence]
        SDB[(SessionDB<br/>SQLite + FTS5)]
        KDB[(Kanban DB)]
        SKD[(Skills index-cache)]
        MEMD[(Memory store<br/>local / Honcho)]
        TRAJ[(Trajectories)]
        SEC[(Secrets / Creds)]
    end

    subgraph EXT[External Services]
        MODELS[Model Providers<br/>Nous Portal / OpenRouter / Novita /<br/>NIM / Moonshot / OpenAI / HF / local]
        CHATS[Chat Platforms<br/>Telegram / Discord / Slack / WhatsApp / Signal]
        HONCHO[Honcho<br/>dialectic memory]
        MCPS[External MCP Servers]
        EDIT[IDE / Editor<br/>via ACP]
    end

    TUI --> LOOP
    GW --> LOOP
    ACP --> LOOP
    MCP --> LOOP
    CRON --> LOOP
    WEB --> LOOP

    GW <--> CHATS
    ACP <--> EDIT

    LOOP --> PB
    LOOP --> TE
    LOOP --> CC
    LOOP --> MM
    LOOP --> DISP
    LOOP --> TRJ
    LOOP -.spawns.-> CUR

    PB --> MM
    MM <--> MEMD
    MM <--> HONCHO
    CUR --> MEMD
    CUR --> SDB

    LOOP --> PR
    PR --> ANT & OAI & GEM & BED & COD & CPL & AUX
    ANT & OAI & GEM & BED & COD --> MODELS

    TE --> TG
    TE --> REG
    REG --> FILE & TERM & BR & CODE & DEL & SKILL & MEMT & SEND & KAN & MCPT & TODO & CRNT & WEBS & SES & IMG & TTS

    MCPT <--> MCPS
    DEL -.spawns.-> LOOP

    LOOP <--> SDB
    KAN <--> KDB
    SKILL <--> SKD
    TRJ --> TRAJ
    TE -.uses.-> SEC
```

---

## 3. Conversation Lifecycle (Control Flow)

```mermaid
sequenceDiagram
    autonumber
    participant U as User / Frontend
    participant L as Conversation Loop
    participant PB as Prompt Builder
    participant MM as Memory Manager
    participant P as Provider Adapter
    participant M as Model API
    participant TE as Tool Executor
    participant TG as Guardrails
    participant T as Tool
    participant CC as Compressor
    participant DB as SessionDB
    participant CUR as Curator

    U->>L: user message (text / voice / file)
    L->>DB: persist user turn
    L->>MM: load memories, soul, context refs
    L->>PB: build system + skills + env prompt
    PB-->>L: messages[]

    loop until model returns final answer
        L->>P: send messages + tool schemas
        P->>M: streaming inference
        M-->>P: tokens + tool_calls
        P-->>L: structured response

        alt tool calls present
            L->>TE: execute tool_calls
            TE->>TG: pre-flight (safety, approval, policy)
            TG-->>TE: allow / deny / ask
            TE->>T: run tool
            T-->>TE: result (+ artifacts)
            TE-->>L: tool_results[]
            L->>DB: append tool turn
        else final assistant text
            L-->>U: stream answer
            L->>DB: append assistant turn
        end

        opt context near budget
            L->>CC: compress / summarize
            CC-->>L: compacted history
        end
    end

    L-->>CUR: post-turn curator hook (async)
    CUR->>DB: extract memories, create/update skills
```

Key behavioural details (from `agent/conversation_loop.py`, `agent/tool_executor.py`, `agent/curator.py`):

- **Streaming first.** `agent/display.py` + `agent/stream_diag.py` handle live streaming output; `StreamingThinkScrubber` (`agent/think_scrubber.py`) strips reasoning tags before display where required by the provider.
- **Iteration budget.** `agent/iteration_budget.py` caps tool-loop length per turn.
- **Failover.** `agent/error_classifier.py` categorises API errors; `agent/retry_utils.py` applies jittered backoff; `providers/credential_pool.py` rotates credentials and the registry can fail over between providers.
- **Compression.** Two layers: in-turn `StreamingContextScrubber` and between-turn `ContextCompressor` / `conversation_compression.py`. `trajectory_compressor.py` produces compressed traces for training.
- **Caching.** `agent/prompt_caching.py` applies Anthropic-style cache control points to long, stable prompt prefixes (skills, soul, env).
- **Delegation.** `tools/delegate_tool.py` spawns an isolated subagent — effectively a recursive instance of the conversation loop with its own context, returning a summary to the parent.

---

## 4. Provider Layer

`providers/` is a registry of model backends. Each adapter exposes a uniform "send messages, get response (with tool calls)" interface but internally translates to the native protocol.

```mermaid
flowchart LR
    LOOP[Conversation Loop] --> RP[runtime_provider<br/>+ credential_pool]
    RP -->|Anthropic-style| ANT[anthropic_adapter.py]
    RP -->|OpenAI-style| CCH[chat_completion_helpers.py]
    RP -->|Gemini native| GN[gemini_native_adapter.py]
    RP -->|Gemini CloudCode| GCC[gemini_cloudcode_adapter.py]
    RP -->|AWS Bedrock| BED[bedrock_adapter.py]
    RP -->|OpenAI Responses| COD[codex_responses_adapter.py]
    RP -->|Copilot ACP| CPL[copilot_acp_client.py]
    RP -->|Aux models| AUX[auxiliary_client.py]
    RP -->|Plugin| PLG[plugin_llm.py]

    ANT & CCH & GN & GCC & BED & COD --> NET[(HTTPS to model API)]
    CPL --> COPILOT[(GitHub Copilot)]
```

Cross-cutting provider concerns:

- `model_metadata.py` & `models_dev.py` — capability matrix (tools, vision, caching, context size, pricing).
- `usage_pricing.py`, `account_usage.py`, `nous_rate_guard.py`, `rate_limit_tracker.py` — cost & rate accounting.
- `prompt_builder.py` reads provider capabilities to shape system prompts (e.g. `GOOGLE_MODEL_OPERATIONAL_GUIDANCE`, `OPENAI_MODEL_EXECUTION_GUIDANCE`).
- `message_sanitization.py` normalises message shape before/after each provider call.
- `google_oauth.py`, `azure_identity_adapter.py`, `credential_persistence.py`, `credential_sources.py` — auth flows.

---

## 5. Tool Layer

Tools are registered in `tools/registry.py` and dispatched by `agent/tool_executor.py` via `agent/tool_dispatch_helpers.py`. Each tool is a Python module that declares a JSON schema and an executor function.

Major tool families:

| Family | Modules |
|--------|---------|
| Filesystem | `file_operations.py`, `file_tools.py`, `file_safety.py`, `file_state.py`, `patch_parser.py` |
| Shell / VM | `terminal_tool.py`, `process_registry.py`, `code_execution_tool.py`, `env_passthrough.py` |
| Browser | `browser_tool.py`, `browser_cdp_tool.py`, `browser_camofox.py`, `browser_supervisor.py`, `browser_dialog_tool.py` |
| Subagents | `delegate_tool.py`, `mixture_of_agents_tool.py` |
| Skills | `skills_tool.py`, `skill_manager_tool.py`, `skills_hub.py`, `skills_guard.py`, `skills_sync.py`, `skills_ast_audit.py` |
| Memory | `memory_tool.py`, `session_search_tool.py` |
| Messaging | `send_message_tool.py`, `discord_tool.py` |
| Kanban | `kanban_tools.py` (+ `hermes_cli/kanban*.py`) |
| MCP bridge | `mcp_tool.py`, `mcp_oauth.py`, `mcp_oauth_manager.py` |
| Web | `web_tools.py`, `x_search_tool.py`, `url_safety.py`, `website_policy.py` |
| Vision / media | `vision_tools.py`, `transcription_tools.py`, `tts_tool.py`, `video_generation_tool.py`, `neutts_synth.py`, `voice_mode.py` |
| Productivity | `todo_tool.py`, `cronjob_tools.py` |
| Auth / cloud | `microsoft_graph_auth.py`, `microsoft_graph_client.py`, `feishu_*`, `homeassistant_tool.py`, `yuanbao_tools.py` |
| Safety | `tool_guardrails.py` (in `agent/`), `threat_patterns.py`, `tirith_security.py`, `osv_check.py`, `approval.py` |

Tool execution path:

```mermaid
flowchart LR
    M[Model tool_call] --> D[tool_dispatch_helpers]
    D --> G[tool_guardrails<br/>+ approval]
    G -->|allowed| L[lazy_deps loader]
    L --> R[tool function]
    R --> O[tool_output_limits<br/>+ tool_result_storage]
    O --> S[(SessionDB / disk)]
    O --> M
    G -->|needs user| U[edit_approval / clarify_tool]
    U --> R
```

---

## 6. Skills & Self-Improvement Loop

Hermes ships an agent-curated learning loop:

1. **Skill pack discovery** (`tools/skills_hub.py`, `tools/skills_sync.py`) — local + remote agentskills.io packs.
2. **Skill invocation** (`tools/skills_tool.py`, `agent/skill_commands.py`, `agent/skill_preprocessing.py`) — skills are injected into the prompt as on-demand instructions.
3. **Curator** (`agent/curator.py`, `agent/curator_backup.py`, `hermes_cli/curator.py`) — after a turn, runs an LLM pass over the trajectory to:
   - extract durable user/project/feedback/reference memories,
   - propose new skills or edits to existing ones,
   - update SOUL / identity files.
4. **Memory storage** (`agent/memory_manager.py`, `agent/memory_provider.py`) — local FS + optional Honcho dialectic memory.
5. **Session search** (`tools/session_search_tool.py`) — FTS5 over `SessionDB` lets the agent recall its own past sessions.

```mermaid
flowchart LR
    T[Turn complete] --> CUR[Curator LLM pass]
    CUR --> MEM[Memory writes]
    CUR --> SK[Skill create / update]
    CUR --> SOUL[Soul / identity update]
    MEM --> NEXT[Next turn prompt]
    SK --> NEXT
    SOUL --> NEXT
```

---

## 7. Gateways and Frontends

`gateway/run.py` (~860 KB) is the long-running multiplatform chat process. `gateway/platform_registry.py` registers per-platform handlers under `gateway/platforms/`, with `channel_directory.py` mapping platform channels to Hermes sessions and `delivery.py` handling outbound messages.

```mermaid
flowchart LR
    USERS[(Users on chat<br/>platforms)] --> ADAPT[Per-platform<br/>adapters]
    ADAPT --> SESS[gateway/session.py]
    SESS --> LOOP[Conversation Loop]
    LOOP --> SESS
    SESS --> DELIV[gateway/delivery.py]
    DELIV --> USERS

    MIR[gateway/mirror.py] -. mirrors .- SESS
    PAIR[gateway/pairing.py] -. pairs accounts .- SESS
```

The TUI frontend lives in `tui_gateway/` and `hermes_cli/curses_ui.py` / `gateway.py` (CLI). The ACP frontend (`acp_adapter/server.py`) speaks the Agent Communication Protocol so IDEs/editors can drive Hermes the same way they drive other agents.

---

## 8. Cron & Background Automation

```mermaid
flowchart LR
    USR[hermes cron add ...] --> CFG[(cron jobs<br/>persisted)]
    SCH[cron/scheduler.py] --> JOBS[cron/jobs.py]
    SCH --> LOOP[Conversation Loop<br/>headless run]
    LOOP --> DELIV[gateway/delivery.py]
    DELIV --> USR2[(User on any platform)]
```

Cron jobs are described in natural language, scheduled by `cron/scheduler.py`, and dispatched into the same agent core. Results flow through the gateway delivery layer so unattended runs can DM the user on the platform of choice.

---

## 9. State and Data Stores

| Store | Purpose | Owner |
|------|---------|-------|
| `SessionDB` (SQLite + WAL + FTS5) | All turns, attachments, FTS over conversation history | `hermes_state.py` |
| Kanban DB | Task graph for planning & swarm work | `tools/kanban_tools.py`, `hermes_cli/kanban_db.py` |
| Skills index-cache | Resolved skills, AST audits, provenance | `skills/index-cache/`, `tools/skills_*.py` |
| Memory store | Curated memories, optionally Honcho | `agent/memory_manager.py`, `agent/memory_provider.py` |
| Trajectory store | Compressed trajectories for training | `trajectory_compressor.py`, `batch_runner.py`, `agent/trajectory.py` |
| Credentials | OAuth tokens, API keys, model creds | `agent/credential_*`, `tools/credential_files.py` |
| Process / VM registry | Long-lived terminals & browser supervisors | `tools/process_registry.py`, `tools/browser_supervisor.py` |
| Cron jobs | Schedule definitions | `cron/jobs.py` |

`hermes_state.py` is the central SQLite layer. It uses WAL mode with a fallback path (`apply_wal_with_fallback`) for filesystems that cannot support WAL.

---

## 10. End-to-end Data Flow (Single Turn)

```mermaid
flowchart TD
    A[User input<br/>text / voice / image / file] --> B{Frontend}
    B -->|TUI| C[hermes_cli/main.py]
    B -->|Chat| D[gateway/session.py]
    B -->|Editor| E[acp_adapter/server.py]
    B -->|Schedule| F[cron/scheduler.py]
    C & D & E & F --> G[Conversation Loop]

    G --> H[Memory + Skills + Soul<br/>prompt_builder.py]
    G --> I[SessionDB write<br/>user turn]
    H --> J[Provider adapter<br/>+ message_sanitization]
    J --> K[Model API]
    K --> J --> G

    G -->|tool_calls| L[Tool Executor<br/>+ Guardrails]
    L --> M[Tool: fs / shell / browser / web / delegate / mcp / ...]
    M --> N[Side effects:<br/>files, processes, network,<br/>chat platforms, MCP servers]
    M --> O[tool_result_storage]
    O --> G

    G -->|assistant text| P[Streaming display<br/>+ think_scrubber]
    P --> Q[Frontend renders to user]
    G --> R[SessionDB write<br/>assistant + tool turns]

    G --> S[Curator async]
    S --> T[(Memories)]
    S --> U[(Skills)]
    S --> V[(SOUL)]

    G -. context full .-> W[Context Compressor]
    W --> G
```

---

## 11. Plugin & Extension Model

- **Plugins** (`plugins/`, `hermes_cli/plugins*.py`) — externally distributed Python packages that can add commands, tools, providers, or platforms. `tools/managed_tool_gateway.py` lets a plugin expose tools without touching the registry directly.
- **MCP servers** — Hermes is both an MCP **client** (via `tools/mcp_tool.py`) and an MCP **server** (via `mcp_serve.py`), so it can plug into other agents and host external tools as first-class.
- **ACP** — `acp_adapter/server.py` lets IDEs talk to Hermes through the Agent Communication Protocol; `acp_registry/agent.json` is the discovery manifest.
- **Optional skills / MCPs** (`optional-skills/`, `optional-mcps/`) — opt-in extension surfaces.
- **Plugin LLMs** (`providers/plugin_llm.py`) — third-party model adapters can be loaded as plugins.

---

## 12. Research / Batch Pipelines

- `batch_runner.py` runs many trajectories in parallel for dataset generation.
- `trajectory_compressor.py` distills long trajectories into compact training examples.
- `mini_swe_runner.py` is a SWE-bench-style mini harness.
- `model_tools.py` exposes model-side helpers for evaluators.

These reuse the same core loop and tool layer, so research runs exercise the same code paths as interactive use.

---

## 13. Cross-cutting Concerns

- **Security** — `tools/tirith_security.py`, `tools/threat_patterns.py`, `tools/url_safety.py`, `tools/website_policy.py`, `agent/redact.py`, `agent/file_safety.py`, `tools/approval.py`, `tools/path_security.py`.
- **i18n** — `agent/i18n.py`, `locales/`.
- **Observability** — `agent/stream_diag.py`, `agent/shutdown_forensics.py` (in `gateway/`), `hermes_logging.py`, optional `optional-skills/observability/`.
- **Distribution** — `Dockerfile`, `docker-compose*.yml`, `nix/`, `flake.nix`, `packaging/`, `scripts/install.sh`, `scripts/install.ps1`.
- **Configuration** — `.env.example`, `cli-config.yaml.example`, `hermes_cli/config.py`, `hermes_cli/tools_config.py`, `gateway/config.py`.

---

## 14. Initial System Prompt

The system prompt is built once per session by `agent/system_prompt.py` (`build_system_prompt_parts` / `build_system_prompt`) and cached on `agent._cached_system_prompt`. It is only rebuilt after a context-compression event — keeping it byte-stable across turns is what keeps upstream prompt caches warm.

The prompt is composed of three ordered tiers, joined with `\n\n`:

| Tier | Contents | Source |
|------|----------|--------|
| **stable** | identity, tool guidance, computer-use guidance, Nous subscription block, tool-use enforcement + per-model operational guidance, skills prompt, Alibaba model-name workaround, environment hints, active-profile hint, platform hints | `agent/system_prompt.py` lines 83–253 |
| **context** | caller-supplied `system_message` + context files discovered under `TERMINAL_CWD` (AGENTS.md, .cursorrules, etc.) | `build_context_files_prompt` |
| **volatile** | memory snapshot, USER.md profile, external memory provider block, conversation-start date / session ID / model / provider | `agent/system_prompt.py` lines 274–312 |

### 14.1 Identity (the actual seed)

The identity line is the first block of the stable tier. It is loaded from `SOUL.md` if present (under `HERMES_HOME`, falling back to the default profile), otherwise from the hard-coded `DEFAULT_AGENT_IDENTITY` in `agent/prompt_builder.py:121`:

```
You are Hermes Agent, an intelligent AI assistant created by Nous Research.
You are helpful, knowledgeable, and direct. You assist users with a wide
range of tasks including answering questions, writing and editing code,
analyzing information, creative work, and executing actions via your tools.
You communicate clearly, admit uncertainty when appropriate, and prioritize
being genuinely useful over being verbose unless otherwise directed below.
Be targeted and efficient in your exploration and investigations.
```

The same string is also seeded into `HERMES_HOME/SOUL.md` on first run via `hermes_cli/default_soul.py` (`DEFAULT_SOUL_MD`). The `docker/SOUL.md` shipped with the container is empty by default, with comments illustrating how to override the persona (warm/playful, concise/technical, etc.).

### 14.2 Tool-aware behavioural guidance

Immediately after the identity, `system_prompt.py` injects guidance blocks that are conditional on which tools are loaded for this session:

| Block | Injected when | Source constant |
|-------|---------------|-----------------|
| `HERMES_AGENT_HELP_GUIDANCE` | always | `agent/prompt_builder.py` |
| `MEMORY_GUIDANCE` | `memory` tool present | `agent/prompt_builder.py` |
| `SESSION_SEARCH_GUIDANCE` | `session_search` tool present | `agent/prompt_builder.py` |
| `SKILLS_GUIDANCE` | `skill_manage` tool present | `agent/prompt_builder.py` |
| `KANBAN_GUIDANCE` (or worker-specific variant) | dispatcher spawned this process, or `kanban_show` is loaded | `agent/prompt_builder.py` |
| `COMPUTER_USE_GUIDANCE` | `computer_use` tool present | `agent/prompt_builder.py` |
| Nous subscription block | tools that hit Nous-billed endpoints are present | `run_agent.build_nous_subscription_prompt` |
| `TOOL_USE_ENFORCEMENT_GUIDANCE` | model matches `TOOL_USE_ENFORCEMENT_MODELS` (or `agent.tool_use_enforcement` overrides) | `agent/prompt_builder.py` |
| `GOOGLE_MODEL_OPERATIONAL_GUIDANCE` | model name contains `gemini` or `gemma` | `agent/prompt_builder.py` |
| `OPENAI_MODEL_EXECUTION_GUIDANCE` | model name contains `gpt`, `codex`, or `grok` | `agent/prompt_builder.py` |
| Active-profile hint | always (text varies for `default` vs. named profile) | inlined in `system_prompt.py` |
| Platform hint | `agent.platform` matches `PLATFORM_HINTS` or a plugin-provided platform | `agent/prompt_builder.py` + `gateway/platform_registry` |
| Environment hints (WSL, Termux, …) | detected at process start | `run_agent.build_environment_hints` |

### 14.3 Timestamp / session line

The last line of the volatile tier names the day, session, model, and provider — for example:

```
Conversation started: Thursday, May 28, 2026
Session ID: <session_id>           # only if agent.pass_session_id
Model: <provider>/<model>
Provider: <provider>
```

The date is intentionally **day-precision, not minute-precision** — minute-level timestamps would invalidate the prefix-cache KV on every rebuild boundary. The model can still query exact wall-clock time via tools if it actually needs it. (Credit: @iamfoz, PR #20451.)

### 14.4 What is *not* in the cached prompt

- `ephemeral_system_prompt` is injected at API-call time only and is deliberately excluded from `_cached_system_prompt`, so it cannot poison the cache.
- The tool-format trajectory preamble in `agent/agent_runtime_helpers.py:77` (the "function calling AI model … `<tool_call>` …" block) is **trajectory-only** — used when exporting training data, not at runtime. The live runtime relies on the provider's native tool-calling schema instead.

---

## 15. Reading Order for New Contributors

1. `hermes` → `hermes_cli/main.py` (command dispatch)
2. `run_agent.py` (top of the agent runtime)
3. `agent/conversation_loop.py` — `run_conversation` (the main loop)
4. `agent/prompt_builder.py` — how prompts get assembled
5. `agent/tool_executor.py` + `tools/registry.py` — how tools are called
6. `providers/runtime_provider.py` + one adapter (e.g. `anthropic_adapter.py`)
7. `agent/curator.py` + `agent/memory_manager.py` — the learning loop
8. `gateway/run.py` + `gateway/session.py` — how external chat platforms drive the core
9. `hermes_state.py` — the SQLite session layer

Everything else is either a frontend, a tool, a provider, or supporting infrastructure for these nine files.
