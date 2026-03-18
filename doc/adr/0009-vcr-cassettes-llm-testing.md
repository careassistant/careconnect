# ADR 0009 — VCR Cassettes for LLM Integration Testing

## Status

Accepted

## Context

AI agents make real HTTP calls to LLM APIs during their operation. Integration
tests that exercise the full agent loop (user message → tool calls → response) are
the most valuable tests for verifying agent behavior. However, making live API calls
in tests has several problems:

- **Cost** — each test run incurs API charges.
- **Flakiness** — LLM responses are non-deterministic; tests would fail randomly.
- **Speed** — network round-trips slow the test suite significantly.
- **CI isolation** — CI environments should not require API credentials or network
  access to external services.

## Decision

Use **VCR** (`vcr` gem with `webmock`) to record and replay HTTP interactions for
LLM integration tests.

Cassettes are stored in `spec/cassettes/` (gitignored for sensitive data) and named
automatically by the RSpec example group hierarchy. Key configuration choices:

- `record: :once` in non-CI environments — records on first run, replays thereafter.
- `record: :none` in CI — cassettes must be committed; no live calls allowed.
- `match_requests_on: [:method, :uri, :body]` by default — body matching ensures
  the same prompt always hits the same cassette response.
- Sensitive headers (`Authorization`, `X-Api-Key`) are filtered before storage.

**Re-recording cassettes** when prompts or tools change:

```sh
# Re-record all cassettes for a spec (via env var)
RERECORD_CASSETTES=1 bundle exec rspec spec/ai_agents/provider/operation_agent_spec.rb

# Re-record a single example (via tag)
# Add vcr: { tag: :rerecord } to the example, run once, then remove the tag
```

LLM integration tests are tagged with the provider name (`:deepseek`) and
`type: :llm_chat`, making them easy to run selectively or exclude from fast
feedback loops.

## Consequences

**Positive**
- Deterministic, fast, and free to run after the initial recording.
- CI can run the full LLM test suite without API credentials.
- Cassettes serve as living documentation of the exact LLM interactions the agent
  produces for each scenario.

**Negative / Trade-offs**
- Cassettes must be re-recorded whenever agent instructions, tool signatures, or
  expected behavior changes — adding a manual step to the development workflow.
- Body-based request matching means minor prompt wording changes invalidate cassettes.
- Cassettes grow over time; committed cassette files add to repository size.
- The `RERECORD_CASSETTES` / `:rerecord` tag workflow must be documented and
  followed; forgetting to re-record after a change leads to tests passing against
  stale responses.
