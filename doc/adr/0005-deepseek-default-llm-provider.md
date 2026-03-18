# ADR 0005 — DeepSeek as Default LLM Provider

## Status

Accepted

## Context

The application requires a capable LLM that can reliably perform multi-turn
function-calling (tool use) in a healthcare scheduling context. The evaluation
criteria were:

- Reliable tool-call support (function calling API)
- Cost — the app serves small-to-medium clinics where per-token cost matters
- Latency — acceptable for a chat interface over Facebook Messenger
- OpenAI-compatible API — to minimize integration effort given LangchainRb already
  supports `Langchain::LLM::OpenAI`

Providers evaluated (all wired up in `ApplicationAgent`):

| Provider  | Model                    | Notes                                    |
|-----------|--------------------------|------------------------------------------|
| DeepSeek  | `deepseek-chat`          | Best cost/quality ratio found in testing |
| OpenAI    | `gpt-4o-mini`            | Reliable but higher cost                 |
| MistralAI | `mistral-large-latest`   | Available alternative                    |
| Ollama    | `llama3.2`, `gemma3`     | Local; good for dev, slow for prod       |

## Decision

Use **DeepSeek** (`deepseek-chat`) as the default LLM via its OpenAI-compatible API
endpoint (`https://api.deepseek.com`). The integration reuses `Langchain::LLM::OpenAI`
with a custom `uri_base`, requiring no additional adapter code.

The active provider is controlled by the `llm` method in `ApplicationAgent` — a
one-line change switches the entire application to a different provider. Credentials
are read from `ENV['DEEPSEEK_API_KEY']` with a fallback to Rails encrypted credentials.

`ruby_llm` gem is also present as a secondary integration path for scenarios
requiring direct model access outside of LangchainRb.

## Consequences

**Positive**
- Significantly lower per-token cost compared to GPT-4o class models.
- OpenAI-compatible API means zero additional adapter code.
- Provider is swappable per-agent or globally without touching tool or instruction logic.

**Negative / Trade-offs**
- DeepSeek's API can be slower than OpenAI under load — noted in code comments as
  "each conversation seems to be slow."
- Dependency on a third-party API introduces availability risk; Ollama local models
  are documented as a fallback but require separate infrastructure (vLLM/Ollama server).
- VCR cassettes are tagged per-provider (`:deepseek`); switching the default provider
  requires re-recording all LLM integration test cassettes.
