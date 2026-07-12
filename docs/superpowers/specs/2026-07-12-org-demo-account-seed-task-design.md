# Org Demo Account Seed Task — Design

**Date:** 2026-07-12
**Status:** Approved

## Problem

`db/seeds/development.rb` builds a fully populated demo dataset (catalog, providers,
two-week commission history, today's orders, attendance markers, guarantee
reconciliation, queue/session lifecycle examples) for local development. We want
the same dataset loadable into an existing, already-provisioned production
organization so it can serve as a live sales demo. There is no reusable path to
that data today — the logic is a single top-to-bottom script coupled to
FactoryBot/Faker, which are dev/test-only gems.

## Goals

- A rake task, `bin/rails demo:seed[organization_id]`, that (re)loads the full
  `development.rb`-equivalent demo dataset into an **existing** organization's
  tenant, identified by its `Organization` id.
- Re-running the task against the same org produces a clean, predictable dataset
  every time (wipe-and-reseed), without touching the org's real login accounts.
- No duplication between `development.rb` and the production task — one shared
  implementation.

## Non-goals

- Creating the `Organization`/tenant itself, or the org's admin `Account`. Both
  are assumed to already exist (created separately, e.g. via the console pattern
  already used for demo tenants).
- Any UI/API trigger for this — it's an operator-run rake task.

## Design

### 1. Extract shared content generation → `lib/demo/seeder.rb`

Everything in `development.rb` from the catalog section onward (catalog
services/products, named provider profiles, the `attended_paid_order` helper,
14-day commission history, today's demo orders, attendance markers, daily
guarantee reconciliation, and the queue/session lifecycle examples) moves into:

```ruby
module Demo
  class Seeder
    def initialize(cashier_account:)
      @cashier_account = cashier_account
    end

    def call
      # catalog, providers, commission history, today's orders,
      # attendance markers, guarantee reconciliation, queue examples
    end
  end
end
```

`db/seeds/development.rb` keeps its own account-creation blocks (confirmed +
unconfirmed demo accounts, since those are dev-only conveniences for testing
login/confirmation flows) and then calls `Demo::Seeder.new(cashier_account:
account).call` for everything else.

`lib/` is not an autoload path in this app, so both callers `require` the file
explicitly.

### 2. FactoryBot/Faker availability in production

`development.rb`'s data generation is entirely FactoryBot/Faker calls.
`factory_bot_rails` and `faker` currently live in `group :development, :test`;
in that group, `factory_bot_rails`'s Railtie auto-fires
`FactoryBot.find_definitions` at boot (`after_initialize`), which is why
`create(:customer_record)` just works today with no explicit setup.

Moving that Gemfile group would strip the auto-configuration dev/test specs
depend on. Instead, add two **additive**, `require: false` top-level gems:

```ruby
gem "factory_bot", require: false
gem "faker", require: false
```

Dev/test behavior is unchanged (still get the full `factory_bot_rails` Railtie
treatment). `Demo::Seeder` does its own minimal manual setup, guarded so it's a
no-op when factories are already loaded (dev/test):

```ruby
require "factory_bot"
require "faker"
FactoryBot.definition_file_paths = [Rails.root.join("spec/factories")]
FactoryBot.find_definitions unless FactoryBot.factories.registered?(:customer_record)
```

### 3. Rake task: `lib/tasks/demo.rake`

```
bin/rails demo:seed[organization_id]
```

Steps:
1. `Organization.find(organization_id)`, then `org.switch!` to its tenant.
2. Resolve the cashier account: `org.affiliations.find { |a| a.roles.admin? }&.account`.
   Abort with a clear error if the org has no admin affiliation — this task
   never creates or modifies `Account`/`Affiliation` records.
3. Print the org name/tenant and prompt for interactive confirmation (`y/N`)
   before wiping, since this step is destructive. Skippable non-interactively
   via `FORCE=1` (e.g. for scripted/CI invocation).
4. Wipe existing tenant-scoped demo content (public-schema `Account`/
   `Affiliation` untouched). Verified deletion order, respecting which
   associations cascade (`dependent: :destroy`) and which don't:

   ```
   Commerce::Payment.delete_all
   Commerce::CommissionPayout.delete_all
   Commerce::Commission.delete_all
   Commerce::InvoiceItem.delete_all
   Commerce::Order.destroy_all      # cascades OrderItem via dependent: :destroy
   Commerce::Invoice.delete_all
   Commerce::Cashier.delete_all
   Calendar::Event.delete_all
   Calendar::Schedule.delete_all
   Customer::Record.destroy_all     # cascades booked_events
   Provider::Profile.destroy_all    # cascades events/schedules/working_hours
   Catalog::Service.delete_all
   Catalog::Product.delete_all
   ```

5. `Demo::Seeder.new(cashier_account: admin_account).call`.

### File changes

- `Gemfile` — add `gem "factory_bot", require: false` and `gem "faker",
  require: false` at top level (dev/test group untouched).
- `lib/demo/seeder.rb` — new. Shared content-generation logic extracted from
  `development.rb`.
- `db/seeds/development.rb` — trimmed to account-creation blocks +
  `Demo::Seeder.new(cashier_account: account).call`.
- `lib/tasks/demo.rake` — new. `demo:seed[organization_id]` task: lookup,
  confirm, wipe, reseed.

## Testing

- `spec/lib/demo/seeder_spec.rb` — drives `Demo::Seeder#call` against a seeded
  tenant (real DB, no mocking per project convention); asserts expected record
  counts/shapes (providers, catalog items, commission history, queue states).
- A task spec (invoked via `Rake::Task["demo:seed"].invoke` or a thin wrapper
  service) covering: wipe leaves non-demo `Account`/`Affiliation` rows intact,
  a second run doesn't duplicate the named providers, and the task aborts
  cleanly when the org has no admin affiliation.
- `development.rb` still needs to work locally after the extraction — verified
  by running `bin/rails db:seed` in development (manual check, not part of the
  automated suite).

## Risks / open considerations

- `Demo::Seeder` calls FactoryBot/Faker in a production process. This is an
  operator-triggered, non-request-path rake task, so the risk is limited to
  whoever runs it — no user-facing surface is affected.
- The wipe step is destructive within the target org's tenant. The
  confirmation prompt (and `FORCE=1` override) is the only safety net; no
  additional environment allowlist is planned since the org id itself already
  scopes the blast radius to a single, explicitly-chosen tenant.
