# Catalog CRUD Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Full CRUD UI for Catalog::Service and Catalog::Product — reads open to all authenticated accounts, writes restricted to admin/owner via Action Policy.

**Architecture:** Rails API controllers under `api/catalog/` namespace; Action Policy enforces authorization via `authorize!` in each mutating action; React frontend with React Query hooks, a shared tabbed list (`CatalogPage`), and separate form pages per type. The AppSidebar already links to `/catalogs` — no sidebar changes needed.

**Tech Stack:** Rails, `action_policy` gem (already in Gemfile), `active_flag` gem (bitmask roles on `Affiliation`), React + TypeScript, React Query, react-hook-form, Catalyst UI, RSpec request + policy specs, Jest + React Testing Library

---

## File Map

**Create:**
- `app/policies/application_policy.rb`
- `app/policies/catalog/service_policy.rb`
- `app/policies/catalog/product_policy.rb`
- `app/controllers/api/me_controller.rb`
- `app/controllers/api/catalog/services_controller.rb`
- `app/controllers/api/catalog/products_controller.rb`
- `spec/policies/catalog/service_policy_spec.rb`
- `spec/policies/catalog/product_policy_spec.rb`
- `spec/requests/api/me_spec.rb`
- `spec/requests/api/catalog/services_spec.rb`
- `spec/requests/api/catalog/products_spec.rb`
- `app/frontend/features/Catalog/useCatalog.ts`
- `app/frontend/features/Catalog/CatalogList.tsx`
- `app/frontend/features/Catalog/ServiceForm.tsx`
- `app/frontend/features/Catalog/ProductForm.tsx`
- `app/frontend/features/Catalog/__tests__/CatalogList.test.tsx`
- `app/frontend/features/Catalog/__tests__/ServiceForm.test.tsx`
- `app/frontend/features/Catalog/__tests__/ProductForm.test.tsx`
- `app/frontend/pages/CatalogPage.tsx`
- `app/frontend/pages/ServiceFormPage.tsx`
- `app/frontend/pages/ProductFormPage.tsx`
- `app/frontend/features/Catalog/__tests__/CatalogPage.test.tsx`

**Modify:**
- `app/controllers/api/base_controller.rb`
- `config/routes/api.rb`
- `app/frontend/App.tsx`

---

## Task 1: Action Policy foundation

**Files:**
- Create: `app/policies/application_policy.rb`
- Modify: `app/controllers/api/base_controller.rb`

- [ ] **Step 1: Install the gem**

```bash
with-rvm bundle install
```

Expected: resolves `action_policy` without errors (it's already in the Gemfile).

- [ ] **Step 2: Create the base policy**

```ruby
# app/policies/application_policy.rb
# frozen_string_literal: true

class ApplicationPolicy < ActionPolicy::Base
  private

  def admin?
    user.roles.set?(:admin) || user.roles.set?(:owner)
  end
end
```

`user` is the authorized account (injected by the controller context in Task 1 Step 3). `user.roles` calls `Account#roles` which reads the `Affiliation` bitmask for the current tenant via `active_flag`.

- [ ] **Step 3: Wire Action Policy into the API base controller**

Replace the full content of `app/controllers/api/base_controller.rb`:

```ruby
# frozen_string_literal: true

module API
  class BaseController < ApplicationController
    include ActionPolicy::Controller

    protect_from_forgery with: :exception
    before_action :authenticate_account!
    before_action :switch_tenant!, if: :account_signed_in?

    authorize :user, through: :current_account

    rescue_from ActionPolicy::Unauthorized do
      render json: {error: "forbidden"}, status: :forbidden
    end

    private

    def render_error(key, status, details: nil)
      payload           = {error: key}
      payload[:details] = details if details
      render json: payload, status: status
    end
  end
end
```

- [ ] **Step 4: Verify existing request specs still pass**

```bash
rtk proxy with-rvm bin/rspec spec/requests/api/providers_spec.rb --format documentation
```

Expected: all green. The `ActionPolicy::Controller` include is additive — it does not change existing behaviour when no `authorize!` call is present.

- [ ] **Step 5: Commit**

```bash
git add app/policies/application_policy.rb app/controllers/api/base_controller.rb
git commit -m "🔐 Wire Action Policy into API::BaseController"
```

---

## Task 2: Catalog::ServicePolicy

**Files:**
- Create: `spec/policies/catalog/service_policy_spec.rb`
- Create: `app/policies/catalog/service_policy.rb`

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/policies/catalog/service_policy_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Catalog::ServicePolicy, type: :model do
  let(:service) { build(:catalog_service) }

  def policy_for(account)
    described_class.new(service, user: account)
  end

  def make_admin(account)
    account.affiliations.first.roles.set!(:admin)
    account
  end

  def make_owner(account)
    account.affiliations.first.roles.set!(:owner)
    account
  end

  context "when user has no roles (plain user)" do
    let(:account) { create(:account) }

    it "permits index" do
      expect(policy_for(account).index?).to be true
    end

    it "permits show" do
      expect(policy_for(account).show?).to be true
    end

    it "denies create" do
      expect(policy_for(account).create?).to be false
    end

    it "denies update" do
      expect(policy_for(account).update?).to be false
    end

    it "denies destroy" do
      expect(policy_for(account).destroy?).to be false
    end
  end

  context "when user is admin" do
    let(:account) { make_admin(create(:account)) }

    it "permits create" do
      expect(policy_for(account).create?).to be true
    end

    it "permits update" do
      expect(policy_for(account).update?).to be true
    end

    it "permits destroy" do
      expect(policy_for(account).destroy?).to be true
    end
  end

  context "when user is owner" do
    let(:account) { make_owner(create(:account)) }

    it "permits create" do
      expect(policy_for(account).create?).to be true
    end

    it "permits update" do
      expect(policy_for(account).update?).to be true
    end

    it "permits destroy" do
      expect(policy_for(account).destroy?).to be true
    end
  end
end
```

- [ ] **Step 2: Run to confirm failure**

```bash
rtk proxy with-rvm bin/rspec spec/policies/catalog/service_policy_spec.rb 2>&1 | tail -10
```

Expected: `NameError: uninitialized constant Catalog::ServicePolicy`

- [ ] **Step 3: Write the policy**

```ruby
# app/policies/catalog/service_policy.rb
# frozen_string_literal: true

class Catalog::ServicePolicy < ApplicationPolicy
  def index?   = true
  def show?    = true
  def create?  = admin?
  def update?  = admin?
  def destroy? = admin?
end
```

- [ ] **Step 4: Run spec to confirm green**

```bash
rtk proxy with-rvm bin/rspec spec/policies/catalog/service_policy_spec.rb --format documentation
```

Expected: 11 examples, 0 failures.

- [ ] **Step 5: Commit**

```bash
git add spec/policies/catalog/service_policy_spec.rb app/policies/catalog/service_policy.rb
git commit -m "🔐 Add Catalog::ServicePolicy"
```

---

## Task 3: Catalog::ProductPolicy

**Files:**
- Create: `spec/policies/catalog/product_policy_spec.rb`
- Create: `app/policies/catalog/product_policy.rb`

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/policies/catalog/product_policy_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Catalog::ProductPolicy, type: :model do
  let(:product) { build(:catalog_product) }

  def policy_for(account)
    described_class.new(product, user: account)
  end

  def make_admin(account)
    account.affiliations.first.roles.set!(:admin)
    account
  end

  context "when user has no roles" do
    let(:account) { create(:account) }

    it "permits index" do
      expect(policy_for(account).index?).to be true
    end

    it "permits show" do
      expect(policy_for(account).show?).to be true
    end

    it "denies create" do
      expect(policy_for(account).create?).to be false
    end

    it "denies update" do
      expect(policy_for(account).update?).to be false
    end

    it "denies destroy" do
      expect(policy_for(account).destroy?).to be false
    end
  end

  context "when user is admin" do
    let(:account) { make_admin(create(:account)) }

    it "permits create" do
      expect(policy_for(account).create?).to be true
    end

    it "permits update" do
      expect(policy_for(account).update?).to be true
    end

    it "permits destroy" do
      expect(policy_for(account).destroy?).to be true
    end
  end
end
```

- [ ] **Step 2: Run to confirm failure**

```bash
rtk proxy with-rvm bin/rspec spec/policies/catalog/product_policy_spec.rb 2>&1 | tail -5
```

Expected: `NameError: uninitialized constant Catalog::ProductPolicy`

- [ ] **Step 3: Write the policy**

```ruby
# app/policies/catalog/product_policy.rb
# frozen_string_literal: true

class Catalog::ProductPolicy < ApplicationPolicy
  def index?   = true
  def show?    = true
  def create?  = admin?
  def update?  = admin?
  def destroy? = admin?
end
```

- [ ] **Step 4: Run spec to confirm green**

```bash
rtk proxy with-rvm bin/rspec spec/policies/catalog/product_policy_spec.rb --format documentation
```

Expected: 9 examples, 0 failures.

- [ ] **Step 5: Commit**

```bash
git add spec/policies/catalog/product_policy_spec.rb app/policies/catalog/product_policy.rb
git commit -m "🔐 Add Catalog::ProductPolicy"
```

---

## Task 4: GET /api/me endpoint

**Files:**
- Create: `spec/requests/api/me_spec.rb`
- Create: `app/controllers/api/me_controller.rb`
- Modify: `config/routes/api.rb`

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/requests/api/me_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::MeController", type: :request do
  let(:account) { create(:account) }

  context "when not authenticated" do
    it "returns 401" do
      get "/api/me"
      expect(response).to have_http_status(:unauthorized)
    end
  end

  context "when authenticated with no roles" do
    before { sign_in account }

    it "returns 200 with id, name, and empty roles" do
      get "/api/me"
      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body["id"]).to eq(account.id)
      expect(body["name"]).to be_present
      expect(body["roles"]).to eq([])
    end
  end

  context "when authenticated as admin" do
    before do
      account.affiliations.first.roles.set!(:admin)
      sign_in account
    end

    it "includes admin in roles" do
      get "/api/me"
      expect(response.parsed_body["roles"]).to include("admin")
    end
  end

  context "when authenticated as owner" do
    before do
      account.affiliations.first.roles.set!(:owner)
      sign_in account
    end

    it "includes owner in roles" do
      get "/api/me"
      expect(response.parsed_body["roles"]).to include("owner")
    end
  end
end
```

- [ ] **Step 2: Run to confirm failure**

```bash
rtk proxy with-rvm bin/rspec spec/requests/api/me_spec.rb 2>&1 | tail -5
```

Expected: routing error — route does not exist yet.

- [ ] **Step 3: Add route**

In `config/routes/api.rb`, add `resource :me, only: [:show]` inside the `namespace :api` block:

```ruby
# frozen_string_literal: true

namespace :api do
  resource :me, only: [:show]

  namespace :assistant do
    resources :messages, only: [:index]
  end

  resources :orders, only: [:index, :destroy] do
    resources :line_items, only: [:destroy], module: :orders
  end

  resources :invoices, only: [:index, :create, :show] do
    collection { get :summary }
  end

  resources :sessions, only: [] do
    collection { get :summary }
  end

  resources :providers, only: [:index, :show, :create, :update, :destroy] do
    resources :working_hours,
      only: [:index, :create, :update, :destroy],
      module: :providers
  end
end
```

- [ ] **Step 4: Create the controller**

```ruby
# app/controllers/api/me_controller.rb
# frozen_string_literal: true

module API
  class MeController < API::BaseController
    def show
      affiliation = Organization.current.affiliations.find_by!(account: current_account)
      roles       = %i[owner admin user].select { |r| affiliation.roles.set?(r) }
      render json: {
        id:    current_account.id,
        name:  current_account.full_name,
        roles: roles
      }
    end
  end
end
```

- [ ] **Step 5: Run spec to confirm green**

```bash
rtk proxy with-rvm bin/rspec spec/requests/api/me_spec.rb --format documentation
```

Expected: 4 examples, 0 failures.

- [ ] **Step 6: Commit**

```bash
git add spec/requests/api/me_spec.rb app/controllers/api/me_controller.rb config/routes/api.rb
git commit -m "✨ Add GET /api/me endpoint with roles"
```

---

## Task 5: API::Catalog::ServicesController

**Files:**
- Create: `spec/requests/api/catalog/services_spec.rb`
- Create: `app/controllers/api/catalog/services_controller.rb`
- Modify: `config/routes/api.rb`

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/requests/api/catalog/services_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::Catalog::ServicesController", type: :request do
  let(:account) { create(:account) }
  let(:admin) do
    create(:account).tap { |a| a.affiliations.first.roles.set!(:admin) }
  end

  describe "GET /api/catalog/services" do
    before { sign_in account }

    it "returns all services ordered by name" do
      create(:catalog_service, name: "Haircut")
      create(:catalog_service, name: "Massage")

      get "/api/catalog/services"

      expect(response).to have_http_status(:ok)
      names = response.parsed_body.map { |s| s["name"] }
      expect(names).to eq(["Haircut", "Massage"])
    end

    it "includes id, code, name, price_cents, status, commission_rate, max_commission_rate" do
      create(:catalog_service)

      get "/api/catalog/services"

      expect(response.parsed_body.first).to include(
        "id", "code", "name", "price_cents", "status",
        "commission_rate", "max_commission_rate"
      )
    end

    it "filters by q param" do
      create(:catalog_service, name: "Haircut")
      create(:catalog_service, name: "Massage")

      get "/api/catalog/services", params: {q: "Hair"}

      expect(response.parsed_body.map { |s| s["name"] }).to eq(["Haircut"])
    end
  end

  describe "GET /api/catalog/services/:id" do
    let!(:service) { create(:catalog_service, name: "Haircut") }

    before { sign_in account }

    it "returns service detail" do
      get "/api/catalog/services/#{service.id}"

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["name"]).to eq("Haircut")
    end

    it "returns 404 for unknown id" do
      get "/api/catalog/services/0"

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "POST /api/catalog/services" do
    context "when unauthenticated" do
      it "returns 401" do
        post "/api/catalog/services", params: {name: "Haircut", price_cents: 35000}
        expect(response).to have_http_status(:unauthorized)
      end
    end

    context "when authenticated as non-admin" do
      before { sign_in account }

      it "returns 403" do
        post "/api/catalog/services", params: {name: "Haircut", price_cents: 35000}
        expect(response).to have_http_status(:forbidden)
        expect(response.parsed_body["error"]).to eq("forbidden")
      end
    end

    context "when authenticated as admin" do
      before { sign_in admin }

      it "creates the service and returns 201" do
        expect do
          post "/api/catalog/services",
            params: {name: "Deep Tissue Massage", price_cents: 80000, commission_rate: 30, max_commission_rate: 40}
        end.to change(Catalog::Service, :count).by(1)

        expect(response).to have_http_status(:created)
        expect(response.parsed_body["name"]).to eq("Deep Tissue Massage")
      end

      it "returns 422 with errors on invalid params" do
        post "/api/catalog/services", params: {name: ""}

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["errors"]).to be_present
      end
    end
  end

  describe "PATCH /api/catalog/services/:id" do
    let!(:service) { create(:catalog_service, name: "Old Name") }

    context "when authenticated as non-admin" do
      before { sign_in account }

      it "returns 403" do
        patch "/api/catalog/services/#{service.id}", params: {name: "New Name"}
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "when authenticated as admin" do
      before { sign_in admin }

      it "updates the service" do
        patch "/api/catalog/services/#{service.id}", params: {name: "New Name"}

        expect(response).to have_http_status(:ok)
        expect(service.reload.name).to eq("New Name")
      end

      it "returns 404 for unknown id" do
        patch "/api/catalog/services/0", params: {name: "Ghost"}
        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe "DELETE /api/catalog/services/:id" do
    let!(:service) { create(:catalog_service) }

    context "when authenticated as non-admin" do
      before { sign_in account }

      it "returns 403" do
        delete "/api/catalog/services/#{service.id}"
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "when authenticated as admin" do
      before { sign_in admin }

      it "soft-deletes the service and returns 204" do
        expect do
          delete "/api/catalog/services/#{service.id}"
        end.to change(Catalog::Service, :count).by(-1)

        expect(response).to have_http_status(:no_content)
      end

      it "returns 404 for unknown id" do
        delete "/api/catalog/services/0"
        expect(response).to have_http_status(:not_found)
      end
    end
  end
end
```

- [ ] **Step 2: Run to confirm failure**

```bash
rtk proxy with-rvm bin/rspec spec/requests/api/catalog/services_spec.rb 2>&1 | tail -5
```

Expected: routing error.

- [ ] **Step 3: Add route — update `config/routes/api.rb`**

```ruby
# frozen_string_literal: true

namespace :api do
  resource :me, only: [:show]

  namespace :catalog do
    resources :services, only: [:index, :show, :create, :update, :destroy]
    resources :products, only: [:index, :show, :create, :update, :destroy]
  end

  namespace :assistant do
    resources :messages, only: [:index]
  end

  resources :orders, only: [:index, :destroy] do
    resources :line_items, only: [:destroy], module: :orders
  end

  resources :invoices, only: [:index, :create, :show] do
    collection { get :summary }
  end

  resources :sessions, only: [] do
    collection { get :summary }
  end

  resources :providers, only: [:index, :show, :create, :update, :destroy] do
    resources :working_hours,
      only: [:index, :create, :update, :destroy],
      module: :providers
  end
end
```

- [ ] **Step 4: Create the controller**

```ruby
# app/controllers/api/catalog/services_controller.rb
# frozen_string_literal: true

module API
  module Catalog
    class ServicesController < API::BaseController
      before_action :set_service, only: [:show, :update, :destroy]

      def index
        scope = ::Catalog::Service.order(:name)
        scope = scope.search(params[:q]) if params[:q].present?
        render json: scope.map { |s| service_payload(s) }
      end

      def show
        render json: service_payload(@service)
      end

      def create
        service = ::Catalog::Service.new(service_params)
        authorize! service
        service.save!
        render json: service_payload(service), status: :created
      rescue ActiveRecord::RecordInvalid => e
        render json: {errors: e.record.errors.full_messages}, status: :unprocessable_entity
      end

      def update
        authorize! @service
        @service.update!(service_params)
        render json: service_payload(@service)
      rescue ActiveRecord::RecordInvalid => e
        render json: {errors: e.record.errors.full_messages}, status: :unprocessable_entity
      end

      def destroy
        authorize! @service
        @service.destroy!
        head :no_content
      end

      private

      def set_service
        @service = ::Catalog::Service.find(params[:id])
      rescue ActiveRecord::RecordNotFound
        render_error(:not_found, :not_found)
      end

      def service_params
        params.permit(:name, :description, :price_cents, :status, :commission_rate, :max_commission_rate)
      end

      def service_payload(service)
        {
          id:                  service.id,
          code:                service.code,
          name:                service.name,
          description:         service.description,
          price_cents:         service.price_cents,
          status:              service.status,
          commission_rate:     service.commission_rate,
          max_commission_rate: service.max_commission_rate
        }
      end
    end
  end
end
```

- [ ] **Step 5: Run spec to confirm green**

```bash
rtk proxy with-rvm bin/rspec spec/requests/api/catalog/services_spec.rb --format documentation
```

Expected: all examples pass.

- [ ] **Step 6: Run rubocop on changed files**

```bash
rtk proxy with-rvm bin/rubocop app/controllers/api/catalog/services_controller.rb config/routes/api.rb --autocorrect
```

- [ ] **Step 7: Commit**

```bash
git add spec/requests/api/catalog/services_spec.rb app/controllers/api/catalog/services_controller.rb config/routes/api.rb
git commit -m "✨ Add API::Catalog::ServicesController with Action Policy"
```

---

## Task 6: API::Catalog::ProductsController

**Files:**
- Create: `spec/requests/api/catalog/products_spec.rb`
- Create: `app/controllers/api/catalog/products_controller.rb`

(Route already added in Task 5 Step 3.)

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/requests/api/catalog/products_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::Catalog::ProductsController", type: :request do
  let(:account) { create(:account) }
  let(:admin) do
    create(:account).tap { |a| a.affiliations.first.roles.set!(:admin) }
  end

  describe "GET /api/catalog/products" do
    before { sign_in account }

    it "returns all products ordered by name" do
      create(:catalog_product, name: "Conditioner")
      create(:catalog_product, name: "Shampoo")

      get "/api/catalog/products"

      expect(response).to have_http_status(:ok)
      names = response.parsed_body.map { |p| p["name"] }
      expect(names).to eq(["Conditioner", "Shampoo"])
    end

    it "includes id, code, sku, name, price_cents, status, commission_rate, max_commission_rate" do
      create(:catalog_product)

      get "/api/catalog/products"

      expect(response.parsed_body.first).to include(
        "id", "code", "sku", "name", "price_cents", "status",
        "commission_rate", "max_commission_rate"
      )
    end
  end

  describe "GET /api/catalog/products/:id" do
    let!(:product) { create(:catalog_product, name: "Shampoo") }

    before { sign_in account }

    it "returns product detail" do
      get "/api/catalog/products/#{product.id}"

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["name"]).to eq("Shampoo")
    end

    it "returns 404 for unknown id" do
      get "/api/catalog/products/0"
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "POST /api/catalog/products" do
    context "when authenticated as non-admin" do
      before { sign_in account }

      it "returns 403" do
        post "/api/catalog/products", params: {name: "Shampoo", price_cents: 50000}
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "when authenticated as admin" do
      before { sign_in admin }

      it "creates the product and returns 201" do
        expect do
          post "/api/catalog/products",
            params: {name: "Argan Oil Shampoo", price_cents: 55000, commission_rate: 20, max_commission_rate: 30}
        end.to change(Catalog::Product, :count).by(1)

        expect(response).to have_http_status(:created)
        expect(response.parsed_body["name"]).to eq("Argan Oil Shampoo")
      end

      it "returns 422 on invalid params" do
        post "/api/catalog/products", params: {name: ""}
        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["errors"]).to be_present
      end
    end
  end

  describe "PATCH /api/catalog/products/:id" do
    let!(:product) { create(:catalog_product, name: "Old Name") }

    context "when authenticated as non-admin" do
      before { sign_in account }

      it "returns 403" do
        patch "/api/catalog/products/#{product.id}", params: {name: "New Name"}
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "when authenticated as admin" do
      before { sign_in admin }

      it "updates the product" do
        patch "/api/catalog/products/#{product.id}", params: {name: "New Name"}
        expect(response).to have_http_status(:ok)
        expect(product.reload.name).to eq("New Name")
      end
    end
  end

  describe "DELETE /api/catalog/products/:id" do
    let!(:product) { create(:catalog_product) }

    context "when authenticated as non-admin" do
      before { sign_in account }

      it "returns 403" do
        delete "/api/catalog/products/#{product.id}"
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "when authenticated as admin" do
      before { sign_in admin }

      it "soft-deletes the product and returns 204" do
        expect do
          delete "/api/catalog/products/#{product.id}"
        end.to change(Catalog::Product, :count).by(-1)

        expect(response).to have_http_status(:no_content)
      end
    end
  end
end
```

- [ ] **Step 2: Run to confirm failure**

```bash
rtk proxy with-rvm bin/rspec spec/requests/api/catalog/products_spec.rb 2>&1 | tail -5
```

Expected: `ActionController::RoutingError` or uninitialized constant error.

- [ ] **Step 3: Create the controller**

```ruby
# app/controllers/api/catalog/products_controller.rb
# frozen_string_literal: true

module API
  module Catalog
    class ProductsController < API::BaseController
      before_action :set_product, only: [:show, :update, :destroy]

      def index
        scope = ::Catalog::Product.order(:name)
        scope = scope.search(params[:q]) if params[:q].present?
        render json: scope.map { |p| product_payload(p) }
      end

      def show
        render json: product_payload(@product)
      end

      def create
        product = ::Catalog::Product.new(product_params)
        authorize! product
        product.save!
        render json: product_payload(product), status: :created
      rescue ActiveRecord::RecordInvalid => e
        render json: {errors: e.record.errors.full_messages}, status: :unprocessable_entity
      end

      def update
        authorize! @product
        @product.update!(product_params)
        render json: product_payload(@product)
      rescue ActiveRecord::RecordInvalid => e
        render json: {errors: e.record.errors.full_messages}, status: :unprocessable_entity
      end

      def destroy
        authorize! @product
        @product.destroy!
        head :no_content
      end

      private

      def set_product
        @product = ::Catalog::Product.find(params[:id])
      rescue ActiveRecord::RecordNotFound
        render_error(:not_found, :not_found)
      end

      def product_params
        params.permit(:name, :description, :sku, :price_cents, :status, :commission_rate, :max_commission_rate)
      end

      def product_payload(product)
        {
          id:                  product.id,
          code:                product.code,
          sku:                 product.sku,
          name:                product.name,
          description:         product.description,
          price_cents:         product.price_cents,
          status:              product.status,
          commission_rate:     product.commission_rate,
          max_commission_rate: product.max_commission_rate
        }
      end
    end
  end
end
```

- [ ] **Step 4: Run spec to confirm green**

```bash
rtk proxy with-rvm bin/rspec spec/requests/api/catalog/products_spec.rb --format documentation
```

Expected: all examples pass.

- [ ] **Step 5: Run rubocop**

```bash
rtk proxy with-rvm bin/rubocop app/controllers/api/catalog/products_controller.rb --autocorrect
```

- [ ] **Step 6: Commit**

```bash
git add spec/requests/api/catalog/products_spec.rb app/controllers/api/catalog/products_controller.rb
git commit -m "✨ Add API::Catalog::ProductsController with Action Policy"
```

---

## Task 7: useCatalog.ts — React Query hooks and types

**Files:**
- Create: `app/frontend/features/Catalog/useCatalog.ts`

No separate spec — the hooks are thin wrappers; they are exercised via component tests in Tasks 8–11.

- [ ] **Step 1: Create the hooks file**

```typescript
// app/frontend/features/Catalog/useCatalog.ts
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { apiFetch } from "@/lib/apiFetch";

export type CatalogService = {
  id: number;
  code: string;
  name: string;
  description: string | null;
  price_cents: number;
  status: "available" | "unavailable";
  commission_rate: number;
  max_commission_rate: number;
};

export type CatalogProduct = {
  id: number;
  code: string;
  sku: string;
  name: string;
  description: string | null;
  price_cents: number;
  status: "available" | "out_of_stock";
  commission_rate: number;
  max_commission_rate: number;
};

type CurrentUser = {
  id: number;
  name: string;
  roles: string[];
};

export function useCurrentUser() {
  return useQuery<CurrentUser>({
    queryKey: ["me"],
    queryFn: () => apiFetch("/api/me"),
    staleTime: 5 * 60 * 1000,
  });
}

export function useIsAdmin(): boolean {
  const { data } = useCurrentUser();
  return data?.roles.some((r) => r === "admin" || r === "owner") ?? false;
}

export function useCatalogServices(q?: string) {
  return useQuery<CatalogService[]>({
    queryKey: ["catalog", "services", q],
    queryFn: () => {
      const params = new URLSearchParams();
      if (q) params.set("q", q);
      return apiFetch(`/api/catalog/services?${params}`);
    },
  });
}

export function useCatalogService(id: number | string) {
  return useQuery<CatalogService>({
    queryKey: ["catalog", "services", id],
    queryFn: () => apiFetch(`/api/catalog/services/${id}`),
    enabled: Boolean(id),
  });
}

export function useCreateService() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (data: Record<string, unknown>) =>
      apiFetch("/api/catalog/services", { method: "POST", body: JSON.stringify(data) }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["catalog", "services"] }),
  });
}

export function useUpdateService(id: number | string) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (data: Record<string, unknown>) =>
      apiFetch(`/api/catalog/services/${id}`, { method: "PATCH", body: JSON.stringify(data) }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["catalog", "services"] }),
  });
}

export function useDeleteService() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (id: number | string) =>
      apiFetch(`/api/catalog/services/${id}`, { method: "DELETE" }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["catalog", "services"] }),
  });
}

export function useCatalogProducts(q?: string) {
  return useQuery<CatalogProduct[]>({
    queryKey: ["catalog", "products", q],
    queryFn: () => {
      const params = new URLSearchParams();
      if (q) params.set("q", q);
      return apiFetch(`/api/catalog/products?${params}`);
    },
  });
}

export function useCatalogProduct(id: number | string) {
  return useQuery<CatalogProduct>({
    queryKey: ["catalog", "products", id],
    queryFn: () => apiFetch(`/api/catalog/products/${id}`),
    enabled: Boolean(id),
  });
}

export function useCreateProduct() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (data: Record<string, unknown>) =>
      apiFetch("/api/catalog/products", { method: "POST", body: JSON.stringify(data) }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["catalog", "products"] }),
  });
}

export function useUpdateProduct(id: number | string) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (data: Record<string, unknown>) =>
      apiFetch(`/api/catalog/products/${id}`, { method: "PATCH", body: JSON.stringify(data) }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["catalog", "products"] }),
  });
}

export function useDeleteProduct() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (id: number | string) =>
      apiFetch(`/api/catalog/products/${id}`, { method: "DELETE" }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["catalog", "products"] }),
  });
}
```

- [ ] **Step 2: Commit**

```bash
git add app/frontend/features/Catalog/useCatalog.ts
git commit -m "✨ Add useCatalog hooks and types"
```

---

## Task 8: CatalogList component

**Files:**
- Create: `app/frontend/features/Catalog/__tests__/CatalogList.test.tsx`
- Create: `app/frontend/features/Catalog/CatalogList.tsx`

`CatalogList` is a pure presentational component — it receives items as props, making it easy to test without mocking React Query.

- [ ] **Step 1: Write the failing test**

```tsx
// app/frontend/features/Catalog/__tests__/CatalogList.test.tsx
import { render, screen, fireEvent } from "@testing-library/react";
import { CatalogList } from "../CatalogList";
import type { CatalogService } from "../useCatalog";

const SERVICE: CatalogService = {
  id: 1,
  code: "SVC-ABC1",
  name: "Haircut",
  description: null,
  price_cents: 35000,
  status: "available",
  commission_rate: 30,
  max_commission_rate: 40,
};

const UNAVAILABLE: CatalogService = {
  ...SERVICE,
  id: 2,
  name: "Manicure",
  status: "unavailable",
};

function renderList(overrides: Partial<React.ComponentProps<typeof CatalogList>> = {}) {
  const props = {
    items: [SERVICE],
    isAdmin: false,
    onEdit: jest.fn(),
    onDelete: jest.fn(),
    ...overrides,
  };
  return { ...render(<CatalogList {...props} />), ...props };
}

describe("CatalogList", () => {
  it("renders item code, name, and formatted price", () => {
    renderList();
    expect(screen.getByText("SVC-ABC1")).toBeInTheDocument();
    expect(screen.getByText("Haircut")).toBeInTheDocument();
    expect(screen.getByText("₱350.00")).toBeInTheDocument();
  });

  it("renders available badge", () => {
    renderList();
    expect(screen.getByText("available")).toBeInTheDocument();
  });

  it("renders unavailable badge", () => {
    renderList({ items: [UNAVAILABLE] });
    expect(screen.getByText("unavailable")).toBeInTheDocument();
  });

  it("shows empty state when no items", () => {
    renderList({ items: [] });
    expect(screen.getByText(/no items yet/i)).toBeInTheDocument();
  });

  describe("when isAdmin is false", () => {
    it("does not render the Edit button", () => {
      renderList({ isAdmin: false });
      expect(screen.queryByRole("link", { name: /edit/i })).not.toBeInTheDocument();
    });

    it("does not render the more-options menu button", () => {
      renderList({ isAdmin: false });
      expect(screen.queryByLabelText(/more options/i)).not.toBeInTheDocument();
    });
  });

  describe("when isAdmin is true", () => {
    it("renders the Edit button and calls onEdit with item id", () => {
      const { onEdit } = renderList({ isAdmin: true });
      fireEvent.click(screen.getByRole("button", { name: /edit/i }));
      expect(onEdit).toHaveBeenCalledWith(SERVICE.id);
    });

    it("renders Delete option and calls onDelete with item id when confirmed", () => {
      window.confirm = jest.fn().mockReturnValue(true);
      const { onDelete } = renderList({ isAdmin: true });
      fireEvent.click(screen.getByLabelText(/more options/i));
      fireEvent.click(screen.getByText(/delete/i));
      expect(onDelete).toHaveBeenCalledWith(SERVICE.id);
    });

    it("does not call onDelete when confirm is cancelled", () => {
      window.confirm = jest.fn().mockReturnValue(false);
      const { onDelete } = renderList({ isAdmin: true });
      fireEvent.click(screen.getByLabelText(/more options/i));
      fireEvent.click(screen.getByText(/delete/i));
      expect(onDelete).not.toHaveBeenCalled();
    });
  });
});
```

- [ ] **Step 2: Run to confirm failure**

```bash
cd /Users/qen/Projects/recursiveloop/care_connect && npx jest app/frontend/features/Catalog/__tests__/CatalogList.test.tsx 2>&1 | tail -10
```

Expected: `Cannot find module '../CatalogList'`

- [ ] **Step 3: Create the component**

```tsx
// app/frontend/features/Catalog/CatalogList.tsx
import { useState } from "react";
import {
  Table, TableBody, TableCell, TableHead, TableHeader, TableRow,
} from "@/components/catalyst/table";
import { Badge } from "@/components/catalyst/badge";
import {
  Dropdown, DropdownButton, DropdownItem, DropdownLabel, DropdownMenu,
} from "@/components/catalyst/dropdown";
import { Button } from "@/components/catalyst/button";
import type { CatalogService, CatalogProduct } from "./useCatalog";

type CatalogItem = CatalogService | CatalogProduct;

type Props = {
  items: CatalogItem[];
  isAdmin: boolean;
  onEdit: (id: number) => void;
  onDelete: (id: number) => void;
};

function formatPrice(cents: number): string {
  return new Intl.NumberFormat("en-PH", { style: "currency", currency: "PHP" }).format(
    cents / 100,
  );
}

function statusColor(status: string) {
  return status === "available" ? "green" : "zinc";
}

export function CatalogList({ items, isAdmin, onEdit, onDelete }: Props) {
  const [deletingId, setDeletingId] = useState<number | null>(null);

  function handleDelete(item: CatalogItem) {
    if (!confirm(`Delete ${item.name}? This cannot be undone.`)) return;
    setDeletingId(item.id);
    onDelete(item.id);
    setDeletingId(null);
  }

  if (items.length === 0) {
    return <p className="text-sm text-zinc-500 py-8 text-center">No items yet.</p>;
  }

  return (
    <Table>
      <TableHead>
        <TableRow>
          <TableHeader>Code</TableHeader>
          <TableHeader>Name</TableHeader>
          <TableHeader>Price</TableHeader>
          <TableHeader>Status</TableHeader>
          {isAdmin && <TableHeader><span className="sr-only">Actions</span></TableHeader>}
        </TableRow>
      </TableHead>
      <TableBody>
        {items.map((item) => (
          <TableRow key={item.id}>
            <TableCell className="text-zinc-400 text-sm font-mono">{item.code}</TableCell>
            <TableCell className="font-medium">{item.name}</TableCell>
            <TableCell>{formatPrice(item.price_cents)}</TableCell>
            <TableCell>
              <Badge color={statusColor(item.status)}>{item.status}</Badge>
            </TableCell>
            {isAdmin && (
              <TableCell className="text-right space-x-2">
                <Button
                  outline
                  onClick={() => onEdit(item.id)}
                  aria-label={`Edit ${item.name}`}
                >
                  Edit
                </Button>
                <Dropdown>
                  <DropdownButton outline aria-label="More options">⋮</DropdownButton>
                  <DropdownMenu anchor="bottom end">
                    <DropdownItem
                      onClick={() => handleDelete(item)}
                      disabled={deletingId === item.id}
                    >
                      <DropdownLabel className="text-red-600">Delete</DropdownLabel>
                    </DropdownItem>
                  </DropdownMenu>
                </Dropdown>
              </TableCell>
            )}
          </TableRow>
        ))}
      </TableBody>
    </Table>
  );
}
```

- [ ] **Step 4: Run test to confirm green**

```bash
npx jest app/frontend/features/Catalog/__tests__/CatalogList.test.tsx
```

Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Catalog/__tests__/CatalogList.test.tsx app/frontend/features/Catalog/CatalogList.tsx
git commit -m "✨ Add CatalogList component"
```

---

## Task 9: ServiceForm + ServiceFormPage

**Files:**
- Create: `app/frontend/features/Catalog/__tests__/ServiceForm.test.tsx`
- Create: `app/frontend/features/Catalog/ServiceForm.tsx`
- Create: `app/frontend/pages/ServiceFormPage.tsx`

- [ ] **Step 1: Write the failing test**

```tsx
// app/frontend/features/Catalog/__tests__/ServiceForm.test.tsx
import { render, screen, fireEvent, waitFor } from "@testing-library/react";
import { ServiceForm } from "../ServiceForm";

function renderForm(overrides: Partial<React.ComponentProps<typeof ServiceForm>> = {}) {
  const props = {
    onSubmit: jest.fn(),
    isSubmitting: false,
    onCancel: jest.fn(),
    ...overrides,
  };
  return { ...render(<ServiceForm {...props} />), ...props };
}

describe("ServiceForm", () => {
  it("renders Name, Description, Price, Status, Commission Rate, and Max Commission Rate fields", () => {
    renderForm();
    expect(screen.getByLabelText(/name/i)).toBeInTheDocument();
    expect(screen.getByLabelText(/description/i)).toBeInTheDocument();
    expect(screen.getByLabelText(/price/i)).toBeInTheDocument();
    expect(screen.getByLabelText(/status/i)).toBeInTheDocument();
    expect(screen.getByLabelText(/commission rate/i)).toBeInTheDocument();
    expect(screen.getByLabelText(/max commission rate/i)).toBeInTheDocument();
  });

  it("calls onSubmit with price_cents converted from peso input", async () => {
    const { onSubmit } = renderForm();

    fireEvent.change(screen.getByLabelText(/^name/i), { target: { value: "Deep Tissue" } });
    fireEvent.change(screen.getByLabelText(/price/i), { target: { value: "350" } });
    fireEvent.click(screen.getByRole("button", { name: /save service/i }));

    await waitFor(() => {
      expect(onSubmit).toHaveBeenCalledWith(
        expect.objectContaining({ name: "Deep Tissue", price_cents: 35000 }),
      );
    });
  });

  it("calls onCancel when Cancel is clicked", () => {
    const { onCancel } = renderForm();
    fireEvent.click(screen.getByRole("button", { name: /cancel/i }));
    expect(onCancel).toHaveBeenCalled();
  });

  it("populates fields from defaultValues in edit mode", () => {
    renderForm({
      defaultValues: {
        id: 1, code: "SVC-1", name: "Old Name", description: "desc",
        price_cents: 50000, status: "available",
        commission_rate: 25, max_commission_rate: 35,
      },
    });
    expect(screen.getByLabelText(/^name/i)).toHaveValue("Old Name");
    expect(screen.getByLabelText(/price/i)).toHaveValue(500);
  });

  it("shows 'Saving…' text when isSubmitting", () => {
    renderForm({ isSubmitting: true });
    expect(screen.getByRole("button", { name: /saving/i })).toBeDisabled();
  });
});
```

- [ ] **Step 2: Run to confirm failure**

```bash
npx jest app/frontend/features/Catalog/__tests__/ServiceForm.test.tsx 2>&1 | tail -10
```

Expected: `Cannot find module '../ServiceForm'`

- [ ] **Step 3: Create ServiceForm**

```tsx
// app/frontend/features/Catalog/ServiceForm.tsx
import { useEffect } from "react";
import { useForm } from "react-hook-form";
import { Button } from "@/components/catalyst/button";
import { Field, FieldGroup, Fieldset, Label } from "@/components/catalyst/fieldset";
import { Input } from "@/components/catalyst/input";
import { Select } from "@/components/catalyst/select";
import type { CatalogService } from "./useCatalog";

type FormValues = {
  name: string;
  description: string;
  price: number;
  status: "available" | "unavailable";
  commission_rate: number;
  max_commission_rate: number;
};

type Props = {
  defaultValues?: Partial<CatalogService>;
  onSubmit: (data: Record<string, unknown>) => void;
  isSubmitting: boolean;
  onCancel: () => void;
};

export function ServiceForm({ defaultValues, onSubmit, isSubmitting, onCancel }: Props) {
  const { register, handleSubmit, reset } = useForm<FormValues>({
    defaultValues: {
      name:               defaultValues?.name ?? "",
      description:        defaultValues?.description ?? "",
      price:              defaultValues?.price_cents ? defaultValues.price_cents / 100 : 0,
      status:             defaultValues?.status ?? "available",
      commission_rate:    defaultValues?.commission_rate ?? 0,
      max_commission_rate: defaultValues?.max_commission_rate ?? 40,
    },
  });

  useEffect(() => {
    if (defaultValues?.id) {
      reset({
        name:               defaultValues.name ?? "",
        description:        defaultValues.description ?? "",
        price:              defaultValues.price_cents ? defaultValues.price_cents / 100 : 0,
        status:             defaultValues.status ?? "available",
        commission_rate:    defaultValues.commission_rate ?? 0,
        max_commission_rate: defaultValues.max_commission_rate ?? 40,
      });
    }
  }, [defaultValues?.id]);

  function handleFormSubmit(values: FormValues) {
    onSubmit({
      name:               values.name,
      description:        values.description,
      price_cents:        Math.round(values.price * 100),
      status:             values.status,
      commission_rate:    values.commission_rate,
      max_commission_rate: values.max_commission_rate,
    });
  }

  return (
    <form onSubmit={handleSubmit(handleFormSubmit)} className="space-y-8">
      <Fieldset>
        <legend className="text-sm font-semibold text-zinc-700 dark:text-zinc-300 mb-3">
          Details
        </legend>
        <FieldGroup>
          <Field>
            <Label htmlFor="name">Name</Label>
            <Input id="name" {...register("name")} placeholder="Service name" />
          </Field>
          <Field>
            <Label htmlFor="description">Description</Label>
            <Input id="description" {...register("description")} placeholder="Brief description" />
          </Field>
          <div className="grid grid-cols-2 gap-4">
            <Field>
              <Label htmlFor="price">Price (₱)</Label>
              <Input
                id="price"
                type="number"
                min={0}
                step={0.01}
                {...register("price", { valueAsNumber: true })}
              />
            </Field>
            <Field>
              <Label htmlFor="status">Status</Label>
              <Select id="status" {...register("status")}>
                <option value="available">Available</option>
                <option value="unavailable">Unavailable</option>
              </Select>
            </Field>
          </div>
        </FieldGroup>
      </Fieldset>

      <Fieldset>
        <legend className="text-sm font-semibold text-zinc-700 dark:text-zinc-300 mb-3">
          Commission
        </legend>
        <FieldGroup>
          <div className="grid grid-cols-2 gap-4">
            <Field>
              <Label htmlFor="commission_rate">Commission Rate (%)</Label>
              <Input
                id="commission_rate"
                type="number"
                min={0}
                max={100}
                {...register("commission_rate", { valueAsNumber: true })}
              />
            </Field>
            <Field>
              <Label htmlFor="max_commission_rate">Max Commission Rate (%)</Label>
              <Input
                id="max_commission_rate"
                type="number"
                min={0}
                max={100}
                {...register("max_commission_rate", { valueAsNumber: true })}
              />
            </Field>
          </div>
        </FieldGroup>
      </Fieldset>

      <div className="flex justify-end gap-3">
        <Button type="button" plain onClick={onCancel}>Cancel</Button>
        <Button type="submit" disabled={isSubmitting}>
          {isSubmitting ? "Saving…" : "Save Service"}
        </Button>
      </div>
    </form>
  );
}
```

- [ ] **Step 4: Run test to confirm green**

```bash
npx jest app/frontend/features/Catalog/__tests__/ServiceForm.test.tsx
```

Expected: all pass.

- [ ] **Step 5: Create ServiceFormPage**

```tsx
// app/frontend/pages/ServiceFormPage.tsx
import { useNavigate, useParams } from "react-router-dom";
import { Heading } from "@/components/catalyst/heading";
import { Link } from "@/components/catalyst/link";
import { ServiceForm } from "@/features/Catalog/ServiceForm";
import { useCatalogService, useCreateService, useUpdateService } from "@/features/Catalog/useCatalog";

export function ServiceFormPage() {
  const { id } = useParams<{ id?: string }>();
  const isEdit = Boolean(id);
  const navigate = useNavigate();

  const { data: service } = useCatalogService(id!);
  const createMutation = useCreateService();
  const updateMutation = useUpdateService(id!);

  const mutation = isEdit ? updateMutation : createMutation;

  function handleSubmit(data: Record<string, unknown>) {
    mutation.mutate(data, {
      onSuccess: () => navigate("/catalogs"),
    });
  }

  return (
    <div className="mx-auto max-w-2xl px-4 py-8 space-y-6">
      <div>
        <Link href="/catalogs" className="text-sm text-zinc-500 hover:text-zinc-900">
          ← Back to Catalog
        </Link>
        <Heading className="mt-2">
          {isEdit ? `Edit ${service?.name ?? "Service"}` : "New Service"}
        </Heading>
      </div>

      <ServiceForm
        defaultValues={isEdit ? service : undefined}
        onSubmit={handleSubmit}
        isSubmitting={mutation.isPending}
        onCancel={() => navigate("/catalogs")}
      />
    </div>
  );
}
```

- [ ] **Step 6: Commit**

```bash
git add app/frontend/features/Catalog/__tests__/ServiceForm.test.tsx \
        app/frontend/features/Catalog/ServiceForm.tsx \
        app/frontend/pages/ServiceFormPage.tsx
git commit -m "✨ Add ServiceForm and ServiceFormPage"
```

---

## Task 10: ProductForm + ProductFormPage

**Files:**
- Create: `app/frontend/features/Catalog/__tests__/ProductForm.test.tsx`
- Create: `app/frontend/features/Catalog/ProductForm.tsx`
- Create: `app/frontend/pages/ProductFormPage.tsx`

- [ ] **Step 1: Write the failing test**

```tsx
// app/frontend/features/Catalog/__tests__/ProductForm.test.tsx
import { render, screen, fireEvent, waitFor } from "@testing-library/react";
import { ProductForm } from "../ProductForm";

function renderForm(overrides: Partial<React.ComponentProps<typeof ProductForm>> = {}) {
  const props = {
    onSubmit: jest.fn(),
    isSubmitting: false,
    onCancel: jest.fn(),
    ...overrides,
  };
  return { ...render(<ProductForm {...props} />), ...props };
}

describe("ProductForm", () => {
  it("renders Name, SKU, Description, Price, Status, Commission Rate, Max Commission Rate", () => {
    renderForm();
    expect(screen.getByLabelText(/^name/i)).toBeInTheDocument();
    expect(screen.getByLabelText(/sku/i)).toBeInTheDocument();
    expect(screen.getByLabelText(/description/i)).toBeInTheDocument();
    expect(screen.getByLabelText(/price/i)).toBeInTheDocument();
    expect(screen.getByLabelText(/status/i)).toBeInTheDocument();
    expect(screen.getByLabelText(/commission rate/i)).toBeInTheDocument();
    expect(screen.getByLabelText(/max commission rate/i)).toBeInTheDocument();
  });

  it("calls onSubmit with price_cents converted from peso input", async () => {
    const { onSubmit } = renderForm();

    fireEvent.change(screen.getByLabelText(/^name/i), { target: { value: "Shampoo" } });
    fireEvent.change(screen.getByLabelText(/price/i), { target: { value: "500" } });
    fireEvent.click(screen.getByRole("button", { name: /save product/i }));

    await waitFor(() => {
      expect(onSubmit).toHaveBeenCalledWith(
        expect.objectContaining({ name: "Shampoo", price_cents: 50000 }),
      );
    });
  });

  it("shows hint that SKU auto-fills from code if blank", () => {
    renderForm();
    expect(screen.getByText(/auto-filled from code/i)).toBeInTheDocument();
  });

  it("populates fields from defaultValues in edit mode", () => {
    renderForm({
      defaultValues: {
        id: 1, code: "PRD-1", sku: "SKU-001", name: "Argan Oil",
        description: null, price_cents: 75000, status: "available",
        commission_rate: 20, max_commission_rate: 30,
      },
    });
    expect(screen.getByLabelText(/^name/i)).toHaveValue("Argan Oil");
    expect(screen.getByLabelText(/sku/i)).toHaveValue("SKU-001");
  });

  it("calls onCancel when Cancel is clicked", () => {
    const { onCancel } = renderForm();
    fireEvent.click(screen.getByRole("button", { name: /cancel/i }));
    expect(onCancel).toHaveBeenCalled();
  });
});
```

- [ ] **Step 2: Run to confirm failure**

```bash
npx jest app/frontend/features/Catalog/__tests__/ProductForm.test.tsx 2>&1 | tail -5
```

Expected: `Cannot find module '../ProductForm'`

- [ ] **Step 3: Create ProductForm**

```tsx
// app/frontend/features/Catalog/ProductForm.tsx
import { useEffect } from "react";
import { useForm } from "react-hook-form";
import { Button } from "@/components/catalyst/button";
import { Field, FieldGroup, Fieldset, Label } from "@/components/catalyst/fieldset";
import { Input } from "@/components/catalyst/input";
import { Select } from "@/components/catalyst/select";
import type { CatalogProduct } from "./useCatalog";

type FormValues = {
  name: string;
  sku: string;
  description: string;
  price: number;
  status: "available" | "out_of_stock";
  commission_rate: number;
  max_commission_rate: number;
};

type Props = {
  defaultValues?: Partial<CatalogProduct>;
  onSubmit: (data: Record<string, unknown>) => void;
  isSubmitting: boolean;
  onCancel: () => void;
};

export function ProductForm({ defaultValues, onSubmit, isSubmitting, onCancel }: Props) {
  const { register, handleSubmit, reset } = useForm<FormValues>({
    defaultValues: {
      name:               defaultValues?.name ?? "",
      sku:                defaultValues?.sku ?? "",
      description:        defaultValues?.description ?? "",
      price:              defaultValues?.price_cents ? defaultValues.price_cents / 100 : 0,
      status:             defaultValues?.status ?? "available",
      commission_rate:    defaultValues?.commission_rate ?? 0,
      max_commission_rate: defaultValues?.max_commission_rate ?? 40,
    },
  });

  useEffect(() => {
    if (defaultValues?.id) {
      reset({
        name:               defaultValues.name ?? "",
        sku:                defaultValues.sku ?? "",
        description:        defaultValues.description ?? "",
        price:              defaultValues.price_cents ? defaultValues.price_cents / 100 : 0,
        status:             defaultValues.status ?? "available",
        commission_rate:    defaultValues.commission_rate ?? 0,
        max_commission_rate: defaultValues.max_commission_rate ?? 40,
      });
    }
  }, [defaultValues?.id]);

  function handleFormSubmit(values: FormValues) {
    onSubmit({
      name:               values.name,
      sku:                values.sku || undefined,
      description:        values.description,
      price_cents:        Math.round(values.price * 100),
      status:             values.status,
      commission_rate:    values.commission_rate,
      max_commission_rate: values.max_commission_rate,
    });
  }

  return (
    <form onSubmit={handleSubmit(handleFormSubmit)} className="space-y-8">
      <Fieldset>
        <legend className="text-sm font-semibold text-zinc-700 dark:text-zinc-300 mb-3">
          Details
        </legend>
        <FieldGroup>
          <Field>
            <Label htmlFor="name">Name</Label>
            <Input id="name" {...register("name")} placeholder="Product name" />
          </Field>
          <Field>
            <Label htmlFor="sku">SKU</Label>
            <Input id="sku" {...register("sku")} placeholder="Leave blank — auto-filled from code if blank" />
          </Field>
          <Field>
            <Label htmlFor="description">Description</Label>
            <Input id="description" {...register("description")} placeholder="Brief description" />
          </Field>
          <div className="grid grid-cols-2 gap-4">
            <Field>
              <Label htmlFor="price">Price (₱)</Label>
              <Input
                id="price"
                type="number"
                min={0}
                step={0.01}
                {...register("price", { valueAsNumber: true })}
              />
            </Field>
            <Field>
              <Label htmlFor="status">Status</Label>
              <Select id="status" {...register("status")}>
                <option value="available">Available</option>
                <option value="out_of_stock">Out of Stock</option>
              </Select>
            </Field>
          </div>
        </FieldGroup>
      </Fieldset>

      <Fieldset>
        <legend className="text-sm font-semibold text-zinc-700 dark:text-zinc-300 mb-3">
          Commission
        </legend>
        <FieldGroup>
          <div className="grid grid-cols-2 gap-4">
            <Field>
              <Label htmlFor="commission_rate">Commission Rate (%)</Label>
              <Input
                id="commission_rate"
                type="number"
                min={0}
                max={100}
                {...register("commission_rate", { valueAsNumber: true })}
              />
            </Field>
            <Field>
              <Label htmlFor="max_commission_rate">Max Commission Rate (%)</Label>
              <Input
                id="max_commission_rate"
                type="number"
                min={0}
                max={100}
                {...register("max_commission_rate", { valueAsNumber: true })}
              />
            </Field>
          </div>
        </FieldGroup>
      </Fieldset>

      <div className="flex justify-end gap-3">
        <Button type="button" plain onClick={onCancel}>Cancel</Button>
        <Button type="submit" disabled={isSubmitting}>
          {isSubmitting ? "Saving…" : "Save Product"}
        </Button>
      </div>
    </form>
  );
}
```

- [ ] **Step 4: Run test to confirm green**

```bash
npx jest app/frontend/features/Catalog/__tests__/ProductForm.test.tsx
```

Expected: all pass.

- [ ] **Step 5: Create ProductFormPage**

```tsx
// app/frontend/pages/ProductFormPage.tsx
import { useNavigate, useParams } from "react-router-dom";
import { Heading } from "@/components/catalyst/heading";
import { Link } from "@/components/catalyst/link";
import { ProductForm } from "@/features/Catalog/ProductForm";
import { useCatalogProduct, useCreateProduct, useUpdateProduct } from "@/features/Catalog/useCatalog";

export function ProductFormPage() {
  const { id } = useParams<{ id?: string }>();
  const isEdit = Boolean(id);
  const navigate = useNavigate();

  const { data: product } = useCatalogProduct(id!);
  const createMutation = useCreateProduct();
  const updateMutation = useUpdateProduct(id!);

  const mutation = isEdit ? updateMutation : createMutation;

  function handleSubmit(data: Record<string, unknown>) {
    mutation.mutate(data, {
      onSuccess: () => navigate("/catalogs"),
    });
  }

  return (
    <div className="mx-auto max-w-2xl px-4 py-8 space-y-6">
      <div>
        <Link href="/catalogs" className="text-sm text-zinc-500 hover:text-zinc-900">
          ← Back to Catalog
        </Link>
        <Heading className="mt-2">
          {isEdit ? `Edit ${product?.name ?? "Product"}` : "New Product"}
        </Heading>
      </div>

      <ProductForm
        defaultValues={isEdit ? product : undefined}
        onSubmit={handleSubmit}
        isSubmitting={mutation.isPending}
        onCancel={() => navigate("/catalogs")}
      />
    </div>
  );
}
```

- [ ] **Step 6: Commit**

```bash
git add app/frontend/features/Catalog/__tests__/ProductForm.test.tsx \
        app/frontend/features/Catalog/ProductForm.tsx \
        app/frontend/pages/ProductFormPage.tsx
git commit -m "✨ Add ProductForm and ProductFormPage"
```

---

## Task 11: CatalogPage (tabbed list)

**Files:**
- Create: `app/frontend/features/Catalog/__tests__/CatalogPage.test.tsx`
- Create: `app/frontend/pages/CatalogPage.tsx`

`CatalogPage` uses hooks, so mock `useCatalog` in the test.

- [ ] **Step 1: Write the failing test**

```tsx
// app/frontend/features/Catalog/__tests__/CatalogPage.test.tsx
import { render, screen, fireEvent } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { CatalogPage } from "../../pages/CatalogPage";

jest.mock("@/features/Catalog/useCatalog", () => ({
  useCatalogServices: jest.fn().mockReturnValue({
    data: [
      { id: 1, code: "SVC-1", name: "Haircut", description: null,
        price_cents: 35000, status: "available", commission_rate: 30, max_commission_rate: 40 },
    ],
    isLoading: false,
    error: null,
  }),
  useCatalogProducts: jest.fn().mockReturnValue({
    data: [
      { id: 2, code: "PRD-1", sku: "SKU-001", name: "Shampoo", description: null,
        price_cents: 55000, status: "available", commission_rate: 20, max_commission_rate: 30 },
    ],
    isLoading: false,
    error: null,
  }),
  useIsAdmin: jest.fn().mockReturnValue(false),
  useDeleteService: jest.fn().mockReturnValue({ mutate: jest.fn() }),
  useDeleteProduct: jest.fn().mockReturnValue({ mutate: jest.fn() }),
}));

function renderPage() {
  return render(
    <MemoryRouter>
      <CatalogPage />
    </MemoryRouter>,
  );
}

describe("CatalogPage", () => {
  it("renders the Services tab by default", () => {
    renderPage();
    expect(screen.getByText("Haircut")).toBeInTheDocument();
    expect(screen.queryByText("Shampoo")).not.toBeInTheDocument();
  });

  it("switches to Products tab when clicked", () => {
    renderPage();
    fireEvent.click(screen.getByRole("button", { name: /products/i }));
    expect(screen.getByText("Shampoo")).toBeInTheDocument();
    expect(screen.queryByText("Haircut")).not.toBeInTheDocument();
  });

  it("hides New Item button when not admin", () => {
    renderPage();
    expect(screen.queryByRole("button", { name: /new item/i })).not.toBeInTheDocument();
  });

  it("shows New Item button when admin", () => {
    const { useIsAdmin } = require("@/features/Catalog/useCatalog");
    useIsAdmin.mockReturnValue(true);
    renderPage();
    expect(screen.getByRole("button", { name: /new item/i })).toBeInTheDocument();
  });
});
```

- [ ] **Step 2: Run to confirm failure**

```bash
npx jest app/frontend/features/Catalog/__tests__/CatalogPage.test.tsx 2>&1 | tail -10
```

Expected: `Cannot find module '../../pages/CatalogPage'`

- [ ] **Step 3: Create CatalogPage**

```tsx
// app/frontend/pages/CatalogPage.tsx
import { useState } from "react";
import { useNavigate } from "react-router-dom";
import { Heading } from "@/components/catalyst/heading";
import { Button } from "@/components/catalyst/button";
import { Input } from "@/components/catalyst/input";
import {
  Dropdown, DropdownButton, DropdownItem, DropdownLabel, DropdownMenu,
} from "@/components/catalyst/dropdown";
import { CatalogList } from "@/features/Catalog/CatalogList";
import {
  useCatalogServices,
  useCatalogProducts,
  useIsAdmin,
  useDeleteService,
  useDeleteProduct,
} from "@/features/Catalog/useCatalog";

type Tab = "services" | "products";

export function CatalogPage() {
  const [tab, setTab] = useState<Tab>("services");
  const [q, setQ] = useState("");
  const navigate = useNavigate();
  const isAdmin = useIsAdmin();

  const { data: services = [], isLoading: loadingServices, error: servicesError } =
    useCatalogServices(q || undefined);
  const { data: products = [], isLoading: loadingProducts, error: productsError } =
    useCatalogProducts(q || undefined);

  const deleteService = useDeleteService();
  const deleteProduct = useDeleteProduct();

  const isLoading = tab === "services" ? loadingServices : loadingProducts;
  const error     = tab === "services" ? servicesError   : productsError;
  const items     = tab === "services" ? services         : products;

  function handleEdit(id: number) {
    if (tab === "services") navigate(`/catalogs/services/${id}/edit`);
    else navigate(`/catalogs/products/${id}/edit`);
  }

  function handleDelete(id: number) {
    if (tab === "services") deleteService.mutate(id);
    else deleteProduct.mutate(id);
  }

  return (
    <div className="mx-auto max-w-4xl px-4 py-8 space-y-6">
      <div className="flex items-center justify-between">
        <Heading>Catalog</Heading>
        {isAdmin && (
          <Dropdown>
            <DropdownButton aria-label="New item">+ New Item ▾</DropdownButton>
            <DropdownMenu anchor="bottom end">
              <DropdownItem onClick={() => navigate("/catalogs/services/new")}>
                <DropdownLabel>New Service</DropdownLabel>
              </DropdownItem>
              <DropdownItem onClick={() => navigate("/catalogs/products/new")}>
                <DropdownLabel>New Product</DropdownLabel>
              </DropdownItem>
            </DropdownMenu>
          </Dropdown>
        )}
      </div>

      <div className="flex gap-2 border-b border-zinc-200 dark:border-zinc-700">
        {(["services", "products"] as Tab[]).map((t) => (
          <button
            key={t}
            type="button"
            onClick={() => { setTab(t); setQ(""); }}
            className={[
              "px-4 py-2 text-sm font-medium capitalize",
              tab === t
                ? "border-b-2 border-zinc-900 dark:border-white text-zinc-900 dark:text-white"
                : "text-zinc-500 hover:text-zinc-700",
            ].join(" ")}
          >
            {t}
          </button>
        ))}
      </div>

      <Input
        placeholder="Search by name or code…"
        value={q}
        onChange={(e) => setQ(e.target.value)}
      />

      {isLoading && <p className="text-sm text-zinc-500 py-8 text-center">Loading…</p>}
      {error && <p className="text-sm text-red-500 py-8 text-center">Failed to load {tab}.</p>}
      {!isLoading && !error && (
        <CatalogList
          items={items}
          isAdmin={isAdmin}
          onEdit={handleEdit}
          onDelete={handleDelete}
        />
      )}
    </div>
  );
}
```

- [ ] **Step 4: Run test to confirm green**

```bash
npx jest app/frontend/features/Catalog/__tests__/CatalogPage.test.tsx
```

Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Catalog/__tests__/CatalogPage.test.tsx \
        app/frontend/pages/CatalogPage.tsx
git commit -m "✨ Add CatalogPage with service/product tabs"
```

---

## Task 12: Wire App.tsx routes

**Files:**
- Modify: `app/frontend/App.tsx`

- [ ] **Step 1: Update App.tsx**

Replace the placeholder `/catalogs/*` route and add all catalog routes. The complete updated `App.tsx`:

```tsx
import { Outlet, Route, Routes } from "react-router-dom";

import { AppSidebarLayout } from "@/layouts/AppSidebarLayout";
import { AppSidebar } from "@/layouts/AppSidebar";
import { Logo } from "@/layouts/Logo";
import { Providers } from "@/providers";

import { ChatPage } from "@/pages/ChatPage";
import { DashboardPage } from "@/pages/DashboardPage";
import { ProviderPage } from "@/pages/ProviderPage";
import { ProviderFormPage } from "@/pages/ProviderFormPage";
import { WorkingHoursPage } from "@/pages/WorkingHoursPage";
import { CatalogPage } from "@/pages/CatalogPage";
import { ServiceFormPage } from "@/pages/ServiceFormPage";
import { ProductFormPage } from "@/pages/ProductFormPage";
import { OrderPaymentPanel } from "@/features/Chat/OrderPaymentPanel";
import { InvoicePanel } from "@/features/Chat/InvoicePanel";
import { OrderCheckoutPanel } from "@/features/Chat/OrderCheckoutPanel";
import { QueuePanel } from "@/features/Chat/QueuePanel";
import { OrdersPanel } from "@/features/Chat/OrdersPanel";
import { ProvidersPanel } from "@/features/Chat/ProvidersPanel";
import { AnalyticsPanel } from "@/features/Chat/AnalyticsPanel";
import { CareAppProvider } from "@/features/Chat/CareAppContext";

function AppShell() {
  return (
    <Providers>
      <CareAppProvider>
        <AppSidebarLayout
          sidebar={<AppSidebar />}
          navbar={<Logo className="h-6" />}
        >
          <Outlet />
        </AppSidebarLayout>
      </CareAppProvider>
    </Providers>
  );
}

export default function App() {
  return (
    <Routes>
      <Route element={<AppShell />}>
        <Route path="/" element={<ChatPage />}>
          <Route path="queue" element={<QueuePanel />} />
          <Route path="register" element={<OrdersPanel />} />
          <Route path="providers" element={<ProvidersPanel />} />
          <Route path="analytics" element={<AnalyticsPanel />} />
          <Route path="checkout/:orderIds" element={<OrderCheckoutPanel />} />
          <Route
            path="checkout/:orderIds/payment"
            element={<OrderPaymentPanel />}
          />
          <Route path="invoice/:invoiceId" element={<InvoicePanel />} />
        </Route>
        <Route path="/dashboards" element={<DashboardPage />} />
        <Route path="/providers/page" element={<ProviderPage />} />
        <Route path="/providers/new" element={<ProviderFormPage />} />
        <Route path="/providers/:id/edit" element={<ProviderFormPage />} />
        <Route path="/providers/:id/working-hours" element={<WorkingHoursPage />} />
        <Route path="/customers/*" element={<div>Customers</div>} />
        <Route path="/catalogs" element={<CatalogPage />} />
        <Route path="/catalogs/services/new" element={<ServiceFormPage />} />
        <Route path="/catalogs/services/:id/edit" element={<ServiceFormPage />} />
        <Route path="/catalogs/products/new" element={<ProductFormPage />} />
        <Route path="/catalogs/products/:id/edit" element={<ProductFormPage />} />
      </Route>
    </Routes>
  );
}
```

- [ ] **Step 2: Run the full Jest suite to confirm no regressions**

```bash
npx jest app/frontend/features/Catalog/ --passWithNoTests
```

Expected: all Catalog tests pass.

- [ ] **Step 3: Run the full RSpec suite to confirm no regressions**

```bash
rtk proxy with-rvm bin/rspec spec/requests/api/ --format progress
```

Expected: all green.

- [ ] **Step 4: Commit**

```bash
git add app/frontend/App.tsx
git commit -m "✨ Wire catalog routes in App.tsx"
```
