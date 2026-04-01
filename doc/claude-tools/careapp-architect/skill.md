/skill-creator

I want to create a SKILL (not an agent) called software-architect.

This skill is the knowledge base for a Rails app that has a MIXED structure:
- Some domains are extracted into their own folders (e.g. app/domains/billing/)
- Some domains still follow standard Rails layout (app/models/, app/services/, app/jobs/)

The agent that uses this skill will need to handle both structures
when locating domain files.

---

## When to load this skill
Load automatically when:
- Reviewing a domain folder or codebase structure
- Writing or updating an ARCHITECTURE.md
- Evaluating domain boundaries, service objects, or data models
- Assessing production readiness or scale risks
- Identifying gaps or missing abstractions in a domain

---

## What the skill must teach Claude

### 1. How to locate a domain in a mixed Rails structure
- First check if app/domains/<name>/ exists — if yes, that is the domain root
- If not, look across app/models/, app/services/, app/jobs/, app/controllers/
  for files prefixed or namespaced with the domain name
- Never assume a domain is only in one place — it may be split

### 2. What a correctly implemented domain looks like
- Business rules live in one authoritative place, not scattered
- State transitions are explicit — invalid states must be impossible, not just unlikely
- External services (Stripe, Twilio, APIs) are accessed through adapters only
- Domain logic is testable in isolation — no DB, queue, or external API needed to unit test

### 3. Domain boundary violations — always flag these
- Controller calling an external API directly (Stripe, Twilio, HTTP)
- Business logic inside after_create, before_save, after_commit callbacks
- Job class that contains business logic instead of just delegating to a service
- Model querying another model's internal columns directly
- Service object doing more than one thing (charge card AND send email AND update record)

### 4. Missing domain concepts — patterns that signal a gap
| Pattern Found | Missing Concept |
|---|---|
| Boolean flags: is_paid, is_cancelled, is_refunded | Status enum with explicit transitions |
| Same conditional repeated across 3+ files | Policy object or domain method |
| Price/fee calculation in multiple places | PricingService or value object |
| Direct email/SMS calls scattered across models and jobs | Notifier service |
| `rescue Exception` or silent error swallowing | Explicit error boundary |
| No return contract on service objects | Result object (dry-monads or similar) |

### 5. Production concerns at high volume — flag by severity
🔴 Critical — will cause incidents:
- N+1 queries in any loop over associations
- Unbounded queries with no .limit or .find_each
- Synchronous external API calls inside the request cycle
- Background jobs without idempotency guards (unsafe to retry)
- Race conditions on shared resources with no locking

🟠 High — will degrade at scale:
- Missing DB indexes on foreign keys and WHERE/ORDER columns
- Jobs with no queue separation (bulk jobs competing with critical jobs)
- Missing counter_cache on frequently called .count associations

🟡 Medium — maintainability and boundary concerns:
- Domain boundary violations
- Missing abstractions (see table above)
- State machine with no audit trail

### 6. What ARCHITECTURE.md must contain for each domain
- **Purpose**: what business problem this domain solves
- **Folder structure**: where the domain files actually live (extracted or standard)
- **Models**: each model and its single responsibility
- **Service objects**: each service and what it exclusively owns
- **External dependencies**: what external systems are used and how they are wrapped
- **State machine**: all valid states and allowed transitions
- **Gaps identified**: missing abstractions, boundary violations found
- **Tech debt**: known shortcuts and their risk level
- **Production concerns**: scale risks with severity and recommended fix
- **Suggested refactor order**: prioritized by production risk first

### 7. Severity levels
| Level | Label | Meaning |
|---|---|---|
| 🔴 | Critical | Data loss, race condition, security, or will fail under load |
| 🟠 | High | Performance degradation at scale |
| 🟡 | Medium | Domain boundary or maintainability concern |
| 🔵 | Low | Missing abstraction, code smell, opportunity |
