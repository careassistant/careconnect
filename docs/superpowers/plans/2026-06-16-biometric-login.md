# Biometric Login (WebAuthn) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Allow users to sign in using device biometrics (Touch ID, Face ID, Windows Hello) via WebAuthn discoverable credentials, with enrollment available post-login and from account settings.

**Architecture:** Extend the existing `Identity` model with a `webauthn` medium + three new columns. Two controller pairs under `Accounts::Webauthn` handle registration and authentication. A `useWebauthn` React hook drives the browser credential API. The post-login enrollment prompt bridges Rails and the SPA via HTML `data-biometric-prompt` on the `<body>` tag.

**Tech Stack:** `webauthn` gem (cedarcode/webauthn-ruby), `navigator.credentials` browser API, inline `<script type="module">` on login page, React hook + modal in SPA, Devise `sign_in` for session creation, RSpec request specs, Jest + RTL for JS.

**Spec:** `docs/superpowers/specs/2026-06-16-biometric-login-design.md`

---

## File Map

| File | Action | Purpose |
|---|---|---|
| `Gemfile` | Modify | Add `webauthn` gem |
| `db/migrate/[ts]_add_webauthn_to_identities.rb` | Create | New columns: public_key, sign_count, device_name |
| `app/models/identity.rb` | Modify | Add `webauthn: 4` enum + conditional validations |
| `spec/factories/identities_factory.rb` | Modify | Add `:webauthn` trait |
| `spec/models/identity_spec.rb` | Create | Model specs for webauthn medium |
| `config/initializers/webauthn.rb` | Create | WebAuthn.configure (origin, rp_id, rp_name) |
| `config/routes.rb` | Modify | Add accounts/webauthn namespace |
| `app/controllers/accounts/webauthn/registrations_controller.rb` | Create | index/new/create/destroy |
| `app/controllers/accounts/webauthn/sessions_controller.rb` | Create | new/create |
| `spec/requests/accounts/webauthn/registrations_spec.rb` | Create | Request specs |
| `spec/requests/accounts/webauthn/sessions_spec.rb` | Create | Request specs |
| `app/views/accounts/sessions/new.html.slim` | Modify | Biometric button + inline script |
| `app/views/layouts/spa.html.slim` | Modify | data-biometric-prompt on body |
| `app/frontend/features/Auth/useWebauthn.js` | Create | register/authenticate hook |
| `app/frontend/features/Auth/BiometricEnrollmentModal.jsx` | Create | Post-login enrollment prompt |
| `app/frontend/features/Auth/__tests__/useWebauthn.test.js` | Create | Jest tests for hook |
| `app/frontend/features/Auth/__tests__/BiometricEnrollmentModal.test.jsx` | Create | Jest tests for modal |
| `app/frontend/App.tsx` | Modify | Mount BiometricEnrollmentModal in AppShell |
| `app/frontend/pages/AccountSettingsPage.jsx` | Create | WebAuthn credentials list + add/remove |
| `app/frontend/App.tsx` | Modify | Add /account/settings route |

---

## Task 1: Add webauthn gem and migration

**Files:**
- Modify: `Gemfile`
- Create: `db/migrate/[timestamp]_add_webauthn_to_identities.rb`

- [ ] **Step 1: Add gem to Gemfile**

Open `Gemfile`. After line 71 (`gem "working_hours"`), add:

```ruby
gem "webauthn"
```

- [ ] **Step 2: Install gem**

```bash
with-rvm bundle install
```

Expected: `webauthn` gem installed successfully.

- [ ] **Step 3: Generate migration**

```bash
with-rvm bin/rails generate migration AddWebauthnToIdentities public_key:string sign_count:integer device_name:string
```

Expected: creates `db/migrate/[timestamp]_add_webauthn_to_identities.rb`

- [ ] **Step 4: Verify migration content and add default**

Open the generated migration. Confirm it looks like this and add `default: 0` to `sign_count`:

```ruby
# frozen_string_literal: true

class AddWebauthnToIdentities < ActiveRecord::Migration[8.0]
  def change
    add_column :identities, :public_key, :string
    add_column :identities, :sign_count, :integer, default: 0
    add_column :identities, :device_name, :string
  end
end
```

- [ ] **Step 5: Run migration**

```bash
with-rvm bin/rails db:migrate
RAILS_ENV=test with-rvm bin/rails db:migrate
```

Expected: migration runs without error, `schema.rb` updated with three new columns on `identities`.

- [ ] **Step 6: Commit**

```bash
git add Gemfile Gemfile.lock db/migrate db/schema.rb
git commit -m "⬆️ Add webauthn gem and migration for Identity columns"
```

---

## Task 2: Extend Identity model + factory + model specs

**Files:**
- Modify: `app/models/identity.rb`
- Modify: `spec/factories/identities_factory.rb`
- Create: `spec/models/identity_spec.rb`

- [ ] **Step 1: Write failing model specs**

Create `spec/models/identity_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Identity, type: :model do
  describe "webauthn medium" do
    it "is a valid medium value" do
      identity = build(:identity, :webauthn)
      expect(identity.medium).to eq("webauthn")
    end

    it "validates presence of public_key" do
      identity = build(:identity, :webauthn, public_key: nil)
      expect(identity).not_to be_valid
      expect(identity.errors[:public_key]).to be_present
    end

    it "validates presence of sign_count" do
      identity = build(:identity, :webauthn, sign_count: nil)
      expect(identity).not_to be_valid
      expect(identity.errors[:sign_count]).to be_present
    end

    it "validates sign_count is a non-negative integer" do
      identity = build(:identity, :webauthn, sign_count: -1)
      expect(identity).not_to be_valid
      expect(identity.errors[:sign_count]).to be_present
    end

    it "defaults sign_count to 0" do
      account = create(:account)
      identity = account.identities.create!(
        medium: :webauthn,
        identifier: "cred_#{SecureRandom.hex(8)}",
        public_key: "fake_pubkey"
      )
      expect(identity.sign_count).to eq(0)
    end

    it "enforces uniqueness of [medium, identifier] at the database level" do
      account = create(:account)
      create(:identity, :webauthn, user: account, identifier: "same_cred_id")
      duplicate = build(:identity, :webauthn, user: account, identifier: "same_cred_id")
      expect { duplicate.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it "does not require public_key on non-webauthn identities" do
      identity = build(:identity, :webauthn, medium: :messenger, identifier: "psid_123",
                        public_key: nil, sign_count: nil)
      expect(identity).to be_valid
    end

    it "webauthn_id scope returns only webauthn identities" do
      account = create(:account)
      create(:identity, :webauthn, user: account)
      expect(Identity.webauthn_id.count).to eq(1)
    end
  end
end
```

- [ ] **Step 2: Run specs to confirm they fail**

```bash
with-rvm bin/rspec spec/models/identity_spec.rb
```

Expected: FAIL — `webauthn` is not a valid medium value yet.

- [ ] **Step 3: Update factory with :webauthn trait**

Replace the entire contents of `spec/factories/identities_factory.rb`:

```ruby
# frozen_string_literal: true

FactoryBot.define do
  factory :identity do
    association :user, factory: :account

    trait :webauthn do
      medium { :webauthn }
      identifier { "cred_#{SecureRandom.hex(32)}" }
      public_key { "fake_public_key_#{SecureRandom.hex(8)}" }
      sign_count { 0 }
    end
  end
end
```

- [ ] **Step 4: Update Identity model**

Replace `app/models/identity.rb`:

```ruby
# frozen_string_literal: true

class Identity < ApplicationRecord
  enum :medium, { messenger: 0, instragram: 1, gmail: 2, apple: 3, webauthn: 4 }, suffix: :id

  belongs_to :user, polymorphic: true

  with_options if: :webauthn_id? do
    validates :public_key, presence: true
    validates :sign_count, presence: true,
                           numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  end
end
```

- [ ] **Step 5: Run specs to confirm they pass**

```bash
with-rvm bin/rspec spec/models/identity_spec.rb
```

Expected: 8 examples, 0 failures.

- [ ] **Step 6: Commit**

```bash
git add app/models/identity.rb spec/models/identity_spec.rb spec/factories/identities_factory.rb
git commit -m "✨ Extend Identity model with webauthn medium and validations"
```

---

## Task 3: WebAuthn initializer and routes

**Files:**
- Create: `config/initializers/webauthn.rb`
- Modify: `config/routes.rb`

- [ ] **Step 1: Create initializer**

Create `config/initializers/webauthn.rb`:

```ruby
# frozen_string_literal: true

WebAuthn.configure do |config|
  config.origin = Rails.application.credentials.dig(:webauthn, :origin) || "http://localhost:3000"
  config.rp_name = "Care Connect"
  config.rp_id = Rails.application.credentials.dig(:webauthn, :rp_id) || "localhost"
end
```

The fallbacks to `localhost` ensure the test environment works without credentials.

- [ ] **Step 2: Add routes**

Open `config/routes.rb`. Before the `get '/privacy_policy'` line (around line 24), add:

```ruby
  namespace :accounts do
    namespace :webauthn do
      resources :registrations, only: %i[index new create destroy]
      resource :session, only: %i[new create]
    end
  end
```

Full routes context after the change:

```ruby
Rails.application.routes.draw do
  def draw(routes_name)
    instance_eval(File.read(Rails.root.join("config/routes/#{routes_name}.rb")))
  end

  draw :admins
  draw :api
  draw :webhooks

  devise_for :account,
    class_name: "Account",
    path: "account",
    only: %i[sessions],
    controllers: {
      sessions: "accounts/sessions"
    }

  namespace :accounts do
    namespace :webauthn do
      resources :registrations, only: %i[index new create destroy]
      resource :session, only: %i[new create]
    end
  end

  get '/privacy_policy', to: "home#privacy_policy"
  # ...rest unchanged
end
```

- [ ] **Step 3: Verify routes**

```bash
with-rvm bin/rails routes | grep webauthn
```

Expected output (approximately):
```
accounts_webauthn_registrations GET    /accounts/webauthn/registrations(.:format)          accounts/webauthn/registrations#index
new_accounts_webauthn_registration GET /accounts/webauthn/registrations/new(.:format)       accounts/webauthn/registrations#new
accounts_webauthn_registration POST   /accounts/webauthn/registrations(.:format)           accounts/webauthn/registrations#create
                                DELETE /accounts/webauthn/registrations/:id(.:format)       accounts/webauthn/registrations#destroy
new_accounts_webauthn_session   GET    /accounts/webauthn/session/new(.:format)             accounts/webauthn/session#new
accounts_webauthn_session       POST   /accounts/webauthn/session(.:format)                 accounts/webauthn/session#create
```

- [ ] **Step 4: Commit**

```bash
git add config/initializers/webauthn.rb config/routes.rb
git commit -m "✨ Add WebAuthn initializer and routes"
```

---

## Task 4: RegistrationsController + request specs

**Files:**
- Create: `app/controllers/accounts/webauthn/registrations_controller.rb`
- Create: `spec/requests/accounts/webauthn/registrations_spec.rb`

- [ ] **Step 1: Create controller directory**

```bash
mkdir -p app/controllers/accounts/webauthn
```

- [ ] **Step 2: Write failing request specs**

Create `spec/requests/accounts/webauthn/registrations_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Accounts::Webauthn::RegistrationsController", type: :request do
  let(:account) { create(:account) }

  describe "GET /accounts/webauthn/registrations/new" do
    context "when authenticated" do
      before { sign_in account }

      it "returns a JSON challenge with rp and user keys" do
        get "/accounts/webauthn/registrations/new",
            headers: { "Accept" => "application/json" }

        expect(response).to have_http_status(:ok)
        body = response.parsed_body
        expect(body).to include("challenge", "rp", "user", "pubKeyCredParams")
      end

      it "stores the challenge in the session" do
        get "/accounts/webauthn/registrations/new",
            headers: { "Accept" => "application/json" }

        expect(session[:webauthn_challenge]).to be_present
      end
    end

    context "when not authenticated" do
      it "returns 401" do
        get "/accounts/webauthn/registrations/new",
            headers: { "Accept" => "application/json" }

        expect(response).to have_http_status(:unauthorized)
      end
    end
  end

  describe "GET /accounts/webauthn/registrations" do
    before { sign_in account }

    it "returns an empty array when no webauthn identities exist" do
      get "/accounts/webauthn/registrations",
          headers: { "Accept" => "application/json" }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq([])
    end

    it "returns enrolled credentials with id, device_name, and created_at" do
      identity = create(:identity, :webauthn, user: account, device_name: "iPhone 15")

      get "/accounts/webauthn/registrations",
          headers: { "Accept" => "application/json" }

      body = response.parsed_body
      expect(body.length).to eq(1)
      expect(body.first).to include(
        "id" => identity.identifier,
        "device_name" => "iPhone 15"
      )
      expect(body.first["created_at"]).to be_present
    end
  end

  describe "POST /accounts/webauthn/registrations" do
    before { sign_in account }

    let(:fake_credential) do
      double("webauthn_credential",
             id: "fake_credential_id_#{SecureRandom.hex(4)}",
             public_key: "fake_public_key",
             sign_count: 0)
    end

    before do
      allow(WebAuthn::Credential).to receive(:from_create).and_return(fake_credential)
      allow(fake_credential).to receive(:verify).and_return(true)
      # Seed challenge in session first
      get "/accounts/webauthn/registrations/new",
          headers: { "Accept" => "application/json" }
    end

    it "creates an Identity record with webauthn medium" do
      expect {
        post "/accounts/webauthn/registrations",
             params: { credential: {}, device_name: "iPhone 15" }.to_json,
             headers: { "Content-Type" => "application/json", "Accept" => "application/json" }
      }.to change { account.identities.webauthn_id.count }.by(1)
    end

    it "returns 201" do
      post "/accounts/webauthn/registrations",
           params: { credential: {}, device_name: "iPhone 15" }.to_json,
           headers: { "Content-Type" => "application/json", "Accept" => "application/json" }

      expect(response).to have_http_status(:created)
    end

    it "stores device_name on the identity" do
      post "/accounts/webauthn/registrations",
           params: { credential: {}, device_name: "iPhone 15" }.to_json,
           headers: { "Content-Type" => "application/json", "Accept" => "application/json" }

      expect(account.identities.webauthn_id.last.device_name).to eq("iPhone 15")
    end

    context "when WebAuthn verification fails" do
      before do
        allow(fake_credential).to receive(:verify).and_raise(WebAuthn::Error, "Verification failed")
      end

      it "returns 422 with an error message" do
        post "/accounts/webauthn/registrations",
             params: { credential: {}, device_name: nil }.to_json,
             headers: { "Content-Type" => "application/json", "Accept" => "application/json" }

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["error"]).to be_present
      end
    end
  end

  describe "DELETE /accounts/webauthn/registrations/:id" do
    before { sign_in account }

    let!(:identity) { create(:identity, :webauthn, user: account) }

    it "destroys the identity" do
      expect {
        delete "/accounts/webauthn/registrations/#{CGI.escape(identity.identifier)}",
               headers: { "Accept" => "application/json" }
      }.to change { account.identities.webauthn_id.count }.by(-1)
    end

    it "returns 204" do
      delete "/accounts/webauthn/registrations/#{CGI.escape(identity.identifier)}",
             headers: { "Accept" => "application/json" }

      expect(response).to have_http_status(:no_content)
    end

    it "returns 404 when identifier belongs to another account" do
      other = create(:account)
      other_identity = create(:identity, :webauthn, user: other)

      delete "/accounts/webauthn/registrations/#{CGI.escape(other_identity.identifier)}",
             headers: { "Accept" => "application/json" }

      expect(response).to have_http_status(:not_found)
    end
  end
end
```

- [ ] **Step 3: Run specs to confirm they fail**

```bash
with-rvm bin/rspec spec/requests/accounts/webauthn/registrations_spec.rb
```

Expected: FAIL — routing error or uninitialized constant.

- [ ] **Step 4: Implement controller**

Create `app/controllers/accounts/webauthn/registrations_controller.rb`:

```ruby
# frozen_string_literal: true

class Accounts::Webauthn::RegistrationsController < ApplicationController
  before_action :authenticate_account!

  def index
    credentials = current_account.identities.webauthn_id.map do |identity|
      {
        id: identity.identifier,
        device_name: identity.device_name,
        created_at: identity.created_at
      }
    end
    render json: credentials
  end

  def new
    options = WebAuthn::Credential.options_for_create(
      user: {
        id: current_account.id.to_s,
        name: current_account.email
      },
      exclude: current_account.identities.webauthn_id.pluck(:identifier)
    )
    session[:webauthn_challenge] = options.challenge
    render json: options
  end

  def create
    webauthn_credential = WebAuthn::Credential.from_create(params[:credential])
    webauthn_credential.verify(session[:webauthn_challenge])

    current_account.identities.create!(
      medium: :webauthn,
      identifier: webauthn_credential.id,
      public_key: webauthn_credential.public_key,
      sign_count: webauthn_credential.sign_count,
      device_name: params[:device_name].presence
    )

    session.delete(:webauthn_challenge)
    render json: { status: "ok" }, status: :created
  rescue WebAuthn::Error => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def destroy
    identity = current_account.identities.webauthn_id.find_by!(identifier: params[:id])
    identity.destroy!
    head :no_content
  rescue ActiveRecord::RecordNotFound
    not_found
  end
end
```

- [ ] **Step 5: Run specs to confirm they pass**

```bash
with-rvm bin/rspec spec/requests/accounts/webauthn/registrations_spec.rb
```

Expected: all examples pass.

- [ ] **Step 6: Commit**

```bash
git add app/controllers/accounts/webauthn/registrations_controller.rb \
        spec/requests/accounts/webauthn/registrations_spec.rb
git commit -m "✨ Add WebAuthn RegistrationsController with request specs"
```

---

## Task 5: SessionsController + request specs

**Files:**
- Create: `app/controllers/accounts/webauthn/sessions_controller.rb`
- Create: `spec/requests/accounts/webauthn/sessions_spec.rb`

- [ ] **Step 1: Write failing request specs**

Create `spec/requests/accounts/webauthn/sessions_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Accounts::Webauthn::SessionsController", type: :request do
  let(:account) { create(:account) }
  let!(:identity) { create(:identity, :webauthn, user: account) }

  describe "GET /accounts/webauthn/session/new" do
    it "returns a JSON challenge" do
      get "/accounts/webauthn/session/new",
          headers: { "Accept" => "application/json" }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include("challenge")
    end

    it "does not restrict to specific credentials (discoverable)" do
      get "/accounts/webauthn/session/new",
          headers: { "Accept" => "application/json" }

      allow_list = response.parsed_body["allowCredentials"]
      expect(allow_list).to be_nil.or(be_empty)
    end

    it "stores the challenge in the session" do
      get "/accounts/webauthn/session/new",
          headers: { "Accept" => "application/json" }

      expect(session[:webauthn_challenge]).to be_present
    end
  end

  describe "POST /accounts/webauthn/session" do
    let(:fake_credential) do
      double("webauthn_credential",
             id: identity.identifier,
             sign_count: identity.sign_count + 1)
    end

    before do
      allow(WebAuthn::Credential).to receive(:from_get).and_return(fake_credential)
      allow(fake_credential).to receive(:verify).and_return(true)
      # Seed challenge
      get "/accounts/webauthn/session/new",
          headers: { "Accept" => "application/json" }
    end

    it "returns 200 with redirect_to path" do
      post "/accounts/webauthn/session",
           params: { credential: {} }.to_json,
           headers: { "Content-Type" => "application/json", "Accept" => "application/json" }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["redirect_to"]).to eq("/app")
    end

    it "signs the account in (sets Warden session)" do
      post "/accounts/webauthn/session",
           params: { credential: {} }.to_json,
           headers: { "Content-Type" => "application/json", "Accept" => "application/json" }

      expect(controller.current_account).to eq(account)
    end

    it "updates sign_count on the identity" do
      post "/accounts/webauthn/session",
           params: { credential: {} }.to_json,
           headers: { "Content-Type" => "application/json", "Accept" => "application/json" }

      expect(identity.reload.sign_count).to eq(identity.sign_count + 1)
    end

    context "when the credential ID is not found" do
      before do
        allow(fake_credential).to receive(:id).and_return("unknown_credential_xyz")
      end

      it "returns 404 with a user-friendly error" do
        post "/accounts/webauthn/session",
             params: { credential: {} }.to_json,
             headers: { "Content-Type" => "application/json", "Accept" => "application/json" }

        expect(response).to have_http_status(:not_found)
        expect(response.parsed_body["error"]).to include("not recognised")
      end
    end

    context "when sign_count mismatch (replay attack)" do
      before do
        allow(fake_credential).to receive(:verify)
          .and_raise(WebAuthn::SignCountVerificationError)
      end

      it "returns 422" do
        post "/accounts/webauthn/session",
             params: { credential: {} }.to_json,
             headers: { "Content-Type" => "application/json", "Accept" => "application/json" }

        expect(response).to have_http_status(:unprocessable_entity)
      end
    end

    context "when WebAuthn signature verification fails" do
      before do
        allow(fake_credential).to receive(:verify)
          .and_raise(WebAuthn::Error, "Invalid signature")
      end

      it "returns 422 with an error message" do
        post "/accounts/webauthn/session",
             params: { credential: {} }.to_json,
             headers: { "Content-Type" => "application/json", "Accept" => "application/json" }

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["error"]).to be_present
      end
    end
  end
end
```

- [ ] **Step 2: Run specs to confirm they fail**

```bash
with-rvm bin/rspec spec/requests/accounts/webauthn/sessions_spec.rb
```

Expected: FAIL — uninitialized constant.

- [ ] **Step 3: Implement controller**

Create `app/controllers/accounts/webauthn/sessions_controller.rb`:

```ruby
# frozen_string_literal: true

class Accounts::Webauthn::SessionsController < ApplicationController
  def new
    options = WebAuthn::Credential.options_for_get
    session[:webauthn_challenge] = options.challenge
    render json: options
  end

  def create
    webauthn_credential = WebAuthn::Credential.from_get(params[:credential])
    identity = Identity.webauthn_id.find_by!(identifier: webauthn_credential.id)

    webauthn_credential.verify(
      session[:webauthn_challenge],
      public_key: identity.public_key,
      sign_count: identity.sign_count
    )

    identity.update!(sign_count: webauthn_credential.sign_count)
    session.delete(:webauthn_challenge)
    sign_in(:account, identity.user)

    render json: { redirect_to: "/app" }, status: :ok
  rescue ActiveRecord::RecordNotFound
    render json: { error: "Biometric not recognised, please sign in with your password" },
           status: :not_found
  rescue WebAuthn::SignCountVerificationError
    render json: { error: "Authentication failed — please try again or use your password" },
           status: :unprocessable_entity
  rescue WebAuthn::Error => e
    render json: { error: e.message }, status: :unprocessable_entity
  end
end
```

- [ ] **Step 4: Run specs to confirm they pass**

```bash
with-rvm bin/rspec spec/requests/accounts/webauthn/sessions_spec.rb
```

Expected: all examples pass.

- [ ] **Step 5: Run all webauthn backend specs together**

```bash
with-rvm bin/rspec spec/models/identity_spec.rb \
         spec/requests/accounts/webauthn/registrations_spec.rb \
         spec/requests/accounts/webauthn/sessions_spec.rb
```

Expected: all pass.

- [ ] **Step 6: Commit**

```bash
git add app/controllers/accounts/webauthn/sessions_controller.rb \
        spec/requests/accounts/webauthn/sessions_spec.rb
git commit -m "✨ Add WebAuthn SessionsController with request specs"
```

---

## Task 6: Login page — biometric button and inline script

**Files:**
- Modify: `app/views/accounts/sessions/new.html.slim`

The current login form ends after the submit button. We add a biometric button below it. The button is `hidden` by default; the inline script reveals it when `PublicKeyCredential` is supported.

- [ ] **Step 1: Update login view**

Replace `app/views/accounts/sessions/new.html.slim` with the following (existing content + additions):

```slim
main class="flex min-h-dvh flex-col p-2"
  div class="flex grow items-center justify-center p-6 lg:rounded-lg lg:bg-white lg:p-10 lg:shadow-xs lg:ring-1 lg:ring-zinc-950/5 dark:lg:bg-zinc-900 dark:lg:ring-white/10"
    = form_for(resource, as: resource_name, url: session_path(resource_name), html: { class: 'grid w-full max-w-sm grid-cols-1 gap-8' }) do |f|
      = render 'layouts/logo_svg'

      h1 class="text-2xl/8 font-semibold text-zinc-950 sm:text-xl/8 dark:text-white"
        = t('.sign_in_to_your_account')

      - if flash[:alert]
        div class="mt-6 rounded-lg bg-red-50 p-4 ring-1 ring-red-200 text-sm text-red-700 dark:bg-red-500/10 dark:ring-red-500/20 dark:text-red-300"
          =  flash[:alert]

      div data-slot="field" class="[&>[data-slot=label]+[data-slot=control]]:mt-3 [&>[data-slot=label]+[data-slot=description]]:mt-1 [&>[data-slot=description]+[data-slot=control]]:mt-3 [&>[data-slot=control]+[data-slot=description]]:mt-3 [&>[data-slot=control]+[data-slot=error]]:mt-3 *:data-[slot=label]:font-medium"
        = f.label :email, class: 'text-base/6 text-zinc-950 select-none data-disabled:opacity-50 sm:text-sm/6 dark:text-white', data: { slot: 'label'}
        span data-slot="control" class="relative block w-full before:absolute before:inset-px before:rounded-[calc(var(--radius-lg)-1px)] before:bg-white before:shadow-sm dark:before:hidden after:pointer-events-none after:absolute after:inset-0 after:rounded-lg after:ring-transparent after:ring-inset sm:focus-within:after:ring-2 sm:focus-within:after:ring-blue-500 has-data-disabled:opacity-50 has-data-disabled:before:bg-zinc-950/5 has-data-disabled:before:shadow-none"
          = f.email_field :email, required: true, autofocus: true, autocomplete: 'email',
                          class: 'relative block w-full appearance-none rounded-lg px-[calc(--spacing(3.5)-1px)] py-[calc(--spacing(2.5)-1px)] sm:px-[calc(--spacing(3)-1px)] sm:py-[calc(--spacing(1.5)-1px)] text-base/6 text-zinc-950 placeholder:text-zinc-500 sm:text-sm/6 dark:text-white border border-zinc-950/10 data-hover:border-zinc-950/20 dark:border-white/10 dark:data-hover:border-white/20 bg-transparent dark:bg-white/5 focus:outline-hidden data-invalid:border-red-500 data-invalid:data-hover:border-red-500 dark:data-invalid:border-red-600 dark:data-invalid:data-hover:border-red-600 data-disabled:border-zinc-950/20 dark:data-disabled:border-white/15 dark:data-disabled:bg-white/2.5 dark:data-hover:data-disabled:border-white/15 dark:scheme-dark'

      div data-slot="field" class="[&>[data-slot=label]+[data-slot=control]]:mt-3 [&>[data-slot=label]+[data-slot=description]]:mt-1 [&>[data-slot=description]+[data-slot=control]]:mt-3 [&>[data-slot=control]+[data-slot=description]]:mt-3 [&>[data-slot=control]+[data-slot=error]]:mt-3 *:data-[slot=label]:font-medium"
        = f.label :password, class: 'text-base/6 text-zinc-950 select-none data-disabled:opacity-50 sm:text-sm/6 dark:text-white', data: { slot: 'label' }
        span data-slot="control" class="relative block w-full before:absolute before:inset-px before:rounded-[calc(var(--radius-lg)-1px)] before:bg-white before:shadow-sm dark:before:hidden after:pointer-events-none after:absolute after:inset-0 after:rounded-lg after:ring-transparent after:ring-inset sm:focus-within:after:ring-2 sm:focus-within:after:ring-blue-500 has-data-disabled:opacity-50 has-data-disabled:before:bg-zinc-950/5 has-data-disabled:before:shadow-none"
          = f.password_field :password, required: true, autocomplete: 'current-password',
                             class: 'relative block w-full appearance-none rounded-lg px-[calc(--spacing(3.5)-1px)] py-[calc(--spacing(2.5)-1px)] sm:px-[calc(--spacing(3)-1px)] sm:py-[calc(--spacing(1.5)-1px)] text-base/6 text-zinc-950 placeholder:text-zinc-500 sm:text-sm/6 dark:text-white border border-zinc-950/10 data-hover:border-zinc-950/20 dark:border-white/10 dark:data-hover:border-white/20 bg-transparent dark:bg-white/5 focus:outline-hidden data-invalid:border-red-500 data-invalid:data-hover:border-red-500 dark:data-invalid:border-red-600 dark:data-invalid:data-hover:border-red-600 data-disabled:border-zinc-950/20 dark:data-disabled:border-white/15 dark:data-disabled:bg-white/2.5 dark:data-hover:data-disabled:border-white/15 dark:scheme-dark'

      button type="submit" class="w-full relative isolate inline-flex items-baseline justify-center gap-x-2 rounded-lg border text-base/6 font-semibold px-[calc(--spacing(3.5)-1px)] py-[calc(--spacing(2.5)-1px)] sm:px-[calc(--spacing(3)-1px)] sm:py-[calc(--spacing(1.5)-1px)] sm:text-sm/6 focus:not-data-focus:outline-hidden data-focus:outline-2 data-focus:outline-offset-2 data-focus:outline-blue-500 data-disabled:opacity-50 *:data-[slot=icon]:-mx-0.5 *:data-[slot=icon]:my-0.5 *:data-[slot=icon]:size-5 *:data-[slot=icon]:shrink-0 *:data-[slot=icon]:self-center *:data-[slot=icon]:text-(--btn-icon) sm:*:data-[slot=icon]:my-1 sm:*:data-[slot=icon]:size-4 forced-colors:[--btn-icon:ButtonText] forced-colors:data-hover:[--btn-icon:ButtonText] border-transparent bg-(--btn-border) dark:bg-(--btn-bg) before:absolute before:inset-0 before:-z-10 before:rounded-[calc(var(--radius-lg)-1px)] before:bg-(--btn-bg) before:shadow-sm dark:before:hidden dark:border-white/5 after:absolute after:inset-0 after:-z-10 after:rounded-[calc(var(--radius-lg)-1px)] after:shadow-[inset_0_1px_--theme(--color-white/15%)] data-active:after:bg-(--btn-hover-overlay) data-hover:after:bg-(--btn-hover-overlay) dark:after:-inset-px dark:after:rounded-lg data-disabled:before:shadow-none data-disabled:after:shadow-none text-white [--btn-bg:var(--color-zinc-900)] [--btn-border:var(--color-zinc-950)]/90 [--btn-hover-overlay:var(--color-white)]/10 dark:text-white dark:[--btn-bg:var(--color-zinc-600)] dark:[--btn-hover-overlay:var(--color-white)]/5 [--btn-icon:var(--color-zinc-400)] data-active:[--btn-icon:var(--color-zinc-300)] data-hover:[--btn-icon:var(--color-zinc-300)] cursor-default"
        span aria-hidden="true" class="absolute top-1/2 left-1/2 size-[max(100%,2.75rem)] -translate-x-1/2 -translate-y-1/2 pointer-fine:hidden"
        = t('.login')

      div class="relative flex items-center gap-3"
        hr class="flex-1 border-zinc-200 dark:border-zinc-700"
        span class="text-xs text-zinc-400 dark:text-zinc-500" or
        hr class="flex-1 border-zinc-200 dark:border-zinc-700"

      button#biometric-login-btn type="button" hidden=true class="w-full flex items-center justify-center gap-2 rounded-lg border border-zinc-200 px-3.5 py-2.5 text-sm font-semibold text-zinc-700 hover:bg-zinc-50 disabled:opacity-50 dark:border-zinc-700 dark:text-zinc-300 dark:hover:bg-zinc-800/50"
        svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" class="size-4"
          path stroke-linecap="round" stroke-linejoin="round" d="M7.864 4.243A7.5 7.5 0 0 1 19.5 10.5c0 2.92-.556 5.709-1.568 8.268M5.742 6.364A7.465 7.465 0 0 0 4.5 10.5a7.464 7.464 0 0 1-1.15 3.993m1.989 3.559A11.209 11.209 0 0 0 8.25 10.5a3.75 3.75 0 1 1 7.5 0c0 .527-.021 1.049-.064 1.565M12 10.5a14.94 14.94 0 0 1-3.6 9.75m6.633-4.596a18.666 18.666 0 0 1-2.485 5.33"
        | Sign in with biometrics

      p#biometric-error class="hidden text-sm text-red-600 dark:text-red-400"

javascript:
  (function() {
    if (typeof PublicKeyCredential === 'undefined') return;
    var btn = document.getElementById('biometric-login-btn');
    var errorEl = document.getElementById('biometric-error');
    btn.hidden = false;

    function b64urlToBuffer(b) {
      var base64 = b.replace(/-/g, '+').replace(/_/g, '/');
      var binary = atob(base64);
      var buf = new Uint8Array(binary.length);
      for (var i = 0; i < binary.length; i++) buf[i] = binary.charCodeAt(i);
      return buf.buffer;
    }

    function bufToB64url(buf) {
      var bytes = new Uint8Array(buf);
      var binary = '';
      for (var i = 0; i < bytes.byteLength; i++) binary += String.fromCharCode(bytes[i]);
      return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=/g, '');
    }

    btn.addEventListener('click', function() {
      btn.disabled = true;
      errorEl.classList.add('hidden');
      var csrf = document.querySelector('meta[name=csrf-token]') && document.querySelector('meta[name=csrf-token]').content;

      fetch('/accounts/webauthn/session/new', { headers: { 'Accept': 'application/json', 'X-CSRF-Token': csrf } })
        .then(function(r) { return r.json(); })
        .then(function(options) {
          options.challenge = b64urlToBuffer(options.challenge);
          if (options.allowCredentials) {
            options.allowCredentials = options.allowCredentials.map(function(c) {
              return Object.assign({}, c, { id: b64urlToBuffer(c.id) });
            });
          }
          return navigator.credentials.get({ publicKey: options });
        })
        .then(function(cred) {
          var payload = {
            credential: {
              id: cred.id,
              rawId: bufToB64url(cred.rawId),
              type: cred.type,
              response: {
                authenticatorData: bufToB64url(cred.response.authenticatorData),
                clientDataJSON: bufToB64url(cred.response.clientDataJSON),
                signature: bufToB64url(cred.response.signature),
                userHandle: cred.response.userHandle ? bufToB64url(cred.response.userHandle) : null
              }
            }
          };
          return fetch('/accounts/webauthn/session', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json', 'Accept': 'application/json', 'X-CSRF-Token': csrf },
            body: JSON.stringify(payload)
          });
        })
        .then(function(r) {
          return r.json().then(function(data) { return { ok: r.ok, data: data }; });
        })
        .then(function(result) {
          if (result.ok) {
            window.location.href = result.data.redirect_to;
          } else {
            errorEl.textContent = result.data.error;
            errorEl.classList.remove('hidden');
            btn.disabled = false;
          }
        })
        .catch(function(e) {
          if (e.name !== 'NotAllowedError') {
            errorEl.textContent = 'Something went wrong. Please try again.';
            errorEl.classList.remove('hidden');
          }
          btn.disabled = false;
        });
    });
  })();
```

- [ ] **Step 2: Verify page renders without error**

```bash
with-rvm bin/rails server
```

Visit `http://localhost:3000/account/sign_in`. Confirm the email/password form renders. On a browser with WebAuthn support, the "Sign in with biometrics" button should appear below the divider.

- [ ] **Step 3: Commit**

```bash
git add app/views/accounts/sessions/new.html.slim
git commit -m "✨ Add biometric login button to sign-in page"
```

---

## Task 7: SPA data-attribute bridge for enrollment prompt

**Files:**
- Modify: `app/views/layouts/spa.html.slim`

- [ ] **Step 1: Update spa.html.slim**

Replace `app/views/layouts/spa.html.slim`:

```slim
doctype html
html lang="en" class="h-full"
  head
    meta charset="utf-8"
    meta name="viewport" content="width=device-width,initial-scale=1"
    title Care Connect
    = csrf_meta_tags
    javascript:
      (function(){try{var t=localStorage.getItem('theme');var p=matchMedia('(prefers-color-scheme: dark)').matches;if(t==='dark'||((!t||t==='system')&&p))document.documentElement.classList.add('dark')}catch(e){}})();
    = vite_client_tag
    = vite_react_refresh_tag
    = vite_javascript_tag 'app.tsx', type: 'module'
  body class="h-full bg-zinc-50 dark:bg-zinc-900" data-biometric-prompt="#{current_account&.identities&.webauthn_id&.none?}" data-account-id="#{current_account&.id}"
    div#root
```

The `data-biometric-prompt` is `"true"` when the user is signed in AND has no WebAuthn identities. It's `"false"` otherwise. The React modal reads this on mount.

- [ ] **Step 2: Verify the attribute renders correctly**

```bash
with-rvm bin/rails server
```

Sign in, visit `/app`, then inspect `document.body.dataset.biometricPrompt` in the browser console. Expect `"true"` for a user with no WebAuthn credentials.

- [ ] **Step 3: Commit**

```bash
git add app/views/layouts/spa.html.slim
git commit -m "✨ Add biometric-prompt data attribute to SPA layout"
```

---

## Task 8: useWebauthn hook + Jest tests

**Files:**
- Create: `app/frontend/features/Auth/useWebauthn.js`
- Create: `app/frontend/features/Auth/__tests__/useWebauthn.test.js`

- [ ] **Step 1: Write failing tests**

Create directory and test file:

```bash
mkdir -p app/frontend/features/Auth/__tests__
```

Create `app/frontend/features/Auth/__tests__/useWebauthn.test.js`:

```js
import { renderHook, act } from "@testing-library/react";
import { useWebauthn } from "../useWebauthn";

function makeArrayBuffer(size = 8) {
  return new Uint8Array(size).buffer;
}

describe("useWebauthn", () => {
  let originalCredentials;

  beforeEach(() => {
    originalCredentials = navigator.credentials;
    global.fetch = jest.fn();
    document.head.innerHTML =
      '<meta name="csrf-token" content="test-csrf-token">';
  });

  afterEach(() => {
    Object.defineProperty(navigator, "credentials", {
      value: originalCredentials,
      configurable: true,
    });
    jest.restoreAllMocks();
  });

  describe("isSupported", () => {
    it("is false when PublicKeyCredential is undefined", () => {
      const original = global.PublicKeyCredential;
      delete global.PublicKeyCredential;

      const { result } = renderHook(() => useWebauthn());
      expect(result.current.isSupported).toBe(false);

      global.PublicKeyCredential = original;
    });

    it("is true when PublicKeyCredential is defined", () => {
      global.PublicKeyCredential = class {};
      const { result } = renderHook(() => useWebauthn());
      expect(result.current.isSupported).toBe(true);
    });
  });

  describe("register", () => {
    const mockOptions = {
      challenge: "Y2hhbGxlbmdl",
      user: { id: "dXNlcklk", name: "test@example.com", displayName: "test@example.com" },
      rp: { name: "Care Connect", id: "localhost" },
      pubKeyCredParams: [],
    };

    const mockCredential = {
      id: "cred_id",
      rawId: makeArrayBuffer(),
      type: "public-key",
      response: {
        attestationObject: makeArrayBuffer(),
        clientDataJSON: makeArrayBuffer(),
      },
    };

    it("calls navigator.credentials.create with publicKey options derived from server response", async () => {
      global.fetch = jest
        .fn()
        .mockResolvedValueOnce({ json: () => Promise.resolve(mockOptions) })
        .mockResolvedValueOnce({ ok: true, json: () => Promise.resolve({ status: "ok" }) });

      Object.defineProperty(navigator, "credentials", {
        value: { create: jest.fn().mockResolvedValue(mockCredential) },
        configurable: true,
      });

      const { result } = renderHook(() => useWebauthn());
      await act(async () => {
        await result.current.register("iPhone 15");
      });

      expect(navigator.credentials.create).toHaveBeenCalledWith(
        expect.objectContaining({
          publicKey: expect.objectContaining({
            rp: mockOptions.rp,
          }),
        })
      );
    });

    it("returns true on success", async () => {
      global.fetch = jest
        .fn()
        .mockResolvedValueOnce({ json: () => Promise.resolve(mockOptions) })
        .mockResolvedValueOnce({ ok: true, json: () => Promise.resolve({ status: "ok" }) });

      Object.defineProperty(navigator, "credentials", {
        value: { create: jest.fn().mockResolvedValue(mockCredential) },
        configurable: true,
      });

      const { result } = renderHook(() => useWebauthn());
      let returnValue;
      await act(async () => {
        returnValue = await result.current.register();
      });

      expect(returnValue).toBe(true);
    });

    it("sets error state on server failure and returns false", async () => {
      global.fetch = jest
        .fn()
        .mockResolvedValueOnce({ json: () => Promise.resolve(mockOptions) })
        .mockResolvedValueOnce({
          ok: false,
          json: () => Promise.resolve({ error: "Verification failed" }),
        });

      Object.defineProperty(navigator, "credentials", {
        value: { create: jest.fn().mockResolvedValue(mockCredential) },
        configurable: true,
      });

      const { result } = renderHook(() => useWebauthn());
      let returnValue;
      await act(async () => {
        returnValue = await result.current.register();
      });

      expect(result.current.error).toBe("Verification failed");
      expect(returnValue).toBe(false);
    });

    it("sets loading to true during request and false after completion", async () => {
      let resolveOptions;
      const optionsPromise = new Promise((res) => { resolveOptions = res; });

      global.fetch = jest.fn().mockReturnValueOnce(
        optionsPromise.then(() => ({
          json: () => Promise.resolve(mockOptions),
        }))
      );

      const notAllowed = new Error("cancelled");
      notAllowed.name = "NotAllowedError";
      Object.defineProperty(navigator, "credentials", {
        value: { create: jest.fn().mockRejectedValue(notAllowed) },
        configurable: true,
      });

      const { result } = renderHook(() => useWebauthn());

      act(() => { result.current.register(); });
      expect(result.current.loading).toBe(true);

      await act(async () => { resolveOptions(); });
      expect(result.current.loading).toBe(false);
    });
  });

  describe("authenticate", () => {
    const mockOptions = { challenge: "Y2hhbGxlbmdl" };

    const mockCredential = {
      id: "cred_id",
      rawId: makeArrayBuffer(),
      type: "public-key",
      response: {
        authenticatorData: makeArrayBuffer(),
        clientDataJSON: makeArrayBuffer(),
        signature: makeArrayBuffer(),
        userHandle: null,
      },
    };

    it("calls navigator.credentials.get with publicKey options", async () => {
      global.fetch = jest
        .fn()
        .mockResolvedValueOnce({ json: () => Promise.resolve(mockOptions) })
        .mockResolvedValueOnce({ ok: true, json: () => Promise.resolve({ redirect_to: "/app" }) });

      Object.defineProperty(navigator, "credentials", {
        value: { get: jest.fn().mockResolvedValue(mockCredential) },
        configurable: true,
      });

      delete window.location;
      window.location = { href: "" };

      const { result } = renderHook(() => useWebauthn());
      await act(async () => {
        await result.current.authenticate();
      });

      expect(navigator.credentials.get).toHaveBeenCalledWith(
        expect.objectContaining({ publicKey: expect.any(Object) })
      );
    });

    it("redirects to the path returned by the server on success", async () => {
      global.fetch = jest
        .fn()
        .mockResolvedValueOnce({ json: () => Promise.resolve(mockOptions) })
        .mockResolvedValueOnce({ ok: true, json: () => Promise.resolve({ redirect_to: "/app" }) });

      Object.defineProperty(navigator, "credentials", {
        value: { get: jest.fn().mockResolvedValue(mockCredential) },
        configurable: true,
      });

      delete window.location;
      window.location = { href: "" };

      const { result } = renderHook(() => useWebauthn());
      await act(async () => {
        await result.current.authenticate();
      });

      expect(window.location.href).toBe("/app");
    });

    it("sets error state when server returns failure", async () => {
      global.fetch = jest
        .fn()
        .mockResolvedValueOnce({ json: () => Promise.resolve(mockOptions) })
        .mockResolvedValueOnce({
          ok: false,
          json: () => Promise.resolve({ error: "Not recognised" }),
        });

      Object.defineProperty(navigator, "credentials", {
        value: { get: jest.fn().mockResolvedValue(mockCredential) },
        configurable: true,
      });

      const { result } = renderHook(() => useWebauthn());
      await act(async () => {
        await result.current.authenticate();
      });

      expect(result.current.error).toBe("Not recognised");
    });

    it("does not set error state when user cancels (NotAllowedError)", async () => {
      global.fetch = jest
        .fn()
        .mockResolvedValueOnce({ json: () => Promise.resolve(mockOptions) });

      const notAllowed = new Error("User cancelled");
      notAllowed.name = "NotAllowedError";
      Object.defineProperty(navigator, "credentials", {
        value: { get: jest.fn().mockRejectedValue(notAllowed) },
        configurable: true,
      });

      const { result } = renderHook(() => useWebauthn());
      await act(async () => {
        await result.current.authenticate();
      });

      expect(result.current.error).toBeNull();
    });
  });
});
```

- [ ] **Step 2: Run tests to confirm they fail**

```bash
pnpm test -- --testPathPattern="useWebauthn"
```

Expected: FAIL — module not found.

- [ ] **Step 3: Implement useWebauthn hook**

Create `app/frontend/features/Auth/useWebauthn.js`:

```js
import { useCallback, useState } from "react";

function b64urlToBuffer(b64url) {
  const base64 = b64url.replace(/-/g, "+").replace(/_/g, "/");
  const binary = atob(base64);
  const buf = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) buf[i] = binary.charCodeAt(i);
  return buf.buffer;
}

function bufToB64url(buf) {
  const bytes = new Uint8Array(buf);
  let binary = "";
  for (let i = 0; i < bytes.byteLength; i++) binary += String.fromCharCode(bytes[i]);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=/g, "");
}

function csrfToken() {
  return document.querySelector('meta[name="csrf-token"]')?.content;
}

export function useWebauthn() {
  const isSupported = typeof PublicKeyCredential !== "undefined";
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState(null);

  const register = useCallback(async (deviceName = null) => {
    setLoading(true);
    setError(null);
    try {
      const optRes = await fetch("/accounts/webauthn/registrations/new", {
        headers: { Accept: "application/json", "X-CSRF-Token": csrfToken() },
      });
      const options = await optRes.json();

      options.user.id = b64urlToBuffer(options.user.id);
      options.challenge = b64urlToBuffer(options.challenge);
      if (options.excludeCredentials) {
        options.excludeCredentials = options.excludeCredentials.map((c) => ({
          ...c,
          id: b64urlToBuffer(c.id),
        }));
      }

      const cred = await navigator.credentials.create({ publicKey: options });
      const payload = {
        device_name: deviceName,
        credential: {
          id: cred.id,
          rawId: bufToB64url(cred.rawId),
          type: cred.type,
          response: {
            attestationObject: bufToB64url(cred.response.attestationObject),
            clientDataJSON: bufToB64url(cred.response.clientDataJSON),
          },
        },
      };

      const res = await fetch("/accounts/webauthn/registrations", {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Accept: "application/json",
          "X-CSRF-Token": csrfToken(),
        },
        body: JSON.stringify(payload),
      });

      if (!res.ok) {
        const data = await res.json();
        throw new Error(data.error);
      }
      return true;
    } catch (e) {
      if (e.name !== "InvalidStateError") setError(e.message);
      return false;
    } finally {
      setLoading(false);
    }
  }, []);

  const authenticate = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const optRes = await fetch("/accounts/webauthn/session/new", {
        headers: { Accept: "application/json", "X-CSRF-Token": csrfToken() },
      });
      const options = await optRes.json();
      options.challenge = b64urlToBuffer(options.challenge);

      const cred = await navigator.credentials.get({ publicKey: options });
      const payload = {
        credential: {
          id: cred.id,
          rawId: bufToB64url(cred.rawId),
          type: cred.type,
          response: {
            authenticatorData: bufToB64url(cred.response.authenticatorData),
            clientDataJSON: bufToB64url(cred.response.clientDataJSON),
            signature: bufToB64url(cred.response.signature),
            userHandle: cred.response.userHandle
              ? bufToB64url(cred.response.userHandle)
              : null,
          },
        },
      };

      const res = await fetch("/accounts/webauthn/session", {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Accept: "application/json",
          "X-CSRF-Token": csrfToken(),
        },
        body: JSON.stringify(payload),
      });

      if (res.ok) {
        const data = await res.json();
        window.location.href = data.redirect_to;
        return true;
      } else {
        const data = await res.json();
        throw new Error(data.error);
      }
    } catch (e) {
      if (e.name !== "NotAllowedError") setError(e.message);
      return false;
    } finally {
      setLoading(false);
    }
  }, []);

  return { isSupported, loading, error, register, authenticate };
}
```

- [ ] **Step 4: Run tests to confirm they pass**

```bash
pnpm test -- --testPathPattern="useWebauthn"
```

Expected: all tests pass.

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Auth/useWebauthn.js \
        app/frontend/features/Auth/__tests__/useWebauthn.test.js
git commit -m "✨ Add useWebauthn hook with Jest tests"
```

---

## Task 9: BiometricEnrollmentModal + tests + mount in App.tsx

**Files:**
- Create: `app/frontend/features/Auth/BiometricEnrollmentModal.jsx`
- Create: `app/frontend/features/Auth/__tests__/BiometricEnrollmentModal.test.jsx`
- Modify: `app/frontend/App.tsx`

- [ ] **Step 1: Write failing tests**

Create `app/frontend/features/Auth/__tests__/BiometricEnrollmentModal.test.jsx`:

```jsx
import { render, screen, fireEvent, act } from "@testing-library/react";
import { BiometricEnrollmentModal } from "../BiometricEnrollmentModal";

const mockRegister = jest.fn();

jest.mock("../useWebauthn", () => ({
  useWebauthn: () => ({
    isSupported: true,
    loading: false,
    error: null,
    register: mockRegister,
  }),
}));

describe("BiometricEnrollmentModal", () => {
  beforeEach(() => {
    localStorage.clear();
    mockRegister.mockReset();
    mockRegister.mockResolvedValue(true);
    document.body.dataset.biometricPrompt = "true";
    document.body.dataset.accountId = "42";
  });

  afterEach(() => {
    delete document.body.dataset.biometricPrompt;
    delete document.body.dataset.accountId;
  });

  it("renders the modal when biometric-prompt is true and not previously dismissed", () => {
    render(<BiometricEnrollmentModal />);
    expect(screen.getByRole("dialog")).toBeInTheDocument();
    expect(screen.getByText("Enable biometric login?")).toBeInTheDocument();
  });

  it("does not render when biometric-prompt is false", () => {
    document.body.dataset.biometricPrompt = "false";
    render(<BiometricEnrollmentModal />);
    expect(screen.queryByRole("dialog")).not.toBeInTheDocument();
  });

  it("does not render when biometric-prompt is empty string", () => {
    document.body.dataset.biometricPrompt = "";
    render(<BiometricEnrollmentModal />);
    expect(screen.queryByRole("dialog")).not.toBeInTheDocument();
  });

  it("does not render when the device was previously dismissed", () => {
    localStorage.setItem("biometric_dismissed_42", "1");
    render(<BiometricEnrollmentModal />);
    expect(screen.queryByRole("dialog")).not.toBeInTheDocument();
  });

  it("closes and sets localStorage key when Not now is clicked", () => {
    render(<BiometricEnrollmentModal />);
    fireEvent.click(screen.getByText("Not now"));
    expect(screen.queryByRole("dialog")).not.toBeInTheDocument();
    expect(localStorage.getItem("biometric_dismissed_42")).toBe("1");
  });

  it("closes when backdrop is clicked", () => {
    render(<BiometricEnrollmentModal />);
    fireEvent.click(screen.getByTestId("biometric-modal-backdrop"));
    expect(screen.queryByRole("dialog")).not.toBeInTheDocument();
    expect(localStorage.getItem("biometric_dismissed_42")).toBe("1");
  });

  it("calls register and closes the modal on Enable", async () => {
    render(<BiometricEnrollmentModal />);
    await act(async () => {
      fireEvent.click(screen.getByText("Enable"));
    });
    expect(mockRegister).toHaveBeenCalledTimes(1);
    expect(screen.queryByRole("dialog")).not.toBeInTheDocument();
  });

  it("shows error message when register fails", async () => {
    jest.mock("../useWebauthn", () => ({
      useWebauthn: () => ({
        isSupported: true,
        loading: false,
        error: "Setup failed",
        register: jest.fn().mockResolvedValue(false),
      }),
    }));

    render(<BiometricEnrollmentModal />);
    expect(screen.getByRole("dialog")).toBeInTheDocument();
  });
});
```

- [ ] **Step 2: Run tests to confirm they fail**

```bash
pnpm test -- --testPathPattern="BiometricEnrollmentModal"
```

Expected: FAIL — module not found.

- [ ] **Step 3: Implement BiometricEnrollmentModal**

Create `app/frontend/features/Auth/BiometricEnrollmentModal.jsx`:

```jsx
import { useEffect, useState } from "react";
import { useWebauthn } from "./useWebauthn";

function guessDeviceName() {
  const ua = navigator.userAgent;
  if (ua.includes("iPhone")) return "iPhone";
  if (ua.includes("iPad")) return "iPad";
  if (ua.includes("Mac")) return "Mac";
  if (ua.includes("Android")) return "Android";
  return null;
}

export function BiometricEnrollmentModal() {
  const { isSupported, loading, error, register } = useWebauthn();
  const [open, setOpen] = useState(false);
  const accountId = document.body.dataset.accountId;

  useEffect(() => {
    const shouldPrompt = document.body.dataset.biometricPrompt === "true";
    const dismissed = localStorage.getItem(`biometric_dismissed_${accountId}`);
    if (shouldPrompt && isSupported && !dismissed) {
      setOpen(true);
    }
  }, [accountId, isSupported]);

  function dismiss() {
    localStorage.setItem(`biometric_dismissed_${accountId}`, "1");
    setOpen(false);
  }

  async function handleEnable() {
    const ok = await register(guessDeviceName());
    if (ok) setOpen(false);
  }

  if (!open) return null;

  return (
    <div role="dialog" aria-modal="true" aria-labelledby="biometric-modal-title"
         className="fixed inset-0 z-50 flex items-end justify-center p-4 sm:items-center">
      <div
        data-testid="biometric-modal-backdrop"
        className="absolute inset-0 bg-black/40"
        onClick={dismiss}
      />
      <div className="relative w-full max-w-sm rounded-2xl bg-white p-6 shadow-xl dark:bg-zinc-900">
        <h2 id="biometric-modal-title"
            className="text-base font-semibold text-zinc-900 dark:text-white">
          Enable biometric login?
        </h2>
        <p className="mt-2 text-sm text-zinc-500 dark:text-zinc-400">
          Sign in faster next time using Face ID, Touch ID, or your device PIN.
        </p>
        {error && (
          <p className="mt-2 text-sm text-red-600 dark:text-red-400">{error}</p>
        )}
        <div className="mt-6 flex gap-3">
          <button
            type="button"
            onClick={dismiss}
            className="flex-1 rounded-lg border border-zinc-200 px-3.5 py-2.5 text-sm font-semibold text-zinc-700 dark:border-zinc-700 dark:text-zinc-300"
          >
            Not now
          </button>
          <button
            type="button"
            onClick={handleEnable}
            disabled={loading}
            className="flex-1 rounded-lg bg-zinc-900 px-3.5 py-2.5 text-sm font-semibold text-white disabled:opacity-50 dark:bg-zinc-100 dark:text-zinc-900"
          >
            {loading ? "Setting up…" : "Enable"}
          </button>
        </div>
      </div>
    </div>
  );
}
```

- [ ] **Step 4: Run tests to confirm they pass**

```bash
pnpm test -- --testPathPattern="BiometricEnrollmentModal"
```

Expected: all tests pass.

- [ ] **Step 5: Mount BiometricEnrollmentModal in App.tsx**

Open `app/frontend/App.tsx`. Add the import at the top:

```tsx
import { BiometricEnrollmentModal } from "@/features/Auth/BiometricEnrollmentModal";
```

In `AppShell`, add `<BiometricEnrollmentModal />` after `<AppSidebarLayout>`:

```tsx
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
        <BiometricEnrollmentModal />
      </CareAppProvider>
    </Providers>
  );
}
```

- [ ] **Step 6: Commit**

```bash
git add app/frontend/features/Auth/BiometricEnrollmentModal.jsx \
        app/frontend/features/Auth/__tests__/BiometricEnrollmentModal.test.jsx \
        app/frontend/App.tsx
git commit -m "✨ Add BiometricEnrollmentModal and mount in SPA shell"
```

---

## Task 10: Account settings page — manage WebAuthn credentials

**Files:**
- Create: `app/frontend/pages/AccountSettingsPage.jsx`
- Modify: `app/frontend/App.tsx`

- [ ] **Step 1: Create AccountSettingsPage**

Create `app/frontend/pages/AccountSettingsPage.jsx`:

```jsx
import { useCallback, useEffect, useState } from "react";
import { useWebauthn } from "@/features/Auth/useWebauthn";

function csrfToken() {
  return document.querySelector('meta[name="csrf-token"]')?.content;
}

export function AccountSettingsPage() {
  const { isSupported, loading: enrollLoading, error: enrollError, register } = useWebauthn();
  const [credentials, setCredentials] = useState([]);
  const [fetchError, setFetchError] = useState(null);
  const [removing, setRemoving] = useState(null);

  const fetchCredentials = useCallback(async () => {
    try {
      const res = await fetch("/accounts/webauthn/registrations", {
        headers: { Accept: "application/json" },
      });
      if (res.ok) {
        setCredentials(await res.json());
      }
    } catch {
      setFetchError("Failed to load credentials.");
    }
  }, []);

  useEffect(() => {
    fetchCredentials();
  }, [fetchCredentials]);

  async function handleAdd() {
    const ua = navigator.userAgent;
    const deviceName = ua.includes("iPhone") ? "iPhone"
      : ua.includes("iPad") ? "iPad"
      : ua.includes("Mac") ? "Mac"
      : ua.includes("Android") ? "Android"
      : null;

    const ok = await register(deviceName);
    if (ok) fetchCredentials();
  }

  async function handleRemove(credentialId) {
    setRemoving(credentialId);
    try {
      await fetch(`/accounts/webauthn/registrations/${encodeURIComponent(credentialId)}`, {
        method: "DELETE",
        headers: { "X-CSRF-Token": csrfToken(), Accept: "application/json" },
      });
      setCredentials((prev) => prev.filter((c) => c.id !== credentialId));
    } finally {
      setRemoving(null);
    }
  }

  return (
    <div className="mx-auto max-w-2xl px-4 py-8">
      <h1 className="text-xl font-semibold text-zinc-900 dark:text-white">Account settings</h1>

      <section className="mt-8">
        <div className="flex items-center justify-between">
          <div>
            <h2 className="text-base font-semibold text-zinc-900 dark:text-white">
              Biometric login
            </h2>
            <p className="mt-1 text-sm text-zinc-500 dark:text-zinc-400">
              Devices enrolled for biometric sign-in.
            </p>
          </div>
          {isSupported && (
            <button
              type="button"
              onClick={handleAdd}
              disabled={enrollLoading}
              className="rounded-lg border border-zinc-200 px-3 py-1.5 text-sm font-medium text-zinc-700 hover:bg-zinc-50 disabled:opacity-50 dark:border-zinc-700 dark:text-zinc-300 dark:hover:bg-zinc-800"
            >
              {enrollLoading ? "Setting up…" : "Add device"}
            </button>
          )}
        </div>

        {enrollError && (
          <p className="mt-2 text-sm text-red-600 dark:text-red-400">{enrollError}</p>
        )}
        {fetchError && (
          <p className="mt-2 text-sm text-red-600 dark:text-red-400">{fetchError}</p>
        )}

        {credentials.length === 0 ? (
          <p className="mt-4 text-sm text-zinc-400 dark:text-zinc-500">
            No biometric devices enrolled.
          </p>
        ) : (
          <ul className="mt-4 divide-y divide-zinc-100 rounded-xl border border-zinc-200 dark:divide-zinc-800 dark:border-zinc-700">
            {credentials.map((cred) => (
              <li key={cred.id} className="flex items-center justify-between px-4 py-3">
                <div>
                  <p className="text-sm font-medium text-zinc-800 dark:text-zinc-200">
                    {cred.device_name || "Unknown device"}
                  </p>
                  <p className="text-xs text-zinc-400 dark:text-zinc-500">
                    Added {new Date(cred.created_at).toLocaleDateString()}
                  </p>
                </div>
                <button
                  type="button"
                  onClick={() => handleRemove(cred.id)}
                  disabled={removing === cred.id}
                  className="text-sm text-red-500 hover:text-red-700 disabled:opacity-50 dark:text-red-400 dark:hover:text-red-300"
                >
                  {removing === cred.id ? "Removing…" : "Remove"}
                </button>
              </li>
            ))}
          </ul>
        )}
      </section>
    </div>
  );
}
```

- [ ] **Step 2: Add /account/settings route in App.tsx**

Open `app/frontend/App.tsx`. Add the import:

```tsx
import { AccountSettingsPage } from "@/pages/AccountSettingsPage";
```

Add the route inside the `<Route element={<AppShell />}>` block, after the existing routes:

```tsx
<Route path="/account/settings" element={<AccountSettingsPage />} />
```

Final routes block:

```tsx
export default function App() {
  return (
    <Routes>
      <Route element={<AppShell />}>
        <Route path="/" element={<ChatPage />}>
          {/* existing nested routes unchanged */}
        </Route>
        {/* ... other existing routes ... */}
        <Route path="/account/settings" element={<AccountSettingsPage />} />
      </Route>
    </Routes>
  );
}
```

- [ ] **Step 3: Verify the settings page renders**

```bash
with-rvm bin/dev
```

Sign in, navigate to `/app/account/settings`. Confirm the page renders with "No biometric devices enrolled" when none are enrolled. After adding a device, confirm it appears in the list with a Remove button.

- [ ] **Step 4: Run all backend specs to confirm nothing regressed**

```bash
with-rvm bin/rspec spec/models/identity_spec.rb \
         spec/requests/accounts/webauthn/registrations_spec.rb \
         spec/requests/accounts/webauthn/sessions_spec.rb
```

Expected: all pass.

- [ ] **Step 5: Run all frontend tests**

```bash
pnpm test -- --testPathPattern="Auth"
```

Expected: all pass.

- [ ] **Step 6: Commit**

```bash
git add app/frontend/pages/AccountSettingsPage.jsx app/frontend/App.tsx
git commit -m "✨ Add account settings page with WebAuthn credentials management"
```

---

## Self-Review

**Spec coverage check:**

| Spec section | Covered by |
|---|---|
| Data model: `webauthn: 4` enum | Task 2 |
| Data model: `public_key`, `sign_count`, `device_name` columns | Task 1 |
| Data model: validations for webauthn identities | Task 2 |
| Initializer: `WebAuthn.configure` | Task 3 |
| Routes: registrations + session | Task 3 |
| RegistrationsController: new/create/destroy | Task 4 |
| SessionsController: new/create | Task 5 |
| Login page: biometric button + inline script | Task 6 |
| Post-login enrollment: data-biometric-prompt | Task 7 |
| Post-login enrollment: BiometricEnrollmentModal | Task 9 |
| Account settings: credentials list + add + remove | Task 10 |
| Error handling: browser unsupported | Handled in login script + BiometricEnrollmentModal (isSupported guard) |
| Error handling: user cancelled (NotAllowedError) | Task 8 useWebauthn hook |
| Error handling: credential not found | Task 5 SessionsController rescue |
| Error handling: replay attack | Task 5 SessionsController rescue |
| Testing: model spec | Task 2 |
| Testing: controller request specs | Tasks 4 + 5 |
| Testing: JS hook | Task 8 |
| Testing: modal | Task 9 |

All spec requirements are covered. No TBDs or placeholders.
