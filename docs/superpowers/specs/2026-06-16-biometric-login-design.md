# Biometric Login (WebAuthn Discoverable Credentials) Design

## Goal

Allow users to sign in using device biometrics (Touch ID, Face ID, Windows Hello) as an alternative to email/password, with enrollment available both immediately after first login and from account settings.

## Architecture

WebAuthn discoverable credentials via the `webauthn` Ruby gem. No new model — extend the existing `Identity` model with a `webauthn` medium and three new columns. Two controller pairs handle registration and authentication. A `useWebauthn` React hook drives the browser-side credential API. The post-login enrollment prompt bridges server and SPA via HTML data attributes on the spa layout.

**Tech Stack:** `webauthn` gem, `navigator.credentials` browser API, inline `<script type="module">` (login page), React (enrollment modal + settings), Devise `sign_in` for session creation.

---

## Data Model

### `Identity` — extended

Add `webauthn: 4` to the existing `medium` enum:

```ruby
enum :medium, { messenger: 0, instragram: 1, gmail: 2, apple: 3, webauthn: 4 }, suffix: :id
```

Add three nullable columns (only populated for WebAuthn identities):

| Column | Type | Notes |
|---|---|---|
| `identifier` (existing) | string | reused as credential ID (`external_id`) from the authenticator |
| `public_key` | string | CBOR-encoded public key stored by `webauthn` gem |
| `sign_count` | integer, default 0 | replay protection — server rejects if new count ≤ stored count |
| `device_name` | string, nullable | user-facing label, e.g. "iPhone 15" |

The existing unique index on `[medium, identifier]` covers WebAuthn naturally — one credential ID maps to exactly one identity record.

**Migration:** adds `public_key` (string), `sign_count` (integer, default 0), `device_name` (string, nullable) to `identities`. No enum migration needed (stored as integer).

One account can have multiple WebAuthn identities (phone + laptop + etc.).

---

## Initializer

`config/initializers/webauthn.rb`:

```ruby
WebAuthn.configure do |config|
  config.origin = Rails.application.credentials.dig(:webauthn, :origin) # e.g. "https://app.careconnect.com"
  config.rp_name = "Care Connect"
  config.rp_id = Rails.application.credentials.dig(:webauthn, :rp_id)   # e.g. "careconnect.com"
end
```

---

## Controllers

### Routes

```ruby
namespace :accounts do
  namespace :webauthn do
    resource :registration, only: [:new, :create, :destroy]
    resource :session, only: [:new, :create]
  end
end
```

### `Accounts::Webauthn::RegistrationsController`

Requires authenticated session (`before_action :authenticate_account!`).

- `GET /accounts/webauthn/registration/new` — generates a WebAuthn creation challenge via `WebAuthn::Credential.options_for_create(user: ...)`, stores challenge in `session[:webauthn_challenge]`, returns JSON.
- `POST /accounts/webauthn/registration` — verifies the credential response against the stored challenge, creates `Identity` with `medium: :webauthn`, `identifier: credential.id`, `public_key: credential.public_key`, `sign_count: credential.sign_count`, `device_name: params[:device_name]`.
- `DELETE /accounts/webauthn/registration` — destroys the identity record by `identifier`; requires `current_account` to own it.

### `Accounts::Webauthn::SessionsController`

Public endpoint (no auth required).

- `GET /accounts/webauthn/session/new` — generates a discoverable challenge via `WebAuthn::Credential.options_for_get` with no `allow` list (browser presents all stored credentials). Stores challenge in `session[:webauthn_challenge]`. Returns JSON.
- `POST /accounts/webauthn/session` — finds `Identity.webauthn_id.find_by!(identifier: credential.id)`, verifies assertion (signature + sign_count), updates `sign_count`, calls `sign_in(:account, identity.user)`, redirects to root. On failure: 422 JSON with error message.

---

## Frontend

### `useWebauthn` hook (`app/frontend/features/Auth/useWebauthn.js`)

```js
// Returns: { isSupported, register, authenticate, loading, error }
```

- `isSupported` — `typeof PublicKeyCredential !== "undefined"`
- `register(deviceName)` — `GET .../registration/new` → `navigator.credentials.create(options)` → `POST .../registration`
- `authenticate()` — `GET .../session/new` → `navigator.credentials.get(options)` → `POST .../session`
- Catches `NotAllowedError` (user cancelled), `InvalidStateError` (already registered), and server errors; exposes via `error` state

### Login page (`app/views/accounts/sessions/new.html.slim`)

An inline `<script type="module">` at the bottom of the view handles biometric login. On `DOMContentLoaded`, it checks `typeof PublicKeyCredential !== "undefined"` and shows/hides the biometric button. On click, it calls the `GET /accounts/webauthn/session/new` → `navigator.credentials.get` → `POST /accounts/webauthn/session` flow, redirects on success, and renders an inline error message on failure.

The button renders hidden by default in Slim (`button#biometric-login-btn hidden: true`), then revealed by the script when WebAuthn is supported.

The button appears below the existing submit button with a divider ("or").

### Post-login enrollment prompt

`spa.html.slim` sets a data attribute after successful password login when the account has no WebAuthn identities:

```slim
body data-biometric-prompt=current_account&.identities.webauthn_id.none?.to_s
     data-account-id=current_account&.id
```

A React `<BiometricEnrollmentModal>` component (mounted in the SPA root) reads `document.body.dataset.biometricPrompt`. Shows when value is `"true"` AND `isSupported` is true. On dismiss: writes `biometric_dismissed_<accountId>` to `localStorage` — never re-prompts on that device. On confirm: calls `register(deviceName)`, closes on success.

### Account settings section

New partial rendered in the account edit view listing enrolled credentials:

- Table of `current_account.identities.webauthn_id` with `device_name`, enrolled date, "Remove" button
- "Add another device" button — calls `register()` from `useWebauthn`
- Empty state: "No biometric devices enrolled"

---

## Error Handling

| Scenario | Handling |
|---|---|
| Browser doesn't support WebAuthn | Biometric button hidden; user only sees email/password form |
| User cancels biometric prompt | `NotAllowedError` caught; inline message shown; no state change |
| Credential not found on server | 404 JSON → "Biometric not recognised, please sign in with your password" |
| Replay attack (`sign_count` mismatch) | Server rejects with 422; credential NOT deleted (may be a sync issue); user falls back to password |
| Account locked / unconfirmed | WebAuthn verification passes, then Devise's existing guards apply normally |
| Credential deleted from settings while device retains it | Next auth attempt returns 404; user prompted to use password |

---

## Testing

### Model (`spec/models/identity_spec.rb`)
- `webauthn_id` medium is valid
- Validates presence of `public_key` and `sign_count` for WebAuthn identities
- `sign_count` defaults to 0
- Unique index prevents duplicate `[medium, identifier]`

### Controllers (`spec/requests/accounts/webauthn/`)
- Registration challenge returns JSON with `challenge` key
- Registration create creates an `Identity` record with correct attributes
- Registration create requires authenticated session (401 if not signed in)
- Registration destroy removes the identity; rejects if not owner
- Session challenge returns JSON with `challenge` key (no allowed credentials list)
- Session create signs in account and redirects to root on valid credential
- Session create returns 422 on invalid credential
- Session create returns 422 on `sign_count` mismatch

### JS hook (`useWebauthn.test.js`)
- `isSupported` false when `PublicKeyCredential` undefined
- `register` calls `navigator.credentials.create` with correct `publicKey` options
- `authenticate` calls `navigator.credentials.get` with correct options
- Sets `error` on `NotAllowedError`
- Sets `loading` during in-flight requests
