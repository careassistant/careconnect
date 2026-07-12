# Org Demo Account Seed Task Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add `bin/rails demo:seed[organization_id]` — a rake task that wipes and reloads the full demo dataset (currently only available via `db/seeds/development.rb`) into an existing production organization, so it can serve as a live sales demo.

**Architecture:** Extract the content-generation portion of `db/seeds/development.rb` (catalog, providers, commission history, today's orders, attendance markers, guarantee reconciliation, queue examples) into a reusable `Demo::Seeder` class under `lib/demo/`. A new `Demo::OrganizationReseeder` wraps it with wipe-then-reseed orchestration for an existing org, and `demo:seed` is a thin rake wrapper around that. `development.rb` keeps only its account-creation blocks and delegates the rest to `Demo::Seeder`.

**Tech Stack:** Ruby on Rails, FactoryBot, Faker, ros-apartment (multi-tenancy), RSpec.

## Global Constraints

- Never delete or modify `Account`/`Affiliation` records — the task only touches tenant-scoped demo content.
- `factory_bot`/`faker` become available in production, but the existing `factory_bot_rails`/`faker` dev/test group and its Railtie auto-configuration must be left untouched (zero behavior change for specs).
- `lib/` is not an autoload path in this app — every cross-file reference in `lib/demo/` must use an explicit `require`.
- Follow this repo's RSpec conventions (real data over mocks, `change` matcher for mutations, `let!`/`let` per `spec/factories` conventions) per the `rspec-patterns` skill.
- Run `with-rvm bundle exec rubocop` on every changed Ruby file before considering a task done, and fix offenses.

---

### Task 1: Make `factory_bot` and `faker` available in production

**Files:**
- Modify: `Gemfile:25-26`
- Test: manual (dependency change, no application code path yet)

**Interfaces:**
- Produces: `factory_bot` and `faker` gems loadable via `require "factory_bot"` / `require "faker"` in any environment (not auto-required, so no boot-time behavior change).

- [ ] **Step 1: Add the gems**

Edit `Gemfile`, inserting two lines between the existing `gem "dry-transaction"` (line 25) and `gem "faraday"` (line 26):

```ruby
gem "dry-transaction"
gem "factory_bot", require: false
gem "faker", require: false
gem "faraday"
```

Leave the `group :development, :test do ... end` block (currently containing `gem "factory_bot_rails"` and `gem "faker"`) completely untouched — dev/test still gets the full `factory_bot_rails` Railtie treatment via that group.

- [ ] **Step 2: Install and lock**

Run: `with-rvm bundle install`
Expected: Bundler resolves successfully and updates `Gemfile.lock` — `factory_bot` and `faker` should already be present in the lockfile (as transitive deps of `factory_bot_rails`), so this should only add them as direct dependencies, not change resolved versions.

- [ ] **Step 3: Verify dev/test behavior is unchanged**

Run: `with-rvm bin/rspec spec/models/account_spec.rb spec/models/organization_spec.rb`
Expected: both files PASS with no errors — confirms `create(:account)` / `create(:organization)` still work exactly as before (i.e. the `factory_bot_rails` Railtie is still firing normally in the test env).

- [ ] **Step 4: Commit**

```bash
git add Gemfile Gemfile.lock
git commit -m "🔧 Make factory_bot/faker loadable outside dev/test for demo seeding"
```

---

### Task 2: Extract `Demo::Seeder`

**Files:**
- Create: `lib/demo/seeder.rb`
- Test: `spec/lib/demo/seeder_spec.rb`

**Interfaces:**
- Consumes: `Account` instance (the account to own the demo `Commerce::Cashier`).
- Produces: `Demo::Seeder.new(cashier_account:).call` — runs the full demo content generation against the *currently switched* tenant and returns the seeder instance. Raises whatever the underlying factory/model calls raise (no custom error handling — matches `development.rb`'s existing behavior of failing loudly).

- [ ] **Step 1: Write the failing spec**

Create `spec/lib/demo/seeder_spec.rb`:

**[Amended during implementation]** The original brief wrapped nothing in
`travel_to` and asserted on event titles for the "in-session"/"finished"
walk-in examples. Both were wrong: `Calendar::WorkingHour.default_for`
truncates `"23:59"` to `23:00` (a real working-hours gap that made the
queue-example seeding flaky depending on wall-clock time), and
`Assistant::SessionOrchestrator.start_from_queue!`/`finish!` legitimately
overwrite an event's `title` to the joined service names. The code below is
the corrected, as-built version (frozen `seeding_time`, status/customer-based
assertions for the walk-in examples).

```ruby
# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("lib/demo/seeder")

RSpec.describe Demo::Seeder do
  let(:cashier_account) { create(:account) }
  # Calendar::WorkingHour.default_for truncates minutes (Chronic#hour), so every
  # provider's default working hours end at 23:00 rather than 23:59 — a real
  # 23:00-24:00 gap. seed_queue_examples books a queue event at Time.zone.now, so
  # running this spec unguarded would intermittently fail depending on the wall
  # clock. Freeze to a safe mid-day time so the outcome is deterministic.
  let(:seeding_time) { Time.zone.local(2024, 3, 12, 10, 0, 0) }

  describe "#call" do
    it "seeds the catalog services and products" do
      travel_to(seeding_time) do
        expect { described_class.new(cashier_account: cashier_account).call }
          .to change(Catalog::Service, :count).by(3)
          .and change(Catalog::Product, :count).by(5)
      end
    end

    it "seeds the four named providers plus Eve from the queue examples" do
      travel_to(seeding_time) do
        described_class.new(cashier_account: cashier_account).call
        expect(Provider::Profile.pluck(:name)).to contain_exactly(
          "Alice Cruz", "Bob Santos", "Carol Reyes", "Dan Lopez", "Eve Tan"
        )
      end
    end

    it "builds a two-week commission debit history for the named providers" do
      travel_to(seeding_time) do
        described_class.new(cashier_account: cashier_account).call
        alice = Provider::Profile.find_by!(name: "Alice Cruz")
        expect(Commerce::Commission.debit.where(recipient: alice)).not_to be_empty
      end
    end

    it "tops up Alice's daily guarantee since her earnings are below her minimum" do
      travel_to(seeding_time) do
        described_class.new(cashier_account: cashier_account).call
        alice = Provider::Profile.find_by!(name: "Alice Cruz")
        expect(Commerce::Commission.where(guarantee: true, recipient: alice)).to exist
      end
    end

    it "marks Carol late and Dan unavailable for today" do
      travel_to(seeding_time) do
        described_class.new(cashier_account: cashier_account).call
        carol = Provider::Profile.find_by!(name: "Carol Reyes")
        dan   = Provider::Profile.find_by!(name: "Dan Lopez")
        expect(Calendar::Event.late_markers.where(owner: carol)).to exist
        expect(dan.schedules.where(title: "Sick")).to exist
      end
    end

    it "seeds a waiting, an in-session, and a finished walk-in" do
      travel_to(seeding_time) do
        described_class.new(cashier_account: cashier_account).call
        expect(Calendar::Event.where(title: "Walk-in — waiting", status: :upcoming)).to exist

        ian = Customer::Record.find_by!(name: "Ian Session")
        expect(Calendar::Event.where(customer: ian, status: :in_session)).to exist

        fred = Customer::Record.find_by!(name: "Fred Finished")
        expect(Calendar::Event.where(customer: fred, status: :occured)).to exist
      end
    end

    it "assigns a cashier owned by the given account as the current cashier" do
      travel_to(seeding_time) do
        described_class.new(cashier_account: cashier_account).call
        expect(Current.cashier.account).to eq(cashier_account)
      end
    end
  end
end
```

- [ ] **Step 2: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/lib/demo/seeder_spec.rb`
Expected: FAIL — `LoadError` (`cannot load such file -- .../lib/demo/seeder`), since `lib/demo/seeder.rb` doesn't exist yet.

- [ ] **Step 3: Create `lib/demo/seeder.rb`**

This is the content-generation portion of `db/seeds/development.rb` (everything from `create_list(:customer_record, 10)` onward), extracted verbatim into a class with `cashier_account:` in place of the local `account` variable:

**[Amended during implementation]** Task 5's implementer found that requiring
this file outside a context that already loaded `factory_bot`/
`active_support/testing/time_helpers` (i.e. anywhere other than RSpec or
`db/seeds/development.rb`, which both happen to require them first) raises
`NameError: uninitialized constant ActiveSupport::Testing` — `Seeder`
`include`s both without requiring them itself. Fixed at the source: the two
requires below were added to the top of this file so `Demo::Seeder` is
self-contained regardless of caller.

```ruby
# frozen_string_literal: true

require "factory_bot"
require "active_support/testing/time_helpers"

module Demo
  # Builds the demo dataset shared by db/seeds/development.rb and
  # Demo::OrganizationReseeder: catalog, named providers, a two-week
  # commission history, today's orders, attendance markers, guarantee
  # reconciliation, and queue/session lifecycle examples.
  class Seeder
    include FactoryBot::Syntax::Methods
    include ActiveSupport::Testing::TimeHelpers

    def initialize(cashier_account:)
      @cashier_account = cashier_account
    end

    def call
      setup_cashier
      seed_background_customers
      seed_catalog
      seed_providers
      seed_commission_history
      seed_todays_orders
      seed_attendance_markers
      run_guarantee_reconciliation
      seed_queue_examples
      self
    end

    private

    attr_reader :cashier_account

    def setup_cashier
      Current.cashier = Commerce::Cashier.open.find_by(account: cashier_account) ||
        create(:commerce_cashier, account: cashier_account)
    end

    def seed_background_customers
      create_list(:customer_record, 10)
    end

    # --- Catalog ----------------------------------------------------------------
    # Services carry a 40% commission_rate so attendants actually earn commission.
    # (commission_rate defaults to 0; max_commission_rate defaults to 40.)
    def seed_catalog
      @haircut       = create(:catalog_service, name: "Haircut", price: Money.new(200_00), commission_rate: 40)
      @face_massage  = create(:catalog_service, name: "Face massage", price: Money.new(150_00), commission_rate: 40)
      @hair_coloring = create(:catalog_service, name: "Hair coloring", price: Money.new(400_00), commission_rate: 40)
      create(:catalog_product, name: "Hair Gel", price: Money.new(100_00))
      create(:catalog_product, name: "Pomade", price: Money.new(350_00))
      create(:catalog_product, name: "Comb", price: Money.new(350_00))
      create(:catalog_product, name: "Shaving Cream", price: Money.new(150_00))
      create(:catalog_product, name: "Razer", price: Money.new(1_350_00))
    end

    # --- Named demo providers (commission_modifier 0 → clean 40%) ---------------
    def seed_providers
      @alice = create(:provider_profile, name: "Alice Cruz", commission_modifier: 0)   # earns < ₱500 → topped up
      @bob   = create(
        :provider_profile,
        name: "Bob Santos",
        commission_modifier: 0,
        daily_guarantee_minimum_cents: 50_00
      )                                          # earns ≥ ₱50 min → no top-up
      @carol = create(:provider_profile, name: "Carol Reyes", commission_modifier: 0)   # flagged late → forfeits guarantee
      @dan   = create(:provider_profile, name: "Dan Lopez", commission_modifier: 0)   # marked unavailable (sick)
    end

    # A paid, attended service order with full session lifecycle.
    # Creates a Calendar::Event (occured), links it to the order via created_by,
    # then pays the invoice so Commission.generate_from fires.
    # Uses :create_overlapping_event context so multiple same-day sessions for the
    # same provider don't fail slot-availability validations.
    def attended_paid_order(provider:, service:, customer: nil)
      customer ||= create(:customer_record)

      # Random session length, kept under 1 hour so today's occured windows never
      # cover the `now + 1h` ends_at of the in-session walk-in seeded further down
      # (Calendar::Event#verify_schedule_availability would reject it otherwise).
      event = Calendar::Event.new(
        customer: customer,
        owner: provider,
        starts_at: Time.zone.now,
        ends_at: rand(20..55).minutes.from_now,
        title: service.name,
        status: :occured
      )
      event.save!(context: :create_overlapping_event)

      order = build(:commerce_order, attendant: provider, customer: customer, created_by: event)
      order.line_items.build(
        kind: :service,
        description: service.name,
        unit_price: service.price,
        unit_qty: 1,
        catalog_item: service
      )
      order.save!
      order.update_columns(status: "checking_out", checking_out_at: Time.current)

      invoice = Commerce::Order.where(id: order.id).issue_invoice.dispatch_inbound
      # NOTE: dispatch_inbound already calls issued! internally and stamps order.invoice_id.
      # in_full_cash! flips invoice → paid → on_paid → Commission.generate_from.
      # transition_to!(:completed) stamps the order as done; on_completed returns early
      # because invoice_id is already set (idempotency guard in Order#on_completed).
      invoice.payments.in_full_cash!
      order.reload.transition_to!(:completed)
      order
    end

    # --- Two-week commission history (alice, bob, carol, dan) -------------------
    # Builds realistic payout data so the commission payout UI has something to
    # work with out of the box.  Each provider earns 1-3 sessions per day across
    # the past 14 days; sessions are spread over haircut/face_massage/hair_coloring
    # so the outstanding totals vary.  A small customer pool is reused to keep
    # the customer table tidy.
    def seed_commission_history
      srand(20_260_626) # deterministic so re-seeding produces the same history

      history_customers = create_list(:customer_record, 20)
      history_services  = [@haircut, @face_massage, @hair_coloring]
      history_providers = [@alice, @bob, @carol, @dan]

      14.downto(1) do |days_ago|
        travel_to(days_ago.days.ago.beginning_of_day + rand(8..18).hours) do
          history_providers.each do |provider|
            rand(1..3).times do
              attended_paid_order(
                provider: provider,
                service: history_services.sample,
                customer: history_customers.sample
              )
            end
          end
        end
      end

      # rubocop:disable Rails/Output
      ap "--------------------------------------"
      ap "Two-week commission history seeded"
      ap "--------------------------------------"
      history_providers.each do |p|
        outstanding = Commerce::Commission.debit
          .where(recipient: p).where.not(status: :cancelled)
          .select { |c| c.remaining_amount.positive? }
          .sum(Money.new(0, "PHP"), &:remaining_amount)
        puts "#{p.name}: #{outstanding.format} outstanding".yellow
      end
      ap "--------------------------------------"
      # rubocop:enable Rails/Output
    end

    # --- Today's demo orders (used by daily guarantee reconciliation) -----------
    def seed_todays_orders
      attended_paid_order(provider: @alice, service: @haircut)       # 200 × 40% = ₱80 commission
      attended_paid_order(provider: @bob, service: @hair_coloring)   # 400 × 40% = ₱160 commission
      attended_paid_order(provider: @carol, service: @haircut)       # 200 × 40% = ₱80 commission

      # An open, not-yet-paid checkout (awaiting the cashier).
      create(
        :commerce_order,
        :with_service_item,
        :checking_out,
        attendant: @dan,
        customer: create(:customer_record)
      )
    end

    # --- Attendance markers -----------------------------------------------------
    def seed_attendance_markers
      Calendar::Event.mark_late!(provider: @carol, date: Date.current)                          # late today
      Calendar::Schedule.mark_unavailable!(provider: @dan, reason: :sick, date: Date.current)   # off the floor today
    end

    # --- Daily guarantee reconciliation -----------------------------------------
    # Tops up on-time, rostered providers below their minimum. Expected:
    #   Alice → +₱420 guarantee (₱80 earned vs ₱500 min); Bob → none (₱160 ≥ ₱50);
    #   Carol → none (late); Dan → none (unavailable).
    def run_guarantee_reconciliation
      Commerce::GuaranteeReconciliation.call(date: Date.current)

      # rubocop:disable Rails/Output
      ap "--------------------------------------"
      ap "Daily guarantee commissions"
      ap "--------------------------------------"
      Commerce::Commission.where(guarantee: true).find_each do |g|
        puts "#{g.recipient.full_name}: #{g.commission_amount.format} guarantee".yellow
      end
      ap "--------------------------------------"
      # rubocop:enable Rails/Output
    end

    # --- Queue / session lifecycle examples -------------------------------------
    # Reuse alice/bob (created AFTER reconciliation so these events don't affect
    # today's guarantee calculation). Carol can't hold queue events: her all-day
    # Late marker blocks Calendar::Event schedule-availability validation for the
    # rest of the day, so the finished-session example uses a dedicated provider.
    def seed_queue_examples
      # Queued (waiting): Alice has a walk-in customer waiting in her queue.
      Calendar::Event.enqueue!(
        customer: create(:customer_record, name: "Wendy Waiting"),
        provider: @alice,
        title: "Walk-in — waiting"
      )

      # In session: Bob is actively serving a customer.
      in_session_event = Calendar::Event.enqueue!(
        customer: create(:customer_record, name: "Ian Session"),
        provider: @bob,
        title: "Walk-in — in session"
      )
      Assistant::SessionOrchestrator.start_from_queue!(
        event: in_session_event, provider: @bob, services: [@haircut]
      )

      # Finished: Eve just wrapped up a session (event → occured, order checked out).
      # Created after reconciliation on purpose — she has no guarantee row and no
      # other events, so any randomized session length passes schedule validation.
      eve = create(:provider_profile, name: "Eve Tan", commission_modifier: 0)

      finished_event   = Calendar::Event.enqueue!(
        customer: create(:customer_record, name: "Fred Finished"),
        provider: eve,
        title: "Walk-in — finished"
      )
      finished_session = Assistant::SessionOrchestrator.start_from_queue!(
        event: finished_event, provider: eve, services: [@face_massage]
      )
      # Finish "in the future" so the occured event gets a random session duration.
      travel_to(rand(20..75).minutes.from_now) do
        Assistant::SessionOrchestrator.finish!(event: finished_session[:event])
      end

      # rubocop:disable Rails/Output
      ap "--------------------------------------"
      ap "Seeded sessions: 1 waiting, 1 in-session, 1 finished"
      ap "--------------------------------------"
      # rubocop:enable Rails/Output
    end
  end
end
```

- [ ] **Step 4: Run the spec to verify it passes**

Run: `with-rvm bin/rspec spec/lib/demo/seeder_spec.rb`
Expected: PASS (7 examples, 0 failures).

- [ ] **Step 5: Rubocop**

Run: `with-rvm bundle exec rubocop lib/demo/seeder.rb spec/lib/demo/seeder_spec.rb`
Expected: no offenses (fix any that appear before continuing).

- [ ] **Step 6: Commit**

```bash
git add lib/demo/seeder.rb spec/lib/demo/seeder_spec.rb
git commit -m "✨ Extract Demo::Seeder from development.rb seed content"
```

---

### Task 3: Refactor `db/seeds/development.rb` to use `Demo::Seeder`

**Files:**
- Modify: `db/seeds/development.rb` (entire file)
- Test: manual (this file is a standalone script, not covered by RSpec in this codebase)

**Interfaces:**
- Consumes: `Demo::Seeder.new(cashier_account:).call` (from Task 2).

- [ ] **Step 1: Rewrite `db/seeds/development.rb`**

Replace the full file contents with:

```ruby
# frozen_string_literal: true

require "factory_bot"
require "active_support/testing/time_helpers"
require Rails.root.join("lib/demo/seeder")

# rubocop:disable Style/MixinUsage
include FactoryBot::Syntax::Methods
include ActiveSupport::Testing::TimeHelpers
# rubocop:enable Style/MixinUsage

# NOTE: confirmed account
account         = Account.find_or_initialize_by(email: "account@example.com")
if account.new_record?
  account     = create(
    :account,
    skip_confirmation: true,
    name: "foo bar",
    email: "account@example.com",
    password: "c@r3C0nnect"
  )
  account.skip_confirmation!
  org         = Organization.find_by!(tenant_name: Apartment::Tenant.current)
  affiliation = Affiliation.find_or_create_by!(account: account, organization: org)
  affiliation.roles.set!(:admin)
  account.save!
end
# rubocop:disable Rails/Output
ap "--------------------------------------"
ap "Confirmed Account"
ap "--------------------------------------"
puts account.email.yellow
puts "c@r3C0nnect".purple
ap "--------------------------------------"
# rubocop:enable Rails/Output
cashier_account = account

# NOTE: unconfirmed account
account         = Account.find_by(email: "unconfirmed@example.com") ||
  create(:account, email: "unconfirmed@example.com")
# rubocop:disable Rails/Output
ap "--------------------------------------"
ap "Unconfirmed Account"
ap "--------------------------------------"
puts account.email.yellow
puts account.confirmation_token.to_s.purple
ap "--------------------------------------"
# rubocop:enable Rails/Output

Demo::Seeder.new(cashier_account: cashier_account).call
```

This preserves both account-creation blocks exactly as they were (captured into `cashier_account` before the `account` local gets reassigned to the unconfirmed one), and delegates everything after them to `Demo::Seeder`.

- [ ] **Step 2: Verify it still runs end-to-end in development**

This file is auto-loaded by `db/apartment_seed.rb` (`load Rails.root.join("db/seeds/#{Rails.env}.rb")`) whenever a new tenant is created and its catalog is empty — this is how it already runs today via `bin/rails db:seed` (which creates the "Acme Malolos" dev org in `db/seeds.rb`, triggering tenant creation).

Run:
```bash
with-rvm bin/rails runner 'Organization.find_by(tenant_name: "acme-dev-01-malolos-ph")&.switch { load Rails.root.join("db/seeds/development.rb") }' -e development
```

If no such organization exists yet locally, instead run a full fresh seed:
```bash
RAILS_ENV=development with-rvm bin/rails db:drop db:create db:schema:load db:seed
```

Expected either way: the script completes with no errors, printing the same sequence of "Confirmed Account" / "Unconfirmed Account" / "Two-week commission history seeded" / "Daily guarantee commissions" / "Seeded sessions" banners as before.

- [ ] **Step 3: Rubocop**

Run: `with-rvm bundle exec rubocop db/seeds/development.rb`
Expected: no offenses.

- [ ] **Step 4: Commit**

```bash
git add db/seeds/development.rb
git commit -m "♻️ Delegate development.rb demo content to Demo::Seeder"
```

---

### Task 4: `Demo::OrganizationReseeder` — wipe and reseed orchestration

**Files:**
- Create: `lib/demo/organization_reseeder.rb`
- Test: `spec/lib/demo/organization_reseeder_spec.rb`

**Interfaces:**
- Consumes: `Demo::Seeder.new(cashier_account:).call` (Task 2); `Organization#switch` (block form, `app/models/organization.rb:66`); `Affiliation#roles` (`ActiveFlag::Value#admin?`, `app/models/affiliation.rb:18`).
- Produces: `Demo::OrganizationReseeder.new(organization:).call` — wipes tenant-scoped demo content and reseeds it. Raises `Demo::OrganizationReseeder::NoAdminAccountError` (no wipe performed) if the org has no admin affiliation.

- [ ] **Step 1: Write the failing spec**

Create `spec/lib/demo/organization_reseeder_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("lib/demo/organization_reseeder")

RSpec.describe Demo::OrganizationReseeder do
  let(:organization) { Organization.current }

  describe "#call" do
    context "when the organization has an admin account" do
      let(:admin_account) { create(:account) }
      let!(:affiliation) do
        create(:affiliation, account: admin_account, organization: organization).tap { |a| a.roles.set!(:admin) }
      end

      it "seeds the demo dataset" do
        expect { described_class.new(organization: organization).call }
          .to change(Provider::Profile, :count).by(5)
      end

      it "does not create or destroy any accounts" do
        expect { described_class.new(organization: organization).call }
          .not_to change(Account, :count)
      end

      it "wipes prior demo content on a second run instead of duplicating it" do
        described_class.new(organization: organization).call
        expect { described_class.new(organization: organization).call }
          .not_to change(Provider::Profile, :count)
      end
    end

    context "when the organization has no admin affiliation" do
      it "raises NoAdminAccountError without deleting existing content" do
        create(:catalog_service)
        expect { described_class.new(organization: organization).call }
          .to raise_error(Demo::OrganizationReseeder::NoAdminAccountError)
        expect(Catalog::Service.count).to eq(1)
      end
    end
  end
end
```

- [ ] **Step 2: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/lib/demo/organization_reseeder_spec.rb`
Expected: FAIL — `LoadError` since `lib/demo/organization_reseeder.rb` doesn't exist yet.

- [ ] **Step 3: Create `lib/demo/organization_reseeder.rb`**

```ruby
# frozen_string_literal: true

require_relative "seeder"

module Demo
  # Wipes existing tenant-scoped demo content for an organization and
  # reseeds it via Demo::Seeder. Never creates, modifies, or destroys
  # Account/Affiliation records — the organization and its admin account
  # must already exist.
  class OrganizationReseeder
    class NoAdminAccountError < StandardError; end

    def initialize(organization:)
      @organization = organization
    end

    def call
      organization.switch do
        account = admin_account
        wipe!
        Demo::Seeder.new(cashier_account: account).call
      end
      self
    end

    private

    attr_reader :organization

    def admin_account
      account = organization.affiliations.find { |a| a.roles.admin? }&.account
      raise NoAdminAccountError,
        "Organization ##{organization.id} (#{organization.tenant_name}) has no admin affiliation" if account.nil?

      account
    end

    def wipe!
      Commerce::Payment.delete_all
      Commerce::CommissionPayout.delete_all
      Commerce::Commission.delete_all
      Commerce::InvoiceItem.delete_all
      Commerce::Order.destroy_all
      Commerce::Invoice.delete_all
      Commerce::Cashier.delete_all
      Calendar::Event.delete_all
      Calendar::Schedule.delete_all
      Customer::Record.destroy_all
      Provider::Profile.destroy_all
      Catalog::Service.delete_all
      Catalog::Product.delete_all
    end
  end
end
```

- [ ] **Step 4: Run the spec to verify it passes**

Run: `with-rvm bin/rspec spec/lib/demo/organization_reseeder_spec.rb`
Expected: PASS (4 examples, 0 failures).

- [ ] **Step 5: Rubocop**

Run: `with-rvm bundle exec rubocop lib/demo/organization_reseeder.rb spec/lib/demo/organization_reseeder_spec.rb`
Expected: no offenses.

- [ ] **Step 6: Commit**

```bash
git add lib/demo/organization_reseeder.rb spec/lib/demo/organization_reseeder_spec.rb
git commit -m "✨ Add Demo::OrganizationReseeder wipe-and-reseed orchestration"
```

---

### Task 5: `demo:seed` rake task

**Files:**
- Create: `lib/tasks/demo.rake`
- Test: manual (thin CLI wrapper around the already-tested `Demo::OrganizationReseeder`)

**Interfaces:**
- Consumes: `Demo::OrganizationReseeder.new(organization:).call` and `Demo::OrganizationReseeder::NoAdminAccountError` (Task 4).

- [ ] **Step 1: Create `lib/tasks/demo.rake`**

```ruby
# frozen_string_literal: true

require Rails.root.join("lib/demo/organization_reseeder")

namespace :demo do
  desc "Wipe and reseed the full demo dataset for an existing organization. " \
    "Usage: bin/rails demo:seed[organization_id] (set FORCE=1 to skip the confirmation prompt)"
  task :seed, [:organization_id] => :environment do |_task, args|
    abort "Usage: bin/rails demo:seed[organization_id]" if args[:organization_id].blank?

    organization = Organization.find(args[:organization_id])

    unless ENV["FORCE"] == "1"
      print "This will WIPE demo content for '#{organization.name}' (#{organization.tenant_name}) " \
        "and reseed it. Continue? [y/N] "
      answer = $stdin.gets&.strip
      abort "Aborted." unless answer&.downcase == "y"
    end

    begin
      Demo::OrganizationReseeder.new(organization: organization).call
    rescue Demo::OrganizationReseeder::NoAdminAccountError => e
      abort e.message
    end

    puts "Demo data reseeded for '#{organization.name}' (#{organization.tenant_name})."
  end
end
```

- [ ] **Step 2: Verify the task registers correctly**

Run: `with-rvm bin/rails -T demo`
Expected: lists `rails demo:seed[organization_id]` with the description above.

- [ ] **Step 3: Verify against a real organization (development env)**

Create a throwaway demo org and admin account in a Rails console (following the same pattern already used for demo tenants):

```bash
with-rvm bin/rails runner -e development '
  org = Organization.find_or_initialize_by(name: "Demo Task Verify", tenant_name: "demo-task-verify")
  org.address = "verify, malolos bulacan"
  org.save!(context: :create_tenant)
  org.switch!
  account = Account.new(email: "admin@demo-task-verify.assistantai.care", name: "Verify Admin")
  account.password = "c@r3C0nnect"
  account.skip_confirmation!
  account.save!
  affiliation = Affiliation.find_or_create_by!(account: account, organization: org)
  affiliation.roles.set!(:admin)
  puts org.id
'
```

Note the printed organization id, then run:

```bash
FORCE=1 with-rvm bin/rails demo:seed[<id>]
```

Expected: prints `Demo data reseeded for 'Demo Task Verify' (demo-task-verify).` with no errors. Run it a second time with the same id — expected: same success message, no duplicate providers (verify via `with-rvm bin/rails runner -e development 'Organization.find(<id>).switch { puts Provider::Profile.count }'` — should print `5` both times).

- [ ] **Step 4: Rubocop**

Run: `with-rvm bundle exec rubocop lib/tasks/demo.rake`
Expected: no offenses.

- [ ] **Step 5: Commit**

```bash
git add lib/tasks/demo.rake
git commit -m "✨ Add demo:seed rake task for production demo organizations"
```
