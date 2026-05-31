# Cashier Checkin / Checkout Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Gate the Chat workspace behind a cashier check-in (with a check-out at end of day), allow only one open cashier per account, and auto-attribute every order/invoice to the open cashier.

**Architecture:** New `Commerce::CashierCheckin` / `Commerce::CashierCheckout` service objects called inline from two new `Assistant::ChatChannel` actions, which broadcast a `cashier` payload over the existing ActionCable stream. The React `CareAppContext` hydrates `cashier`/`currency` and `Chat/index.jsx` renders a blocking check-in modal (no open cashier) or a status bar + check-out modal (open). `Current.cashier` is lazily derived and auto-assigned via a `before_create` hook on `Commerce::Order` and `Commerce::Invoice`.

**Tech Stack:** Rails 7 + ros-apartment multi-tenancy, ActionCable, GoodJob, RSpec/FactoryBot; React + Immutable.js + catalyst (Headless UI) components, Jest + React Testing Library.

> **Commit policy:** This repo requires the human to review diffs before committing (see `CLAUDE.md`). The `Commit` step in each task is written with the project's gitmoji convention, but **do not run `git commit` without the user's explicit go-ahead** — stage with `git add` and pause for confirmation.

> **Ruby commands:** This machine uses RVM. Prefix every Ruby command with `with-rvm` (e.g. `with-rvm bundle exec rspec …`).

---

## File Structure

**Backend (create)**
- `db/migrate/<ts>_add_currency_to_organizations.rb`
- `db/migrate/<ts>_add_unique_open_cashier_index.rb`
- `app/domains/commerce/services/cashier_checkin.rb` → `Commerce::CashierCheckin`
- `app/domains/commerce/services/cashier_checkout.rb` → `Commerce::CashierCheckout`
- `spec/domains/commerce/services/cashier_checkin_spec.rb`
- `spec/domains/commerce/services/cashier_checkout_spec.rb`
- `spec/models/current_spec.rb`

**Backend (modify)**
- `app/models/current.rb` — add `cashier` derivation
- `app/domains/commerce/models/cashier.rb` — `current_for` scope, validation, extend `to_string :chat`
- `app/domains/commerce/models/order.rb` — `before_create` auto-attribution
- `app/domains/commerce/models/invoice.rb` — `before_create` auto-attribution
- `app/domains/assistant/channels/chat_channel.rb` — `#checkin` / `#checkout`
- `app/domains/assistant/jobs/broadcast_on_subscribe_job.rb` — `currency` + `cashier` keys

**Frontend (create)**
- `app/frontend/features/Chat/Cashier/CheckinModal.jsx`
- `app/frontend/features/Chat/Cashier/CheckoutModal.jsx`
- `app/frontend/features/Chat/Cashier/CashierBar.jsx`
- `app/frontend/features/Chat/Cashier/__tests__/CheckinModal.test.jsx`
- `app/frontend/features/Chat/Cashier/__tests__/CheckoutModal.test.jsx`
- `app/frontend/features/Chat/Cashier/__tests__/CashierBar.test.jsx`

**Frontend (modify)**
- `app/frontend/features/Chat/CareAppContext.jsx` — `cashier` / `currency` / `cashierError`
- `app/frontend/features/Chat/index.jsx` — mount gate + bar
- `app/frontend/features/Chat/__tests__/CareAppContext.test.jsx` — new assertions

---

## Task 1: `currency` column on Organization

**Files:**
- Create: `db/migrate/<ts>_add_currency_to_organizations.rb`
- Test: `spec/models/organization_spec.rb` (add example; create the file only if absent)

- [ ] **Step 1: Write the failing test**

Add to `spec/models/organization_spec.rb` inside the top-level `RSpec.describe Organization` block (create the file with the wrapper below if it does not exist):

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Organization, type: :model do
  describe "currency" do
    it "defaults to PHP for a new record" do
      expect(Organization.new.currency).to eq("PHP")
    end
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `with-rvm bundle exec rspec spec/models/organization_spec.rb -e "defaults to PHP"`
Expected: FAIL — `NoMethodError: undefined method 'currency'` (column does not exist).

- [ ] **Step 3: Generate and write the migration**

Run: `with-rvm bin/rails generate migration AddCurrencyToOrganizations`
Then replace the generated file body with:

```ruby
# frozen_string_literal: true

class AddCurrencyToOrganizations < ActiveRecord::Migration[7.2]
  def change
    add_column :organizations, :currency, :string, default: "PHP", null: false
  end
end
```

(Use the Rails version already present in other files under `db/migrate/` if it differs from `7.2`.)

- [ ] **Step 4: Migrate and verify the test passes**

Run: `with-rvm bin/rails db:migrate && RAILS_ENV=test with-rvm bin/rails db:test:prepare`
Run: `with-rvm bundle exec rspec spec/models/organization_spec.rb -e "defaults to PHP"`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add db/migrate db/schema.rb spec/models/organization_spec.rb
git commit -m "🗃️ Add currency setting to Organization (default PHP)"
```

---

## Task 2: Cashier scope, single-open validation, unique index, chat serialization

**Files:**
- Modify: `app/domains/commerce/models/cashier.rb`
- Create: `db/migrate/<ts>_add_unique_open_cashier_index.rb`
- Test: `spec/models/commerce/cashier_spec.rb`

- [ ] **Step 1: Write the failing tests**

Append these `describe` blocks inside the existing `RSpec.describe Commerce::Cashier` block in `spec/models/commerce/cashier_spec.rb`:

```ruby
  describe ".current_for" do
    let(:account) { create(:account) }

    it "returns the open cashier for the account" do
      cashier = create(:commerce_cashier, account: account)
      expect(described_class.current_for(account)).to eq(cashier)
    end

    it "returns nil when the account has no open cashier" do
      create(:commerce_cashier, :closed, account: account)
      expect(described_class.current_for(account)).to be_nil
    end
  end

  describe "single open cashier per account" do
    let(:account) { create(:account) }

    it "is invalid when the account already has an open cashier" do
      create(:commerce_cashier, account: account)
      duplicate = build(:commerce_cashier, account: account)
      expect(duplicate).not_to be_valid
      expect(duplicate.errors[:base]).to include(a_string_matching(/open cashier/i))
    end

    it "allows a new open cashier after the previous one is closed" do
      create(:commerce_cashier, :closed, account: account)
      expect(build(:commerce_cashier, account: account)).to be_valid
    end

    it "allows different accounts to each have an open cashier" do
      create(:commerce_cashier, account: account)
      expect(build(:commerce_cashier, account: create(:account))).to be_valid
    end
  end

  describe "chat serialization" do
    it "exposes the fields the cashier UI needs" do
      cashier = create(:commerce_cashier, account: create(:account), opening_cash_cents: 200_000)
      hash = cashier.to_string_hash_chat
      expect(hash).to include("hashid", "name", "state", "opening_cash", "opened_at",
                              "orders_total", "invoices_total")
      expect(hash["opening_cash"]).to include("cents" => 200_000)
    end
  end
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `with-rvm bundle exec rspec spec/models/commerce/cashier_spec.rb`
Expected: FAIL — `current_for` undefined; duplicate cashier is currently valid; serialization missing keys.

- [ ] **Step 3: Implement model changes**

In `app/domains/commerce/models/cashier.rb`, extend the chat serialization attributes (replace the existing `to_string :chat` block):

```ruby
    to_string :chat,
      locale: false,
      attributes: [
        :hashid,
        :name,
        :state,
        :opening_cash,
        :opened_at,
        :orders_total,
        :invoices_total,
      ]
```

Add the scope and validation just after the `belongs_to :account` line:

```ruby
    scope :current_for, ->(account) { open.find_by(account:) }

    validate :single_open_cashier_per_account, on: :create
```

Add the validation method inside the existing `private` section:

```ruby
    def single_open_cashier_per_account
      return unless open?
      return unless self.class.open.where(account_id:).where.not(id:).exists?

      errors.add(:base, "This account already has an open cashier")
    end
```

- [ ] **Step 4: Write the unique-index migration**

Run: `with-rvm bin/rails generate migration AddUniqueOpenCashierIndex`
Replace the body with:

```ruby
# frozen_string_literal: true

class AddUniqueOpenCashierIndex < ActiveRecord::Migration[7.2]
  def change
    add_index :commerce_cashiers, :account_id,
      unique: true,
      where: "state = 'open'",
      name: "index_open_cashier_per_account"
  end
end
```

- [ ] **Step 5: Migrate and run the tests**

Run: `with-rvm bin/rails db:migrate && RAILS_ENV=test with-rvm bin/rails db:test:prepare`
Run: `with-rvm bundle exec rspec spec/models/commerce/cashier_spec.rb`
Expected: PASS (all examples, including the pre-existing ones).

- [ ] **Step 6: Commit**

```bash
git add app/domains/commerce/models/cashier.rb db/migrate db/schema.rb spec/models/commerce/cashier_spec.rb
git commit -m "✨ Cashier: current_for scope, single-open guard, chat fields"
```

---

## Task 3: `Current.cashier` derivation

**Files:**
- Modify: `app/models/current.rb`
- Test: `spec/models/current_spec.rb`

- [ ] **Step 1: Write the failing test**

Create `spec/models/current_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Current, type: :model do
  let(:account) { create(:account) }

  after { described_class.reset }

  describe ".cashier" do
    it "derives the open cashier for the current account" do
      cashier = create(:commerce_cashier, account: account)
      described_class.account = account
      expect(described_class.cashier).to eq(cashier)
    end

    it "is nil when the account has no open cashier" do
      described_class.account = account
      expect(described_class.cashier).to be_nil
    end

    it "is nil when no account is set" do
      expect(described_class.cashier).to be_nil
    end

    it "returns an explicitly assigned cashier without deriving" do
      cashier = create(:commerce_cashier, account: account)
      described_class.cashier = cashier
      expect(described_class.cashier).to eq(cashier)
    end
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `with-rvm bundle exec rspec spec/models/current_spec.rb`
Expected: FAIL — `NoMethodError: undefined method 'cashier'`.

- [ ] **Step 3: Implement the derivation**

Replace the whole `app/models/current.rb` with:

```ruby
# frozen_string_literal: true

class Current < ActiveSupport::CurrentAttributes
  attribute :account, :organization, :cashier

  def cashier
    attributes[:cashier] ||= account && Commerce::Cashier.current_for(account)
  end
end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `with-rvm bundle exec rspec spec/models/current_spec.rb`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add app/models/current.rb spec/models/current_spec.rb
git commit -m "✨ Derive Current.cashier from the open cashier"
```

---

## Task 4: Auto-attribute orders & invoices to `Current.cashier`

**Files:**
- Modify: `app/domains/commerce/models/order.rb`
- Modify: `app/domains/commerce/models/invoice.rb`
- Test: `spec/models/commerce/order_spec.rb`, `spec/models/commerce/invoice_spec.rb`

- [ ] **Step 1: Write the failing tests**

Add to `spec/models/commerce/order_spec.rb` (create the wrapper if the file is new):

```ruby
  describe "cashier auto-attribution" do
    let(:account) { create(:account) }

    after { Current.reset }

    it "assigns Current.cashier on create when none is given" do
      cashier = create(:commerce_cashier, account: account)
      Current.cashier = cashier
      expect(create(:commerce_order).cashier).to eq(cashier)
    end

    it "keeps an explicitly provided cashier" do
      explicit = create(:commerce_cashier, account: account)
      Current.cashier = create(:commerce_cashier, account: create(:account))
      expect(create(:commerce_order, cashier: explicit).cashier).to eq(explicit)
    end

    it "does not reassign on update" do
      order = create(:commerce_order) # no cashier in context
      Current.cashier = create(:commerce_cashier, account: account)
      order.update!(total_cents: 100)
      expect(order.reload.cashier).to be_nil
    end
  end
```

Add the analogous block to `spec/models/commerce/invoice_spec.rb`, swapping `:commerce_order` → `:commerce_invoice`:

```ruby
  describe "cashier auto-attribution" do
    let(:account) { create(:account) }

    after { Current.reset }

    it "assigns Current.cashier on create when none is given" do
      cashier = create(:commerce_cashier, account: account)
      Current.cashier = cashier
      expect(create(:commerce_invoice).cashier).to eq(cashier)
    end

    it "keeps an explicitly provided cashier" do
      explicit = create(:commerce_cashier, account: account)
      Current.cashier = create(:commerce_cashier, account: create(:account))
      expect(create(:commerce_invoice, cashier: explicit).cashier).to eq(explicit)
    end

    it "does not reassign on update" do
      invoice = create(:commerce_invoice)
      Current.cashier = create(:commerce_cashier, account: account)
      invoice.update!(total_cents: 100)
      expect(invoice.reload.cashier).to be_nil
    end
  end
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `with-rvm bundle exec rspec spec/models/commerce/order_spec.rb spec/models/commerce/invoice_spec.rb -e "cashier auto-attribution"`
Expected: FAIL — created records have `cashier == nil` when one is in context.

- [ ] **Step 3: Implement the hooks**

In `app/domains/commerce/models/order.rb`, add directly under the `belongs_to :cashier …` association line:

```ruby
    before_create { self.cashier ||= Current.cashier }
```

In `app/domains/commerce/models/invoice.rb`, add a `belongs_to :cashier` check — if the association is already declared, add the same hook near it; otherwise add both:

```ruby
    before_create { self.cashier ||= Current.cashier }
```

(Confirm `Commerce::Invoice` already declares `belongs_to :cashier, class_name: "Commerce::Cashier", optional: true, inverse_of: :invoices`; it is referenced by `Cashier has_many :invoices`. If missing, add it.)

- [ ] **Step 4: Run tests to verify they pass**

Run: `with-rvm bundle exec rspec spec/models/commerce/order_spec.rb spec/models/commerce/invoice_spec.rb -e "cashier auto-attribution"`
Expected: PASS.

- [ ] **Step 5: Guard against regressions**

Run: `with-rvm bundle exec rspec spec/models/commerce`
Expected: PASS (the `||=` must not break specs that pass `cashier:` explicitly).

- [ ] **Step 6: Commit**

```bash
git add app/domains/commerce/models/order.rb app/domains/commerce/models/invoice.rb spec/models/commerce/order_spec.rb spec/models/commerce/invoice_spec.rb
git commit -m "✨ Auto-attribute orders & invoices to the open cashier"
```

---

## Task 5: `Commerce::CashierCheckin` service

**Files:**
- Create: `app/domains/commerce/services/cashier_checkin.rb`
- Test: `spec/domains/commerce/services/cashier_checkin_spec.rb`

- [ ] **Step 1: Write the failing test**

Create `spec/domains/commerce/services/cashier_checkin_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::CashierCheckin do
  let(:account) { create(:account) }

  describe ".call" do
    it "opens a cashier with the opening float in the org currency" do
      cashier = described_class.call(account: account, opening_cash_cents: 200_000)

      expect(cashier).to be_persisted
      expect(cashier).to be_open
      expect(cashier.account).to eq(account)
      expect(cashier.opening_cash).to eq(Money.new(200_000, Organization.current.currency))
      expect(cashier.opened_at).to be_present
    end

    it "raises when the account already has an open cashier" do
      create(:commerce_cashier, account: account)

      expect {
        described_class.call(account: account, opening_cash_cents: 100)
      }.to raise_error(ActiveRecord::RecordInvalid)
    end
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/commerce/services/cashier_checkin_spec.rb`
Expected: FAIL — `uninitialized constant Commerce::CashierCheckin`.

- [ ] **Step 3: Implement the service**

Create `app/domains/commerce/services/cashier_checkin.rb`:

```ruby
# frozen_string_literal: true

module Commerce
  # Opens a cash-register session for an account at the start of the day.
  # Fails (RecordInvalid) when the account already has an open cashier.
  class CashierCheckin < ApplicationBase
    def call(account:, opening_cash_cents:)
      Commerce::Cashier.create!(
        account: account,
        state: :open,
        opened_at: Time.current,
        opening_cash: Money.new(opening_cash_cents.to_i, Organization.current.currency)
      )
    end
  end
end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `with-rvm bundle exec rspec spec/domains/commerce/services/cashier_checkin_spec.rb`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add app/domains/commerce/services/cashier_checkin.rb spec/domains/commerce/services/cashier_checkin_spec.rb
git commit -m "✨ Commerce::CashierCheckin service"
```

---

## Task 6: `Commerce::CashierCheckout` service

**Files:**
- Create: `app/domains/commerce/services/cashier_checkout.rb`
- Test: `spec/domains/commerce/services/cashier_checkout_spec.rb`

- [ ] **Step 1: Write the failing test**

Create `spec/domains/commerce/services/cashier_checkout_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::CashierCheckout do
  let(:account) { create(:account) }
  let(:cashier) { create(:commerce_cashier, account: account, opening_cash_cents: 200_000) }

  describe ".call" do
    it "closes the cashier with the counted closing cash" do
      described_class.call(cashier: cashier, closing_cash_cents: 1_165_000)

      expect(cashier.reload).to be_closed
      expect(cashier.closing_cash).to eq(Money.new(1_165_000, Organization.current.currency))
      expect(cashier.closed_at).to be_present
    end

    it "snapshots order and invoice totals into their columns" do
      create(:commerce_invoice, :paid, cashier: cashier, total_cents: 120_000)
      create(:commerce_order, cashier: cashier).update_columns(status: "completed", total_cents: 845_000)

      described_class.call(cashier: cashier, closing_cash_cents: 0)

      expect(cashier.reload.invoices_total_cents).to eq(120_000)
      expect(cashier.orders_total_cents).to eq(845_000)
    end
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/commerce/services/cashier_checkout_spec.rb`
Expected: FAIL — `uninitialized constant Commerce::CashierCheckout`.

- [ ] **Step 3: Implement the service**

Create `app/domains/commerce/services/cashier_checkout.rb`:

```ruby
# frozen_string_literal: true

module Commerce
  # Closes a cash-register session at the end of the day: records the counted
  # closing cash and snapshots the live order/invoice totals into their columns.
  # Closing the last open cashier triggers GuaranteeReconciliationJob via the
  # Cashier#after_update callback.
  class CashierCheckout < ApplicationBase
    def call(cashier:, closing_cash_cents:)
      currency = Organization.current.currency

      cashier.update!(
        state: :closed,
        closed_at: Time.current,
        closing_cash: Money.new(closing_cash_cents.to_i, currency),
        orders_total: cashier.orders_total,
        invoices_total: cashier.invoices_total
      )
      cashier
    end
  end
end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `with-rvm bundle exec rspec spec/domains/commerce/services/cashier_checkout_spec.rb`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add app/domains/commerce/services/cashier_checkout.rb spec/domains/commerce/services/cashier_checkout_spec.rb
git commit -m "✨ Commerce::CashierCheckout service"
```

---

## Task 7: ChatChannel `#checkin` / `#checkout` actions

**Files:**
- Modify: `app/domains/assistant/channels/chat_channel.rb`
- Test: `spec/channels/assistant/chat_channel_spec.rb`

- [ ] **Step 1: Write the failing tests**

Append to `spec/channels/assistant/chat_channel_spec.rb`, inside the top-level describe block:

```ruby
  describe "#checkin" do
    before { subscribe }

    it "opens a cashier for the account" do
      expect {
        perform(:checkin, { "opening_cash_cents" => 200_000 })
      }.to change { Commerce::Cashier.open.where(account: account).count }.by(1)
    end

    it "broadcasts the open cashier to the account stream" do
      expect {
        perform(:checkin, { "opening_cash_cents" => 200_000 })
      }.to have_broadcasted_to(account).with(
        a_hash_including("cashier" => a_hash_including("state" => "open"))
      )
    end

    it "broadcasts an error when a cashier is already open" do
      create(:commerce_cashier, account: account)
      expect {
        perform(:checkin, { "opening_cash_cents" => 100 })
      }.to have_broadcasted_to(account).with(a_hash_including("cashier_error"))
    end
  end

  describe "#checkout" do
    before { subscribe }

    it "closes the account's open cashier" do
      cashier = create(:commerce_cashier, account: account)
      perform(:checkout, { "closing_cash_cents" => 0 })
      expect(cashier.reload).to be_closed
    end

    it "broadcasts cashier: nil to the account stream" do
      create(:commerce_cashier, account: account)
      expect {
        perform(:checkout, { "closing_cash_cents" => 0 })
      }.to have_broadcasted_to(account).with(a_hash_including("cashier" => nil))
    end
  end
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `with-rvm bundle exec rspec spec/channels/assistant/chat_channel_spec.rb`
Expected: FAIL — `No action found: checkin/checkout`.

- [ ] **Step 3: Implement the actions**

In `app/domains/assistant/channels/chat_channel.rb`, add inside the class after `#ask`:

```ruby
    def checkin(data)
      cashier = Commerce::CashierCheckin.call(
        account: current_account,
        opening_cash_cents: data["opening_cash_cents"]
      )
      Current.cashier = cashier
      broadcast_to(current_account, { cashier: cashier.to_string_hash_chat })
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique => e
      broadcast_to(current_account, { cashier_error: e.message })
    end

    def checkout(data)
      cashier = Commerce::Cashier.current_for(current_account)
      return broadcast_to(current_account, { cashier: nil }) if cashier.nil?

      Commerce::CashierCheckout.call(
        cashier: cashier,
        closing_cash_cents: data["closing_cash_cents"]
      )
      Current.cashier = nil
      broadcast_to(current_account, { cashier: nil })
    end
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `with-rvm bundle exec rspec spec/channels/assistant/chat_channel_spec.rb`
Expected: PASS (including the pre-existing `#subscribed`/`#ask` examples).

- [ ] **Step 5: Commit**

```bash
git add app/domains/assistant/channels/chat_channel.rb spec/channels/assistant/chat_channel_spec.rb
git commit -m "✨ ChatChannel checkin/checkout actions"
```

---

## Task 8: Broadcast `currency` + `cashier` on subscribe

**Files:**
- Modify: `app/domains/assistant/jobs/broadcast_on_subscribe_job.rb`
- Test: `spec/domains/assistant/jobs/broadcast_on_subscribe_job_spec.rb` (create if absent)

- [ ] **Step 1: Write the failing test**

Create/append `spec/domains/assistant/jobs/broadcast_on_subscribe_job_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::BroadcastOnSubscribeJob, type: :job do
  let(:account) { create(:account) }

  before do
    Current.account = account
    Current.organization = Organization.current
  end

  after { Current.reset }

  it "includes the organization currency" do
    expect_any_instance_of(described_class).to receive(:broadcast_to) do |_job, _tenant, payload|
      expect(payload[:currency]).to eq(Organization.current.currency)
    end
    described_class.new.perform
  end

  it "includes the open cashier when one exists" do
    create(:commerce_cashier, account: account)
    expect_any_instance_of(described_class).to receive(:broadcast_to) do |_job, _tenant, payload|
      expect(payload[:cashier]).to include("state" => "open")
    end
    described_class.new.perform
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/assistant/jobs/broadcast_on_subscribe_job_spec.rb`
Expected: FAIL — payload has no `currency`/`cashier` keys.

- [ ] **Step 3: Implement the broadcast additions**

In `app/domains/assistant/jobs/broadcast_on_subscribe_job.rb`, add these two lines inside the `Jbuilder.new do |json| … end` block in `careapp_context`:

```ruby
        json.currency Organization.current.currency
        json.cashier Commerce::Cashier.current_for(Current.account)&.to_string_hash_chat
```

- [ ] **Step 4: Run test to verify it passes**

Run: `with-rvm bundle exec rspec spec/domains/assistant/jobs/broadcast_on_subscribe_job_spec.rb`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add app/domains/assistant/jobs/broadcast_on_subscribe_job.rb spec/domains/assistant/jobs/broadcast_on_subscribe_job_spec.rb
git commit -m "✨ Broadcast currency & open cashier on subscribe"
```

---

## Task 9: `CareAppContext` — cashier / currency / cashierError state

**Files:**
- Modify: `app/frontend/features/Chat/CareAppContext.jsx`
- Test: `app/frontend/features/Chat/__tests__/CareAppContext.test.jsx`

- [ ] **Step 1: Write the failing tests**

Append to the `describe("CareAppProvider / useCareApp", …)` block in `app/frontend/features/Chat/__tests__/CareAppContext.test.jsx`:

```jsx
  it("defaults cashier to null and currency to PHP", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper });
    expect(result.current.cashier).toBeNull();
    expect(result.current.currency).toBe("PHP");
    expect(result.current.cashierError).toBeNull();
  });

  it("exposes setters for cashier, currency and cashierError", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper });
    expect(typeof result.current.setCashier).toBe("function");
    expect(typeof result.current.setCurrency).toBe("function");
    expect(typeof result.current.setCashierError).toBe("function");
  });

  it("updates cashier when setCashier is called", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper });
    act(() => {
      result.current.setCashier({ hashid: "T-ABC", state: "open" });
    });
    expect(result.current.cashier).toEqual({ hashid: "T-ABC", state: "open" });
  });
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `npm test -- app/frontend/features/Chat/__tests__/CareAppContext.test.jsx -t "cashier"`
Expected: FAIL — `cashier`/`currency`/`setCashier` are undefined.

- [ ] **Step 3: Implement context changes**

In `app/frontend/features/Chat/CareAppContext.jsx`:

Add state declarations next to the other `useState` calls in `CareAppProvider`:

```jsx
  const [cashier, setCashier] = useState(null);
  const [currency, setCurrency] = useState("PHP");
  const [cashierError, setCashierError] = useState(null);
```

Add these handlers inside the `received(data)` callback (alongside the existing `if ("orders" in data) …` lines):

```jsx
      if ("currency" in data) setCurrency(data.currency);
      if ("cashier" in data) setCashier(data.cashier);
      if ("cashier_error" in data) setCashierError(data.cashier_error);
```

Add to the context `value={{ … }}` object:

```jsx
        cashier,
        setCashier,
        currency,
        setCurrency,
        cashierError,
        setCashierError,
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `npm test -- app/frontend/features/Chat/__tests__/CareAppContext.test.jsx`
Expected: PASS (new + existing examples).

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/CareAppContext.jsx app/frontend/features/Chat/__tests__/CareAppContext.test.jsx
git commit -m "✨ CareAppContext: hydrate cashier, currency, error"
```

---

## Task 10: `CheckinModal` component

**Files:**
- Create: `app/frontend/features/Chat/Cashier/CheckinModal.jsx`
- Test: `app/frontend/features/Chat/Cashier/__tests__/CheckinModal.test.jsx`

- [ ] **Step 1: Write the failing test**

Create `app/frontend/features/Chat/Cashier/__tests__/CheckinModal.test.jsx`:

```jsx
import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { CheckinModal } from "../CheckinModal";

function renderModal(props = {}) {
  const defaults = { open: true, currency: "PHP", onCheckin: jest.fn() };
  return render(<CheckinModal {...defaults} {...props} />);
}

describe("CheckinModal", () => {
  beforeEach(() => jest.clearAllMocks());

  it("renders a dialog with the start-your-day heading", () => {
    renderModal();
    expect(screen.getByRole("dialog")).toBeInTheDocument();
    expect(screen.getByText(/start your day/i)).toBeInTheDocument();
  });

  it("calls onCheckin with the opening float converted to cents", async () => {
    const onCheckin = jest.fn();
    const user = userEvent.setup();
    renderModal({ onCheckin });
    await user.type(screen.getByLabelText(/opening cash/i), "2000");
    await user.click(screen.getByRole("button", { name: /check in/i }));
    expect(onCheckin).toHaveBeenCalledWith(200000);
  });

  it("disables Check In when the float is empty", () => {
    renderModal();
    expect(screen.getByRole("button", { name: /check in/i })).toBeDisabled();
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `npm test -- app/frontend/features/Chat/Cashier/__tests__/CheckinModal.test.jsx`
Expected: FAIL — module `../CheckinModal` not found.

- [ ] **Step 3: Implement the component**

Create `app/frontend/features/Chat/Cashier/CheckinModal.jsx`:

```jsx
import { useState } from "react";
import {
  Dialog,
  DialogTitle,
  DialogDescription,
  DialogBody,
  DialogActions,
} from "@/components/catalyst/dialog";
import { Field, Label } from "@/components/catalyst/fieldset";
import { Input } from "@/components/catalyst/input";
import { Button } from "@/components/catalyst/button";

export function CheckinModal({ open, currency, onCheckin }) {
  const [amount, setAmount] = useState("");
  const valid = amount !== "" && !Number.isNaN(Number(amount));

  return (
    <Dialog open={open} onClose={() => {}} size="sm">
      <DialogTitle>🔓 Start your day</DialogTitle>
      <DialogDescription>
        Count your opening cash float to open the register.
      </DialogDescription>
      <DialogBody>
        <Field>
          <Label>Opening cash float ({currency})</Label>
          <Input
            autoFocus
            type="number"
            inputMode="decimal"
            min="0"
            value={amount}
            onChange={(e) => setAmount(e.target.value)}
            placeholder="0.00"
          />
        </Field>
      </DialogBody>
      <DialogActions>
        <Button
          disabled={!valid}
          onClick={() => onCheckin(Math.round(Number(amount) * 100))}
        >
          Check In
        </Button>
      </DialogActions>
    </Dialog>
  );
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `npm test -- app/frontend/features/Chat/Cashier/__tests__/CheckinModal.test.jsx`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/Cashier/CheckinModal.jsx app/frontend/features/Chat/Cashier/__tests__/CheckinModal.test.jsx
git commit -m "✨ CheckinModal — blocking opening-float dialog"
```

---

## Task 11: `CheckoutModal` component

**Files:**
- Create: `app/frontend/features/Chat/Cashier/CheckoutModal.jsx`
- Test: `app/frontend/features/Chat/Cashier/__tests__/CheckoutModal.test.jsx`

- [ ] **Step 1: Write the failing test**

Create `app/frontend/features/Chat/Cashier/__tests__/CheckoutModal.test.jsx`:

```jsx
import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { CheckoutModal } from "../CheckoutModal";

const CASHIER = {
  opening_cash: { cents: 200000, currency_iso: "PHP" },
  invoices_total: { cents: 120000, currency_iso: "PHP" },
};

function renderModal(props = {}) {
  const defaults = { cashier: CASHIER, onCheckout: jest.fn(), onDismiss: jest.fn() };
  return render(<CheckoutModal {...defaults} {...props} />);
}

describe("CheckoutModal", () => {
  beforeEach(() => jest.clearAllMocks());

  it("shows the expected drawer as opening + invoices total", () => {
    renderModal();
    // 200000 + 120000 = 320000 cents => ₱3,200.00
    expect(screen.getByText(/₱3,200\.00/)).toBeInTheDocument();
  });

  it("calls onCheckout with the counted closing cash in cents", async () => {
    const onCheckout = jest.fn();
    const user = userEvent.setup();
    renderModal({ onCheckout });
    await user.type(screen.getByLabelText(/counted closing/i), "3200");
    await user.click(screen.getByRole("button", { name: /check out/i }));
    expect(onCheckout).toHaveBeenCalledWith(320000);
  });

  it("calls onDismiss when Cancel is clicked", async () => {
    const onDismiss = jest.fn();
    const user = userEvent.setup();
    renderModal({ onDismiss });
    await user.click(screen.getByRole("button", { name: /cancel/i }));
    expect(onDismiss).toHaveBeenCalledTimes(1);
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `npm test -- app/frontend/features/Chat/Cashier/__tests__/CheckoutModal.test.jsx`
Expected: FAIL — module `../CheckoutModal` not found.

- [ ] **Step 3: Implement the component**

Create `app/frontend/features/Chat/Cashier/CheckoutModal.jsx`:

```jsx
import { useState } from "react";
import {
  Dialog,
  DialogTitle,
  DialogBody,
  DialogActions,
} from "@/components/catalyst/dialog";
import { Field, Label } from "@/components/catalyst/fieldset";
import { Input } from "@/components/catalyst/input";
import { Button } from "@/components/catalyst/button";
import { formatMoney } from "@/features/Chat/moneyUtils";

export function CheckoutModal({ cashier, onCheckout, onDismiss }) {
  const [amount, setAmount] = useState("");
  const currencyIso = cashier.opening_cash.currency_iso;
  const expectedCents = cashier.opening_cash.cents + cashier.invoices_total.cents;
  const valid = amount !== "" && !Number.isNaN(Number(amount));
  const countedCents = valid ? Math.round(Number(amount) * 100) : null;
  const varianceCents = countedCents === null ? null : countedCents - expectedCents;

  const money = (cents) => formatMoney({ cents, currency_iso: currencyIso });

  return (
    <Dialog open onClose={onDismiss} size="sm">
      <DialogTitle>Close your day</DialogTitle>
      <DialogBody className="space-y-2">
        <div className="flex justify-between">
          <span>Opening float</span>
          <span>{formatMoney(cashier.opening_cash)}</span>
        </div>
        <div className="flex justify-between">
          <span>Invoices total</span>
          <span>{formatMoney(cashier.invoices_total)}</span>
        </div>
        <div className="flex justify-between font-semibold">
          <span>Expected drawer</span>
          <span>{money(expectedCents)}</span>
        </div>
        <Field className="pt-2">
          <Label>Counted closing cash</Label>
          <Input
            autoFocus
            type="number"
            inputMode="decimal"
            min="0"
            value={amount}
            onChange={(e) => setAmount(e.target.value)}
            placeholder="0.00"
          />
        </Field>
        <div className="flex justify-between">
          <span>Variance</span>
          <span>{varianceCents === null ? "—" : money(varianceCents)}</span>
        </div>
      </DialogBody>
      <DialogActions>
        <Button plain onClick={onDismiss}>
          Cancel
        </Button>
        <Button disabled={!valid} onClick={() => onCheckout(countedCents)}>
          Check Out
        </Button>
      </DialogActions>
    </Dialog>
  );
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `npm test -- app/frontend/features/Chat/Cashier/__tests__/CheckoutModal.test.jsx`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/Cashier/CheckoutModal.jsx app/frontend/features/Chat/Cashier/__tests__/CheckoutModal.test.jsx
git commit -m "✨ CheckoutModal — expected drawer & variance"
```

---

## Task 12: `CashierBar` component

**Files:**
- Create: `app/frontend/features/Chat/Cashier/CashierBar.jsx`
- Test: `app/frontend/features/Chat/Cashier/__tests__/CashierBar.test.jsx`

- [ ] **Step 1: Write the failing test**

Create `app/frontend/features/Chat/Cashier/__tests__/CashierBar.test.jsx`:

```jsx
import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { CashierBar } from "../CashierBar";

const CASHIER = {
  name: "Maria",
  state: "open",
  opening_cash: { cents: 200000, currency_iso: "PHP" },
};

function renderBar(props = {}) {
  const defaults = { cashier: CASHIER, onCheckOut: jest.fn() };
  return render(<CashierBar {...defaults} {...props} />);
}

describe("CashierBar", () => {
  beforeEach(() => jest.clearAllMocks());

  it("shows the cashier name and opening float", () => {
    renderBar();
    expect(screen.getByText(/Maria/)).toBeInTheDocument();
    expect(screen.getByText(/₱2,000\.00/)).toBeInTheDocument();
  });

  it("calls onCheckOut when the Check Out button is clicked", async () => {
    const onCheckOut = jest.fn();
    const user = userEvent.setup();
    renderBar({ onCheckOut });
    await user.click(screen.getByRole("button", { name: /check out/i }));
    expect(onCheckOut).toHaveBeenCalledTimes(1);
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `npm test -- app/frontend/features/Chat/Cashier/__tests__/CashierBar.test.jsx`
Expected: FAIL — module `../CashierBar` not found.

- [ ] **Step 3: Implement the component**

Create `app/frontend/features/Chat/Cashier/CashierBar.jsx`:

```jsx
import { Button } from "@/components/catalyst/button";
import { formatMoney } from "@/features/Chat/moneyUtils";

export function CashierBar({ cashier, onCheckOut }) {
  return (
    <div className="flex items-center justify-between gap-3 rounded-lg border border-zinc-200 bg-zinc-50 px-4 py-2 text-sm dark:border-zinc-700 dark:bg-zinc-800">
      <span className="flex items-center gap-2">
        <span aria-hidden>🟢</span>
        <span className="font-medium">Open</span>
        <span className="text-zinc-500">·</span>
        <span>{cashier.name}</span>
        <span className="text-zinc-500">·</span>
        <span>{formatMoney(cashier.opening_cash)}</span>
      </span>
      <Button plain onClick={onCheckOut}>
        Check Out
      </Button>
    </div>
  );
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `npm test -- app/frontend/features/Chat/Cashier/__tests__/CashierBar.test.jsx`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/Cashier/CashierBar.jsx app/frontend/features/Chat/Cashier/__tests__/CashierBar.test.jsx
git commit -m "✨ CashierBar — open-state status & check-out trigger"
```

---

## Task 13: Wire the gate into `Chat/index.jsx`

**Files:**
- Modify: `app/frontend/features/Chat/index.jsx`
- Test: `app/frontend/features/Chat/__tests__/ChatGate.test.jsx`

- [ ] **Step 1: Write the failing test**

Create `app/frontend/features/Chat/__tests__/ChatGate.test.jsx`:

```jsx
import { render, screen } from "@testing-library/react";
import { Chat } from "../index";
import * as CareApp from "../CareAppContext";

jest.mock("../Box", () => ({ ChatBox: () => <div data-testid="chatbox" /> }));
jest.mock("../Conversation", () => ({
  Conversation: () => <div data-testid="conversation" />,
}));

function mockCareApp(overrides = {}) {
  jest.spyOn(CareApp, "useCareApp").mockReturnValue({
    perform: jest.fn(),
    addBroadcastListener: jest.fn(() => () => {}),
    cashier: null,
    currency: "PHP",
    ...overrides,
  });
}

describe("Chat cashier gate", () => {
  beforeEach(() => jest.clearAllMocks());

  it("shows the check-in modal when there is no open cashier", () => {
    mockCareApp({ cashier: null });
    render(<Chat />);
    expect(screen.getByText(/start your day/i)).toBeInTheDocument();
  });

  it("shows the cashier bar and no check-in modal when a cashier is open", () => {
    mockCareApp({
      cashier: {
        name: "Maria",
        state: "open",
        opening_cash: { cents: 200000, currency_iso: "PHP" },
      },
    });
    render(<Chat />);
    expect(screen.queryByText(/start your day/i)).not.toBeInTheDocument();
    expect(screen.getByText(/Maria/)).toBeInTheDocument();
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `npm test -- app/frontend/features/Chat/__tests__/ChatGate.test.jsx`
Expected: FAIL — no check-in modal / cashier bar rendered yet.

- [ ] **Step 3: Implement the integration**

Replace `app/frontend/features/Chat/index.jsx` with:

```jsx
import { ChatBox } from "./Box";
import { Conversation } from "./Conversation";
import { AutocompleteProvider } from "./AutocompleteContext";
import { useCareApp } from "./CareAppContext";
import { CheckinModal } from "./Cashier/CheckinModal";
import { CheckoutModal } from "./Cashier/CheckoutModal";
import { CashierBar } from "./Cashier/CashierBar";
import { useCallback, useEffect, useRef, useState } from "react";

export function Chat() {
  const conversationRef = useRef(null);
  const [thinking, setThinking] = useState(false);
  const [sending, setSending] = useState(null);
  const [checkingOut, setCheckingOut] = useState(false);
  const { perform, addBroadcastListener, cashier, currency } = useCareApp();

  useEffect(() => {
    return addBroadcastListener((data) => {
      if ("thinking" in data) setThinking(!!data.thinking);

      if ("reply" in data) {
        if (data.reply.role === "user") setSending(null);
        conversationRef.current?.addMessage(data.reply);
      }
    });
  }, [addBroadcastListener]);

  const onSubmit = useCallback((text) => {
    setSending(text);
    requestAnimationFrame(() => {
      perform("ask", { message: text });
    });
  }, [perform]);

  const onCheckin = useCallback(
    (opening_cash_cents) => perform("checkin", { opening_cash_cents }),
    [perform],
  );

  const onCheckout = useCallback(
    (closing_cash_cents) => {
      perform("checkout", { closing_cash_cents });
      setCheckingOut(false);
    },
    [perform],
  );

  return (
    <AutocompleteProvider>
      <div className="flex flex-col justify-center min-h-[800px]">
        {cashier && (
          <CashierBar cashier={cashier} onCheckOut={() => setCheckingOut(true)} />
        )}
        <Conversation
          ref={conversationRef}
          thinking={thinking}
          sending={sending}
        />
        <ChatBox className="mt-[40px]" minHeight={100} onSubmit={onSubmit} />
      </div>

      <CheckinModal open={!cashier} currency={currency} onCheckin={onCheckin} />

      {cashier && checkingOut && (
        <CheckoutModal
          cashier={cashier}
          onCheckout={onCheckout}
          onDismiss={() => setCheckingOut(false)}
        />
      )}
    </AutocompleteProvider>
  );
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `npm test -- app/frontend/features/Chat/__tests__/ChatGate.test.jsx`
Expected: PASS.

- [ ] **Step 5: Run the surrounding suites for regressions**

Run: `npm test -- app/frontend/features/Chat`
Expected: PASS (existing `ChatPage.integration.test.jsx` and others still green; update any that assumed `useCareApp` had no `cashier`).

- [ ] **Step 6: Commit**

```bash
git add app/frontend/features/Chat/index.jsx app/frontend/features/Chat/__tests__/ChatGate.test.jsx
git commit -m "✨ Gate Chat behind cashier check-in / check-out"
```

---

## Task 14: Full-suite verification, lint, docs

**Files:**
- Modify: `app/domains/commerce/ARCHITECTURE.md` (cashier lifecycle section)

- [ ] **Step 1: Run the touched Ruby specs**

Run: `with-rvm bundle exec rspec spec/models/commerce spec/models/current_spec.rb spec/models/organization_spec.rb spec/domains/commerce/services spec/channels/assistant/chat_channel_spec.rb spec/domains/assistant/jobs/broadcast_on_subscribe_job_spec.rb`
Expected: PASS.

- [ ] **Step 2: Run the frontend suite**

Run: `npm test -- app/frontend/features/Chat`
Expected: PASS.

- [ ] **Step 3: Lint changed files**

Run: `with-rvm bundle exec rubocop app/models/current.rb app/domains/commerce/models/cashier.rb app/domains/commerce/models/order.rb app/domains/commerce/models/invoice.rb app/domains/commerce/services/cashier_checkin.rb app/domains/commerce/services/cashier_checkout.rb app/domains/assistant/channels/chat_channel.rb app/domains/assistant/jobs/broadcast_on_subscribe_job.rb`
Run: `npm run -- lint:js --fix`
Expected: no offenses (fix any reported).

- [ ] **Step 4: Update domain docs**

In `app/domains/commerce/ARCHITECTURE.md`, under the Cashier section (around the `### Cashier (Commerce::Cashier)` heading), add a short subsection documenting:
- check-in (`Commerce::CashierCheckin`) opens a cashier with an opening float; only one open cashier per account (model validation + partial unique index `index_open_cashier_per_account`);
- check-out (`Commerce::CashierCheckout`) records closing cash, snapshots totals, closes, and (when last open) triggers `GuaranteeReconciliationJob`;
- `Current.cashier` is derived from the open cashier and auto-assigned to new orders/invoices via `before_create`;
- transport is `Assistant::ChatChannel#checkin/#checkout` broadcasting a `cashier` payload; the org `currency` setting drives money currency.

- [ ] **Step 5: Commit**

```bash
git add app/domains/commerce/ARCHITECTURE.md
git commit -m "📝 Document cashier check-in/out lifecycle"
```

- [ ] **Step 6: Refresh the knowledge graph**

Run: `graphify update .`

---

## Self-Review Notes

- **Spec coverage:** §3.1 currency → Task 1; §3.2 scope/validation/serialization → Task 2; §3.3 unique index → Task 2; §3.4 services → Tasks 5–6; §3.5 `Current.cashier` → Task 3; §3.6 auto-attribution → Task 4; §3.7 channel actions → Task 7; §3.8 subscribe broadcast → Task 8; §4.1 context → Task 9; §4.2 components → Tasks 10–12; §4.3 integration → Task 13; §7 testing folded into every task; docs → Task 14.
- **Type/name consistency:** services `Commerce::CashierCheckin` / `Commerce::CashierCheckout` (flat namespace, matching `Commerce::GuaranteeReconciliation`; deliberately *not* nested under the `Cashier` model class to avoid a Zeitwerk conflict — this is the one deviation from the spec's `Commerce::Cashier::Checkin` naming). Channel payload keys: `cashier`, `cashier_error`, `currency`. perform actions: `checkin {opening_cash_cents}`, `checkout {closing_cash_cents}`. Context exposes `cashier`, `currency`, `cashierError` + setters. Expected drawer = `opening_cash.cents + invoices_total.cents` everywhere.
- **Open assumption surfaced during planning:** Task 4 assumes the `:commerce_order` / `:commerce_invoice` factories do **not** set a cashier by default (confirmed by existing specs that pass `cashier:` explicitly). If a factory sets one, drop the `cashier` from that factory's defaults before Step 4.
