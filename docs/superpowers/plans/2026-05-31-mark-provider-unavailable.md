# Mark Provider Unavailable — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add an `attendance_ops` tool that marks a provider absent/sick/emergency-leave for a day — they stop receiving customers and forfeit the daily commission guarantee — recorded as a `Calendar::Schedule`, plus the `available_on` correctness fix and a schedule-expiry cron it depends on.

**Architecture:** Unavailability is a single-day `Calendar::Schedule` (`once`, end-of-day anchored, `status: active`, reason in `title`). Availability flows through `Profile.available_on`, which is fixed to status-gate both date branches; a nightly `Calendar::ExpireSchedulesJob` flips past schedules to `occured` so they stop blocking. Enforcement is at three tool gates; the guarantee reconciliation skips unavailable providers. Wired into the existing `:attendance_ops` category, with DispatchAgent/ActorAgent prompt updates.

**Tech Stack:** Rails 8, RSpec + FactoryBot, money-rails, ros-apartment (multi-tenant), GoodJob (recurring), RubyLLM (Assistant v3), IceCube (schedule RRULEs).

**Spec:** `docs/superpowers/specs/2026-05-31-mark-provider-unavailable-design.md`

**Conventions:**
- Prefix every Ruby/Rails/bundler command with `with-rvm` (RVM is not auto-sourced). If absent from PATH, use `~/bin/with-rvm <cmd>`.
- Single spec: `with-rvm bundle exec rspec <path>`. Tests run inside the `acme-test-01` tenant automatically.
- Commit per task with a gitmoji message; do NOT add any "Co-Authored-By" trailer.
- Run `with-rvm bundle exec rubocop <changed files>` before each commit and fix offenses on lines you authored (leave pre-existing offenses on untouched lines).
- Provider factory requires a **two-word** name (last-name validation) — use names like `"Avail One"`.

---

## File Structure

**Create:**
- `app/domains/assistant/services/tools/mark_provider_unavailable.rb` — the tool.
- `app/domains/calendar/jobs/expire_schedules_job.rb` — `Calendar::ExpireSchedulesJob`.
- `spec/domains/assistant/tools/mark_provider_unavailable_spec.rb`
- `spec/jobs/calendar/expire_schedules_job_spec.rb`

**Modify:**
- `app/domains/calendar/models/schedule.rb` — `ABSENCE_TITLES`, `blocking` scope, `mark_unavailable!`; remove the `schedule.rb:7` TODO comment.
- `app/models/concerns/working_hour_schedule/schedule_availability.rb` — status-gate `available_on`.
- `app/domains/provider/models/profile.rb` — `unavailable_on?`.
- `app/domains/assistant/services/tools/list_available_providers.rb` — intersect `available_on`.
- `app/domains/assistant/services/tools/queue_customer.rb` — reject unavailable provider.
- `app/domains/assistant/services/tools/transfer_customer.rb` — reject unavailable target.
- `app/domains/commerce/services/guarantee_reconciliation.rb` — skip `unavailable_on?`.
- `app/domains/assistant/services/tool_registry.rb` — register the tool.
- `app/domains/assistant/services/category_classifier.rb` — broaden the attendance_ops prompt bullet.
- `app/domains/assistant/services/category_centroids.rb` — add unavailable example phrasings.
- `app/domains/assistant/services/dispatch_agent.rb` + `actor_agent.rb` — prompt updates.
- `config/recurring.yml` — schedule the expiry cron.
- `app/domains/calendar/ARCHITECTURE.md` (if present), `app/domains/assistant/ARCHITECTURE.md`, `app/domains/commerce/ARCHITECTURE.md` — docs.
- Existing specs needing count/assertion updates: `spec/models/calendar/schedule_spec.rb`, `spec/models/concerns/working_hour_schedule_spec.rb`, `spec/domains/assistant/tool_registry_spec.rb`, and any assistant spec asserting tool counts/categories.

---

## Task 1: `available_on` fix + `Calendar::Schedule.blocking` scope

**Files:**
- Modify: `app/domains/calendar/models/schedule.rb`, `app/models/concerns/working_hour_schedule/schedule_availability.rb`
- Test: `spec/models/concerns/working_hour_schedule_spec.rb`

- [ ] **Step 1: Write the failing tests**

Add to `spec/models/concerns/working_hour_schedule_spec.rb` (inside the top-level describe; add `require "rails_helper"` only if the file lacks it):

```ruby
describe "Profile.available_on with absence schedules" do
  # Builds an end-of-day, single-occurrence schedule for `provider` on `date`.
  def absence!(provider, date, status: :active)
    ical = IceCube::Schedule.new(date.in_time_zone.end_of_day) { |s|
      s.add_recurrence_rule(IceCube::Rule.daily.count(1))
    }.to_ical
    s = provider.schedules.build(title: "Sick", rrule: ical, status: status)
    s.save!
    s
  end

  let(:today) { Time.zone.now }

  it "includes a provider with no schedule" do
    p = create(:provider_profile, name: "Avail One")
    expect(Provider::Profile.where(id: p.id).available_on(datetime: today.all_day)).to include(p)
  end

  it "excludes a provider who is absent today (active)" do
    p = create(:provider_profile, name: "Avail Two")
    absence!(p, Date.current)
    expect(Provider::Profile.where(id: p.id).available_on(datetime: today.all_day)).not_to include(p)
  end

  it "does NOT exclude a provider whose only absence is past and occured" do
    p = create(:provider_profile, name: "Avail Three")
    s = absence!(p, 7.days.ago.to_date)
    s.update_column(:status, Calendar::Schedule.statuses[:occured])
    expect(Provider::Profile.where(id: p.id).available_on(datetime: today.all_day)).to include(p)
  end
end
```

- [ ] **Step 2: Run to verify failure**

Run: `with-rvm bundle exec rspec spec/models/concerns/working_hour_schedule_spec.rb`
Expected: the "past and occured" example FAILS (provider wrongly excluded), and `.blocking` is undefined.

- [ ] **Step 3: Add the `blocking` scope**

In `app/domains/calendar/models/schedule.rb`, add with the other scopes (after `scope :on, ...`):

```ruby
scope :blocking, -> { where(status: %i[upcoming active]) }
```

- [ ] **Step 4: Status-gate `available_on`**

In `app/models/concerns/working_hour_schedule/schedule_availability.rb`, replace the `upcoming_schedules` assignment:

```ruby
# before
upcoming_schedules = record_schedules.status_upcoming
  .where(starts_at: start_date..).or(record_schedules.where(ends_at: ..end_date))

# after
blocking_schedules = record_schedules.blocking
upcoming_schedules = blocking_schedules.where(starts_at: start_date..)
  .or(blocking_schedules.where(ends_at: ..end_date))
```

(`record_schedules` is already `Calendar::Schedule.where(owner: all)`, so `.blocking` chains onto it.)

- [ ] **Step 5: Run to verify pass**

Run: `with-rvm bundle exec rspec spec/models/concerns/working_hour_schedule_spec.rb`
Expected: PASS. Also run `with-rvm bundle exec rspec spec/models/calendar/schedule_spec.rb` to confirm no regression.

- [ ] **Step 6: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/domains/calendar/models/schedule.rb app/models/concerns/working_hour_schedule/schedule_availability.rb spec/models/concerns/working_hour_schedule_spec.rb
git add app/domains/calendar/models/schedule.rb app/models/concerns/working_hour_schedule/schedule_availability.rb spec/models/concerns/working_hour_schedule_spec.rb
git commit -m "🐛 Status-gate Profile.available_on so past schedules stop blocking"
```

---

## Task 2: `Calendar::Schedule.mark_unavailable!` + `ABSENCE_TITLES`

**Files:**
- Modify: `app/domains/calendar/models/schedule.rb`
- Test: `spec/models/calendar/schedule_spec.rb`

- [ ] **Step 1: Write the failing tests**

Add to `spec/models/calendar/schedule_spec.rb`:

```ruby
describe ".mark_unavailable!" do
  let(:provider) { create(:provider_profile, name: "Sched Prov") }

  it "creates a once, end-of-day, active absence schedule titled by reason" do
    s = described_class.mark_unavailable!(provider: provider, reason: :sick, date: Date.new(2026, 5, 31))

    expect(s).to be_persisted
    expect(s.owner).to eq(provider)
    expect(s.title).to eq("Sick")
    expect(s.occurrence).to eq("once")
    expect(s.status).to eq("active")
    expect(s.starts_at.to_date).to eq(Date.new(2026, 5, 31))
    expect(s.ends_at.hour).to eq(23) # end-of-day anchor
  end

  it "maps each reason to its title" do
    %i[absent sick emergency_leave].each do |reason|
      s = described_class.mark_unavailable!(provider: create(:provider_profile, name: "P #{reason}"), reason: reason)
      expect(s.title).to eq(described_class::ABSENCE_TITLES[reason])
    end
  end

  it "is idempotent for the same provider, reason, and date" do
    described_class.mark_unavailable!(provider: provider, reason: :sick, date: Date.new(2026, 5, 31))
    expect {
      described_class.mark_unavailable!(provider: provider, reason: :sick, date: Date.new(2026, 5, 31))
    }.not_to change { provider.schedules.where(title: "Sick").count }
  end

  it "raises on an unknown reason" do
    expect { described_class.mark_unavailable!(provider: provider, reason: :vacation) }.to raise_error(KeyError)
  end
end
```

- [ ] **Step 2: Run to verify failure**

Run: `with-rvm bundle exec rspec spec/models/calendar/schedule_spec.rb`
Expected: FAIL — `ABSENCE_TITLES` / `mark_unavailable!` undefined.

- [ ] **Step 3: Implement the constant + builder**

In `app/domains/calendar/models/schedule.rb`, add the constant near the top of the class body (after the enums is fine):

```ruby
ABSENCE_TITLES = {
  absent: "Absent",
  sick: "Sick",
  emergency_leave: "Emergency Leave"
}.freeze
```

Add the class method (with the other `self.` methods / public methods):

```ruby
# Records an all-day, single-occurrence absence for the provider on `date`.
# End-of-day anchor keeps status :active for the whole day (set_status would
# flip a beginning-of-day occurrence to :occured immediately). Idempotent per
# owner + title + date.
def self.mark_unavailable!(provider:, reason:, date: Date.current)
  title  = ABSENCE_TITLES.fetch(reason.to_sym)
  anchor = date.in_time_zone.end_of_day
  ical   = IceCube::Schedule.new(anchor) { |s| s.add_recurrence_rule(IceCube::Rule.daily.count(1)) }.to_ical

  schedule = provider.schedules.where(title: title).where(starts_at: date.all_day).first ||
             provider.schedules.build
  schedule.assign_attributes(title: title, rrule: ical, status: :active)
  schedule.save!
  schedule
end
```

- [ ] **Step 4: Run to verify pass**

Run: `with-rvm bundle exec rspec spec/models/calendar/schedule_spec.rb`
Expected: PASS.

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/domains/calendar/models/schedule.rb spec/models/calendar/schedule_spec.rb
git add app/domains/calendar/models/schedule.rb spec/models/calendar/schedule_spec.rb
git commit -m "✨ Add Calendar::Schedule.mark_unavailable! absence builder"
```

---

## Task 3: `Provider::Profile#unavailable_on?`

**Files:**
- Modify: `app/domains/provider/models/profile.rb`
- Test: `spec/models/provider/profile_spec.rb`

- [ ] **Step 1: Write the failing tests**

Add to `spec/models/provider/profile_spec.rb`:

```ruby
describe "#unavailable_on?" do
  let(:provider) { create(:provider_profile, name: "Unavail Prov") }

  it "is false with no absence" do
    expect(provider.unavailable_on?(Date.current)).to be(false)
  end

  it "is true after being marked unavailable that day" do
    Calendar::Schedule.mark_unavailable!(provider: provider, reason: :absent, date: Date.current)
    expect(provider.unavailable_on?(Date.current)).to be(true)
  end

  it "is false for a different day" do
    Calendar::Schedule.mark_unavailable!(provider: provider, reason: :absent, date: Date.current)
    expect(provider.unavailable_on?(Date.current + 1)).to be(false)
  end

  it "remains true even after the schedule status normalizes (status-agnostic, by date)" do
    s = Calendar::Schedule.mark_unavailable!(provider: provider, reason: :sick, date: Date.current)
    s.update_column(:status, Calendar::Schedule.statuses[:occured])
    expect(provider.unavailable_on?(Date.current)).to be(true)
  end
end
```

- [ ] **Step 2: Run to verify failure**

Run: `with-rvm bundle exec rspec spec/models/provider/profile_spec.rb -e unavailable_on`
Expected: FAIL — `unavailable_on?` undefined.

- [ ] **Step 3: Implement**

In `app/domains/provider/models/profile.rb`, add a public method near `late_on?`:

```ruby
def unavailable_on?(date)
  schedules.where(title: Calendar::Schedule::ABSENCE_TITLES.values)
           .where(starts_at: date.all_day)
           .exists?
end
```

- [ ] **Step 4: Run to verify pass**

Run: `with-rvm bundle exec rspec spec/models/provider/profile_spec.rb -e unavailable_on`
Expected: PASS.

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/domains/provider/models/profile.rb spec/models/provider/profile_spec.rb
git add app/domains/provider/models/profile.rb spec/models/provider/profile_spec.rb
git commit -m "✨ Add Provider::Profile#unavailable_on? predicate"
```

---

## Task 4: `Assistant::Tools::MarkProviderUnavailable`

**Files:**
- Create: `app/domains/assistant/services/tools/mark_provider_unavailable.rb`
- Test: `spec/domains/assistant/tools/mark_provider_unavailable_spec.rb`

- [ ] **Step 1: Write the failing spec**

Create `spec/domains/assistant/tools/mark_provider_unavailable_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::MarkProviderUnavailable do
  subject(:tool) { described_class.new }

  it "is a non-trusted write tool" do
    expect(described_class.read?).to be(false)
    expect(described_class.write?).to be(true)
    expect(described_class.trusted?).to be(false)
  end

  it "marks the matched provider unavailable today and returns a summary" do
    provider = create(:provider_profile, name: "Jane Doe")

    result = tool.execute(query: "Jane", reason: "sick")

    expect(provider.reload.unavailable_on?(Date.current)).to be(true)
    expect(result[:provider]).to eq(provider.code)
    expect(result[:reason]).to eq("sick")
    expect(result[:date]).to eq(Date.current.iso8601)
    expect(result[:summary]).to include("Jane Doe")
  end

  it "accepts each reason and an explicit ISO date" do
    provider = create(:provider_profile, name: "Pedro Cruz")
    tool.execute(query: "Pedro", reason: "emergency_leave", date: "2026-05-20")
    expect(provider.unavailable_on?(Date.new(2026, 5, 20))).to be(true)
  end

  it "rejects an unknown reason" do
    create(:provider_profile, name: "Maria Santos")
    result = tool.execute(query: "Maria", reason: "vacation")
    expect(result[:error]).to eq("invalid_reason")
    expect(result[:allowed]).to include("absent", "sick", "emergency_leave")
  end

  it "returns no_matches when no provider matches" do
    expect(tool.execute(query: "Nonexistent ZZZ", reason: "absent")).to eq({error: "no_matches"})
  end

  it "returns invalid_date for an unparseable date" do
    create(:provider_profile, name: "Liza Reyes")
    result = tool.execute(query: "Liza", reason: "absent", date: "not-a-date")
    expect(result[:error]).to eq("invalid_date")
  end
end
```

- [ ] **Step 2: Run to verify failure**

Run: `with-rvm bundle exec rspec spec/domains/assistant/tools/mark_provider_unavailable_spec.rb`
Expected: FAIL — uninitialized constant.

- [ ] **Step 3: Implement the tool**

Create `app/domains/assistant/services/tools/mark_provider_unavailable.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class MarkProviderUnavailable < Base
      description "Mark a provider unavailable for a day (absent, sick, or emergency leave). " \
                  "They will not receive customers that day and forfeit the daily commission guarantee."
      param :query,  type: :string, required: true,  desc: "provider name fragment or code"
      param :reason, type: :string, required: true,  desc: "one of: absent, sick, emergency_leave"
      param :date,   type: :string, required: false, desc: "ISO date (YYYY-MM-DD); defaults to today"

      def self.read?    = false
      def self.write?   = true
      def self.trusted? = false

      def execute(query:, reason:, date: nil)
        reason_key = reason.to_s.downcase.to_sym
        unless Calendar::Schedule::ABSENCE_TITLES.key?(reason_key)
          return {error: "invalid_reason", allowed: Calendar::Schedule::ABSENCE_TITLES.keys.map(&:to_s)}
        end

        provider = Provider::Profile.hybrid_search(query, match: "name", limit: 1).first
        return {error: "no_matches"} if provider.nil?

        on = date.present? ? Date.parse(date) : Date.current
        Calendar::Schedule.mark_unavailable!(provider: provider, reason: reason_key, date: on)

        {
          provider: provider.code,
          reason: reason_key.to_s,
          date: on.iso8601,
          summary: "Marked #{provider.full_name} (#{provider.code}) " \
                   "#{Calendar::Schedule::ABSENCE_TITLES[reason_key]} on #{on.iso8601}"
        }
      rescue Date::Error
        {error: "invalid_date", message: "Could not parse date '#{date}'"}
      rescue ActiveRecord::RecordInvalid => e
        {error: "invalid", message: e.message}
      end
    end
  end
end
```

- [ ] **Step 4: Run to verify pass**

Run: `with-rvm bundle exec rspec spec/domains/assistant/tools/mark_provider_unavailable_spec.rb`
Expected: PASS.

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/domains/assistant/services/tools/mark_provider_unavailable.rb spec/domains/assistant/tools/mark_provider_unavailable_spec.rb
git add app/domains/assistant/services/tools/mark_provider_unavailable.rb spec/domains/assistant/tools/mark_provider_unavailable_spec.rb
git commit -m "✨ Add Assistant::Tools::MarkProviderUnavailable write tool"
```

> Do NOT wire the tool into the registry/classifier here — that is Task 5.

---

## Task 5: Wire `mark_provider_unavailable` into `attendance_ops`

**Files:**
- Modify: `app/domains/assistant/services/tool_registry.rb`, `category_classifier.rb`, `category_centroids.rb`
- Test (extend existing): `spec/domains/assistant/tool_registry_spec.rb`; review `category_classifier_spec.rb`, `category_centroids_spec.rb`.

- [ ] **Step 1: Add failing registry examples**

Add inside the existing `RSpec.describe Assistant::ToolRegistry do ... end` block in `spec/domains/assistant/tool_registry_spec.rb`:

```ruby
describe "mark_provider_unavailable wiring" do
  it "maps mark_provider_unavailable to the tool class" do
    expect(described_class::TOOL_CLASSES[:mark_provider_unavailable]).to eq(Assistant::Tools::MarkProviderUnavailable)
  end

  it "exposes it under attendance_ops only when the gate is open" do
    open_tools   = described_class.for(category: :attendance_ops, gate: :open)
    closed_tools = described_class.for(category: :attendance_ops, gate: :closed)
    expect(open_tools).to include(Assistant::Tools::MarkProviderUnavailable)
    expect(closed_tools).not_to include(Assistant::Tools::MarkProviderUnavailable)
  end

  it "includes it in the multi category" do
    expect(described_class::CATEGORY_TOOLS[:multi]).to include(:mark_provider_unavailable)
  end
end
```

- [ ] **Step 2: Run to verify failure**

Run: `with-rvm bundle exec rspec spec/domains/assistant/tool_registry_spec.rb`
Expected: FAIL.

- [ ] **Step 3: Register the tool**

In `app/domains/assistant/services/tool_registry.rb`:
- Add `mark_provider_unavailable` to `CATEGORY_TOOLS[:attendance_ops]` → `%i[find_provider mark_provider_late mark_provider_unavailable]`.
- Append `mark_provider_unavailable` to `CATEGORY_TOOLS[:multi]`.
- Add to `TOOL_CLASSES`: `mark_provider_unavailable: Tools::MarkProviderUnavailable` (mind the trailing comma on the previous entry).

- [ ] **Step 4: Broaden the classifier prompt + centroids**

In `app/domains/assistant/services/category_classifier.rb`, update the `attendance_ops` bullet in `SYSTEM_PROMPT` to mention unavailability:

```
      - attendance_ops: Mark a provider's attendance for a day — late/tardy, or
                        unavailable (absent / sick / emergency leave).
                        Examples: "mark Jane late today", "Pedro came in late",
                                  "mark Jane absent today", "Pedro is sick",
                                  "Maria on emergency leave"
```

In `app/domains/assistant/services/category_centroids.rb`, append unavailable phrasings to the `attendance_ops` array (keep the existing late ones; result ~14 entries):

```ruby
        "mark Jane absent today",
        "Pedro is sick today",
        "Maria on emergency leave",
        "John can't come in today",
        "mark provider unavailable",
        "Alice called in sick"
```

- [ ] **Step 5: Run the registry spec, then the full assistant suite**

Run: `with-rvm bundle exec rspec spec/domains/assistant/tool_registry_spec.rb` → PASS.
Run: `with-rvm bundle exec rspec spec/domains/assistant` → fix any count/category assertions that now differ (e.g. multi tool count, `CATEGORIES`/`EXAMPLES` set assertions) by extending them to include the new tool. Re-run until green.

- [ ] **Step 6: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/domains/assistant/services/tool_registry.rb app/domains/assistant/services/category_classifier.rb app/domains/assistant/services/category_centroids.rb spec/domains/assistant/tool_registry_spec.rb
git add app/domains/assistant/services/tool_registry.rb app/domains/assistant/services/category_classifier.rb app/domains/assistant/services/category_centroids.rb spec/domains/assistant/tool_registry_spec.rb
# also add any existing assistant specs you had to update:
git add spec/domains/assistant/category_classifier_spec.rb spec/domains/assistant/category_centroids_spec.rb 2>/dev/null || true
git commit -m "✨ Wire mark_provider_unavailable into attendance_ops"
```

---

## Task 6: Availability enforcement at the three gates

**Files:**
- Modify: `list_available_providers.rb`, `queue_customer.rb`, `transfer_customer.rb`
- Test: `spec/domains/assistant/tools/list_available_providers_spec.rb`, `queue_customer_spec.rb`, `transfer_customer_spec.rb`

- [ ] **Step 1: Write failing tests**

In `spec/domains/assistant/tools/list_available_providers_spec.rb`, add:

```ruby
it "omits providers marked unavailable today" do
  available   = create(:provider_profile, name: "Free Pro")
  unavailable = create(:provider_profile, name: "Out Pro")
  Calendar::Schedule.mark_unavailable!(provider: unavailable, reason: :sick, date: Date.current)

  ids = described_class.new.execute[:providers].to_a.map { |p| p[:id] }
  expect(ids).to include(available.id)
  expect(ids).not_to include(unavailable.id)
end
```

In `spec/domains/assistant/tools/queue_customer_spec.rb`, add:

```ruby
it "rejects queueing under a provider who is unavailable today" do
  customer = create(:customer_record, name: "Cust One")
  provider = create(:provider_profile, name: "Sick Pro")
  Calendar::Schedule.mark_unavailable!(provider: provider, reason: :absent, date: Date.current)

  result = described_class.new.execute(customer_code: customer.code, provider_code: provider.code)
  expect(result[:error]).to eq("provider_unavailable")
end
```

In `spec/domains/assistant/tools/transfer_customer_spec.rb`, add:

```ruby
it "rejects transferring to a provider who is unavailable today" do
  customer = create(:customer_record, name: "Cust Two")
  from = create(:provider_profile, name: "From Pro")
  to   = create(:provider_profile, name: "To Pro")
  # queue the customer under `from`
  Assistant::Tools::QueueCustomer.new.execute(customer_code: customer.code, provider_code: from.code)
  Calendar::Schedule.mark_unavailable!(provider: to, reason: :sick, date: Date.current)

  result = described_class.new.execute(customer_code: customer.code, provider_code: to.code)
  expect(result[:error]).to eq("provider_unavailable")
end
```

> The customer factory is `:customer_record` (class `Customer::Record`) and needs a two-word `name` (last-name validation). Provider names likewise must be two words.

- [ ] **Step 2: Run to verify failure**

Run: `with-rvm bundle exec rspec spec/domains/assistant/tools/list_available_providers_spec.rb spec/domains/assistant/tools/queue_customer_spec.rb spec/domains/assistant/tools/transfer_customer_spec.rb`
Expected: the three new examples FAIL.

- [ ] **Step 3: ListAvailableProviders — intersect `available_on`**

In `app/domains/assistant/services/tools/list_available_providers.rb`, change `execute`:

```ruby
def execute
  available = Provider::Profile.available_on(datetime: Time.zone.now.all_day)
  busy_ids  = Calendar::Event.status_in_session.where(owner_type: "Provider::Profile").pluck(:owner_id)
  records   = available.where.not(id: busy_ids).order(:id).limit(5)
  return {error: "no_providers_available"} if records.empty?

  {providers: records.map { |p| {id: p.id, code: p.code, full_name: p.full_name} }}
end
```

- [ ] **Step 4: QueueCustomer — reject unavailable provider**

In `app/domains/assistant/services/tools/queue_customer.rb#execute`, after `owner = resolve_owner(provider_code)` and the `provider_not_found` guard, add:

```ruby
if owner.is_a?(Provider::Profile) && owner.unavailable_on?(Date.current)
  return {error: "provider_unavailable", provider_code: owner.code}
end
```

- [ ] **Step 5: TransferCustomer — reject unavailable target**

In `app/domains/assistant/services/tools/transfer_customer.rb#execute`, after `new_owner = resolve_owner(provider_code)` and its `provider_not_found` guard (before the `already_assigned` check), add:

```ruby
if new_owner.is_a?(Provider::Profile) && new_owner.unavailable_on?(Date.current)
  return {error: "provider_unavailable", provider_code: new_owner.code}
end
```

- [ ] **Step 6: Run to verify pass**

Run: `with-rvm bundle exec rspec spec/domains/assistant/tools/list_available_providers_spec.rb spec/domains/assistant/tools/queue_customer_spec.rb spec/domains/assistant/tools/transfer_customer_spec.rb`
Expected: PASS. If other examples in these files break because `ListAvailableProviders` now applies working-hours filtering (the factory creates default working hours, so providers should remain available), inspect and adjust the test setup (not the assertions) so providers under test have working hours for today.

- [ ] **Step 7: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/domains/assistant/services/tools/list_available_providers.rb app/domains/assistant/services/tools/queue_customer.rb app/domains/assistant/services/tools/transfer_customer.rb spec/domains/assistant/tools/list_available_providers_spec.rb spec/domains/assistant/tools/queue_customer_spec.rb spec/domains/assistant/tools/transfer_customer_spec.rb
git add app/domains/assistant/services/tools/list_available_providers.rb app/domains/assistant/services/tools/queue_customer.rb app/domains/assistant/services/tools/transfer_customer.rb spec/domains/assistant/tools/list_available_providers_spec.rb spec/domains/assistant/tools/queue_customer_spec.rb spec/domains/assistant/tools/transfer_customer_spec.rb
git commit -m "✨ Block unavailable providers at queue/transfer/list gates"
```

---

## Task 7: Guarantee excludes unavailable providers

**Files:**
- Modify: `app/domains/commerce/services/guarantee_reconciliation.rb`
- Test: `spec/domains/commerce/services/guarantee_reconciliation_spec.rb`

- [ ] **Step 1: Write the failing test**

Add inside the `describe ".call"` block in `spec/domains/commerce/services/guarantee_reconciliation_spec.rb`:

```ruby
it "skips providers marked unavailable that day" do
  provider = create(:provider_profile, daily_guarantee_minimum_cents: 500_00)
  Calendar::WorkingHour.create!(owner: provider, wday: date.wday, opening: 9, closing: 17)
  create(:commerce_commission, recipient: provider, direction: :debit, commission_amount_cents: 100_00)
  Calendar::Schedule.mark_unavailable!(provider: provider, reason: :sick, date: date)

  described_class.call(date: date)

  expect(Commerce::Commission.where(recipient: provider, guarantee: true)).to be_empty
end
```

- [ ] **Step 2: Run to verify failure**

Run: `with-rvm bundle exec rspec spec/domains/commerce/services/guarantee_reconciliation_spec.rb`
Expected: the new example FAILS (a guarantee is still created).

- [ ] **Step 3: Implement the skip**

In `app/domains/commerce/services/guarantee_reconciliation.rb#reconcile`, add after the existing late skip:

```ruby
return if provider.late_on?(date)
return if provider.unavailable_on?(date)
```

- [ ] **Step 4: Run to verify pass**

Run: `with-rvm bundle exec rspec spec/domains/commerce/services/guarantee_reconciliation_spec.rb`
Expected: PASS (all examples).

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/domains/commerce/services/guarantee_reconciliation.rb spec/domains/commerce/services/guarantee_reconciliation_spec.rb
git add app/domains/commerce/services/guarantee_reconciliation.rb spec/domains/commerce/services/guarantee_reconciliation_spec.rb
git commit -m "👔 Exclude unavailable providers from the daily guarantee"
```

---

## Task 8: `Calendar::ExpireSchedulesJob` cron

**Files:**
- Create: `app/domains/calendar/jobs/expire_schedules_job.rb`
- Modify: `config/recurring.yml`, `app/domains/calendar/models/schedule.rb` (remove TODO)
- Test: `spec/jobs/calendar/expire_schedules_job_spec.rb`

- [ ] **Step 1: Write the failing spec**

Create `spec/jobs/calendar/expire_schedules_job_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Calendar::ExpireSchedulesJob do
  def absence!(provider, date, status:)
    ical = IceCube::Schedule.new(date.in_time_zone.end_of_day) { |s|
      s.add_recurrence_rule(IceCube::Rule.daily.count(1))
    }.to_ical
    provider.schedules.create!(title: "Sick", rrule: ical, status: status)
  end

  let(:provider) { create(:provider_profile, name: "Expire Prov") }

  it "flips a past active/upcoming terminating schedule to occured" do
    past = absence!(provider, 3.days.ago.to_date, status: :active)
    past.update_column(:status, Calendar::Schedule.statuses[:active]) # ensure active despite set_status

    described_class.perform_now

    expect(past.reload.status).to eq("occured")
  end

  it "leaves a future schedule untouched" do
    future = absence!(provider, 3.days.from_now.to_date, status: :upcoming)
    described_class.perform_now
    expect(future.reload.status).not_to eq("occured")
  end

  it "leaves recurring schedules (ends_at nil) untouched" do
    ical = IceCube::Schedule.new(Time.zone.now) { |s| s.add_recurrence_rule(IceCube::Rule.weekly) }.to_ical
    recurring = provider.schedules.create!(title: "Weekly off", rrule: ical, status: :active)
    expect(recurring.ends_at).to be_nil
    described_class.perform_now
    expect(recurring.reload.status).to eq("active")
  end
end
```

> If `set_status` makes it awkward to persist a `past + active` row, build it then `update_column(:status, ...)` and `update_column(:ends_at, 3.days.ago.end_of_day)` directly to construct the exact precondition. The job must flip any `upcoming`/`active` row with non-nil `ends_at < now` to `occured`.

- [ ] **Step 2: Run to verify failure**

Run: `with-rvm bundle exec rspec spec/jobs/calendar/expire_schedules_job_spec.rb`
Expected: FAIL — uninitialized constant.

- [ ] **Step 3: Implement the job**

Create `app/domains/calendar/jobs/expire_schedules_job.rb`:

```ruby
# frozen_string_literal: true

module Calendar
  # Nightly: terminating (once) schedules whose occurrence has passed are no
  # longer blocking — flip upcoming/active → occured so they stop excluding the
  # owner from availability. Recurring schedules have ends_at = nil and are
  # skipped. Runs per tenant. Replaces the schedule.rb status-cron TODO.
  class ExpireSchedulesJob < ApplicationJob
    def perform
      Organization.find_each do |organization|
        organization.switch do
          Calendar::Schedule
            .where(status: %i[upcoming active])
            .where.not(ends_at: nil)
            .where(ends_at: ...Time.current)
            .update_all(status: Calendar::Schedule.statuses[:occured], updated_at: Time.current)
        rescue => e
          Rails.logger.error("[ExpireSchedules] org=#{organization.id} #{e.class}: #{e.message}")
        end
      end
    end
  end
end
```

- [ ] **Step 4: Run to verify pass**

Run: `with-rvm bundle exec rspec spec/jobs/calendar/expire_schedules_job_spec.rb`
Expected: PASS.

- [ ] **Step 5: Schedule the cron + remove the TODO**

In `config/recurring.yml`, add under `production:` (alongside `daily_guarantee_sweep`):

```yaml
  expire_schedules:
    class: Calendar::ExpireSchedulesJob
    queue: background
    schedule: "0 1 * * *"  # nightly, after midnight so prior-day end-of-day occurrences are past
```

In `app/domains/calendar/models/schedule.rb`, delete the line:
```ruby
    # TODO: needs a cron to update the schedule status from upcoming to occured
```

Sanity-check YAML: `with-rvm bundle exec ruby -ryaml -e "YAML.load_file('config/recurring.yml'); puts 'ok'"`.

- [ ] **Step 6: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/domains/calendar/jobs/expire_schedules_job.rb app/domains/calendar/models/schedule.rb spec/jobs/calendar/expire_schedules_job_spec.rb
git add app/domains/calendar/jobs/expire_schedules_job.rb config/recurring.yml app/domains/calendar/models/schedule.rb spec/jobs/calendar/expire_schedules_job_spec.rb
git commit -m "✨ Add Calendar::ExpireSchedulesJob nightly schedule-expiry cron"
```

---

## Task 9: DispatchAgent + ActorAgent prompt updates

**Files:**
- Modify: `app/domains/assistant/services/dispatch_agent.rb`, `actor_agent.rb`
- Test: `spec/domains/assistant` (no regression) + inline assertion that the prompts mention the tools.

This task edits prose instructions. Document **both** `mark_provider_late` (currently undocumented in the prose) and `mark_provider_unavailable`.

- [ ] **Step 1: DispatchAgent — write-tool lists**

In `app/domains/assistant/services/dispatch_agent.rb`'s `instructions` heredoc, add `mark_provider_late` and `mark_provider_unavailable` to every place that enumerates **write** (confirmation-required) tools:
- the opening paragraph's WRITE-tools parenthetical,
- the "Write tools (status \"confirmation\" required): ..." line,
- the "## What requires confirmation" → "Write tools (status \"confirmation\" required before \"done\"):" list.

Do NOT add them to the auto-tool lists (they require confirmation).

- [ ] **Step 2: DispatchAgent — add an "## Attendance marking" section**

Insert a new section (e.g. after "## Transfer queue entry"):

```
        ## Attendance marking (mark late / mark unavailable)

        Two write tools record provider attendance for a day. Both require the
        two-turn confirmation protocol (status "confirmation" → on "yes", "done").

        - mark_provider_late — flags a provider tardy for a day. Affects their
          daily commission guarantee.
        - mark_provider_unavailable — marks a provider absent / sick / emergency_leave
          for a day. They will NOT receive customers that day and forfeit the daily
          guarantee. Requires a `reason` (one of: absent, sick, emergency_leave).

        Steps:
        1. Resolve the provider with find_provider (name or P-code).
        2. status "confirmation" with a narration ending "Confirm? (yes/no)".
        3. On affirmative → status "done" with tool_names ["mark_provider_unavailable"]
           (or ["mark_provider_late"]) and a complete prompt including the resolved
           provider code, the reason (for unavailable), and any explicit date.

        Example — "mark Jane absent today":
        Turn 1 (Jane → P9N1Q resolved):
        {
          "status": "confirmation",
          "confirmation_message": "I'll mark **Jane (P9N1Q)** as Absent today — she won't take customers and won't earn the daily guarantee. Confirm? (yes/no)",
          "tool_names": [], "prompt": ""
        }
        Turn 2 (staff "yes"):
        {
          "status": "done",
          "confirmation_message": "",
          "tool_names": ["mark_provider_unavailable"],
          "prompt": "Staff confirmed. Call mark_provider_unavailable(query=\\"P9N1Q\\", reason=\\"absent\\"). Do not ask for confirmation again."
        }
```

- [ ] **Step 3: ActorAgent — add procedures**

In `app/domains/assistant/services/actor_agent.rb`'s `instructions` heredoc, add under "## Procedures":

```
        ### Mark provider late (mark_provider_late)

        Call mark_provider_late(query, date?).
          Success: narrate who was marked late and the date. Stop.
          Failure `no_matches`: narrate that no provider matched. Stop.
          Failure `invalid_date` / `invalid`: narrate the error. Stop.

        ### Mark provider unavailable (mark_provider_unavailable)

        Call mark_provider_unavailable(query, reason, date?).
          Success: narrate the provider, the reason (absent/sick/emergency_leave),
            and the date. Stop.
          Failure `no_matches`: narrate that no provider matched. Stop.
          Failure `invalid_reason`: narrate the allowed reasons. Stop.
          Failure `invalid_date` / `invalid`: narrate the error. Stop.
```

- [ ] **Step 4: Verify**

Run: `with-rvm bundle exec rspec spec/domains/assistant` → all green (no regression).
Quick content check:
```bash
grep -c "mark_provider_unavailable" app/domains/assistant/services/dispatch_agent.rb  # >= 2
grep -c "mark_provider_unavailable" app/domains/assistant/services/actor_agent.rb     # >= 1
grep -c "mark_provider_late"        app/domains/assistant/services/actor_agent.rb     # >= 1
```

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/domains/assistant/services/dispatch_agent.rb app/domains/assistant/services/actor_agent.rb
git add app/domains/assistant/services/dispatch_agent.rb app/domains/assistant/services/actor_agent.rb
git commit -m "📝 Document attendance marking tools in dispatch/actor prompts"
```

---

## Task 10: Documentation

**Files:**
- Modify: `app/domains/assistant/ARCHITECTURE.md`, `app/domains/commerce/ARCHITECTURE.md`, and `app/domains/calendar/ARCHITECTURE.md` (only if it exists)

- [ ] **Step 1: Assistant ARCHITECTURE.md**
- Tool inventory: add `mark_provider_unavailable` to the Writes list; bump the total + write counts by one (recount from `TOOL_CLASSES` to be exact — see the prior feature's doc which already lists 19 tools / counts).
- Category → tools: update the `:attendance_ops` row to `find_provider + (writes: mark_provider_late, mark_provider_unavailable)`; update the `:multi` "all N tools" count.

- [ ] **Step 2: Commerce ARCHITECTURE.md**
- In the "Daily Commission Guarantee" section, note that providers marked unavailable (`Provider#unavailable_on?`, a `Calendar::Schedule` absence) are skipped alongside late-flagged providers.

- [ ] **Step 3: Calendar docs**
- If `app/domains/calendar/ARCHITECTURE.md` exists, document: `Calendar::Schedule.mark_unavailable!` (absence as a once/end-of-day/active schedule, reason in title), the `blocking` scope + `available_on` status-gating, and `Calendar::ExpireSchedulesJob`. If no such file exists, skip (do not create one for this task).

- [ ] **Step 4: Commit**

```bash
git add app/domains/assistant/ARCHITECTURE.md app/domains/commerce/ARCHITECTURE.md
git add app/domains/calendar/ARCHITECTURE.md 2>/dev/null || true
git commit -m "📝 Document mark_provider_unavailable, available_on fix, and expiry cron"
```

---

## Task 11: Full-suite verification + graphify

- [ ] **Step 1: Run the touched specs**

```bash
with-rvm bundle exec rspec \
  spec/models/calendar/schedule_spec.rb \
  spec/models/concerns/working_hour_schedule_spec.rb \
  spec/models/provider/profile_spec.rb \
  spec/domains/commerce/services/guarantee_reconciliation_spec.rb \
  spec/jobs/calendar/expire_schedules_job_spec.rb \
  spec/domains/assistant
```
Expected: all green. Fix regressions before proceeding.

- [ ] **Step 2: Rubocop on all branch-changed files**

```bash
with-rvm bundle exec rubocop $(git diff --name-only master...HEAD | grep -E '\.rb$' | grep -v 'db/schema.rb')
```
Expected: no offenses on lines authored by this work (leave pre-existing offenses on untouched lines; note them).

- [ ] **Step 3: graphify update**

Run: `graphify update .`
Expected: graph refreshed.

---

## Self-Review Notes (for the implementer)

- **`available_on` fix and the cron are a pair.** Status-gating alone is insufficient — yesterday's still-`active` absence (end-of-day `ends_at` ≤ today) keeps matching the `ends_at <= end_date` branch until the cron flips it to `occured`. Both Task 1 and Task 8 are required for correctness; do not skip the cron.
- **End-of-day anchor is load-bearing** (Task 2). A beginning-of-day occurrence is flipped to `occured` by `set_status` on save, which under the gated query would make the absence stop blocking the same day. Keep `date.in_time_zone.end_of_day`.
- **`unavailable_on?` is date-based, not status-based** (Task 3) — so the guarantee skip works even after the cron/`set_status` flips the schedule to `occured`.
- **`update_all` in the cron** is intentional (bulk, callback-free); recurring schedules (`ends_at: nil`) are correctly skipped.
- **ListAvailableProviders now applies working-hours filtering** via `available_on` (an accepted broadening) — ensure test providers have working hours for today (the factory's default working hours cover this).
- **Don't change `mark_provider_late`'s behavior** — Task 9 only documents it in the prompts.
