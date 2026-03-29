# Calendar Domain -- Architecture

## TL;DR

The Calendar domain manages scheduling, queue management, and session tracking for a care services application. Its primary day-to-day function is a **walk-in queue system**: customers are queued to providers (or to the organization pool), moved into active sessions, and then finished -- all driven by an AI chat agent. The domain is **tenant-scoped** (lives in per-organization PostgreSQL schemas via Apartment) and centers on four models: `Calendar::Event` (the workhorse), `Calendar::WorkingHour`, `Calendar::Schedule`, and `Calendar::Attendee` (currently unused). Schedule availability, slot capacity, and booking conflict logic are handled by the `WorkingHourSchedule` concern, which is mixed into both `Provider::Profile` and `Organization`.

---

## Module Overview

### What problem this domain solves

Care Connect serves organizations (clinics, salons, service offices) where customers walk in, wait in a queue, get served by a provider, and leave. The Calendar domain models this entire lifecycle as a state machine on `Calendar::Event`:

```
tentative --> upcoming (queued/waiting) --> in_session --> occured (finished)
                  \--> cancelled
```

The domain also supports traditional time-based scheduling through `Calendar::Schedule` (iCal recurrence rules via IceCube) and capacity management through `Calendar::WorkingHour` (slot limits per hour block per weekday).

### Responsibilities

- **Queue management**: Enqueue customers to providers or the organization pool, with automatic positioning via `acts_as_list`.
- **Session lifecycle**: Transition events through statuses (upcoming, in_session, occured, cancelled) with timestamps and duration tracking.
- **Availability calculation**: Determine which providers are available on a given date/time, accounting for working hours, holidays, schedule exceptions, and active sessions.
- **Slot capacity enforcement**: Limit how many customers can be booked into a single working-hour block.
- **AI-driven operations**: Expose all queue operations as LLM tools through `Calendar::ChatAgent`, invoked by the supervisory `Assistant::ChatAI`.
- **Activity logging and auditing**: Record every queue action, session start, and session end via `public_activity` and `audited`.

### Boundaries

The Calendar domain does **not** own:
- Customer records (`Customer::Record` -- belongs to the Customer domain)
- Provider profiles (`Provider::Profile` -- belongs to the Provider domain)
- The supervisory AI routing logic (`Assistant::ChatAI` -- belongs to the Assistant domain)
- Organization management (`Organization` -- public schema model)

It **does** own all `calendar_*` database tables and the `WorkingHourSchedule` concern (which is mixed into models from other domains).

---

## Architecture Design

### Design Patterns

**Polymorphic ownership** -- `Calendar::Event`, `Calendar::WorkingHour`, and `Calendar::Schedule` all use a polymorphic `owner` association (`owner_type` + `owner_id`). This allows both `Provider::Profile` and `Organization` to own calendar records through the same interface. Events also have a polymorphic `customer` association pointing to `Customer::Record`.

**Concern-based association injection** -- The `WorkingHourSchedule` concern is included in both `Provider::Profile` and `Organization`. It declares `has_many :events`, `has_many :working_hours`, and `has_many :schedules` with rich collection proxy methods (`.queue`, `.list`, `.booked`, `.book`). This pattern keeps scheduling logic centralized while allowing any model to become a "calendar owner."

**Service objects with Dry::Monads** -- The two core scheduling checks (`AvailableSchedule` and `BlockedSchedule`) are plain Ruby service objects extending `ApplicationBase` (a dry-initializer class). They return `Success`/`Failure` monads that callers pattern-match against, keeping branching logic clean and explicit.

**Validation contexts** -- `Calendar::Event` uses Rails validation contexts (`:queue`, `:create_overlapping_event`) to apply different validation rules depending on the operation. Queue operations enforce slot limits and customer uniqueness; overlapping event creation skips these checks intentionally.

**AI tool pattern** -- Each queue operation is a standalone tool class under `Calendar::ChatAgent::Tools`, inheriting from a shared `Base` that provides helper methods (`find_customer_event`, `queue_list`, `updated_waiting_list`). Tools receive a `chat` reference for activity logging and return plain strings (success with TOON data or failure messages).

**Sub-agent delegation** -- `Calendar::SubAgentTool` acts as the bridge between the supervisory `Assistant::ChatAI` and the domain-specific `Calendar::ChatAgent`. It manages sub-agent lifecycle (find or create, reset on re-initialization) and forwards queries as natural language instructions.

### Key Gems and Libraries

| Gem / Library | Role |
|---|---|
| `working_hours` | Time calculation engine -- determines if a datetime falls within working hours, advances to next working time |
| `ice_cube` | iCal recurrence rule parsing for `Calendar::Schedule` |
| `acts_as_list` | Automatic queue positioning for `Calendar::Event` |
| `hashid-rails` | Short, human-friendly hashid codes for event references (queue IDs) |
| `multi_range` | Merging overlapping time ranges for working hour consolidation |
| `chronic` | Natural language date/time parsing for weekday resolution |
| `neighbor` (pgvector) | Vector similarity search on event embeddings |
| `informers` | Local embedding model (`intfloat/multilingual-e5-large`) for generating pgvector embeddings |
| `ruby_llm` | AI agent framework -- `Calendar::ChatAgent` extends `RubyLLM::Agent`, tools extend `RubyLLM::Tool` |
| `dry-monads` | `Success`/`Failure` result types used by `AvailableSchedule` and `BlockedSchedule` |
| `dry-initializer` | Option DSL for service objects (via `ApplicationBase`) |
| `audited` | Audit trail on events, schedules, and working hours |
| `public_activity` | Activity feed logging for queue, session start, and session end actions |

---

## Data Model

### Entity-Relationship Diagram

```
                       ┌─────────────────────────┐
                       │     Organization         │
                       │     (public schema)      │
                       │  includes                │
                       │  WorkingHourSchedule     │
                       └──────────┬───────────────┘
                                  │ owns (polymorphic)
            ┌─────────────────────┼─────────────────────┐
            │                     │                     │
            v                     v                     v
┌───────────────────┐ ┌───────────────────┐ ┌───────────────────┐
│ Calendar::Event   │ │Calendar::WorkingHr│ │Calendar::Schedule │
│                   │ │                   │ │                   │
│ owner (poly)    ◄─┤ │ owner (poly)      │ │ owner (poly)      │
│ customer (poly)   │ │ wday              │ │ rrule (iCal)      │
│ working_hour_id ──┼─┤ opening / closing │ │ occurrence        │
│ status (enum)     │ │ slots (default 30)│ │ status (enum)     │
│ starts_at/ends_at │ │ timezone          │ │ starts_at/ends_at │
│ position          │ └───────────────────┘ └───────────────────┘
│ list_date         │
│ embedding (vector)│         ┌─────────────────────────┐
│ title/description │         │   Provider::Profile     │
└───────┬───────────┘         │   (tenant schema)       │
        │                     │  includes               │
        │ customer (poly)     │  WorkingHourSchedule    │
        v                     └──────────┬──────────────┘
┌───────────────────┐                    │ owns (polymorphic)
│ Customer::Record  │                    │
│ (tenant, uuid PK) │        ┌───────────┼───────────┐
│                   │        │           │           │
│ has_many          │        v           v           v
│  :booked_events   │    Event    WorkingHour    Schedule
└───────────────────┘
```

### Table: `calendar_events`

The central table. Each row represents either a queue entry or a scheduled appointment.

| Column | Type | Description |
|---|---|---|
| `id` | `bigint` (PK) | Standard integer primary key |
| `owner_type` | `string` | Polymorphic: `"Provider::Profile"` or `"Organization"` |
| `owner_id` | `bigint` | The provider or organization that owns this event |
| `customer_type` | `string` | Polymorphic: `"Customer::Record"` |
| `customer_id` | `bigint` | The customer this event is for (optional) |
| `working_hour_id` | `bigint` | FK to `calendar_working_hours` -- assigned during queue validation |
| `status` | `integer` | Enum: 0=upcoming, 1=cancelled, 2=occured, 3=in_session, 4=tentative |
| `title` | `string` | Event title (auto-set to customer name on queue, service description on session start) |
| `description` | `text` | Optional description |
| `starts_at` | `datetime` | Event start time (reset to `now` on session start) |
| `ends_at` | `datetime` | Event end time (auto-calculated from duration; set to `now` on session finish) |
| `checkin_at` | `datetime` | Check-in timestamp (reserved, not currently used in queue flow) |
| `embedding` | `vector(1024)` | pgvector embedding for semantic search |
| `position` | `integer` | Queue position within the `acts_as_list` scope |
| `list_date` | `date` | Date used for queue grouping (set from `starts_at` on save) |

**Indexes**: `(owner_type, owner_id)`, `(customer_type, customer_id)`, `(starts_at, ends_at)`, `status`, `list_date`, `working_hour_id`, `embedding` (IVFFlat cosine).

**`acts_as_list` scope**: `[:owner_type, :owner_id, :list_date, :working_hour_id]` -- events are ordered per owner, per day, per working hour block.

### Table: `calendar_working_hours`

Defines availability windows. Each row is a single time block on a specific weekday.

| Column | Type | Description |
|---|---|---|
| `id` | `bigint` (PK) | Standard integer primary key |
| `owner_type` | `string` | Polymorphic owner |
| `owner_id` | `bigint` | The provider or organization |
| `wday` | `integer` | Day of week (0=Sunday through 6=Saturday, matching `Calendar::WDAY`) |
| `opening` | `integer` | Opening hour (e.g., 9 for 9:00 AM) |
| `closing` | `integer` | Closing hour (e.g., 17 for 5:00 PM) |
| `slots` | `integer` | Maximum concurrent events per hour block (default: 30) |
| `timezone` | `string` | IANA timezone (default: `"Asia/Manila"`) |

**Indexes**: `(owner_type, owner_id)`, `wday`, `opening`, `closing`.

Multiple rows per weekday are supported (e.g., morning and afternoon blocks). The `WorkingHour.to_string_schedules` class method merges them via `MultiRange` for display.

### Table: `calendar_schedules`

Stores schedule exceptions (holidays, leave days) as iCal recurrence rules.

| Column | Type | Description |
|---|---|---|
| `id` | `bigint` (PK) | Standard integer primary key |
| `owner_type` | `string` | Polymorphic owner |
| `owner_id` | `bigint` | The provider or organization |
| `status` | `integer` | Enum: 0=upcoming, 1=active, 2=cancelled, 3=occured |
| `occurrence` | `integer` | Enum: 0=recurring, 1=once (auto-set from rrule) |
| `title` | `string` | e.g., "Christmas day", "Vacation" |
| `description` | `text` | Optional description |
| `rrule` | `text` | iCal recurrence rule string, parsed by IceCube |
| `starts_at` | `datetime` | First occurrence (auto-set for terminating schedules) |
| `ends_at` | `datetime` | Last occurrence (auto-set for terminating schedules) |

**Indexes**: `(owner_type, owner_id)`, `status`, `occurrence`, `starts_at`, `ends_at`.

Schedules with `status_upcoming` and dates overlapping a query range cause their owner to be excluded from `available_on` queries.

### Table: `calendar_attendees`

A polymorphic join between events and participants. **Currently unused** -- the `has_many :attendees` association is commented out in `Calendar::Event`.

| Column | Type | Description |
|---|---|---|
| `id` | `bigint` (PK) | Standard integer primary key |
| `event_id` | `bigint` | FK to `calendar_events` |
| `participant_type` | `string` | Polymorphic participant |
| `participant_id` | `bigint` | The participant record |
| `role` | `string` | Participant role |

**Indexes**: `event_id`, `(participant_type, participant_id)`.

---

## Data Flow

### Queue Management (Primary Flow)

```
User (chat message)
  |
  v
Assistant::ChatAI (supervisory agent)
  |  routes via Calendar::SubAgentTool
  v
Calendar::ChatAgent (Mistral Large sub-agent)
  |  selects tool based on intent
  v
+---------------------------+
| Tool Layer                |
|  Queue                    |  --> creates/reassigns Calendar::Event
|  WaitingList              |  --> reads upcoming events for today
|  StartSession             |  --> transitions event to :in_session
|  FinishSession            |  --> transitions event to :occured
|  InSessionList            |  --> reads in_session events for today
+---------------------------+
  |
  v
WorkingHourSchedule concern (on Provider::Profile or Organization)
  |  .events.queue  --> AvailableSchedule --> WorkingHours gem
  |  .events.booked --> BlockedSchedule   --> conflict check
  |  .working_hours.slot_availability     --> capacity check
  v
Calendar::Event (persisted in tenant schema)
  |  acts_as_list ordering
  |  VectorEmbedding (pgvector, before_save)
  |  PublicActivity (activity log)
  |  Audited (audit trail)
  v
PostgreSQL (tenant schema: calendar_events table)
```

### Event Lifecycle -- State Transitions

```
                  Queue Tool
                     |
                     v
             ┌──────────────┐    StartSession Tool    ┌──────────────┐
             │   upcoming    │ ----------------------> │  in_session   │
             │  (waiting)    │                         │  (active)     │
             └──────┬───────┘                         └──────┬───────┘
                    │                                         │
                    │ (cancel)                    FinishSession Tool
                    v                                         │
             ┌──────────────┐                         ┌──────v───────┐
             │  cancelled    │                         │   occured    │
             │               │                         │  (finished)  │
             └──────────────┘                         └──────────────┘

tentative (scheduled, not yet checked in) -- reserved for future appointment flow
```

### Queue Tool -- Step by Step

1. **Entry**: User sends a chat message like "queue C23NQ" or "queue C23NQ to P5MX8".
2. **Routing**: `Assistant::ChatAI` identifies this as a Calendar action and calls `Calendar::SubAgentTool`, which delegates to `Calendar::ChatAgent`.
3. **Tool selection**: The LLM selects `Calendar::ChatAgent::Tools::Queue` and extracts `customer_code` and optional `pro_code`.
4. **Customer lookup**: `Customer::Record.browse.find_by!(code: customer_code)` -- raises `RecordNotFound` on failure.
5. **Owner resolution**: If `pro_code` is given, finds `Provider::Profile`; otherwise defaults to `Organization.current`.
6. **Duplicate check**: `find_customer_event(customer)` searches existing events for today across the org and all available providers. If the customer is already queued, the existing event is reassigned rather than duplicated.
7. **Event creation**: If no existing event, calls `owner.events.queue` which invokes `AvailableSchedule` to advance to the next working time, then `build(starts_at: datetime)`. The event is decorated with `queue_with_details(title:)` setting status to `:upcoming`.
8. **Validation**: `event.valid?(:queue)` runs queue-specific validations: schedule availability, booked slot availability (capacity check against `WorkingHour.slots`), and customer uniqueness (no duplicate queuing the same day).
9. **Persistence**: `event.save(context: :queue)` persists with `acts_as_list` positioning scoped to `[owner_type, owner_id, list_date, working_hour_id]`.
10. **Activity logging**: `event.create_activity(:queue, owner: account, recipient: to_owner)` records the action.
11. **Response**: Returns a TOON-formatted string with the queued event details and the updated waiting list.

### Start Session -- Step by Step

1. Finds the event by `queue_id` (hashid).
2. Resolves the provider: specific `pro_code` or first idle available provider via `Provider::Profile.available_on(...).currently_idle.browse.first`.
3. Checks the provider is not already in session (rejects if `profile.events.status_in_session.any?`).
4. Updates the event: sets `owner` to the provider, `status` to `:in_session`, `starts_at` to now, title to the service description.
5. Validates with `:queue` context and saves.
6. Logs `:session_started` activity.
7. Returns updated waiting list.

### Finish Session -- Step by Step

1. Finds the event by `queue_id`.
2. Sets `ends_at` to now, recomputes `duration`, sets `status` to `:occured`.
3. Validates and saves.
4. Logs `:session_ended` activity.
5. Returns updated in-session and waiting lists.

### Availability Check Flow

When `owner.events.queue` is called, the following chain determines the booking time:

```
owner.events.queue
  |
  v
AvailableSchedule.new(
  working_hours: owner.working_hours,
  timezone: owner.timezone,
  holidays: owner.schedules.on(today).map(&:upcoming_date)
).eval(wday: now.wday) { WorkingHours.advance_to_working_time(now) }
  |
  |  1. Query WorkingHour records for the current weekday
  |  2. If custom hours exist, build config from them; otherwise use global defaults
  |  3. Pass holidays as blocked dates to WorkingHours gem
  |  4. Execute block within WorkingHours::Config.with_config
  |
  v
WorkingHours.advance_to_working_time(now)
  |  Returns the current time if within working hours,
  |  or the next available working time otherwise
  v
owner.events.book(datetime)
  |  build(starts_at: datetime, duration: 1.hour)
  v
Calendar::Event (new, unsaved)
```

### Slot Capacity Check Flow

When `event.valid?(:queue)` triggers `verify_booked_slot_availability`:

```
owner.events.booked_slot_availability(starts_at)
  |
  v
owner.events.booked(starts_at)
  |
  v
BlockedSchedule.new(
  calendar_events: all.browse,
  max_future_date: owner.feature_flags.max_future_date,
  timezone: owner.timezone
).call(starts_at)
  |
  |  Pattern match on result:
  |
  |  Success[:busy_calendar_event, datetime, count, events]
  |    --> if any event is a slot (<=1hr), check working_hours.slot_availability
  |
  |  Success[:max_future_date] --> Failure (beyond booking horizon)
  |
  |  Failure[:free_calendar_event] or Failure[:no_calendar_event]
  |    --> check working_hours.slot_availability(datetime, 0)
  v
owner.working_hours.slot_availability(datetime, booked_count)
  |
  |  If working_hour.slots <= booked_count --> Failure[:scheduled_slot_limit]
  |  Otherwise --> Success[:scheduled_slot_available, datetime, working_hour]
  v
event.working_hour = working_hour  (assigned on success)
```

---

## Key Components

### Models

| Class | File | Responsibility |
|---|---|---|
| `Calendar::Event` | `app/domains/calendar/models/calendar/event.rb` | Central record for both queue entries and scheduled appointments. Manages status transitions, queue validation, duration calculation, and `acts_as_list` positioning. Includes `VectorEmbedding` for semantic search and exposes `:event` and `:queue` string representations for the AI layer. |
| `Calendar::WorkingHour` | `app/domains/calendar/models/calendar/working_hour.rb` | Defines per-weekday availability windows with slot capacity. Provides `available_on`, `default_for`, and `to_string_schedules` class methods. Converts to time ranges for `MultiRange` merging. |
| `Calendar::Schedule` | `app/domains/calendar/models/calendar/schedule.rb` | Stores iCal recurrence rules parsed by IceCube. Auto-detects `occurrence` (recurring vs once) and `status` (upcoming vs occured) on save. Used primarily for holidays and schedule exceptions that block availability. |
| `Calendar::Attendee` | `app/domains/calendar/models/calendar/attendee.rb` | Polymorphic join between events and participants. Currently unused -- reserved for future multi-participant event support. |

### Concerns

| Module | File | Responsibility |
|---|---|---|
| `WorkingHourSchedule` | `app/models/concerns/working_hour_schedule.rb` | The scheduling engine. Declares `has_many :events`, `:working_hours`, `:schedules` with rich collection proxy methods. Mixed into `Provider::Profile` and `Organization`. |
| `WorkingHourSchedule::ScheduleAvailability` | `app/models/concerns/working_hour_schedule/schedule_availability.rb` | Class-level scopes: `available_on(datetime:)` filters owners to those with working hours and no schedule exceptions; `currently_idle` filters to owners with no in-session events. |
| `WorkingHourSchedule::AvailableSchedule` | `app/models/concerns/working_hour_schedule/available_schedule.rb` | Service object that evaluates whether a datetime falls within working hours. Bridges per-owner `Calendar::WorkingHour` records with the `working_hours` gem engine. Returns `Dry::Monads` `Success`/`Failure`. |
| `WorkingHourSchedule::BlockedSchedule` | `app/models/concerns/working_hour_schedule/blocked_schedule.rb` | Service object that checks if a datetime is blocked by existing calendar events. Handles overlapping multi-day events via `MultiRange`. Enforces `max_future_date` from `FeatureFlags`. Returns `Dry::Monads` `Success`/`Failure`. |

### AI Agent Layer

| Class | File | Responsibility |
|---|---|---|
| `Calendar::ChatAgent` | `app/domains/calendar/ai_agents/calendar/chat_agent.rb` | Domain-specific AI sub-agent (Mistral Large). Defines LLM instructions for queue management with locale-aware terminology. Includes five tools via the `Tools` concern. |
| `Calendar::SubAgentTool` | `app/domains/calendar/ai_agents/calendar/sub_agent_tool.rb` | Bridge tool called by `Assistant::ChatAI` to delegate to `Calendar::ChatAgent`. Manages sub-agent lifecycle (find/create, reset). |
| `Calendar::ChatAgent::Tools::Base` | `app/domains/calendar/ai_agents/calendar/chat_agent/tools/base.rb` | Shared base class for all Calendar tools. Provides `find_customer_event`, `queue_list`, `updated_waiting_list`, `updated_in_session_list` helpers. |
| `Calendar::ChatAgent::Tools::Queue` | `app/domains/calendar/ai_agents/calendar/chat_agent/tools/queue.rb` | Queues a customer to a provider or the organization pool. Handles duplicate detection and reassignment. |
| `Calendar::ChatAgent::Tools::WaitingList` | `app/domains/calendar/ai_agents/calendar/chat_agent/tools/waiting_list.rb` | Lists today's queued (upcoming) events. Supports filtering by customer code or name. |
| `Calendar::ChatAgent::Tools::StartSession` | `app/domains/calendar/ai_agents/calendar/chat_agent/tools/start_session.rb` | Transitions a queued event to in-session. Resolves provider (specific or auto-assign idle). Prevents double-booking a provider. |
| `Calendar::ChatAgent::Tools::FinishSession` | `app/domains/calendar/ai_agents/calendar/chat_agent/tools/finish_session.rb` | Transitions an in-session event to occured (finished). Records `ends_at` and recomputes duration. |
| `Calendar::ChatAgent::Tools::InSessionList` | `app/domains/calendar/ai_agents/calendar/chat_agent/tools/in_session_list.rb` | Lists today's in-session events. Supports filtering by customer code or name. |

---

## Integration Points

### Provider Domain

`Provider::Profile` includes `WorkingHourSchedule`, giving each provider their own events, working hours, and schedules. The Calendar tools reference providers by their hashid code (prefixed with "P"). Key integration points:

- `Provider::Profile.available_on(datetime:)` -- scoped query that returns providers with working hours on the given day and no blocking schedule exceptions.
- `Provider::Profile.currently_idle` -- filters to providers not currently in session.
- `provider.events.queue` / `provider.events.list` -- collection proxy methods for queue operations.
- `provider.working_hours` -- used by `AvailableSchedule` to determine booking times.

### Customer Domain

`Customer::Record` has `has_many :booked_events, class_name: "Calendar::Event", as: :customer`. The Calendar tools reference customers by their hashid code (prefixed with "C"). Key integration points:

- `Customer::Record.browse.find_by!(code:)` -- lookup used by Queue, WaitingList, and InSessionList tools.
- `Customer::Record.browse.search_name(name)` -- full-text search used by WaitingList and InSessionList for name-based filtering.
- `customer.full_name` -- used to auto-populate event titles on queue.
- `customer.to_string_hash_event` -- TOON serialization displayed in queue list output.

### Assistant Domain (AI Agents)

The Calendar domain participates in a **supervisor-sub-agent architecture**:

1. `Assistant::ChatAI` (supervisor) receives all user messages.
2. It reads `Calendar::SubAgentTool`'s description (derived from `Calendar::ChatAgent::CAPABILITIES`) to decide routing.
3. `Calendar::SubAgentTool.execute(query:, query_state:)` finds or creates a `Calendar::ChatAgent` conversation and forwards the query.
4. The `Calendar::ChatAgent` selects one of its five tools and returns results as TOON-formatted strings.
5. Results flow back through the sub-agent tool to the supervisor, which presents them to the user.

The sub-agent maintains its own `Assistant::Chat` record (with `parent` pointing to the supervisor's chat) for conversation context.

### Organization (Multi-Tenancy)

`Organization` includes `WorkingHourSchedule`, making it a valid event owner. When a customer is queued without specifying a provider, the event is owned by `Organization.current`. This "org pool" pattern allows unassigned customers to be later reassigned to a specific provider during session start.

Default working hours are set up for the organization automatically via `after_commit :setup_default_working_hours, on: :create`, which calls `Calendar::WorkingHour.default_for(owner)` using the global `WorkingHours::Config.working_hours` as the template.

### Activity Logging

Every queue operation creates a `PublicActivity::Activity` record:
- `:queue` -- customer queued
- `:re_assigned` -- existing queue entry moved to different owner
- `:session_started` -- session begun
- `:session_ended` -- session finished

Activity records reference `owner` (the `Account` performing the action) and `recipient` (the `Provider::Profile` or `Organization`).

### Working Hours Gem

The global fallback configuration lives in `config/initializers/working_hours.rb`:
- **Development**: All days 00:00-23:59 (effectively unrestricted)
- **Production**: All days 08:00-20:00
- **Timezone**: `Asia/Manila`

Per-owner `Calendar::WorkingHour` records override this global config when present, via `AvailableSchedule.eval` which calls `WorkingHours::Config.with_config`.

---

## Code Examples

### Queuing a Customer via the Tool Layer

From `app/domains/calendar/ai_agents/calendar/chat_agent/tools/queue.rb`:

```ruby
def execute(customer_code:, pro_code: nil)
  customer = Customer::Record.browse.find_by!(code: customer_code)
  to_owner = Provider::Profile.find_by(code: pro_code) || Organization.current

  event = find_customer_event(customer)

  event ||= to_owner.events.queue.for(customer)
    .queue_with_details(
      title: Customer.t(:appointment, name: customer.full_name)
    )

  event.owner = to_owner
  activity = event.new_record? ? :queue : :re_assigned

  if event.valid?(:queue) && event.save(context: :queue)
    event.create_activity(activity, owner: @chat.account, recipient: to_owner)
    <<~SUCCESS
    Success:
    #{customer.full_name} queued
    #{event.to_string_toon_queue}
    #{updated_waiting_list}
    SUCCESS
  else
    "Failure: Invalid queue: #{event.errors.full_messages.to_sentence}"
  end
rescue ActiveRecord::RecordNotFound
  "Failure: #{Customer.t(:code)} #{customer_code} does not exists"
end
```

This demonstrates the standard Calendar tool pattern: lookup by code, perform the operation with validation context, log the activity, return TOON-formatted output or a failure message.

### WorkingHourSchedule -- Events Collection Proxy

From `app/models/concerns/working_hour_schedule.rb`:

```ruby
has_many :events, class_name: "Calendar::Event", as: :owner, dependent: :destroy do
  def queue
    owner = proxy_association.owner
    now   = Time.zone.now

    _, datetime = AvailableSchedule.new(
      working_hours: owner.working_hours,
      timezone: owner.timezone,
      holidays: owner.schedules.on(Time.zone.now.beginning_of_day).map(&:upcoming_date)
    ).eval(wday: now.wday) do
      WorkingHours.advance_to_working_time(Time.zone.now)
    end

    book(datetime || now)
  end

  def list(datetime: Time.zone.now, customer: nil)
    events = customer.present? ? where(customer: customer) : all

    events.where(list_date: (datetime || now).to_date)
      .where.not(working_hour_id: nil)
      .where.not(position: nil)
      .order(position: :asc)
  end
end
```

The `queue` method uses `AvailableSchedule` to find the next valid working time (respecting holidays and working hours), then builds an event at that time. The `list` method retrieves ordered queue entries for a given date, filtered to only those assigned to a working hour with a position.

### AvailableSchedule -- Working Hours Evaluation

From `app/models/concerns/working_hour_schedule/available_schedule.rb`:

```ruby
class AvailableSchedule < ApplicationBase
  option :working_hours
  option :holidays
  option :timezone

  def call(datetime)
    whour_records, in_working_hours = self.eval(wday: datetime.wday) { datetime.in_working_hours? }
    return Failure([:schedule_not_available, datetime]) unless in_working_hours

    working_hour = whour_records.find { |wh| wh.to_range.cover?(datetime.hour.hour) }
    Success([:schedule_available, datetime, working_hour])
  end

  def eval(wday: :all, &)
    whour_records = query_opening_hours(wday: wday)
    opening_hours = whour_records.any? ? config(whour_records) : WorkingHours::Config.working_hours
    [
      whour_records,
      WorkingHours::Config.with_config(
        working_hours: opening_hours,
        holidays: holidays,
        time_zone: timezone,
        &
      )
    ]
  end
end
```

This service object bridges per-owner `Calendar::WorkingHour` records with the `working_hours` gem's calculation engine. If no custom working hours exist, it falls back to the global config. The `eval` method is also called directly by the `queue` collection proxy for time advancement.

### Calendar::Event -- Queue Validation and Auto-Population

From `app/domains/calendar/models/calendar/event.rb`:

```ruby
before_validation do
  self.ends_at ||= starts_at + duration

  if new_record? && customer.present?
    self.title       ||= customer.full_name
    self.description ||= customer.full_name if title?
  end
end

before_save do
  self.list_date ||= starts_at.to_date
  self.status    ||= :upcoming if starts_at.future?
end

def verify_booked_slot_availability
  case owner.events.booked_slot_availability(starts_at)
  in Failure[:scheduled_slot_limit, _datetime, working_hour]
    errors.add(
      :starts_at,
      :slot_limit,
      count: working_hour.slots,
      hour_slot: working_hour.hours(format: "%-l%P").to_a.flatten.join(" - ")
    )

  in Failure(*)
    errors.add(:starts_at, :blocked)

  in Success[:scheduled_slot_available, datetime, working_hour]
    if working_hour.blank?
      errors.add(:working_hour, :unavailable, datetime: datetime)
    end
    self.working_hour = working_hour
  end
end
```

The `before_validation` callback auto-populates `ends_at`, `title`, and `description` from the customer. The `verify_booked_slot_availability` method uses pattern matching on the `Dry::Monads` result to assign the working hour or add specific validation errors.

### Provider Availability Scope

From `app/models/concerns/working_hour_schedule/schedule_availability.rb`:

```ruby
def available_on(datetime:)
  record_schedules = Calendar::Schedule.where(owner: all)

  upcoming_schedules = record_schedules.status_upcoming
    .where(starts_at: start_date..).or(record_schedules.where(ends_at: ..end_date))

  schedule_availability = if upcoming_schedules.empty?
                             all
                           else
                             where.not(id: upcoming_schedules.select(:owner_id))
                           end

  working_hour_schedules = Calendar::WorkingHour.where(owner: all).available_on(datetime: datetime)

  schedule_availability.where(id: working_hour_schedules.select(:owner_id))
end

def currently_idle
  now = Time.zone.now
  where.not(id: Calendar::Event.where(owner: all).on(now.beginning_of_day).status_in_session.select(:owner_id))
end
```

`available_on` chains two subquery filters: exclude providers with upcoming schedule exceptions, then include only those with working hours on the requested day. `currently_idle` further excludes providers with active in-session events. These are chained by the `StartSession` tool as `Provider::Profile.available_on(...).currently_idle.browse.first`.

### Calendar::ChatAgent -- Locale-Aware AI Instructions

From `app/domains/calendar/ai_agents/calendar/chat_agent.rb`:

```ruby
CAPABILITIES = [
  "view waiting list (queued records for today)",
  "queue a #{Customer.t(:term)} to a #{Provider.t(:term)}",
  "start a session (requires queue ref and service; provider code optional)",
  "finish a session (requires queue ref)",
  "view in-session list"
].freeze

instructions <<~PROMPT
  Code types — do NOT confuse them:
  - #{Customer.t(:code)} starts with "C" (e.g. C23NQ) — identifies a #{Customer.t(:term)}
  - #{Provider.t(:code)} starts with "P" (e.g. P5MX8) — identifies a #{Provider.t(:term)}
  - #{Calendar.t(:queue_id)} is an alphanumeric ref (e.g. D1QiD3) — identifies a queued event from the waiting list
PROMPT
```

The `CAPABILITIES` constant is reused by `Calendar::SubAgentTool` for its description, which the supervisory agent reads to decide routing. All human-facing terms are resolved from locale YAML at class load time via the `Translation` module, making the agent prompt locale-aware.

---

## Constraints and Edge Cases

### Multi-Tenancy

All four `calendar_*` tables live in **tenant schemas** only. They do not exist in the public schema. All Calendar queries must execute within a tenant context (`organization.switch { ... }` or after `Organization.current` is set). The `Organization` model itself is in the public schema but includes `WorkingHourSchedule`, so it can own calendar records within its own tenant schema -- this is the mechanism for the "organization pool" queue.

### UUID Primary Keys

`Customer::Record` uses a `uuid` primary key, while `Calendar::Event` uses a standard `bigint` primary key. The polymorphic `customer` association on `calendar_events` stores the UUID as a string in `customer_id` (via `customer_type` + `customer_id`). This works because the polymorphic association is type-aware, but it means `Calendar::Event` itself is safe to use with `audited` and `public_activity` (which require integer PKs), while `Customer::Record` is not.

### Queue-Only Validation

The `:queue` validation context enforces:
- `starts_at` must be today or earlier (`less_than_or_equal_to: Time.zone.now.end_of_day`)
- Slot capacity must not be exceeded for the working hour block
- The same customer cannot be queued twice on the same day

The `:create_overlapping_event` context intentionally skips all of these checks, allowing manual event creation that overlaps existing bookings.

### Slot Capacity (Default 30)

`Calendar::WorkingHour.slots` defaults to 30, meaning up to 30 customers can be queued into a single hour block before validation rejects further entries. This is a per-working-hour-record limit, not a per-provider limit -- if a provider has two working hour records for the same time block, each has its own slot count.

### Event Duration and Recomputation

`duration` is a virtual attribute (not persisted) that is:
- Set to `1.hour` (3600 seconds) for new records in `after_initialize`
- Recomputed from `(ends_at - starts_at).to_i` for existing records in `after_initialize`
- Explicitly nilled and recomputed in `FinishSession` to capture actual session time

### Working Hours Fallback

If a provider or organization has no `Calendar::WorkingHour` records, `AvailableSchedule.eval` falls back to the global `WorkingHours::Config.working_hours` defined in the initializer. In development this is 24/7; in production it is 08:00-20:00 daily. This means newly created providers without explicit working hours will inherit the global schedule.

### Hashid-Based Event References

`Calendar::Event` uses `hashid-rails` with a custom charset (`ABCDEFGHiJKLMNPoQRSTUVWXYZ1234567890`, min length 3) for its `queue_id` / `event_id`. The AI agent instructions explicitly distinguish between Customer codes (prefix "C"), Provider codes (prefix "P"), and Queue IDs (no prefix, alphanumeric) to prevent the LLM from confusing them.

### Attendee Model (Unused)

`Calendar::Attendee` exists in the database and as a model file, but the `has_many :attendees` association is commented out in `Calendar::Event`. It is reserved for potential future multi-participant scheduling but has no active code paths.
