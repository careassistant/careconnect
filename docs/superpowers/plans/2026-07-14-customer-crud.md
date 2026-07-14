# Customer CRUD Interface Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a full CRUD interface for `Customer::Record` at `/customers`, replacing the stub `CustomersPage.tsx`, per `docs/superpowers/specs/2026-07-14-customer-crud-design.md`.

**Architecture:** Rails API (`API::CustomersController` + three read-only nested controllers under `API::Customers::`) backing a React frontend (`features/Customer/`) that mirrors the existing `features/Provider/` structure. `CustomersPage.tsx` becomes a nested-routing boundary (already wired as `/customers/*` in `App.tsx`).

**Tech Stack:** Rails 7 (ros-apartment multi-tenancy), RSpec + FactoryBot + Devise (`sign_in`), React 19 + TypeScript, @tanstack/react-query 5 (including `useInfiniteQuery`), react-hook-form, recharts, dayjs, Jest 30 + React Testing Library.

## Global Constraints

- Controller module is `API` (all-caps — see `config/initializers/inflections.rb:30`, `inflect.acronym "API"`), e.g. `API::CustomersController`, `API::Customers::SessionSummaryController`.
- `Customer::Record` lookup by external id uses `Customer::Record.find_by_hashid(params[:id])` (the `HashID` concern) — **not** `find_by!(code:)`, which is `Provider::Profile`'s separate `CodeHashids`/`Hashid::Rails` setup.
- `Customer::Record` does **not** include `HasManyContacts`. Contact fields (`email`, `msisdn`) are plain columns; address is a single `full_address` virtual setter (`FullAddress` concern) that parses free text into `address_line_1`/`city`/`state`/`country_code`/`zipcode`. Do not build a contact-upsert helper like `API::ProvidersController` has — permit `:email`, `:msisdn`, `:full_address` directly.
- No `destroy` action anywhere in this feature — Create/Read/Update only.
- The "email or phone required" rule is enforced in `API::CustomersController` only (controller-level check), not added to the `Customer::Record` model — the AI assistant's `Customer::ChatAgent::Tools::Create`-style tools must still be able to create contact-less walk-ins.
- The "anonymous customers capped to last 7 days" rule is enforced server-side, unconditionally, whenever `scope=anonymous` — never trust a client-supplied date filter to override it.
- Follow `rspec-patterns` (real data over mocks, factory traits for state, `change` matcher for mutations, `sign_in account` for request specs — see `spec/requests/api/invoices_spec.rb` for the exact convention) and `jest-rtl-patterns` (inline render helpers, fresh `QueryClient` per render with `retry: false`, `getByRole`/`getByLabelText` queries, `userEvent` over `fireEvent`).
- Run `bundle exec rubocop` on changed Ruby files and fix offenses before committing (per project CLAUDE.md).

---

## File Structure

```
config/routes/api.rb                                          (modify)
app/controllers/api/customers_controller.rb                    (new)
app/controllers/api/customers/session_summary_controller.rb    (new)
app/controllers/api/customers/bookings_controller.rb           (new)
app/controllers/api/customers/invoices_controller.rb           (new)
spec/factories/customer/records_factory.rb                     (modify — add :anonymous trait)
spec/factories/calendar/events_factory.rb                      (modify — add :occured_session trait)
spec/requests/api/customers_spec.rb                             (new)
spec/requests/api/customers/session_summary_spec.rb             (new)
spec/requests/api/customers/bookings_spec.rb                    (new)
spec/requests/api/customers/invoices_spec.rb                    (new)

app/frontend/features/Customer/useCustomer.ts                              (new)
app/frontend/features/Customer/__tests__/useCustomer.test.tsx              (new)
app/frontend/features/Customer/CustomerList.tsx                            (new)
app/frontend/features/Customer/__tests__/CustomerList.test.tsx             (new)
app/frontend/features/Customer/CustomerForm.tsx                            (new)
app/frontend/features/Customer/__tests__/CustomerForm.test.tsx             (new)
app/frontend/features/Customer/Sessions/useCustomerSessionSummary.ts       (new)
app/frontend/features/Customer/Sessions/CustomerSessionChart.tsx           (new)
app/frontend/features/Customer/Sessions/__tests__/CustomerSessionChart.test.tsx (new)
app/frontend/features/Customer/Bookings/useCustomerBookings.ts             (new)
app/frontend/features/Customer/Bookings/CustomerBookingsList.tsx           (new)
app/frontend/features/Customer/Bookings/__tests__/CustomerBookingsList.test.tsx (new)
app/frontend/features/Customer/Invoices/useCustomerInvoices.ts             (new)
app/frontend/features/Customer/Invoices/CustomerInvoiceList.tsx            (new)
app/frontend/features/Customer/Invoices/__tests__/CustomerInvoiceList.test.tsx (new)
app/frontend/pages/CustomersPage.tsx                                       (rewrite)
app/frontend/pages/CustomerFormPage.tsx                                    (new)
app/frontend/pages/CustomerDetailPage.tsx                                  (new)
app/frontend/pages/__tests__/CustomersPage.test.tsx                        (new)
```

`App.tsx` already routes `/customers/*` to `CustomersPage` (line 71) — no change needed there.

---

### Task 1: `API::CustomersController#index` and `#show`

**Files:**
- Create: `config/routes/api.rb` — modify to add the `customers` resource block (also used by later tasks)
- Create: `app/controllers/api/customers_controller.rb`
- Modify: `spec/factories/customer/records_factory.rb` — add `:anonymous` trait
- Test: `spec/requests/api/customers_spec.rb`

**Interfaces:**
- Consumes: `Customer::Record.identified`, `.anonymous`, `.search` scopes (`app/domains/customer/models/record.rb:83-94`, already exist); `Customer::Record#identified?`, `#hashid`
- Produces: `API::CustomersController#customer_summary(customer)` → `{id:, code:, name:, email:, msisdn:, identified:}`; `#customer_detail(customer)` → summary merged with `{full_address:, age:, birth_date:}`. Task 2 (`create`/`update`) renders with the same two private methods — do not rename them.

- [ ] **Step 1: Add the `:anonymous` factory trait**

```ruby
# spec/factories/customer/records_factory.rb
# frozen_string_literal: true

Faker::Config.locale = "en-US"
FactoryBot.define do
  factory :customer_record, class: "Customer::Record" do
    name { Faker::Name.name }
    birth_date { Faker::Date.birthday }
    email { Faker::Internet.email(name: name) }
    msisdn { Faker::PhoneNumber.cell_phone_in_e164 }

    trait :anonymous do
      email { nil }
      msisdn { nil }
    end
  end
end
```

- [ ] **Step 2: Add the `customers` resource to the API routes**

```ruby
# config/routes/api.rb
# frozen_string_literal: true

namespace :api do
  resource :me, only: [:show, :update], controller: :me

  namespace :catalog do
    resources :services, only: [:index, :show, :create, :update, :destroy]
    resources :products, only: [:index, :show, :create, :update, :destroy]
  end

  namespace :assistant do
    resources :messages, only: [:index]
  end

  resources :orders, only: [:index, :destroy] do
    resources :line_items, only: [:update, :destroy], module: :orders
  end

  resources :invoices, only: [:index, :create, :show] do
    collection { get :summary }
  end

  resources :sessions, only: [:update] do
    collection { get :summary }
  end

  resources :providers, only: [:index, :show, :create, :update, :destroy] do
    member { get :earnings, to: "providers/earnings#show" }
    resources :working_hours,
      only: [:index, :create, :update, :destroy],
      module: :providers
    resources :available_slots, only: [:index], module: :providers
    resources :payouts, only: [:index, :create, :show], module: :providers
  end

  resources :customers, only: [:index, :show, :create, :update] do
    member do
      get :session_summary, to: "customers/session_summary#show"
      get :bookings, to: "customers/bookings#index"
      get :invoices, to: "customers/invoices#index"
    end
  end
end
```

- [ ] **Step 3: Write the failing request spec for index and show**

```ruby
# spec/requests/api/customers_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::CustomersController", type: :request do
  let(:account) { create(:account) }

  before { sign_in account }

  describe "GET /api/customers" do
    let!(:identified) { create(:customer_record, name: "Jane Cruz") }
    let!(:anonymous_recent) { create(:customer_record, :anonymous, name: "Walk In A") }
    let!(:anonymous_old) do
      create(:customer_record, :anonymous, name: "Walk In B").tap { |c| c.update_column(:created_at, 10.days.ago) }
    end

    it "defaults to identified customers only" do
      get "/api/customers"

      expect(response).to have_http_status(:ok)
      names = response.parsed_body.map { |c| c["name"] }
      expect(names).to contain_exactly("Jane Cruz")
    end

    it "returns only anonymous customers created within the last 7 days for scope=anonymous" do
      get "/api/customers", params: {scope: "anonymous"}

      names = response.parsed_body.map { |c| c["name"] }
      expect(names).to contain_exactly("Walk In A")
    end

    it "ignores a client-supplied created_at override and still caps anonymous at 7 days" do
      get "/api/customers", params: {scope: "anonymous", created_at: 30.days.ago.iso8601}

      names = response.parsed_body.map { |c| c["name"] }
      expect(names).not_to include("Walk In B")
    end

    it "returns identified plus recent anonymous customers for scope=all" do
      get "/api/customers", params: {scope: "all"}

      names = response.parsed_body.map { |c| c["name"] }
      expect(names).to contain_exactly("Jane Cruz", "Walk In A")
    end

    it "filters by name search" do
      get "/api/customers", params: {q: "Jane"}

      names = response.parsed_body.map { |c| c["name"] }
      expect(names).to contain_exactly("Jane Cruz")
    end
  end

  describe "GET /api/customers/:id" do
    let(:customer) { create(:customer_record, name: "Jane Cruz") }

    it "returns the customer JSON with key fields" do
      get "/api/customers/#{customer.hashid}"

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body).to include("id", "name", "email", "msisdn", "identified", "full_address", "age", "birth_date")
      expect(body["identified"]).to be true
    end

    context "when anonymous" do
      let(:customer) { create(:customer_record, :anonymous, name: "Walk In") }

      it "reports identified as false" do
        get "/api/customers/#{customer.hashid}"
        expect(response.parsed_body["identified"]).to be false
      end
    end

    context "when the customer does not exist" do
      it "returns 404 customer_not_found" do
        hashid = customer.hashid
        customer.destroy!
        get "/api/customers/#{hashid}"
        expect(response).to have_http_status(:not_found)
        expect(response.parsed_body["error"]).to eq("customer_not_found")
      end
    end
  end
end
```

- [ ] **Step 4: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/requests/api/customers_spec.rb`
Expected: FAIL — `uninitialized constant API::CustomersController` (routes reference a controller that doesn't exist yet)

- [ ] **Step 5: Write the controller**

```ruby
# app/controllers/api/customers_controller.rb
# frozen_string_literal: true

module API
  class CustomersController < API::BaseController
    before_action :set_customer, only: [:show, :update]

    def index
      scope = case params[:scope]
              when "anonymous" then Customer::Record.anonymous.where(created_at: 7.days.ago..)
              when "all" then Customer::Record.identified.or(Customer::Record.anonymous.where(created_at: 7.days.ago..))
              else Customer::Record.identified
              end
      scope = scope.search(params[:q]) if params[:q].present?
      render json: scope.order(:name).map { |c| customer_summary(c) }
    end

    def show
      render json: customer_detail(@customer)
    end

    private

    def set_customer
      @customer = Customer::Record.find_by_hashid(params[:id])
    rescue ActiveRecord::RecordNotFound
      render_error(:customer_not_found, :not_found)
    end

    def customer_summary(customer)
      {
        id: customer.hashid,
        code: customer.hashid,
        name: customer.name,
        email: customer.email,
        msisdn: customer.msisdn,
        identified: customer.identified?
      }
    end

    def customer_detail(customer)
      customer_summary(customer).merge(
        full_address: customer.full_address,
        age: customer.age,
        birth_date: customer.birth_date
      )
    end
  end
end
```

- [ ] **Step 6: Run the spec to verify it passes**

Run: `with-rvm bin/rspec spec/requests/api/customers_spec.rb`
Expected: PASS (all `describe "GET /api/customers"` and `describe "GET /api/customers/:id"` examples green)

- [ ] **Step 7: Rubocop and commit**

```bash
with-rvm bundle exec rubocop app/controllers/api/customers_controller.rb config/routes/api.rb spec/factories/customer/records_factory.rb spec/requests/api/customers_spec.rb -a
git add config/routes/api.rb app/controllers/api/customers_controller.rb spec/factories/customer/records_factory.rb spec/requests/api/customers_spec.rb
git commit -m "✨ Add API::CustomersController index/show with identified/anonymous scope filtering"
```

---

### Task 2: `API::CustomersController#create` and `#update`

**Files:**
- Modify: `app/controllers/api/customers_controller.rb`
- Modify: `spec/requests/api/customers_spec.rb`

**Interfaces:**
- Consumes: `customer_summary`/`customer_detail` from Task 1 (unchanged signatures)
- Produces: nothing new consumed by later tasks — this closes out the customer profile CRUD surface

- [ ] **Step 1: Write the failing specs for create/update**

Append to `spec/requests/api/customers_spec.rb` (inside the existing `RSpec.describe "API::CustomersController"` block, after the `describe "GET /api/customers/:id"` block):

```ruby
  describe "POST /api/customers" do
    it "creates a customer with email" do
      expect {
        post "/api/customers", params: {name: "Maria Santos", email: "maria@example.com"}
      }.to change(Customer::Record, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(response.parsed_body["name"]).to eq("Maria Santos")
    end

    it "creates a customer with phone only" do
      post "/api/customers", params: {name: "Maria Santos", msisdn: "+639171234567"}
      expect(response).to have_http_status(:created)
    end

    it "returns 422 contact_required when neither email nor phone is given" do
      expect {
        post "/api/customers", params: {name: "Maria Santos"}
      }.not_to change(Customer::Record, :count)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to eq("contact_required")
    end

    it "returns 422 with validation errors for an invalid email" do
      post "/api/customers", params: {name: "Maria Santos", email: "not-an-email"}
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["errors"]).to be_present
    end
  end

  describe "PATCH /api/customers/:id" do
    let(:customer) { create(:customer_record, name: "Jane Cruz") }

    it "updates the customer's name" do
      patch "/api/customers/#{customer.hashid}", params: {name: "Jane C. Reyes"}
      expect(response).to have_http_status(:ok)
      expect(customer.reload.name).to eq("Jane C. Reyes")
    end

    context "when the customer is anonymous and gains an email" do
      let(:customer) { create(:customer_record, :anonymous, name: "Walk In") }

      it "identifies the customer" do
        patch "/api/customers/#{customer.hashid}", params: {email: "walkin@example.com"}
        expect(response).to have_http_status(:ok)
        expect(customer.reload.identified?).to be true
      end
    end

    context "when clearing both email and phone leaves no contact" do
      it "returns 422 contact_required and does not save" do
        patch "/api/customers/#{customer.hashid}", params: {email: "", msisdn: ""}
        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["error"]).to eq("contact_required")
        expect(customer.reload.email).to be_present
      end
    end
  end
```

- [ ] **Step 2: Run the specs to verify they fail**

Run: `with-rvm bin/rspec spec/requests/api/customers_spec.rb`
Expected: FAIL — `AbstractController::ActionNotFound` for `create`/`update` (routes exist from Task 1 but the controller has no actions yet)

- [ ] **Step 3: Implement create/update**

```ruby
# app/controllers/api/customers_controller.rb
# frozen_string_literal: true

module API
  class CustomersController < API::BaseController
    before_action :set_customer, only: [:show, :update]

    def index
      scope = case params[:scope]
              when "anonymous" then Customer::Record.anonymous.where(created_at: 7.days.ago..)
              when "all" then Customer::Record.identified.or(Customer::Record.anonymous.where(created_at: 7.days.ago..))
              else Customer::Record.identified
              end
      scope = scope.search(params[:q]) if params[:q].present?
      render json: scope.order(:name).map { |c| customer_summary(c) }
    end

    def show
      render json: customer_detail(@customer)
    end

    def create
      customer = Customer::Record.new(customer_params)
      return render_error(:contact_required, :unprocessable_entity) if contact_missing?(customer)

      customer.save!
      render json: customer_detail(customer), status: :created
    rescue ActiveRecord::RecordInvalid => e
      render json: {errors: e.record.errors.full_messages}, status: :unprocessable_entity
    end

    def update
      @customer.assign_attributes(customer_params)
      return render_error(:contact_required, :unprocessable_entity) if contact_missing?(@customer)

      @customer.save!
      render json: customer_detail(@customer)
    rescue ActiveRecord::RecordInvalid => e
      render json: {errors: e.record.errors.full_messages}, status: :unprocessable_entity
    end

    private

    def set_customer
      @customer = Customer::Record.find_by_hashid(params[:id])
    rescue ActiveRecord::RecordNotFound
      render_error(:customer_not_found, :not_found)
    end

    def contact_missing?(customer)
      customer.email.blank? && customer.msisdn.blank?
    end

    def customer_params
      params.permit(:name, :email, :msisdn, :age, :birth_date, :full_address)
    end

    def customer_summary(customer)
      {
        id: customer.hashid,
        code: customer.hashid,
        name: customer.name,
        email: customer.email,
        msisdn: customer.msisdn,
        identified: customer.identified?
      }
    end

    def customer_detail(customer)
      customer_summary(customer).merge(
        full_address: customer.full_address,
        age: customer.age,
        birth_date: customer.birth_date
      )
    end
  end
end
```

- [ ] **Step 4: Run the specs to verify they pass**

Run: `with-rvm bin/rspec spec/requests/api/customers_spec.rb`
Expected: PASS (full file green)

- [ ] **Step 5: Rubocop and commit**

```bash
with-rvm bundle exec rubocop app/controllers/api/customers_controller.rb spec/requests/api/customers_spec.rb -a
git add app/controllers/api/customers_controller.rb spec/requests/api/customers_spec.rb
git commit -m "✨ Add API::CustomersController create/update with email-or-phone requirement"
```

---

### Task 3: `API::Customers::SessionSummaryController#show`

**Files:**
- Create: `app/controllers/api/customers/session_summary_controller.rb`
- Modify: `spec/factories/calendar/events_factory.rb` — add `:occured_session` trait
- Test: `spec/requests/api/customers/session_summary_spec.rb`

**Interfaces:**
- Consumes: `Customer::Record#booked_events` (`app/domains/customer/models/record.rb:67,116-118`), `Calendar::Event` enum scope `status_occured` (auto-generated by `enum :status, ..., prefix: true`)
- Produces: `GET /api/customers/:id/session_summary` → `{"weeks": [{"week_start": "2026-04-20", "count": 2}, ...]}`, always exactly 12 entries, oldest first. Frontend Task 9 (`useCustomerSessionSummary`) consumes this exact shape.

- [ ] **Step 1: Add the `:occured_session` factory trait**

```ruby
# spec/factories/calendar/events_factory.rb
# frozen_string_literal: true

FactoryBot.define do
  factory :calendar_event, class: "Calendar::Event" do
    transient do
      booked_date { 1.hour.from_now }
      to_owner { Organization.current }
    end

    title { "Booked event" }
    starts_at(&:booked_date)
    owner(&:to_owner)

    trait :fixed_queue_id do
      id { 1 }
    end

    trait :queued_customer do
      customer factory: %i[customer_record]

      to_create do |e|
        e.queue_with_details(title: Customer.t(:appointment, name: e.customer.full_name))
        e.save!(context: :queue)
      end
    end

    trait :in_session_customer do
      customer factory: %i[customer_record]

      to_create do |e|
        e.queue_with_details(title: Customer.t(:appointment, name: e.customer.full_name))
        e.save!(context: :queue)
        e.status_in_session!
      end
    end

    trait :tentative_booking do
      customer factory: %i[customer_record]

      to_create do |e|
        e.with_details(title: Customer.t(:appointment, name: e.customer.full_name))
        e.status = :tentative
        e.save!(context: :book)
      end
    end

    trait :occured_session do
      customer factory: %i[customer_record]

      to_create do |e|
        e.queue_with_details(title: Customer.t(:appointment, name: e.customer.full_name))
        e.save!(context: :queue)
        e.status_in_session!
        e.update!(status: :occured, ends_at: e.starts_at + 30.minutes, duration: nil)
      end
    end
  end
end
```

- [ ] **Step 2: Write the failing request spec**

```ruby
# spec/requests/api/customers/session_summary_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::Customers::SessionSummaryController", type: :request do
  let(:account) { create(:account) }
  let(:customer) { create(:customer_record) }

  before { sign_in account }

  describe "GET /api/customers/:id/session_summary" do
    it "returns 12 weekly buckets, oldest first, with counts of past sessions" do
      create(:calendar_event, :occured_session, customer: customer, booked_date: 1.week.ago)
      create(:calendar_event, :occured_session, customer: customer, booked_date: 3.weeks.ago)

      get "/api/customers/#{customer.hashid}/session_summary"

      expect(response).to have_http_status(:ok)
      weeks = response.parsed_body["weeks"]
      expect(weeks.size).to eq(12)
      expect(weeks.sum { |w| w["count"] }).to eq(2)
      expect(weeks.first["week_start"] <= weeks.last["week_start"]).to be true
    end

    it "excludes sessions older than 12 weeks" do
      create(:calendar_event, :occured_session, customer: customer, booked_date: 20.weeks.ago)

      get "/api/customers/#{customer.hashid}/session_summary"

      weeks = response.parsed_body["weeks"]
      expect(weeks.sum { |w| w["count"] }).to eq(0)
    end

    it "excludes upcoming (not-yet-occured) bookings" do
      create(:calendar_event, :queued_customer, customer: customer, booked_date: 1.week.from_now)

      get "/api/customers/#{customer.hashid}/session_summary"

      weeks = response.parsed_body["weeks"]
      expect(weeks.sum { |w| w["count"] }).to eq(0)
    end

    context "when the customer does not exist" do
      it "returns 404 customer_not_found" do
        hashid = customer.hashid
        customer.destroy!
        get "/api/customers/#{hashid}/session_summary"
        expect(response).to have_http_status(:not_found)
        expect(response.parsed_body["error"]).to eq("customer_not_found")
      end
    end
  end
end
```

- [ ] **Step 3: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/requests/api/customers/session_summary_spec.rb`
Expected: FAIL — `uninitialized constant API::Customers::SessionSummaryController`

- [ ] **Step 4: Write the controller**

```ruby
# app/controllers/api/customers/session_summary_controller.rb
# frozen_string_literal: true

module API
  module Customers
    class SessionSummaryController < API::BaseController
      WEEKS_BACK = 12

      before_action :set_customer

      def show
        now = Time.current
        start_range = (WEEKS_BACK - 1).weeks.ago(now).beginning_of_week

        counts = Hash.new(0)
        @customer.booked_events.status_occured.where(starts_at: start_range..).pluck(:starts_at).each do |starts_at|
          counts[starts_at.in_time_zone.beginning_of_week.to_date] += 1
        end

        weeks = (0...WEEKS_BACK).map do |i|
          week_start = (WEEKS_BACK - 1 - i).weeks.ago(now).beginning_of_week.to_date
          {week_start: week_start.iso8601, count: counts[week_start]}
        end

        render json: {weeks: weeks}
      end

      private

      def set_customer
        @customer = Customer::Record.find_by_hashid(params[:id])
      rescue ActiveRecord::RecordNotFound
        render_error(:customer_not_found, :not_found)
      end
    end
  end
end
```

- [ ] **Step 5: Run the spec to verify it passes**

Run: `with-rvm bin/rspec spec/requests/api/customers/session_summary_spec.rb`
Expected: PASS

- [ ] **Step 6: Rubocop and commit**

```bash
with-rvm bundle exec rubocop app/controllers/api/customers/session_summary_controller.rb spec/factories/calendar/events_factory.rb spec/requests/api/customers/session_summary_spec.rb -a
git add app/controllers/api/customers/session_summary_controller.rb spec/factories/calendar/events_factory.rb spec/requests/api/customers/session_summary_spec.rb
git commit -m "✨ Add customer session frequency summary endpoint"
```

---

### Task 4: `API::Customers::BookingsController#index`

**Files:**
- Create: `app/controllers/api/customers/bookings_controller.rb`
- Test: `spec/requests/api/customers/bookings_spec.rb`

**Interfaces:**
- Consumes: `Calendar::Event` scopes `ascending_event` (`app/domains/calendar/models/event.rb:229`), enum `status` (`upcoming`/`tentative`), `#hashid`, `#pro_full_name`
- Produces: `GET /api/customers/:id/bookings` → `[{"id":, "title":, "starts_at":, "ends_at":, "provider_name":, "status":}, ...]`, ascending by `starts_at`, capped at 10. Frontend Task 10 (`useCustomerBookings`) consumes this exact shape.

- [ ] **Step 1: Write the failing request spec**

```ruby
# spec/requests/api/customers/bookings_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::Customers::BookingsController", type: :request do
  let(:account) { create(:account) }
  let(:customer) { create(:customer_record) }

  before { sign_in account }

  describe "GET /api/customers/:id/bookings" do
    it "returns upcoming and tentative bookings ascending by start time" do
      create(:calendar_event, :tentative_booking, customer: customer, booked_date: 2.weeks.from_now)
      create(:calendar_event, :queued_customer, customer: customer, booked_date: 1.day.from_now)

      get "/api/customers/#{customer.hashid}/bookings"

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body.size).to eq(2)
      expect(Time.zone.parse(body.first["starts_at"])).to be < Time.zone.parse(body.last["starts_at"])
    end

    it "excludes past (occured) sessions" do
      create(:calendar_event, :occured_session, customer: customer, booked_date: 1.week.ago)

      get "/api/customers/#{customer.hashid}/bookings"

      expect(response.parsed_body).to be_empty
    end

    context "when the customer does not exist" do
      it "returns 404 customer_not_found" do
        hashid = customer.hashid
        customer.destroy!
        get "/api/customers/#{hashid}/bookings"
        expect(response).to have_http_status(:not_found)
        expect(response.parsed_body["error"]).to eq("customer_not_found")
      end
    end
  end
end
```

Note: this spec depends on the `:occured_session` trait added in Task 3 — run Task 3 before Task 4.

- [ ] **Step 2: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/requests/api/customers/bookings_spec.rb`
Expected: FAIL — `uninitialized constant API::Customers::BookingsController`

- [ ] **Step 3: Write the controller**

```ruby
# app/controllers/api/customers/bookings_controller.rb
# frozen_string_literal: true

module API
  module Customers
    class BookingsController < API::BaseController
      LIMIT = 10

      before_action :set_customer

      def index
        events = Calendar::Event.where(customer: @customer, status: [:upcoming, :tentative])
          .where(starts_at: Time.current..)
          .ascending_event
          .limit(LIMIT)

        render json: events.map { |e| booking_summary(e) }
      end

      private

      def set_customer
        @customer = Customer::Record.find_by_hashid(params[:id])
      rescue ActiveRecord::RecordNotFound
        render_error(:customer_not_found, :not_found)
      end

      def booking_summary(event)
        {
          id: event.hashid,
          title: event.title,
          starts_at: event.starts_at.iso8601,
          ends_at: event.ends_at&.iso8601,
          provider_name: event.pro_full_name,
          status: event.status
        }
      end
    end
  end
end
```

- [ ] **Step 4: Run the spec to verify it passes**

Run: `with-rvm bin/rspec spec/requests/api/customers/bookings_spec.rb`
Expected: PASS

- [ ] **Step 5: Rubocop and commit**

```bash
with-rvm bundle exec rubocop app/controllers/api/customers/bookings_controller.rb spec/requests/api/customers/bookings_spec.rb -a
git add app/controllers/api/customers/bookings_controller.rb spec/requests/api/customers/bookings_spec.rb
git commit -m "✨ Add customer upcoming bookings endpoint"
```

---

### Task 5: `API::Customers::InvoicesController#index`

**Files:**
- Create: `app/controllers/api/customers/invoices_controller.rb`
- Test: `spec/requests/api/customers/invoices_spec.rb`

**Interfaces:**
- Consumes: `Commerce::Invoice` (`recipient`, `direction` enum, `#to_string_hash_chat` — `app/domains/commerce/models/invoice.rb:31-42`), cursor pattern mirrors `API::InvoicesController#index` (`app/controllers/api/invoices_controller.rb:11-35`)
- Produces: `GET /api/customers/:id/invoices?before=&per_page=` → array of `to_string_hash_chat` hashes merged with ISO `created_at`, newest first, cursor-paginated. Frontend Task 11 (`useCustomerInvoices`) consumes `receipt_number`, `status`, `total` (`{cents, currency_iso}`), `id`, `created_at` from this shape.

- [ ] **Step 1: Write the failing request spec**

```ruby
# spec/requests/api/customers/invoices_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::Customers::InvoicesController", type: :request do
  let(:account) { create(:account) }
  let(:customer) { create(:customer_record) }

  before { sign_in account }

  describe "GET /api/customers/:id/invoices" do
    it "returns only inbound invoices billed to this customer, newest first" do
      old_invoice = create(:commerce_invoice, :inbound, :paid, recipient: customer)
      old_invoice.update_column(:created_at, 2.days.ago)
      new_invoice = create(:commerce_invoice, :inbound, :issued, recipient: customer)
      new_invoice.update_column(:created_at, 1.day.ago)
      create(:commerce_invoice, :outbound, :paid) # different recipient, outbound — must not appear

      get "/api/customers/#{customer.hashid}/invoices"

      expect(response).to have_http_status(:ok)
      receipts = response.parsed_body.map { |i| i["receipt_number"] }
      expect(receipts).to eq([new_invoice.receipt_number, old_invoice.receipt_number])
    end

    it "paginates with the before cursor" do
      inv1 = create(:commerce_invoice, :inbound, :paid, recipient: customer)
      inv1.update_column(:created_at, 1.day.ago)
      inv2 = create(:commerce_invoice, :inbound, :paid, recipient: customer)
      inv2.update_column(:created_at, 2.days.ago)

      get "/api/customers/#{customer.hashid}/invoices", params: {per_page: "1"}
      first_page = response.parsed_body
      expect(first_page.size).to eq(1)
      expect(first_page.first["receipt_number"]).to eq(inv1.receipt_number)

      get "/api/customers/#{customer.hashid}/invoices", params: {per_page: "1", before: first_page.first["created_at"]}
      second_page = response.parsed_body
      expect(second_page.first["receipt_number"]).to eq(inv2.receipt_number)
    end

    context "when the customer does not exist" do
      it "returns 404 customer_not_found" do
        hashid = customer.hashid
        customer.destroy!
        get "/api/customers/#{hashid}/invoices"
        expect(response).to have_http_status(:not_found)
        expect(response.parsed_body["error"]).to eq("customer_not_found")
      end
    end
  end
end
```

- [ ] **Step 2: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/requests/api/customers/invoices_spec.rb`
Expected: FAIL — `uninitialized constant API::Customers::InvoicesController`

- [ ] **Step 3: Write the controller**

```ruby
# app/controllers/api/customers/invoices_controller.rb
# frozen_string_literal: true

module API
  module Customers
    class InvoicesController < API::BaseController
      before_action :set_customer

      def index
        scope = Commerce::Invoice.where(recipient: @customer, direction: :inbound).order(created_at: :desc)

        if params[:before].present?
          cursor = begin
            Time.zone.parse(params[:before])
          rescue ArgumentError
            nil
          end
          scope = scope.where(created_at: ...cursor) if cursor
        end

        per_page = params[:per_page].present? ? params[:per_page].to_i.clamp(1, 50) : 10
        render json: scope.limit(per_page).map { |i| i.to_string_hash_chat.merge("created_at" => i.created_at.iso8601) }
      end

      private

      def set_customer
        @customer = Customer::Record.find_by_hashid(params[:id])
      rescue ActiveRecord::RecordNotFound
        render_error(:customer_not_found, :not_found)
      end
    end
  end
end
```

- [ ] **Step 4: Run the spec to verify it passes**

Run: `with-rvm bin/rspec spec/requests/api/customers/invoices_spec.rb`
Expected: PASS

- [ ] **Step 5: Rubocop and commit**

```bash
with-rvm bundle exec rubocop app/controllers/api/customers/invoices_controller.rb spec/requests/api/customers/invoices_spec.rb -a
git add app/controllers/api/customers/invoices_controller.rb spec/requests/api/customers/invoices_spec.rb
git commit -m "✨ Add customer invoice history endpoint with cursor pagination"
```

---

### Task 6: `useCustomer.ts` — list/profile/create/update hooks

**Files:**
- Create: `app/frontend/features/Customer/useCustomer.ts`
- Test: `app/frontend/features/Customer/__tests__/useCustomer.test.tsx`

**Interfaces:**
- Consumes: `GET /api/customers` (Task 1), `GET /api/customers/:id` (Task 1), `POST /api/customers` (Task 2), `PATCH /api/customers/:id` (Task 2)
- Produces: `CustomerSummary` type (`id`, `code`, `name`, `email`, `msisdn`, `identified`), `CustomerProfile` type (`CustomerSummary` + `full_address`, `age`, `birth_date`), `CustomerScope` type (`"identified" | "anonymous" | "all"`), `useCustomerList(scope, q?)`, `useCustomerProfile(id)`, `useCreateCustomer()`, `useUpdateCustomer(id)`. Tasks 7, 8, and the page tasks (12) import these names and types verbatim.

- [ ] **Step 1: Write the failing test**

```tsx
// app/frontend/features/Customer/__tests__/useCustomer.test.tsx
import { renderHook, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { useCustomerList, useCustomerProfile } from "../useCustomer";

function wrapper({ children }: { children: React.ReactNode }) {
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return <QueryClientProvider client={queryClient}>{children}</QueryClientProvider>;
}

describe("useCustomer", () => {
  beforeEach(() => {
    global.fetch = jest.fn();
  });

  it("useCustomerList requests the given scope and search query", async () => {
    (global.fetch as jest.Mock).mockResolvedValue({
      ok: true,
      status: 200,
      json: async () => [{ id: "C-1", code: "C-1", name: "Jane", email: null, msisdn: null, identified: false }],
    });

    const { result } = renderHook(() => useCustomerList("anonymous", "jane"), { wrapper });

    await waitFor(() => expect(result.current.isSuccess).toBe(true));
    expect(global.fetch).toHaveBeenCalledWith(
      expect.stringContaining("/api/customers?scope=anonymous&q=jane"),
      expect.any(Object)
    );
    expect(result.current.data?.[0].name).toBe("Jane");
  });

  it("useCustomerProfile fetches a single customer by id", async () => {
    (global.fetch as jest.Mock).mockResolvedValue({
      ok: true,
      status: 200,
      json: async () => ({ id: "C-1", code: "C-1", name: "Jane", email: "jane@x.com", msisdn: null, identified: true, full_address: "", age: null, birth_date: null }),
    });

    const { result } = renderHook(() => useCustomerProfile("C-1"), { wrapper });

    await waitFor(() => expect(result.current.isSuccess).toBe(true));
    expect(result.current.data?.name).toBe("Jane");
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `npx jest app/frontend/features/Customer/__tests__/useCustomer.test.tsx`
Expected: FAIL — `Cannot find module '../useCustomer'`

- [ ] **Step 3: Write the minimal implementation**

```ts
// app/frontend/features/Customer/useCustomer.ts
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { apiFetch } from "@/lib/apiFetch";

export type CustomerSummary = {
  id: string;
  code: string;
  name: string;
  email: string | null;
  msisdn: string | null;
  identified: boolean;
};

export type CustomerProfile = CustomerSummary & {
  full_address: string | null;
  age: number | null;
  birth_date: string | null;
};

export type CustomerScope = "identified" | "anonymous" | "all";

export function useCustomerList(scope: CustomerScope, q?: string) {
  return useQuery<CustomerSummary[]>({
    queryKey: ["customers", "list", scope, q],
    queryFn: () => {
      const params = new URLSearchParams({ scope });
      if (q) params.set("q", q);
      return apiFetch(`/api/customers?${params}`);
    },
  });
}

export function useCustomerProfile(id: string) {
  return useQuery<CustomerProfile>({
    queryKey: ["customers", id],
    queryFn: () => apiFetch(`/api/customers/${id}`),
    enabled: Boolean(id),
  });
}

export function useCreateCustomer() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (data: Record<string, unknown>) =>
      apiFetch("/api/customers", { method: "POST", body: JSON.stringify(data) }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["customers"] }),
  });
}

export function useUpdateCustomer(id: string) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (data: Record<string, unknown>) =>
      apiFetch(`/api/customers/${id}`, { method: "PATCH", body: JSON.stringify(data) }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["customers"] }),
  });
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `npx jest app/frontend/features/Customer/__tests__/useCustomer.test.tsx`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Customer/useCustomer.ts app/frontend/features/Customer/__tests__/useCustomer.test.tsx
git commit -m "✨ Add useCustomer React Query hooks"
```

---

### Task 7: `CustomerList.tsx` — index page (tabs, search, table)

**Files:**
- Create: `app/frontend/features/Customer/CustomerList.tsx`
- Test: `app/frontend/features/Customer/__tests__/CustomerList.test.tsx`

**Interfaces:**
- Consumes: `useCustomerList`, `CustomerSummary`, `CustomerScope` from Task 6; `@/components/catalyst/{button,input,heading,table,badge}` (existing)
- Produces: `CustomerList` component (default export not used — named export), rendered by `CustomersPage` (Task 12) at the index route

- [ ] **Step 1: Write the failing test**

```tsx
// app/frontend/features/Customer/__tests__/CustomerList.test.tsx
import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { CustomerList } from "../CustomerList";

function renderCustomerList() {
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <QueryClientProvider client={queryClient}>
      <MemoryRouter>
        <CustomerList />
      </MemoryRouter>
    </QueryClientProvider>
  );
}

describe("CustomerList", () => {
  beforeEach(() => {
    global.fetch = jest.fn().mockResolvedValue({
      ok: true,
      status: 200,
      json: async () => [
        { id: "C-1", code: "C-1", name: "Jane Cruz", email: "jane@x.com", msisdn: null, identified: true },
      ],
    });
  });

  it("shows Identified tab selected by default and lists identified customers", async () => {
    renderCustomerList();

    expect(await screen.findByText("Jane Cruz")).toBeInTheDocument();
    expect(global.fetch).toHaveBeenCalledWith(expect.stringContaining("scope=identified"), expect.any(Object));
  });

  it("switches to the Anonymous tab on click", async () => {
    renderCustomerList();
    await screen.findByText("Jane Cruz");

    const user = userEvent.setup();
    await user.click(screen.getByRole("button", { name: "Anonymous" }));

    await waitFor(() =>
      expect(global.fetch).toHaveBeenLastCalledWith(expect.stringContaining("scope=anonymous"), expect.any(Object))
    );
  });

  it("shows an Edit link only for identified customers", async () => {
    renderCustomerList();
    await screen.findByText("Jane Cruz");

    expect(screen.getByRole("link", { name: "Edit" })).toHaveAttribute("href", "/customers/C-1/edit");
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `npx jest app/frontend/features/Customer/__tests__/CustomerList.test.tsx`
Expected: FAIL — `Cannot find module '../CustomerList'`

- [ ] **Step 3: Write the minimal implementation**

```tsx
// app/frontend/features/Customer/CustomerList.tsx
import { useState } from "react";
import { Link } from "react-router-dom";
import { Button } from "@/components/catalyst/button";
import { Input } from "@/components/catalyst/input";
import { Heading } from "@/components/catalyst/heading";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/catalyst/table";
import { Badge } from "@/components/catalyst/badge";
import { useCustomerList, type CustomerScope } from "./useCustomer";

const TABS: { label: string; value: CustomerScope }[] = [
  { label: "Identified", value: "identified" },
  { label: "Anonymous", value: "anonymous" },
  { label: "All", value: "all" },
];

export function CustomerList() {
  const [scope, setScope] = useState<CustomerScope>("identified");
  const [q, setQ] = useState("");
  const { data: customers = [], isLoading, error } = useCustomerList(scope, q || undefined);

  return (
    <div className="mx-auto max-w-4xl px-4 py-8 space-y-6">
      <div className="flex items-center justify-between">
        <Heading>Customers</Heading>
        <Button href="/customers/new">+ New Customer</Button>
      </div>

      <div className="flex items-center gap-1 p-1 rounded-xl bg-zinc-100 dark:bg-zinc-800 w-fit">
        {TABS.map(({ label, value }) => (
          <button
            key={value}
            type="button"
            onClick={() => setScope(value)}
            className="px-4 py-1.5 rounded-lg text-sm font-medium transition"
            style={
              scope === value
                ? { background: "var(--cc-accent)", color: "var(--cc-accent-text)" }
                : { color: "var(--cc-text)" }
            }
          >
            {label}
          </button>
        ))}
      </div>

      <Input
        placeholder="Search by name…"
        value={q}
        onChange={(e) => setQ(e.target.value)}
      />

      {isLoading && (
        <p className="text-sm text-zinc-500 py-8 text-center">Loading…</p>
      )}
      {error && (
        <p className="text-sm text-red-500 py-8 text-center">
          Failed to load customers.
        </p>
      )}
      {!isLoading && !error && customers.length === 0 && (
        <p className="text-sm text-zinc-500 py-8 text-center">
          No customers found.
        </p>
      )}
      {!isLoading && !error && customers.length > 0 && (
        <Table>
          <TableHead>
            <TableRow>
              <TableHeader>Code</TableHeader>
              <TableHeader>Name</TableHeader>
              <TableHeader>Contact</TableHeader>
              <TableHeader>
                <span className="sr-only">Actions</span>
              </TableHeader>
            </TableRow>
          </TableHead>
          <TableBody>
            {customers.map((customer) => (
              <TableRow key={customer.id}>
                <TableCell className="text-zinc-400 text-sm font-mono">
                  {customer.code}
                </TableCell>
                <TableCell className="font-medium">
                  <Link
                    to={customer.identified ? `/customers/${customer.id}` : `/customers/${customer.id}/edit`}
                    className="hover:underline"
                    style={{ color: "var(--cc-accent)" }}
                  >
                    {customer.name}
                  </Link>
                </TableCell>
                <TableCell>
                  {customer.email || customer.msisdn || <Badge color="zinc">Anonymous</Badge>}
                </TableCell>
                <TableCell className="text-right">
                  {customer.identified && (
                    <Link to={`/customers/${customer.id}/edit`} role="link">
                      <Button outline href={`/customers/${customer.id}/edit`}>
                        Edit
                      </Button>
                    </Link>
                  )}
                </TableCell>
              </TableRow>
            ))}
          </TableBody>
        </Table>
      )}
    </div>
  );
}
```

Note: `Button` from `@/components/catalyst/button` renders an anchor when given `href`, which already satisfies `getByRole("link", { name: "Edit" })` — remove the redundant wrapping `<Link>` around it once verified in Step 4; if the test passes without the wrapper, delete it (it would otherwise nest an anchor inside an anchor, which is invalid HTML).

- [ ] **Step 4: Run test to verify it passes, then remove the redundant wrapper**

Run: `npx jest app/frontend/features/Customer/__tests__/CustomerList.test.tsx`

If the "Edit link" test passes with just `<Button outline href={...}>Edit</Button>` (no wrapping `<Link>`), simplify the Actions cell to:

```tsx
                <TableCell className="text-right">
                  {customer.identified && (
                    <Button outline href={`/customers/${customer.id}/edit`}>
                      Edit
                    </Button>
                  )}
                </TableCell>
```

Re-run the test file to confirm it still passes after simplifying.
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Customer/CustomerList.tsx app/frontend/features/Customer/__tests__/CustomerList.test.tsx
git commit -m "✨ Add CustomerList index page with identified/anonymous/all tabs"
```

---

### Task 8: `CustomerForm.tsx` — create/edit form with contact validation

**Files:**
- Create: `app/frontend/features/Customer/CustomerForm.tsx`
- Test: `app/frontend/features/Customer/__tests__/CustomerForm.test.tsx`

**Interfaces:**
- Consumes: `CustomerProfile` type from Task 6; `@/components/catalyst/{button,fieldset,input}` (existing, `ErrorMessage` confirmed exported from `fieldset.jsx:70`)
- Produces: `CustomerForm` component with props `{defaultValues?: Partial<CustomerProfile>, onSubmit: (data) => void, isSubmitting: boolean, onCancel: () => void}`. Consumed by `CustomerFormPage` (Task 12).

- [ ] **Step 1: Write the failing test**

```tsx
// app/frontend/features/Customer/__tests__/CustomerForm.test.tsx
import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { CustomerForm } from "../CustomerForm";

describe("CustomerForm", () => {
  it("disables submit and shows an error when neither email nor phone is filled", async () => {
    const handleSubmit = jest.fn();
    render(<CustomerForm onSubmit={handleSubmit} isSubmitting={false} onCancel={jest.fn()} />);

    const user = userEvent.setup();
    await user.type(screen.getByLabelText("Name"), "Maria Santos");

    expect(screen.getByRole("button", { name: "Save Customer" })).toBeDisabled();
    expect(screen.getByText(/enter an email or phone number/i)).toBeInTheDocument();
  });

  it("enables submit and calls onSubmit with form values once an email is filled", async () => {
    const handleSubmit = jest.fn();
    render(<CustomerForm onSubmit={handleSubmit} isSubmitting={false} onCancel={jest.fn()} />);

    const user = userEvent.setup();
    await user.type(screen.getByLabelText("Name"), "Maria Santos");
    await user.type(screen.getByLabelText("Email"), "maria@example.com");

    const submit = screen.getByRole("button", { name: "Save Customer" });
    expect(submit).not.toBeDisabled();
    await user.click(submit);

    expect(handleSubmit).toHaveBeenCalledWith(
      expect.objectContaining({ name: "Maria Santos", email: "maria@example.com" })
    );
  });

  it("pre-fills fields from defaultValues", () => {
    render(
      <CustomerForm
        defaultValues={{ name: "Jane Cruz", email: "jane@x.com" }}
        onSubmit={jest.fn()}
        isSubmitting={false}
        onCancel={jest.fn()}
      />
    );

    expect(screen.getByLabelText("Name")).toHaveValue("Jane Cruz");
    expect(screen.getByLabelText("Email")).toHaveValue("jane@x.com");
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `npx jest app/frontend/features/Customer/__tests__/CustomerForm.test.tsx`
Expected: FAIL — `Cannot find module '../CustomerForm'`

- [ ] **Step 3: Write the minimal implementation**

```tsx
// app/frontend/features/Customer/CustomerForm.tsx
import { useEffect } from "react";
import { useForm } from "react-hook-form";
import { Button } from "@/components/catalyst/button";
import { Field, FieldGroup, Fieldset, Label, ErrorMessage } from "@/components/catalyst/fieldset";
import { Input } from "@/components/catalyst/input";
import { type CustomerProfile } from "./useCustomer";

type FormValues = {
  name: string;
  email: string;
  msisdn: string;
  full_address: string;
  birth_date: string;
};

type Props = {
  defaultValues?: Partial<CustomerProfile>;
  onSubmit: (data: FormValues) => void;
  isSubmitting: boolean;
  onCancel: () => void;
};

export function CustomerForm({ defaultValues, onSubmit, isSubmitting, onCancel }: Props) {
  const { register, handleSubmit, reset, watch } = useForm<FormValues>({
    defaultValues: {
      name: defaultValues?.name ?? "",
      email: defaultValues?.email ?? "",
      msisdn: defaultValues?.msisdn ?? "",
      full_address: defaultValues?.full_address ?? "",
      birth_date: defaultValues?.birth_date ?? "",
    },
  });

  useEffect(() => {
    if (defaultValues) reset({ ...defaultValues } as FormValues);
  }, [defaultValues?.id]);

  const email = watch("email");
  const msisdn = watch("msisdn");
  const contactMissing = !email && !msisdn;

  return (
    <form onSubmit={handleSubmit(onSubmit)} className="space-y-8">
      <Fieldset>
        <FieldGroup>
          <Field>
            <Label>Name</Label>
            <Input {...register("name")} placeholder="Full name" />
          </Field>
          <Field>
            <Label>Birth Date</Label>
            <Input type="date" {...register("birth_date")} />
          </Field>
        </FieldGroup>
      </Fieldset>

      <Fieldset>
        <legend className="text-sm font-semibold text-zinc-700 dark:text-zinc-300 mb-3">
          Contact (email or phone required)
        </legend>
        <FieldGroup>
          <Field>
            <Label>Email</Label>
            <Input type="email" {...register("email")} placeholder="email@example.com" />
          </Field>
          <Field>
            <Label>Phone</Label>
            <Input type="tel" {...register("msisdn")} placeholder="+63 900 000 0000" />
          </Field>
          <Field>
            <Label>Address</Label>
            <Input {...register("full_address")} placeholder="Full address" />
          </Field>
          {contactMissing && <ErrorMessage>Enter an email or phone number.</ErrorMessage>}
        </FieldGroup>
      </Fieldset>

      <div className="flex justify-end gap-3">
        <Button type="button" plain onClick={onCancel}>
          Cancel
        </Button>
        <Button type="submit" disabled={isSubmitting || contactMissing}>
          {isSubmitting ? "Saving…" : "Save Customer"}
        </Button>
      </div>
    </form>
  );
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `npx jest app/frontend/features/Customer/__tests__/CustomerForm.test.tsx`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Customer/CustomerForm.tsx app/frontend/features/Customer/__tests__/CustomerForm.test.tsx
git commit -m "✨ Add CustomerForm with email-or-phone client-side validation"
```

---

### Task 9: Session frequency chart

**Files:**
- Create: `app/frontend/features/Customer/Sessions/useCustomerSessionSummary.ts`
- Create: `app/frontend/features/Customer/Sessions/CustomerSessionChart.tsx`
- Test: `app/frontend/features/Customer/Sessions/__tests__/CustomerSessionChart.test.tsx`

**Interfaces:**
- Consumes: `GET /api/customers/:id/session_summary` (Task 3), `recharts` (`Bar`, `BarChart`, `XAxis`, `YAxis`, `Tooltip`, `ResponsiveContainer` — already a project dependency, see `ProviderEarningsChart.tsx`)
- Produces: `SessionWeek` type (`week_start`, `count`), `CustomerSessionSummary` type (`{weeks: SessionWeek[]}`), `useCustomerSessionSummary(id)`, `CustomerSessionChart` component with props `{weeks: SessionWeek[] | undefined, isLoading: boolean}`. Consumed by `CustomerDetailPage` (Task 12).

- [ ] **Step 1: Write the failing test**

```tsx
// app/frontend/features/Customer/Sessions/__tests__/CustomerSessionChart.test.tsx
import { render, screen } from "@testing-library/react";
import { CustomerSessionChart } from "../CustomerSessionChart";

describe("CustomerSessionChart", () => {
  it("shows a loading placeholder while loading", () => {
    render(<CustomerSessionChart weeks={undefined} isLoading={true} />);
    expect(screen.queryByText(/no past sessions/i)).not.toBeInTheDocument();
  });

  it("shows an empty state when there are no sessions", () => {
    const weeks = Array.from({ length: 12 }, (_, i) => ({ week_start: `2026-01-${i + 1}`, count: 0 }));
    render(<CustomerSessionChart weeks={weeks} isLoading={false} />);
    expect(screen.getByText(/no past sessions yet/i)).toBeInTheDocument();
  });

  it("renders the chart heading when there are sessions", () => {
    const weeks = [
      { week_start: "2026-01-01", count: 2 },
      { week_start: "2026-01-08", count: 0 },
    ];
    render(<CustomerSessionChart weeks={weeks} isLoading={false} />);
    expect(screen.getByText(/session frequency/i)).toBeInTheDocument();
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `npx jest app/frontend/features/Customer/Sessions/__tests__/CustomerSessionChart.test.tsx`
Expected: FAIL — `Cannot find module '../CustomerSessionChart'`

- [ ] **Step 3: Write the minimal implementation**

```ts
// app/frontend/features/Customer/Sessions/useCustomerSessionSummary.ts
import { useQuery } from "@tanstack/react-query";
import { apiFetch } from "@/lib/apiFetch";

export type SessionWeek = { week_start: string; count: number };
export type CustomerSessionSummary = { weeks: SessionWeek[] };

export function useCustomerSessionSummary(id: string) {
  return useQuery<CustomerSessionSummary>({
    queryKey: ["customers", id, "session_summary"],
    queryFn: () => apiFetch(`/api/customers/${id}/session_summary`),
    enabled: Boolean(id),
  });
}
```

```tsx
// app/frontend/features/Customer/Sessions/CustomerSessionChart.tsx
import dayjs from "dayjs";
import { Bar, BarChart, XAxis, YAxis, Tooltip, ResponsiveContainer } from "recharts";
import type { SessionWeek } from "./useCustomerSessionSummary";

type Props = {
  weeks: SessionWeek[] | undefined;
  isLoading: boolean;
};

export function CustomerSessionChart({ weeks, isLoading }: Props) {
  if (isLoading) {
    return (
      <div className="rounded-2xl px-4 py-6 cc-input-pill animate-spin-border-success-shimmering h-48" />
    );
  }

  if (!weeks || weeks.every((w) => w.count === 0)) {
    return (
      <div
        className="rounded-2xl px-4 py-6 cc-input-pill flex items-center justify-center h-48"
        style={{ color: "var(--cc-text-muted, #9ca3af)" }}
      >
        <span className="text-sm">No past sessions yet</span>
      </div>
    );
  }

  const chartData = weeks.map((w) => ({
    week: dayjs(w.week_start).format("MMM D"),
    sessions: w.count,
  }));

  return (
    <div className="rounded-2xl px-4 py-4 cc-input-pill">
      <h3 className="text-sm font-semibold mb-4" style={{ color: "var(--cc-text)" }}>
        Session Frequency (last 12 weeks)
      </h3>
      <ResponsiveContainer width="100%" height={200}>
        <BarChart data={chartData} margin={{ top: 4, right: 16, left: 0, bottom: 0 }}>
          <XAxis dataKey="week" tick={{ fontSize: 11 }} />
          <YAxis tick={{ fontSize: 11 }} allowDecimals={false} />
          <Tooltip />
          <Bar dataKey="sessions" name="Sessions" fill="#6366f1" />
        </BarChart>
      </ResponsiveContainer>
    </div>
  );
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `npx jest app/frontend/features/Customer/Sessions/__tests__/CustomerSessionChart.test.tsx`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Customer/Sessions/
git commit -m "✨ Add customer session frequency chart"
```

---

### Task 10: Upcoming bookings list

**Files:**
- Create: `app/frontend/features/Customer/Bookings/useCustomerBookings.ts`
- Create: `app/frontend/features/Customer/Bookings/CustomerBookingsList.tsx`
- Test: `app/frontend/features/Customer/Bookings/__tests__/CustomerBookingsList.test.tsx`

**Interfaces:**
- Consumes: `GET /api/customers/:id/bookings` (Task 4), `dayjs` (existing project dependency)
- Produces: `CustomerBooking` type (`id`, `title`, `starts_at`, `ends_at`, `provider_name`, `status`), `useCustomerBookings(id)`, `CustomerBookingsList` component with props `{bookings: CustomerBooking[] | undefined, isLoading: boolean}`. Consumed by `CustomerDetailPage` (Task 12).

- [ ] **Step 1: Write the failing test**

```tsx
// app/frontend/features/Customer/Bookings/__tests__/CustomerBookingsList.test.tsx
import { render, screen } from "@testing-library/react";
import { CustomerBookingsList } from "../CustomerBookingsList";

describe("CustomerBookingsList", () => {
  it("shows an empty state with no bookings", () => {
    render(<CustomerBookingsList bookings={[]} isLoading={false} />);
    expect(screen.getByText(/no upcoming bookings/i)).toBeInTheDocument();
  });

  it("lists each booking with its provider name", () => {
    render(
      <CustomerBookingsList
        bookings={[
          {
            id: "Q-1",
            title: "Appointment",
            starts_at: "2026-08-01T14:00:00Z",
            ends_at: null,
            provider_name: "Dr. Santos",
            status: "tentative",
          },
        ]}
        isLoading={false}
      />
    );
    expect(screen.getByText(/Dr. Santos/)).toBeInTheDocument();
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `npx jest app/frontend/features/Customer/Bookings/__tests__/CustomerBookingsList.test.tsx`
Expected: FAIL — `Cannot find module '../CustomerBookingsList'`

- [ ] **Step 3: Write the minimal implementation**

```ts
// app/frontend/features/Customer/Bookings/useCustomerBookings.ts
import { useQuery } from "@tanstack/react-query";
import { apiFetch } from "@/lib/apiFetch";

export type CustomerBooking = {
  id: string;
  title: string;
  starts_at: string;
  ends_at: string | null;
  provider_name: string | null;
  status: string;
};

export function useCustomerBookings(id: string) {
  return useQuery<CustomerBooking[]>({
    queryKey: ["customers", id, "bookings"],
    queryFn: () => apiFetch(`/api/customers/${id}/bookings`),
    enabled: Boolean(id),
  });
}
```

```tsx
// app/frontend/features/Customer/Bookings/CustomerBookingsList.tsx
import dayjs from "dayjs";
import type { CustomerBooking } from "./useCustomerBookings";

type Props = {
  bookings: CustomerBooking[] | undefined;
  isLoading: boolean;
};

export function CustomerBookingsList({ bookings, isLoading }: Props) {
  if (isLoading) {
    return <p className="text-sm text-zinc-500 py-4">Loading…</p>;
  }

  if (!bookings || bookings.length === 0) {
    return <p className="text-sm text-zinc-500 py-4">No upcoming bookings.</p>;
  }

  return (
    <ul className="space-y-2">
      {bookings.map((booking) => (
        <li key={booking.id} className="text-sm">
          <span className="font-medium">{dayjs(booking.starts_at).format("MMM D, h:mm A")}</span>
          {booking.provider_name && <span> — {booking.provider_name}</span>}
        </li>
      ))}
    </ul>
  );
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `npx jest app/frontend/features/Customer/Bookings/__tests__/CustomerBookingsList.test.tsx`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Customer/Bookings/
git commit -m "✨ Add customer upcoming bookings list"
```

---

### Task 11: Paginated invoice history

**Files:**
- Create: `app/frontend/features/Customer/Invoices/useCustomerInvoices.ts`
- Create: `app/frontend/features/Customer/Invoices/CustomerInvoiceList.tsx`
- Test: `app/frontend/features/Customer/Invoices/__tests__/CustomerInvoiceList.test.tsx`

**Interfaces:**
- Consumes: `GET /api/customers/:id/invoices` (Task 5), `MoneyValue` type from `@/features/Provider/Earnings/useProviderEarnings` (existing — `{cents: number, currency_iso: string}`), `@tanstack/react-query`'s `useInfiniteQuery`
- Produces: `CustomerInvoice` type (`id`, `receipt_number`, `status`, `total`, `created_at`), `useCustomerInvoices(id)` (returns the `useInfiniteQuery` result), `CustomerInvoiceList` component with props `{customerId: string}`. Consumed by `CustomerDetailPage` (Task 12).

- [ ] **Step 1: Write the failing test**

```tsx
// app/frontend/features/Customer/Invoices/__tests__/CustomerInvoiceList.test.tsx
import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { CustomerInvoiceList } from "../CustomerInvoiceList";

function renderList() {
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <QueryClientProvider client={queryClient}>
      <CustomerInvoiceList customerId="C-1" />
    </QueryClientProvider>
  );
}

describe("CustomerInvoiceList", () => {
  it("shows an empty state with no invoices", async () => {
    global.fetch = jest.fn().mockResolvedValue({ ok: true, status: 200, json: async () => [] });
    renderList();
    expect(await screen.findByText(/no invoices yet/i)).toBeInTheDocument();
  });

  it("lists invoices and loads the next page on click", async () => {
    const page1 = [
      { id: "I-1", receipt_number: "INV-0002", status: "paid", total: { cents: 120000, currency_iso: "PHP" }, created_at: "2026-07-10T00:00:00Z" },
    ];
    const page2 = [
      { id: "I-2", receipt_number: "INV-0001", status: "paid", total: { cents: 80000, currency_iso: "PHP" }, created_at: "2026-06-28T00:00:00Z" },
    ];
    global.fetch = jest
      .fn()
      .mockResolvedValueOnce({ ok: true, status: 200, json: async () => page1 })
      .mockResolvedValueOnce({ ok: true, status: 200, json: async () => page2 });

    renderList();
    expect(await screen.findByText("INV-0002")).toBeInTheDocument();

    const user = userEvent.setup();
    await user.click(screen.getByRole("button", { name: /load more/i }));

    await waitFor(() => expect(screen.getByText("INV-0001")).toBeInTheDocument());
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `npx jest app/frontend/features/Customer/Invoices/__tests__/CustomerInvoiceList.test.tsx`
Expected: FAIL — `Cannot find module '../CustomerInvoiceList'`

- [ ] **Step 3: Write the minimal implementation**

```ts
// app/frontend/features/Customer/Invoices/useCustomerInvoices.ts
import { useInfiniteQuery } from "@tanstack/react-query";
import { apiFetch } from "@/lib/apiFetch";
import type { MoneyValue } from "@/features/Provider/Earnings/useProviderEarnings";

export type CustomerInvoice = {
  id: string;
  receipt_number: string;
  status: string;
  total: MoneyValue;
  created_at: string;
};

export function useCustomerInvoices(id: string) {
  return useInfiniteQuery<CustomerInvoice[]>({
    queryKey: ["customers", id, "invoices"],
    queryFn: ({ pageParam }) => {
      const params = new URLSearchParams({ per_page: "10" });
      if (pageParam) params.set("before", pageParam as string);
      return apiFetch(`/api/customers/${id}/invoices?${params}`);
    },
    initialPageParam: undefined as string | undefined,
    getNextPageParam: (lastPage) =>
      lastPage.length > 0 ? lastPage[lastPage.length - 1].created_at : undefined,
    enabled: Boolean(id),
  });
}
```

```tsx
// app/frontend/features/Customer/Invoices/CustomerInvoiceList.tsx
import dayjs from "dayjs";
import { Button } from "@/components/catalyst/button";
import { Badge } from "@/components/catalyst/badge";
import { useCustomerInvoices } from "./useCustomerInvoices";

type Props = { customerId: string };

export function CustomerInvoiceList({ customerId }: Props) {
  const { data, isLoading, error, fetchNextPage, hasNextPage, isFetchingNextPage } =
    useCustomerInvoices(customerId);

  const invoices = data?.pages.flat() ?? [];

  if (isLoading) {
    return <p className="text-sm text-zinc-500 py-4">Loading…</p>;
  }

  if (error) {
    return <p className="text-sm text-red-500 py-4">Failed to load invoices.</p>;
  }

  if (invoices.length === 0) {
    return <p className="text-sm text-zinc-500 py-4">No invoices yet.</p>;
  }

  return (
    <div className="space-y-3">
      <ul className="space-y-2">
        {invoices.map((invoice) => (
          <li key={invoice.id} className="flex items-center justify-between text-sm">
            <span className="font-mono text-zinc-400">{invoice.receipt_number}</span>
            <span>{dayjs(invoice.created_at).format("MMM D, YYYY")}</span>
            <span>{(invoice.total.cents / 100).toFixed(2)}</span>
            <Badge color={invoice.status === "paid" ? "green" : "zinc"}>{invoice.status}</Badge>
          </li>
        ))}
      </ul>
      {hasNextPage && (
        <Button outline onClick={() => fetchNextPage()} disabled={isFetchingNextPage}>
          {isFetchingNextPage ? "Loading…" : "Load more"}
        </Button>
      )}
    </div>
  );
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `npx jest app/frontend/features/Customer/Invoices/__tests__/CustomerInvoiceList.test.tsx`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Customer/Invoices/
git commit -m "✨ Add paginated customer invoice history"
```

---

### Task 12: Pages — `CustomersPage`, `CustomerFormPage`, `CustomerDetailPage`

**Files:**
- Rewrite: `app/frontend/pages/CustomersPage.tsx`
- Create: `app/frontend/pages/CustomerFormPage.tsx`
- Create: `app/frontend/pages/CustomerDetailPage.tsx`
- Test: `app/frontend/pages/__tests__/CustomersPage.test.tsx`

**Interfaces:**
- Consumes: `CustomerList` (Task 7), `CustomerForm` + `useCustomerProfile`/`useCreateCustomer`/`useUpdateCustomer` (Tasks 6, 8), `CustomerSessionChart` + `useCustomerSessionSummary` (Task 9), `CustomerBookingsList` + `useCustomerBookings` (Task 10), `CustomerInvoiceList` (Task 11)
- Produces: `CustomersPage` — the component already referenced by `App.tsx:71` (`<Route path="/customers/*" element={<CustomersPage />} />`); no `App.tsx` change needed

- [ ] **Step 1: Write the failing test**

```tsx
// app/frontend/pages/__tests__/CustomersPage.test.tsx
import { render, screen } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { CustomersPage } from "../CustomersPage";

function renderAt(path: string) {
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <QueryClientProvider client={queryClient}>
      <MemoryRouter initialEntries={[path]}>
        <CustomersPage />
      </MemoryRouter>
    </QueryClientProvider>
  );
}

describe("CustomersPage routing", () => {
  beforeEach(() => {
    global.fetch = jest.fn().mockResolvedValue({ ok: true, status: 200, json: async () => [] });
  });

  it("renders the customer list at the index route", async () => {
    renderAt("/customers");
    expect(await screen.findByRole("heading", { name: "Customers" })).toBeInTheDocument();
  });

  it("renders the new customer form at /customers/new", async () => {
    renderAt("/customers/new");
    expect(await screen.findByRole("heading", { name: "New Customer" })).toBeInTheDocument();
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `npx jest app/frontend/pages/__tests__/CustomersPage.test.tsx`
Expected: FAIL — `CustomersPage` still renders the old "Coming soon" stub, no heading matches "New Customer"

- [ ] **Step 3: Write the minimal implementation**

```tsx
// app/frontend/pages/CustomerFormPage.tsx
import { useNavigate, useParams } from "react-router-dom";
import { Heading } from "@/components/catalyst/heading";
import { Link } from "@/components/catalyst/link";
import { CustomerForm } from "@/features/Customer/CustomerForm";
import {
  useCustomerProfile,
  useCreateCustomer,
  useUpdateCustomer,
} from "@/features/Customer/useCustomer";

export function CustomerFormPage() {
  const { id } = useParams<{ id?: string }>();
  const isEdit = Boolean(id);
  const navigate = useNavigate();

  const { data: customer } = useCustomerProfile(id!);
  const createMutation = useCreateCustomer();
  const updateMutation = useUpdateCustomer(id!);

  const mutation = isEdit ? updateMutation : createMutation;

  function handleSubmit(data: Record<string, unknown>) {
    mutation.mutate(data, {
      onSuccess: (saved: unknown) => navigate(`/customers/${(saved as { id: string }).id}`),
    });
  }

  return (
    <div className="mx-auto max-w-2xl px-4 py-8 space-y-6">
      <div>
        <Link
          href={customer ? `/customers/${customer.id}` : "/customers"}
          className="text-sm text-zinc-500 data-hover:text-zinc-950 dark:text-zinc-400 dark:data-hover:text-white"
        >
          ← Back
        </Link>
        <Heading className="mt-2">
          {isEdit ? `Edit ${customer?.name ?? "Customer"}` : "New Customer"}
        </Heading>
      </div>

      <CustomerForm
        defaultValues={isEdit ? customer : undefined}
        onSubmit={handleSubmit}
        isSubmitting={mutation.isPending}
        onCancel={() => navigate("/customers")}
      />
    </div>
  );
}
```

```tsx
// app/frontend/pages/CustomerDetailPage.tsx
import { useParams } from "react-router-dom";
import { Heading } from "@/components/catalyst/heading";
import { Link } from "@/components/catalyst/link";
import { Button } from "@/components/catalyst/button";
import { useCustomerProfile } from "@/features/Customer/useCustomer";
import { useCustomerSessionSummary } from "@/features/Customer/Sessions/useCustomerSessionSummary";
import { CustomerSessionChart } from "@/features/Customer/Sessions/CustomerSessionChart";
import { useCustomerBookings } from "@/features/Customer/Bookings/useCustomerBookings";
import { CustomerBookingsList } from "@/features/Customer/Bookings/CustomerBookingsList";
import { CustomerInvoiceList } from "@/features/Customer/Invoices/CustomerInvoiceList";

export function CustomerDetailPage() {
  const { id } = useParams<{ id: string }>();

  const { data: customer, isLoading: profileLoading } = useCustomerProfile(id!);
  const { data: sessionSummary, isLoading: sessionsLoading } = useCustomerSessionSummary(id!);
  const { data: bookings, isLoading: bookingsLoading } = useCustomerBookings(id!);

  return (
    <div className="mx-auto max-w-4xl px-4 py-8 space-y-6">
      <div className="flex items-start justify-between gap-4">
        <div>
          <Link
            href="/customers"
            className="text-sm text-zinc-500 data-hover:text-zinc-950 dark:text-zinc-400 dark:data-hover:text-white"
          >
            ← Back to Customers
          </Link>
          {profileLoading ? (
            <div className="h-6 w-40 bg-zinc-200 dark:bg-zinc-700 rounded animate-pulse mt-2" />
          ) : (
            <Heading className="mt-2">
              {customer?.name} ({customer?.code})
            </Heading>
          )}
          {customer && (customer.email || customer.msisdn) && (
            <p className="text-sm text-zinc-500 mt-0.5">
              {[customer.email, customer.msisdn].filter(Boolean).join(" · ")}
            </p>
          )}
        </div>
        {customer?.identified && <Button outline href={`/customers/${id}/edit`}>Edit</Button>}
      </div>

      <CustomerSessionChart weeks={sessionSummary?.weeks} isLoading={sessionsLoading} />

      <div>
        <h3 className="text-sm font-semibold mb-3" style={{ color: "var(--cc-text)" }}>
          Upcoming Bookings
        </h3>
        <CustomerBookingsList bookings={bookings} isLoading={bookingsLoading} />
      </div>

      <div>
        <h3 className="text-sm font-semibold mb-3" style={{ color: "var(--cc-text)" }}>
          Invoices
        </h3>
        <CustomerInvoiceList customerId={id!} />
      </div>
    </div>
  );
}
```

```tsx
// app/frontend/pages/CustomersPage.tsx
import { Route, Routes } from "react-router-dom";
import { CustomerList } from "@/features/Customer/CustomerList";
import { CustomerFormPage } from "@/pages/CustomerFormPage";
import { CustomerDetailPage } from "@/pages/CustomerDetailPage";

export function CustomersPage() {
  return (
    <Routes>
      <Route index element={<CustomerList />} />
      <Route path="new" element={<CustomerFormPage />} />
      <Route path=":id" element={<CustomerDetailPage />} />
      <Route path=":id/edit" element={<CustomerFormPage />} />
    </Routes>
  );
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `npx jest app/frontend/pages/__tests__/CustomersPage.test.tsx`
Expected: PASS

- [ ] **Step 5: Run the full Jest and RSpec suites to confirm no regressions**

Run: `npm test`
Expected: PASS (all existing + new frontend tests green)

Run: `with-rvm bin/rspec`
Expected: PASS (all existing + new backend tests green)

- [ ] **Step 6: Rubocop and commit**

```bash
git add app/frontend/pages/CustomersPage.tsx app/frontend/pages/CustomerFormPage.tsx app/frontend/pages/CustomerDetailPage.tsx app/frontend/pages/__tests__/CustomersPage.test.tsx
git commit -m "✨ Wire Customer pages into nested routing, replacing the CustomersPage stub"
```

---

## Self-Review Notes

- **Spec coverage:** every section of `2026-07-14-customer-crud-design.md` maps to a task — index/scope filtering (Task 1), hashid show (Task 1), create/update + contact rule (Task 2), session chart (Tasks 3, 9), upcoming bookings (Tasks 4, 10), invoice history (Tasks 5, 11), tab list UI (Task 7), form UI (Task 8), page wiring (Task 12).
- **Correction from the approved spec:** the spec's "POST/PATCH" section described a `HasManyContacts`-style contact upsert (copying `API::ProvidersController`'s pattern). Research during planning found `Customer::Record` does **not** include `HasManyContacts` — `email`/`msisdn` are plain columns and address is a single `full_address` virtual setter (`FullAddress` concern). Task 2's controller permits these directly; no upsert helper is built. This is called out in Global Constraints and should be treated as the authoritative version over the spec doc's wording.
- **Type consistency check:** `CustomerSummary`/`CustomerProfile` (Task 6) → consumed identically in `CustomerList` (Task 7), `CustomerForm` (Task 8), `CustomerFormPage`/`CustomerDetailPage` (Task 12). `SessionWeek`/`CustomerSessionSummary` (Task 9) → `CustomerDetailPage` reads `sessionSummary?.weeks`. `CustomerBooking` (Task 10) → `CustomerDetailPage` passes `bookings` straight through. `CustomerInvoice` (Task 11) → `CustomerInvoiceList` is self-contained (only needs `customerId`), no shape leaks to the page. No naming drift found.
