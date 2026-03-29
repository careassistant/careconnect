# Calendar Domain -- Architecture

## TL;DR

The Calendar domain manages scheduling, queue management, and session tracking for a care services application. Its primary day-to-day function is a **walk-in queue system**: customers are queued to providers (or to the organization pool), moved into active sessions, and then finished -- all driven by an AI chat agent. The domain is **tenant-scoped** (lives in per-organization PostgreSQL schemas via Apartment) and centers on four models: `Calendar::Event` (the workhorse), `Calendar::WorkingHour`, `Calendar::Schedule`, and `Calendar::Attendee` (currently unused). Schedule availability, slot capacity, and booking conflict logic are handled by the `WorkingHourSchedule` concern, which is mixed into both `Provider::Profile` and `Organization`.

## Overview

### What problem this domain solves

Care Connect serves organizations (clinics, salons, service offices) where customers walk in, wait in a queue, get served by a provider, and leave. The Calendar domain models this entire lifecycle as a state machine on `Calendar::Event`:

```
tentative --> upcoming (queued/waiting) --> in_session --> occured (finished)
                  \--> cancelled
```

The domain also supports traditional time-based scheduling through `Calendar::Schedule` (iCal recurrence rules via IceCube) and capacity management through `Calendar::WorkingHour` (slot limits per hour block per weekday).

### Key abstractions

- **`Calendar::Event`** -- The central record. Represents both scheduled appointments and queue entries. Uses `acts_as_list` for queue ordering, `VectorEmbedding` for semantic search, and polymorphic `owner`/`customer` associations to connect providers and customers. Exposed to the LLM via two `to_string` formats: `:event` (for calendar views) and `:queue` (for queue/session views).

- **`Calendar::WorkingHour`** -- Defines availability windows per weekday for an owner (provider or organization). Each record is a single time block (opening hour to closing hour) on a specific weekday, with a `slots` capacity (default 30). Multiple records per weekday are supported and merged via `MultiRange`.

- **`Calendar::Schedule`** -- Stores iCal recurrence rules (`rrule` column) parsed by IceCube. Used primarily for holidays and schedule exceptions. Schedules with upcoming dates exclude their owner from availability queries.

- **`Calendar::Attendee`** -- A polymorphic join model between events and participants. Currently commented out in the `Event` model (`has_many :attendees`) and not actively used.

- **`WorkingHourSchedule` concern** -- The scheduling engine. Mixed into `Provider::Profile` and `Organization`, it defines the `has_many :events`, `has_many :working_hours`, and `has_many :schedules` associations along with rich collection proxy methods (`queue`, `list`, `booked`, `booked_slot_availability`, `slot_availability`). Contains two service objects: `AvailableSchedule` (checks if a datetime falls within working hours) and `BlockedSchedule` (checks if a datetime is already occupied by existing events).

- **`Calendar::ChatAgent`** -- An AI sub-agent (Mistral Large via `ruby_llm`) that exposes five tools for queue management. It is invoked by the supervisory `Assistant::ChatAI` through `Calendar::SubAgentTool`.

### Multi-tenancy

All four Calendar tables (`calendar_events`, `calendar_working_hours`, `calendar_schedules`, `calendar_attendees`) live in **tenant schemas**. They are accessed after switching to the organization's schema via `organization.switch { ... }` or `Organization.current`. The `Organization` model itself (public schema) also includes `WorkingHourSchedule`, so it can own events and working hours within its own tenant schema -- this is how "unassigned" queue entries work (queued to the org rather than a specific provider).

### i18n / locale conventions

The Calendar module includes `Translation` at the module level. AI agent prompts reference translated terms via `Customer.t(:term)`, `Provider.t(:term)`, `Calendar.t(:queue_id)`, etc. Locale keys live under `config/locales/care_connect/calendar/en.yml` with two scopes:
- `care_connect.calendar/event` -- event-level attribute labels
- `care_connect.calendar/event/queue` -- queue-specific status labels and field names

## Data Flow

### Queue Management (Primary Flow)

```
User (chat message)
  |
  v
Assistant::ChatAI (supervisor agent)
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

### Queue Tool -- Step by Step

1. **Entry**: User sends a chat message like "queue C23NQ" or "queue C23NQ to P5MX8".
2. **Routing**: `Assistant::ChatAI` identifies this as a Calendar action and calls `Calendar::SubAgentTool`, which delegates to `Calendar::ChatAgent`.
3. **Tool selection**: The LLM selects `Calendar::ChatAgent::Tools::Queue` and extracts `customer_code` and optional `pro_code`.
4. **Customer lookup**: `Customer::Record.browse.find_by!(code: customer_code)` -- raises `RecordNotFound` on failure.
5. **Owner resolution**: If `pro_code` is given, finds `Provider::Profile`; otherwise defaults to `Organization.current`.
6. **Duplicate check**: `find_customer_event(customer)` searches existing events for today across the org and all available providers.
7. **Event creation**: If no existing event, calls `owner.events.queue` which invokes `AvailableSchedule` to advance to the next working time, then `build(starts_at: datetime)`. The event is decorated with `queue_with_details(title:)` setting status to `:upcoming`.
8. **Validation**: `event.valid?(:queue)` runs queue-specific validations: schedule availability, booked slot availability (capacity check against `WorkingHour.slots`), and customer uniqueness (no duplicate queuing the same day).
9. **Persistence**: `event.save(context: :queue)` persists with `acts_as_list` positioning.
10. **Activity logging**: `event.create_activity(:queue, owner: account, recipient: to_owner)` records the action.
11. **Response**: Returns a TOON-formatted string with the queued event details and the updated waiting list.

### Start Session Tool -- Step by Step

1. Finds the event by `queue_id` (hashid).
2. Resolves the provider: specific `pro_code` or first idle available provider via `Provider::Profile.available_on(...).currently_idle.browse.first`.
3. Checks the provider is not already in session (rejects if `profile.events.status_in_session.any?`).
4. Updates the event: sets `owner` to the provider, `status` to `:in_session`, `starts_at` to now, title to the service description.
5. Validates with `:queue` context and saves.
6. Logs `:session_started` activity.

### Finish Session Tool -- Step by Step

1. Finds the event by `queue_id`.
2. Sets `ends_at` to now, recomputes `duration`, sets `status` to `:occured`.
3. Validates and saves.
4. Logs `:session_ended` activity.
5. Returns updated in-session and waiting lists.

## Code Examples

### Calendar::Event -- Status Enum and Queue Validation

From `app/domains/calendar/models/calendar/event.rb`:

```ruby
enum :status,
  {
    upcoming: 0, # NOTE:queued, checked in
    cancelled: 1,
    occured: 2,
    in_session: 3,
    tentative: 4 # NOTE: scheduled not yet checked in
  },
  prefix: true

validates :starts_at, comparison: {less_than_or_equal_to: -> { Time.zone.now.end_of_day }}, on: :queue
validate :verify_booked_slot_availability, on: [:queue]
validate :verify_customer_uniqueness, on: [:queue]
```

The `:queue` validation context is central to the domain. It enforces that queue entries happen today (not in the future), that the working hour slot capacity has not been exceeded, and that the same customer is not queued twice in one day.

### WorkingHourSchedule -- Events Collection Proxy with Queue and List

From `app/models/concerns/working_hour_schedule.rb`:

```ruby
has_many :events, class_name: "Calendar::Event", as: :owner, dependent: :destroy do
  # INFO: queueing happens today only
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

### AvailableSchedule -- Working Hours Evaluation with Holiday Support

From `app/models/concerns/working_hour_schedule/available_schedule.rb`:

```ruby
module WorkingHourSchedule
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
end
```

This service object bridges the `Calendar::WorkingHour` records (per-owner custom hours) with the `working_hours` gem's time calculation engine. If no custom working hours exist for the owner, it falls back to the global `WorkingHours::Config.working_hours` defined in `config/initializers/working_hours.rb`. Returns `Dry::Monads` `Success`/`Failure` results, which callers pattern-match against.

### Calendar::ChatAgent -- AI Agent with Locale-Aware Prompts

From `app/domains/calendar/ai_agents/calendar/chat_agent.rb`:

```ruby
module Calendar
  class ChatAgent < Assistant::BaseAgent
    include Tools

    CAPABILITIES = [
      "view waiting list (queued records for today)",
      "queue a #{Customer.t(:term)} to a #{Provider.t(:term)}",
      "start a session (requires queue ref and service; provider code optional)",
      "finish a session (requires queue ref)",
      "view in-session list"
    ].freeze

    model "mistral-large-latest", provider: :mistral, assume_model_exists: true

    instructions <<~PROMPT
      You are a Care Connect assistant helping an account user manage their queue and appointments.

      Code types — do NOT confuse them:
      - #{Customer.t(:code)} starts with "C" (e.g. C23NQ) — identifies a #{Customer.t(:term)}
      - #{Provider.t(:code)} starts with "P" (e.g. P5MX8) — identifies a #{Provider.t(:term)}
      - #{Calendar.t(:queue_id)} is an alphanumeric ref (e.g. D1QiD3) — identifies a queued event from the waiting list
      ...
    PROMPT
  end
end
```

The `CAPABILITIES` constant is reused by `Calendar::SubAgentTool` for its description, which the supervisory agent reads to decide routing. All human-facing terms (`Customer.t(:term)`, `Provider.t(:code)`, `Calendar.t(:queue_id)`) are resolved from locale YAML at class load time, making the agent prompt locale-aware.

### Queue Tool -- Full Execute Method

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

This shows the pattern shared by all Calendar tools: look up records by code/hashid, perform the operation, return a success string with TOON-formatted data or a failure message. The `find_customer_event` method (defined in `Base`) first checks the organization's events, then checks all available providers' events, preventing duplicate queue entries.

### ScheduleAvailability -- Provider Availability and Idle Status

From `app/models/concerns/working_hour_schedule/schedule_availability.rb`:

```ruby
module ClassMethods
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
end
```

`available_on` is a class-level scope on `Provider::Profile` that filters to providers who (a) have no upcoming schedule exceptions (holidays) covering the given datetime and (b) have working hours defined for that day. `currently_idle` further filters to providers with no active in-session events. These are chained by `StartSession` tool as `Provider::Profile.available_on(...).currently_idle.browse.first` for automatic provider assignment.
