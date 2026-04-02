# Review Mode Template

Use this structure when mode is **review**. Every section is required unless noted otherwise.

---

```markdown
# <Domain Name> — Architecture Review

## Purpose

One paragraph: what business problem this domain solves, who uses it, and why it exists.

## Folder Structure

Where the domain files live. State whether it's extracted (`app/domains/<name>/`) or standard Rails layout (scattered across `app/models/`, etc.).

List every file reviewed with its responsibility in one line:

| File | Responsibility |
|------|---------------|
| `app/domains/billing/models/invoice.rb` | Invoice lifecycle and state machine |
| `app/models/billing/payment.rb` | Payment recording and validation |

## Models

For each model:
- Its single responsibility
- Key associations (belongs_to, has_many)
- State machine (if any) — list statuses and transitions
- Key validations and scopes
- Flag if the model is doing too much (SRP violation)

## Service Objects

For each service:
- What it exclusively owns
- Input/output contract
- Flag if it does more than one thing

If no service objects exist, note this as a potential gap.

## External Dependencies

| External System | How Accessed | Wrapped? |
|----------------|-------------|----------|
| Stripe | `StripeAdapter` | Yes |
| Twilio | Direct `Twilio::REST::Client` call in controller | **No — violation** |

Flag any direct calls that bypass an abstraction layer.

## State Machines

For each stateful model:
- All valid states
- Allowed transitions (table format)
- Guard conditions
- Flag missing guards or reachable invalid states

```mermaid
stateDiagram-v2
    [*] --> draft
    draft --> active : activate
    active --> cancelled : cancel
```

## Gap Analysis

For each gap found, trace back to the code pattern that revealed it:

| Pattern Observed | Location | Missing Concept | Recommendation |
|-----------------|----------|-----------------|----------------|
| `is_paid` boolean + `is_refunded` boolean | `Invoice` model L23, L24 | Status enum with transitions | Extract status state machine |
| Price calc in `OrderController#create` AND `InvoiceService#generate` | controller L45, service L12 | Single pricing authority | Extract `PricingCalculator` |

If no gaps found, say so explicitly.

## Production Risk Report

Group by severity. Each finding must include:
- **Location**: file path and line number
- **Finding**: what the issue is
- **Failure scenario**: what happens at scale (Critical only)
- **Recommended fix**: specific, incremental change

### Critical

| Location | Finding | Failure Scenario | Fix |
|----------|---------|-----------------|-----|
| `app/models/order.rb:34` | `.each` on `line_items` without `.includes` | 1000 orders × N items = 10K queries per page load | Add `.includes(:line_items)` to the scope |

### High

| Location | Finding | Fix |
|----------|---------|-----|
| `commerce_orders` table | No index on `customer_id` | `add_index :commerce_orders, :customer_id` |

### Medium

| Location | Finding | Fix |
|----------|---------|-----|

### Low

| Location | Finding | Fix |
|----------|---------|-----|

If a severity level has no findings, state "None found."

## Suggested Refactor Plan

Numbered priority order. Priority is based on: production risk first, then data integrity, then maintainability.

| Priority | What | Why This Order | Risk of Change |
|----------|------|---------------|----------------|
| 1 | Add idempotency guard to `PaymentJob` | Critical: retries can double-charge | Low — add-only change |
| 2 | Add missing index on `customer_id` | High: full table scans on every lookup | Low — online index creation |
| 3 | Extract pricing logic to `PricingCalculator` | Medium: scattered business logic | Medium — requires updating callers |

## Tech Debt Log

| Shortcut | Why It Exists | Risk Level | Notes |
|----------|--------------|-----------|-------|
| Raw SQL in `ReportService` | Performance optimization for dashboard | Medium | Should use a materialized view |
| `skip_callbacks` in seed file | Seed performance | Low | Isolated to seeds, no runtime impact |

If no tech debt found, say so explicitly.
```
