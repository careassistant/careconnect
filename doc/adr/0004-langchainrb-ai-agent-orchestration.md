# ADR 0004 — LangchainRb for AI Agent Orchestration

## Status

Accepted

## Context

The application needs AI agents that can hold multi-turn conversations, call
application-defined tools (create/search records, manage queues, schedule events),
and work with multiple LLM providers interchangeably.

Building this from scratch against individual LLM APIs would tightly couple the
agents to one provider and require re-implementing message history management, tool
call serialization, and parallel tool execution for each new provider.

## Decision

Use **LangchainRb** (`langchainrb` gem) as the agent orchestration layer.

Each agent class inherits from `ApplicationAgent` (which inherits from
`ApplicationBase` using `Dry::Initializer`) and composes a `Langchain::Assistant`
with:
- A provider-agnostic `llm` instance (swappable via a single method override)
- An `instructions` string defining the agent's persona and allowed operations
- An array of `tools` — subclasses of `ApplicationTool` that wrap ActiveRecord
  operations and expose them to the LLM as function calls

```ruby
# Agent structure
class Provider::OperationAgent < ApplicationAgent
  option :conversation
  option :tools, default: -> { [...] }

  def llm    = llm_deepseek
  def instructions = "..."
end

# Tool structure
class Customer::ManagementTool < ApplicationTool
  def search_customer(name:) = ...
  def create_customer(...)   = ...
end
```

`parallel_tool_calls: false` is set on the assistant to ensure tools execute
sequentially, which is required because tools mutate shared ActiveRecord state.

## Consequences

**Positive**
- Provider switching (DeepSeek → OpenAI → Ollama → Mistral) requires changing one
  method; all message history, tool call routing, and retry logic stays the same.
- Tools are plain Ruby objects — easily unit-tested without an LLM.
- `Dry::Initializer` on `ApplicationBase` gives agents typed, documented options
  with defaults, making dependencies explicit.

**Negative / Trade-offs**
- LangchainRb is a young library; breaking changes between versions have occurred.
  The codebase pins to a specific version and re-records VCR cassettes on upgrade.
- `parallel_tool_calls: false` is a performance trade-off; sequential tool execution
  is safer but slower for agents that could theoretically parallelize lookups.
- The abstraction hides some provider-specific features (e.g. AWS Bedrock is noted
  as not working with the LangchainRb assistant interface).
