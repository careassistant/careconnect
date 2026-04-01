# Factory Inventory

Complete catalog of factories in `spec/factories/`. Check this before creating
a new factory — the one you need likely already exists.

---

## Top-Level Factories

| Factory | Class | File |
|---------|-------|------|
| `:account` | `Account` | `accounts_factory.rb` |
| `:affiliation` | `Affiliation` | `affiliations_factory.rb` |
| `:organization` | `Organization` | `organizations_factory.rb` |
| `:identity` | `Identity` | `identities_factory.rb` |

### :account

Devise user with email/password. Auto-confirmed by default.

**Transient attributes:**
- `skip_confirmation` (default: true) — skips Devise email confirmation
- `skip_organization` (default: false)

**Hooks:**
- `before(:create)` — calls `skip_confirmation!` when transient is true
- `after(:create)` — creates one affiliation if account is confirmed

**Data:** Uses `Faker::Name.name`, sequential email via `Faker::Internet.email`

### :organization

Multi-tenant org record.

**Defaults:** `name: "Acme"`, `tenant_name: "acme-test-01"`

This factory's defaults match the test tenant, so `create(:organization)` works
seamlessly with the DatabaseCleaner setup.

---

## Calendar Domain (`spec/factories/calendar/`)

| Factory | Class | File |
|---------|-------|------|
| `:calendar_event` | `Calendar::Event` | `events_factory.rb` |
| `:calendar_schedule` | `Calendar::Schedule` | `schedules_factory.rb` |
| `:calendar_working_hour` | `Calendar::WorkingHour` | `working_hour_factory.rb` |

### :calendar_event

**Transient attributes:**
- `booked_date` (default: `1.hour.from_now`)
- `to_owner` (default: `Organization.current`)

**Key traits:**
- `:fixed_queue_id` — assigns sequential IDs starting at 123
- `:queued_customer` — creates customer, queues via `save!(context: :queue)`
- `:in_session_customer` — queued + transitions to in-session status

**Pattern:** Traits with custom `to_create` blocks for domain-specific save contexts.

---

## Catalog Domain (`spec/factories/catalog/`)

| Factory | Class | File |
|---------|-------|------|
| `:catalog_product` | `Catalog::Product` | `products_factory.rb` |
| `:catalog_service` | `Catalog::Service` | `services_factory.rb` |

---

## Commerce Domain (`spec/factories/commerce/`)

| Factory | Class | File |
|---------|-------|------|
| `:commerce_order` | `Commerce::Order` | `orders_factory.rb` |
| `:commerce_order_item` | `Commerce::OrderItem` | `order_items_factory.rb` |
| `:commerce_invoice` | `Commerce::Invoice` | `invoices_factory.rb` |
| `:commerce_invoice_item` | `Commerce::InvoiceItem` | `invoice_items_factory.rb` |
| `:commerce_commission` | `Commerce::Commission` | `commissions_factory.rb` |
| `:commerce_payment` | `Commerce::Payment` | `payments_factory.rb` |

### :commerce_order

**Association:** `customer` via `factory: :customer_record`

**Key traits:**
- `:pending`, `:completed`, `:cancelled` — status states
- `:with_service_item` — builds an order item via `after(:build)`

### :commerce_order_item

**Key traits:**
- `:service` — sets kind to service type

### :commerce_invoice_item

**Key traits:**
- `:core` — `kind: :core`, `direction: :debit`
- `:charges` — `kind: :charges`, `direction: :debit`
- `:deduction` — `kind: :deduction`, `direction: :credit`

**Data:** `amount_cents: 1_000_00` (uses integer cents for money-rails)

---

## Contact Domain (`spec/factories/contact/`)

| Factory | Class | File |
|---------|-------|------|
| `:contact_email` | `Contact::Email` | `emails_factory.rb` |
| `:contact_number` | `Contact::Number` | `numbers_factory.rb` |
| `:contact_address` | `Contact::Address` | `addresses_factory.rb` |
| `:contact_facebook_page` | `Contact::FacebookPage` | `facebook_pages_factory.rb` |
| `:contact_messenger` | `Contact::Messenger` | `messengers_factory.rb` |

---

## Conversation Domain (`spec/factories/conversation/`)

| Factory | Class | File |
|---------|-------|------|
| `:conversation_record` | `Conversation::Record` | `records_factory.rb` |

---

## Customer Domain (`spec/factories/customer/`)

| Factory | Class | File |
|---------|-------|------|
| `:customer_record` | `Customer::Record` | `records_factory.rb` |

**Key traits:**
- `:fixed_code` — sequential IDs and predictable code pattern `"C23NQ#{n}"`

**Data:** `Faker::Name.name`, `Faker::Date.birthday`, `Faker::Internet.email`,
`Faker::PhoneNumber.cell_phone_in_e164`

---

## Patient Domain (`spec/factories/patient/`)

| Factory | Class | File |
|---------|-------|------|
| `:patient_record` | `Patient::Record` | `records_factory.rb` |
| `:patient_journal` | `Patient::Journal` | `journals_factory.rb` |
| `:patient_clinical_test` | `Patient::ClinicalTest` | `clinical_tests_factory.rb` |

---

## Practitioner Domain (`spec/factories/practitioner/`)

| Factory | Class | File |
|---------|-------|------|
| `:practitioner_account` | `Practitioner::Account` | `accounts_factory.rb` |
| `:practitioner_record` | `Practitioner::Record` | `records_factory.rb` |

---

## Provider Domain (`spec/factories/provider/`)

| Factory | Class | File |
|---------|-------|------|
| `:provider_profile` | `Provider::Profile` | `profiles_factory.rb` |

**Key traits:**
- `:fixed_code` — assigns code `"P23NQ"`

**Data:** `Faker::Name.name`, `Faker::Date.birthday`

**Hooks:**
- `after(:create)` — calls `profile.working_hours.setup_default_working_hours`
