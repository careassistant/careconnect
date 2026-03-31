# Document Mode Template

Use this structure when mode is **document**. This produces comprehensive technical documentation for a domain, aimed at onboarding a new engineer. Based on the format used by the Commerce and Calendar domain docs in this project.

Every section is required unless the domain doesn't have the relevant concept (e.g., skip State Machines if no stateful models exist). Note skipped sections with a brief explanation.

---

```markdown
# <Domain Name> — Architecture

## TL;DR

One dense paragraph summarizing:
- What this domain does (the business problem)
- The core lifecycle/flow (the happy path in one sentence)
- Key architectural decisions (what drives the design)
- Important technical constraints (currency, tenancy, etc.)

This paragraph should let someone understand the domain in 30 seconds.

## Domain Model Overview

Mermaid ERD showing all models in this domain and their relationships. Include relationships to models outside the domain (mark them clearly).

Rules:
- Show all associations with their Rails names (e.g., `has_many :line_items`)
- Include polymorphic associations with type noted
- Mark foreign keys
- Group domain-internal vs external models using comments

```mermaid
erDiagram
    Order ||--o{ OrderItem : "has_many :line_items"
    Order }o--|| Customer : "belongs_to :customer (polymorphic)"
    Order }o--o| Provider : "belongs_to :attendant (polymorphic)"
```

## Core Concepts

For each model in the domain, a subsection with:

### ModelName (`Namespace::ModelName`)

A paragraph explaining:
- What this model represents in business terms
- Its lifecycle (if stateful)
- Key behaviors and responsibilities
- How it relates to other models in the domain
- Important implementation details (e.g., computed vs stored fields, polymorphism)

## State Machines

Only include if the domain has stateful models.

Every stateful model MUST get its own subsection with a Mermaid state diagram, a transition table, and validation constraints. Do not describe some models in prose and others with diagrams — all stateful models get the same treatment. If a model's status is derived (computed from other data rather than explicitly transitioned), still document it but note the derivation mechanism.

For each stateful model:

### ModelName Statuses

Mermaid state diagram:

```mermaid
stateDiagram-v2
    [*] --> draft
    draft --> pending
    pending --> confirmed
    confirmed --> completed
    completed --> [*]
```

Transition table:

| From | Allowed Transitions |
|------|-------------------|
| `draft` | `pending`, `cancelled` |
| `pending` | `confirmed`, `cancelled` |

Validation constraints — what conditions must be met for each transition.

For derived statuses (e.g., computed from payment amounts), document:
- The derivation logic (what calculation determines the status)
- All possible values and their conditions
- Where the recalculation is triggered

## Key Architectural Patterns

For each concern, pattern, or significant design choice used in this domain:

### PatternName

Explain:
- What it does
- The DSL or API it provides
- How it works internally (mechanism)
- Why this approach was chosen
- Example usage

This section is critical for patterns unique to this app (e.g., `InvoiceIssuance`, `TransitionStatusTo`, `WorkingHourSchedule`). Don't document standard Rails patterns unless they're used in a non-obvious way.

## Data Flows

For each significant workflow in the domain, provide BOTH a Mermaid flowchart AND numbered prose steps. The diagram gives the quick visual overview; the prose explains the details.

### Flow N: Descriptive Name (e.g., "Order to Invoice to Commission")

Mermaid flowchart showing the happy path:

```mermaid
flowchart LR
    A[Trigger] --> B[Controller/Job]
    B --> C[ServiceObject]
    C --> D[(Database)]
    C --> E[SideEffect]
```

Then numbered steps with detail:

1. **Trigger** — what initiates this flow
2. **Step** — what happens, which model/service, what method
3. **Side effects** — what callbacks fire, what gets created
4. ...continue until the flow terminates

Include edge cases and idempotency guards after the happy path.

Every data flow section MUST include a Mermaid `flowchart` diagram. Prose-only flows are not acceptable — the diagram is the first thing a new engineer scans.

## Concurrency and Idempotency

Document every locking mechanism, idempotency guard, and race condition prevention used in this domain:

### GuardName

- What it protects against
- How it works (advisory lock, DB constraint, application check)
- Where it's implemented (file:line)

## Money and Currency

Only include if the domain handles monetary values.

- What gem/approach is used
- Default currency
- How amounts are stored (cents, precision)
- Signed amount conventions
- Table of monetized fields by model

## Examples

Code examples showing correct usage of this domain's key operations. At least:

### Example 1: Primary Happy Path

```ruby
# Complete working example with comments
```

### Example 2: Secondary Flow

```ruby
# Another common operation
```

### Example 3: Edge Case or Batch Operation

```ruby
# Something non-obvious
```

## Schema Reference

For each database table in this domain:

### `table_name`

| Column | Type | Notes |
|--------|------|-------|
| `id` | bigint | PK |
| `status` | string | Enum, default "draft", indexed |
| `amount_cents` / `_currency` | integer / string | Monetized |

Include PostgreSQL sequences, partial indexes, and composite indexes.

## Testing Approach

### Spec Coverage

| Spec File | Status | Coverage |
|-----------|--------|----------|
| `spec/models/domain/model_spec.rb` | Active | What's tested |
| `spec/models/domain/other_spec.rb` | Pending | What needs tests |

### Factory Patterns

List available factories and their key traits for this domain.

## Gotchas and Non-obvious Behaviour

Bullet list of things that would surprise a new engineer:
- Edge cases
- Historical decisions and why they were made
- Traps to avoid
- Implicit dependencies between models
```
