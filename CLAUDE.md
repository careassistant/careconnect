# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

---

## Development guideline
Follow a TDD approach leveraging rspec when you write rails code and jest when you write frontend, this way you can have a good feedback loop to check if your code is working.
Always verify that the spec covering the file that you changed are green, if not fix the failing specs.
Always use Context7 MCP when you need library/API documentation, code generation, setup or configuration steps without me having to explicitly ask.
Before recommending any gem constant, module, method, or Rails API, verify it exists — use Grep to search the installed gem source in ~/.rvm/gems or use Context7. Never state that a constant or method exists based on pattern recognition or naming conventions alone. If you cannot verify, say so explicitly before suggesting it.
Do not commit push automatically
Prefer symbols to strings for default values of parameters or constants holding hashes structures
Freeze constants values
Update the corresponding document of the domain you are making change if there is a documentation under docs
Run rubocop on changed files, and fix offenses if there are any

---

### SOLID Principles

Five design principles that make software more maintainable, flexible, and scalable.

#### Single Responsibility (SRP)
Each class should have only one reason to change, with one specific responsibility.
- Separate UI widgets from business logic
- Keep models focused on data operations only
- Isolate validation logic into dedicated validator classes
- Benefits: easier testing, clearer code purpose, simpler maintenance

#### Open/Closed (OCP)
Software entities should be open for extension but closed for modification.
- Use abstract classes and interfaces to define contracts
- Extend functionality by creating new implementations, not modifying existing code
- Example: Create `PaymentMethod` interface, then extend with `CreditCard`, `PayPal`, etc.
- Benefits: reduces bugs in existing code, safer to add features

#### Liskov Substitution (LSP)
Objects of a subclass must be substitutable for objects of their parent class.
- Subclasses should strengthen, not weaken, parent class behavior
- Don't throw exceptions in overridden methods that parent doesn't throw
- Example: If `Bird` has `move()`, all bird subclasses should implement valid movement
- Benefits: predictable behavior, safer inheritance hierarchies

#### Interface Segregation (ISP)
Clients shouldn't be forced to depend on interfaces they don't use.
- Create small, focused interfaces instead of large, monolithic ones
- Split `Worker` interface into `Workable`, `Eatable`, `Sleepable`
- Classes implement only the interfaces they need
- Benefits: more flexible code, easier to implement and test

#### Dependency Inversion (DIP)
Depend on abstractions, not concrete implementations.
- High-level modules shouldn't depend on low-level modules
- Use dependency injection to provide implementations
- Define abstract `DataSource`, inject `ApiClient` or `LocalDatabase`
- Benefits: easier testing with mocks, flexible architecture, decoupled code

---

### DRY Principle (Don't Repeat Yourself)

- Extract repeated UI patterns into reusable widgets
- Use Dart mixins to share functionality across classes
- Separate business logic from UI components
- Create utility functions for common operations
- Benefits: less code, easier maintenance, fewer bugs, better testing

---

### KISS Principle (Keep It Simple, Stupid)

- Use Flutter's built-in widgets instead of creating complex custom solutions
- Write self-explanatory code with clear variable/function names
- Avoid over-engineering simple problems
- Minimize external dependencies
- Break down complex widgets into smaller, manageable pieces
- Start simple, add complexity only when necessary

---

### YAGNI Principle (You Aren't Gonna Need It)

Don't implement functionality until it's actually needed.
- Resist the urge to build features "just in case" they might be useful later
- Focus on current requirements, not hypothetical future needs
- Don't create abstract layers for one implementation
- Avoid premature optimization before measuring performance
- Don't build configuration systems until you need configurability
- Wait for actual use cases before adding flexibility
- Benefits: less code to maintain, faster delivery, lower complexity, easier to change

---

### Summary

Following these principles results in:
- Maintainable, extendable code
- Fewer bugs and faster debugging
- Better team collaboration
- Professional quality standards

**Remember: Good code is simple, clear, and purposeful.**

---

---

## Commands

```sh
bin/dev               # Start development server (Rails + assets)
bin/rake              # Run all checks: spec, erb_lint, eslint, stylelint, rubocop
bin/rake -m           # Same checks in parallel (faster, interleaved output)
bin/rake fix          # Auto-correct lint issues
bundle exec good_job start  # Start background job processor
```

**Run a single test:**
```sh
bundle exec rspec spec/path/to/spec.rb
bundle exec rspec spec/path/to/spec.rb:42  # specific line
```

**VCR cassette management for LLM tests:**
```sh
# Rerecord all cassettes for a spec
RERECORD_CASSETTES=1 bundle exec rspec --tag=deepseek spec/ai_agents/provider/operation_agent_spec.rb

# Or add vcr: { tag: :rerecord } to a specific example, then remove after recording
```

**Deployment:**
```sh
bin/deploy.sh          # Deploy latest tag
bin/deploy.sh tag message  # Create new tag and deploy
kamal app logs -r web -f   # Tail web logs
```

## Architecture

### Multi-tenancy (Apartment gem)
The app uses `ros-apartment` for PostgreSQL schema-based multi-tenancy. Each `Organization` maps to a database schema via its `tenant_name`.

**Public (shared) models** — live in the `public` schema:
- `Account`, `Affiliation`, `Organization`, `Admin`, `Contact::Record`, `GoodJob::*`

**Tenant models** — scoped per organization:
- `Provider::Profile`, `Customer::Record`, `Calendar::*`, `Conversation::*`, `Patient::*`, `Practitioner::*`

Switch tenants with `organization.switch { ... }` or `organization.switch!`. In tests, the `acme-test-01` tenant is always active (set up in `spec/support/database_cleaner.rb`).

### Domain Models
```
Account (login) → has_many Affiliations → belongs_to Organization (tenant)
Organization (tenant) → has many Provider::Profiles, Customer::Records, Calendar::Events
Customer::Record — patients/clients (uuid PK, excluded from audited/public_activity due to uuid constraint)
Provider::Profile — care providers/practitioners
Calendar::Event — scheduling, queue management, attendees
Conversation::Record — chat sessions with AI assistant
```

### AI Agents (`app/domains/assistant/services/assistant/`)

v3 LLM-orchestrator architecture. v2 (state-machine agents) was removed in the v3 sunset. See `app/domains/assistant/ARCHITECTURE.md` for the full diagram.

- `Assistant::Orchestrator` — turn driver: classify (Mistral) → confirm gate → instantiate agent via `.find` → ask → post-process.
- `Assistant::OrchestratorAgent` — `RubyLLM::Agent` subclass driving DeepSeek v4 Pro (`assume_model_exists: true`). Per-turn dynamic `instructions do...end` + `tools do...end` blocks.
- `Assistant::Tools::*` — 14 atomic `RubyLLM::Tool` subclasses (9 read + 5 write).
  Reads: find_customer, find_provider, find_service, list_queue,
  list_available_providers, find_active_session, count_walk_ins_today,
  count_new_customers_today, orders_summary_today. Writes: create_customer,
  update_customer, queue_customer, start_queued_session, finish_session.
  Sessions flow through queue first — no direct walk-in tool. Reports
  ("how's today going?", "summary") are read-only; LLM composes the
  4 :report tools.
- `Assistant::CategoryClassifier` — Mistral structured output → :customer_ops | :session_ops | :report | :multi | :out_of_scope.
- `Assistant::ConfirmGate` — regex-anchored gate; `:open` only when prior turn set pending AND current user message is bare affirmative.
- `Assistant::SessionStore` — `ai_session.pending_action` writer (one-turn-sticky).
- `Assistant::SessionOrchestrator` — transactional walk-in session creator (reused from v2). `start!` and `finish!`.

Two LLM providers: Mistral Small (classifier), DeepSeek v4 Pro (orchestrator tool-use). Confirmation is regex-matched in `Assistant::ConfirmGate.affirmative?` — never LLM-decided. Orchestrator uses `OrchestratorAgent.find(chat.id, ...)` (not `.new`) to dodge a ruby_llm 1.14.1 tool-cache leak on re-instantiation.

**AI prompts use the `Translation` module** — attribute names in instructions come from `Customer.t(:full_name)`, `Provider.t(:term)`, etc., which look up locale keys under `care_connect.*` in YAML files. This makes prompts locale-aware.

### Key Concerns/Modules
- **`Translation`** — `t(attribute)` resolves locale strings through a hierarchy of `care_connect.*` keys; used in models and agents for i18n-aware field names
- **`ToStringAttributes`** — `to_s` and `to_string` DSL for defining context-specific string representations (`:ai`, `:event`, `:queue`); models call `to_string :ai, attributes: [...]` to define what's exposed to LLMs
- **`VectorEmbedding`** — auto-generates pgvector embeddings via local `informers` model before save; defines `embedding_attributes` class method
- **`CodeHashids`** — generates human-readable prefixed codes (e.g. `P-ABC`, `C-XYZ`) for records with `code_hashids_fields` DSL
- **`HasManyContacts`** — polymorphic contacts (email, phone, address, Facebook page, etc.) via `Contact::Record`

### Contact System
`Contact::Record` is a polymorphic model storing all contact info (email, phone, address, messenger IDs, etc.). Models include `HasManyContacts` and access contacts via helpers like `contacts.email`, `contacts.number`, `contacts.address`.

### Background Jobs (GoodJob)
Async jobs via `good_job` gem with PostgreSQL backend. Cron jobs configured in `config/recurring.yml`. Notable jobs:
- `Conversation::RecordArchiveJob` — archives expired conversations
- `Messenger::*` jobs — handles Facebook Messenger webhook processing asynchronously

### Facebook Messenger Integration
Webhook at `POST /webhooks/messenger/assistant`. Routes to different agents based on which Facebook Page received the message.

### Testing
- **RSpec** with FactoryBot, VCR (cassettes in `spec/cassettes/`), DatabaseCleaner
- LLM integration tests use VCR cassettes and are tagged (e.g., `:deepseek`, `type: :llm_chat`)
- The `llm_chat(message)` helper in `spec/support/llm_chat.rb` drives LLM conversation tests
- Use `:public_activity` metadata tag for tests that assert on `PublicActivity::Activity` records
- Use `queue_adapter: :good_job` metadata to test with real GoodJob adapter

```bash
# Single spec file
bundle exec rspec [spec_file]

# All specs
bundle exec rspec

# Reset test DB
RAILS_ENV=test bundle exec rails db:drop
RAILS_ENV=test bundle exec rails db:create
RAILS_ENV=test bundle exec rails db:schema:load
```

### Important Constraints
- Models with `uuid` primary keys (like `Customer::Record`) **cannot use** `public_activity` or `audited` directly — those gems require integer IDs. Use `Customer::Record` as the `subject` in associated audits/activities instead.
- `public_activity` and `audited` are safe to use on tenant models with integer PKs.

---

## Karpathy Coding Guidelines

Behavioral guidelines to reduce common LLM coding mistakes. Source: [multica-ai/andrej-karpathy-skills](https://github.com/multica-ai/andrej-karpathy-skills), derived from [Andrej Karpathy's observations](https://x.com/karpathy/status/2015883857489522876).

**Tradeoff:** These guidelines bias toward caution over speed. For trivial tasks, use judgment.

### 1. Think Before Coding

**Don't assume. Don't hide confusion. Surface tradeoffs.**

Before implementing:
- State your assumptions explicitly. If uncertain, ask.
- If multiple interpretations exist, present them - don't pick silently.
- If a simpler approach exists, say so. Push back when warranted.
- If something is unclear, stop. Name what's confusing. Ask.

### 2. Simplicity First

**Minimum code that solves the problem. Nothing speculative.**

- No features beyond what was asked.
- No abstractions for single-use code.
- No "flexibility" or "configurability" that wasn't requested.
- No error handling for impossible scenarios.
- If you write 200 lines and it could be 50, rewrite it.

Ask yourself: "Would a senior engineer say this is overcomplicated?" If yes, simplify.

### 3. Surgical Changes

**Touch only what you must. Clean up only your own mess.**

When editing existing code:
- Don't "improve" adjacent code, comments, or formatting.
- Don't refactor things that aren't broken.
- Match existing style, even if you'd do it differently.
- If you notice unrelated dead code, mention it - don't delete it.

When your changes create orphans:
- Remove imports/variables/functions that YOUR changes made unused.
- Don't remove pre-existing dead code unless asked.

The test: Every changed line should trace directly to the user's request.

### 4. Goal-Driven Execution

**Define success criteria. Loop until verified.**

Transform tasks into verifiable goals:
- "Add validation" → "Write tests for invalid inputs, then make them pass"
- "Fix the bug" → "Write a test that reproduces it, then make it pass"
- "Refactor X" → "Ensure tests pass before and after"

For multi-step tasks, state a brief plan:
```
1. [Step] → verify: [check]
2. [Step] → verify: [check]
3. [Step] → verify: [check]
```

Strong success criteria let you loop independently. Weak criteria ("make it work") require constant clarification.

---

**These guidelines are working if:** fewer unnecessary changes in diffs, fewer rewrites due to overcomplication, and clarifying questions come before implementation rather than after mistakes.
