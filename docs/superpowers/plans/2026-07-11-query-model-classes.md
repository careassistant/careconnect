# Query Registry Model Classes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the query registry's 230-line entry hash with declarative model classes supporting per-instance column subsetting, without changing any observable behavior.

**Architecture:** Each registry model becomes a class under `ReAct::Tools::Query::Models::` with a class-level DSL — scalar attributes (`key`, `backing`, `date_column`, `scope`, `preload`) via `Dry::Core::ClassAttributes`, plus hand-rolled `column`/`filter` accumulators. Instances take an optional `columns:` subset and emit the exact entry hash `Spec`/`Runner` already consume — those two files do not change. CSV header, tool description, and projection all derive from one column→extractor map.

**Tech Stack:** Rails app, `Dry::Core::ClassAttributes` for the scalar class-level DSL (dry-core 1.1.0, already in the bundle — same dry-house style as `ReAct::Container`/`ActionContract`), RSpec, Zeitwerk autoloading (`app/domains/re_act/agents` is an autoload root, so `agents/tools/query/models/base.rb` defines `ReAct::Tools::Query::Models::Base`).

**Spec:** `docs/superpowers/specs/2026-07-11-query-model-classes-design.md`

## Global Constraints

- Prefix every shell command with `rtk`; run Ruby through `with-rvm` (e.g. `rtk proxy with-rvm bin/rspec ...`).
- Never add a `Co-Authored-By: Claude ...` trailer to commits. Commit messages use gitmoji (see repo history for style).
- Commits require the user's session-level permission (CLAUDE.md); this plan assumes it was granted — if not, stop and ask before the first commit step.
- **Byte-identical descriptions:** the generated tool description for full-column (default) instances must not change by a single byte — Task 1's pinned fixtures are the contract. Column and filter declaration ORDER in the new classes must exactly match the current `Registry::MODELS` hash order.
- **Zero cassette re-records:** no file under `spec/cassettes/` may change. Do not run any spec with `RERECORD_CASSETTES=1`.
- **Codes-only invariant:** no model class declares an `id` column; person filters stay name-or-#-code.
- `Spec` (`query/spec.rb`) and `Runner` (`query/runner.rb`) must not be modified.
- Run `rtk proxy with-rvm bin/rubocop <changed files>` before each commit; fix offenses.
- Known pre-existing failure to ignore everywhere: `spec/domains/re_act/jobs/chat_job_spec.rb:75`.

---

### Task 1: Pin the current tool descriptions as fixtures

The description each agent's LLM sees is embedded in body-matched cassettes. Capture today's output as fixtures FIRST so every later task is checked against them.

**Files:**
- Create: `spec/fixtures/re_act/query_descriptions/sessions.txt` (+ `customers.txt`, `providers.txt`, `orders.txt`, `invoices.txt`) — generated, not hand-written
- Create: `spec/domains/re_act/agents/tools/query/description_pinning_spec.rb`

**Interfaces:**
- Consumes: current `ReAct::Tools::Query.new(models: [<string>])#description`
- Produces: fixture files + a spec later tasks must keep green

- [ ] **Step 1: Generate the fixtures from the CURRENT code**

```bash
rtk proxy mkdir -p spec/fixtures/re_act/query_descriptions
rtk proxy with-rvm bin/rails runner 'ReAct::Tools::Query::Registry.model_keys.each { |k| File.write(Rails.root.join("spec/fixtures/re_act/query_descriptions/#{k}.txt"), ReAct::Tools::Query.new(models: [k]).description) }'
rtk ls spec/fixtures/re_act/query_descriptions
```

Expected: five `.txt` files, each starting with `Read-only record listing (CSV output, capped rows). Never invents data.`

- [ ] **Step 2: Write the pinning spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

# Characterization guard for the model-class refactor
# (docs/superpowers/specs/2026-07-11-query-model-classes-design.md): the
# generated description is embedded in every body-matched leaf cassette, so
# a full-column (default) instance must render it byte-identically to the
# fixtures captured before the refactor. If a description change is ever
# INTENDED, regenerate the fixtures (see the rails runner one-liner in the
# plan) and re-record the affected leaf cassettes in the same commit.
RSpec.describe "ReAct::Tools::Query description pinning" do
  ReAct::Tools::Query::Registry.model_keys.each do |key|
    it "renders the #{key} description byte-identically to its pinned fixture" do
      fixture = Rails.root.join("spec/fixtures/re_act/query_descriptions/#{key}.txt").read
      expect(ReAct::Tools::Query.new(models: [key]).description).to eq(fixture)
    end
  end
end
```

- [ ] **Step 3: Run it — must pass against the CURRENT code (characterization, not TDD-red)**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/query/description_pinning_spec.rb`
Expected: `5 examples, 0 failures`

- [ ] **Step 4: Commit**

```bash
rtk git add spec/fixtures/re_act/query_descriptions spec/domains/re_act/agents/tools/query/description_pinning_spec.rb
rtk git commit -m "✅ Pin query tool descriptions before registry refactor"
```

---

### Task 2: `Models::Base` — DSL, subsetting, entry emission

**Files:**
- Create: `app/domains/re_act/agents/tools/query/models/base.rb`
- Test: `spec/domains/re_act/agents/tools/query/models/base_spec.rb`

**Interfaces:**
- Consumes: nothing (pure Ruby)
- Produces: `Models::Base` with class DSL — scalar attributes via `Dry::Core::ClassAttributes` (`key "..."`, `backing Model`, `date_column :col`, `scope ->(rel) {}`, `preload %i[...]` — values, not blocks) plus hand-rolled accumulators `column(name, &extractor)` and `filter(name, **spec)`, and `column_names`; instance API `new(columns: <all>)` (raises `ArgumentError` on unknown), `#key → String`, `#columns → [String] (frozen)`, `#entry → Hash` with keys `:model, :date_column, :columns, :scope, :preload, :filters, :projection` — the exact shape `Spec`/`Runner` consume today. Task 5 (and the root-adoption plan) rely on `#key` and `#columns` being public readers.

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::Query::Models::Base do
  # A tiny concrete model keeps this spec independent of the real registry
  # models (they get their own equivalence coverage in Task 3).
  let(:model_class) do
    Class.new(described_class) do
      key "widgets"
      backing Customer::Record
      date_column :created_at
      scope ->(rel) { rel.all }
      preload %i[contacts]

      column(:code, &:code)
      column(:full_name, &:full_name)
      column(:phone, &:msisdn)

      filter "created_at", column: :created_at, kind: :date
    end
  end

  it "emits the Spec/Runner entry hash shape from its declarations" do
    entry = model_class.new.entry
    expect(entry[:model]).to eq(Customer::Record)
    expect(entry[:date_column]).to eq(:created_at)
    expect(entry[:columns]).to eq(%w[code full_name phone])
    expect(entry[:scope]).to respond_to(:call)
    expect(entry[:preload]).to eq([:contacts])
    expect(entry[:filters].keys).to eq(%w[created_at])
    expect(entry[:projection]).to respond_to(:call)
  end

  it "projects declared columns in declaration order with symbol keys" do
    customer = create(:customer_record, name: "Pat Doe")
    row      = model_class.new.entry[:projection].call(customer)
    expect(row.keys).to eq(%i[code full_name phone])
    expect(row[:full_name]).to eq("Pat Doe")
    expect(row[:phone]).to eq(customer.msisdn)
  end

  it "slices columns AND projection to a subset, preserving subset order" do
    instance = model_class.new(columns: %i[full_name code])
    entry    = instance.entry
    expect(entry[:columns]).to eq(%w[full_name code])
    row = entry[:projection].call(create(:customer_record))
    expect(row.keys).to eq(%i[full_name code])
    expect(row).not_to have_key(:phone)
  end

  it "raises ArgumentError at construction for an unknown column" do
    expect { model_class.new(columns: %i[code nope]) }
      .to raise_error(ArgumentError, /unknown column\(s\) for widgets: nope/)
  end

  it "exposes key and frozen columns as instance readers" do
    instance = model_class.new(columns: %i[code])
    expect(instance.key).to eq("widgets")
    expect(instance.columns).to eq(%w[code])
    expect(instance.columns).to be_frozen
  end
end
```

- [ ] **Step 2: Run to verify it fails**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/query/models/base_spec.rb`
Expected: FAIL — `NameError: uninitialized constant ReAct::Tools::Query::Models`

- [ ] **Step 3: Implement `Models::Base`**

```ruby
# frozen_string_literal: true

module ReAct
  module Tools
    class Query
      module Models
        # Declarative base for the query registry's models (design doc
        # 2026-07-11-query-model-classes-design.md). The class-level DSL
        # declares the backing AR model, columns (name → extractor),
        # filters, scope, and preloads ONCE; instances take an optional
        # columns: subset and emit the same entry hash Spec/Runner have
        # always consumed — CSV header, tool description, and projection
        # all derive from the one column map, so they cannot drift apart.
        # Scalar attributes ride Dry::Core::ClassAttributes (`defines`) —
        # values, not blocks: `scope ->(rel) { ... }`, `preload %i[...]` —
        # matching the lambda-as-value style of the hash this replaces.
        class Base
          extend Dry::Core::ClassAttributes

          defines :key, coerce: proc(&:to_s)
          defines :backing
          defines :date_column
          defines :scope
          defines :preload

          # Unset ClassAttributes read as Dry's TRUTHY Undefined — these
          # Base-level nil defaults inherit down so Runner's
          # `if entry[:preload]`-style checks behave for a model that
          # declares no scope/preload/date_column.
          date_column nil
          scope nil
          preload nil

          class << self
            def column(name, &extractor)
              columns[name.to_s] = extractor
            end

            def filter(name, **spec)
              filters[name.to_s] = spec
            end

            def columns = @columns ||= {}

            def filters = @filters ||= {}

            def column_names = columns.keys
          end

          attr_reader :columns

          def initialize(columns: self.class.column_names)
            requested = columns.map(&:to_s)
            unknown   = requested - self.class.column_names
            if unknown.any?
              raise ArgumentError,
                "unknown column(s) for #{self.class.key}: #{unknown.join(", ")}"
            end

            @columns = requested.freeze
          end

          def key = self.class.key

          # The exact hash shape Spec/Runner consume (formerly a
          # Registry::MODELS value); :columns/:projection are sliced to this
          # instance's subset.
          def entry
            @entry ||= {
              model: self.class.backing,
              date_column: self.class.date_column,
              columns: @columns,
              scope: self.class.scope,
              preload: self.class.preload,
              filters: self.class.filters,
              projection: projection
            }.freeze
          end

          private

          # Built by iterating @columns (not the class map) so a reordered
          # subset projects in the subset's order — row keys always align
          # with the CSV header.
          def projection
            selected = @columns.to_h { |name| [name.to_sym, self.class.columns.fetch(name)] }
            ->(record) { selected.transform_values { |extract| extract.call(record) } }
          end
        end
      end
    end
  end
end
```

- [ ] **Step 4: Run to verify it passes**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/query/models/base_spec.rb`
Expected: `5 examples, 0 failures`

- [ ] **Step 5: Rubocop + commit**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/agents/tools/query/models/base.rb spec/domains/re_act/agents/tools/query/models/base_spec.rb
rtk git add app/domains/re_act/agents/tools/query/models spec/domains/re_act/agents/tools/query/models
rtk git commit -m "✨ Query::Models::Base — declarative model DSL with column subsetting"
```

---

### Task 3: The five model classes, proven equivalent to the live registry

The old `Registry::MODELS` hash is still in place; each new class is asserted equivalent against it BEFORE the swap. Declaration order below is copied from the current hash — do not reorder anything.

**Files:**
- Create: `app/domains/re_act/agents/tools/query/models/sessions.rb`, `customers.rb`, `providers.rb`, `orders.rb`, `invoices.rb`
- Test (temporary, deleted in Task 4): `spec/domains/re_act/agents/tools/query/models/equivalence_spec.rb`

**Interfaces:**
- Consumes: `Models::Base` (Task 2); current `Registry.fetch(key)` hash entries
- Produces: `Models::Sessions|Customers|Providers|Orders|Invoices`, each `new.entry` interchangeable with today's `Registry.fetch(<key>)`

- [ ] **Step 1: Write the failing equivalence spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

# TEMPORARY (deleted in the Registry-swap task): proves each model class's
# entry is interchangeable with the hash entry it replaces, while both
# still exist side by side.
RSpec.describe "Query model class equivalence" do
  CLASSES = {
    "sessions" => -> { ReAct::Tools::Query::Models::Sessions },
    "customers" => -> { ReAct::Tools::Query::Models::Customers },
    "providers" => -> { ReAct::Tools::Query::Models::Providers },
    "orders" => -> { ReAct::Tools::Query::Models::Orders },
    "invoices" => -> { ReAct::Tools::Query::Models::Invoices }
  }.freeze

  FACTORIES = {
    "sessions" => [:calendar_event, :in_session_customer],
    "customers" => [:customer_record],
    "providers" => [:provider_profile],
    "orders" => [:commerce_order],
    "invoices" => [:commerce_invoice]
  }.freeze

  CLASSES.each do |key, klass|
    describe key do
      let(:old_entry) { ReAct::Tools::Query::Registry.fetch(key) }
      let(:new_entry) { klass.call.new.entry }

      it "matches the registry entry's static shape" do
        expect(new_entry[:model]).to eq(old_entry[:model])
        expect(new_entry[:date_column]).to eq(old_entry[:date_column])
        expect(new_entry[:columns]).to eq(old_entry[:columns])
        expect(new_entry[:preload]).to eq(old_entry[:preload])
        expect(new_entry[:scope].nil?).to eq(old_entry[:scope].nil?)
      end

      it "matches the registry entry's filters (keys, order, and specs minus lambdas)" do
        strip = ->(filters) { filters.transform_values { |f| f.except(:resolve_id, :conditions, :scope) } }
        expect(new_entry[:filters].keys).to eq(old_entry[:filters].keys)
        expect(strip.call(new_entry[:filters])).to eq(strip.call(old_entry[:filters]))
      end

      it "projects a record identically" do
        record = create(*FACTORIES.fetch(key))
        expect(new_entry[:projection].call(record)).to eq(old_entry[:projection].call(record))
      end
    end
  end
end
```

- [ ] **Step 2: Run to verify it fails**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/query/models/equivalence_spec.rb`
Expected: FAIL — `NameError: uninitialized constant ReAct::Tools::Query::Models::Sessions`

- [ ] **Step 3: Implement the five classes** (bodies transcribed from the current `registry.rb` — comments move with their code)

`app/domains/re_act/agents/tools/query/models/sessions.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Tools
    class Query
      module Models
        class Sessions < Base
          key "sessions"
          backing Calendar::Event
          date_column :starts_at
          # Only customer-bearing events with known owner types: keeps
          # provider-owned AND generic-line (Organization-owned) queue
          # sessions visible, excludes provider blocking/late-marker events.
          scope lambda { |rel|
            rel.where(owner_type: ["Provider::Profile", "Organization"])
              .where.not(customer_id: nil)
          }
          # Polymorphic associations — preload (not includes/eager_load) to
          # avoid an N+1 per row in the projection.
          preload %i[customer owner]

          column(:code, &:hashid)
          column(:customer_name, &:customer_full_name)
          column(:provider_code, &:pro_code)
          column(:service, &:service)
          column(:status, &:status)
          column(:starts_at) { |e| e.starts_at.iso8601 }
          column(:duration, &:duration)

          filter "status", column: :status, kind: :enum
          filter "starts_at", column: :starts_at, kind: :date
          filter "list_date", column: :list_date, kind: :date
          filter "provider",
            kind: :id,
            columns: %i[owner_type owner_id],
            resolve_id: ->(ref) { Resolvers.provider_ids(ref) },
            conditions: ->(ids) { {owner_type: "Provider::Profile", owner_id: ids} },
            not_found: "no provider found matching '%s'"
          filter "customer",
            kind: :id,
            columns: %i[customer_type customer_id],
            resolve_id: ->(ref) { Resolvers.customer_ids(ref) },
            conditions: ->(ids) { {customer_type: "Customer::Record", customer_id: ids} },
            not_found: "no customer found matching '%s'"
        end
      end
    end
  end
end
```

`app/domains/re_act/agents/tools/query/models/customers.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Tools
    class Query
      module Models
        class Customers < Base
          key "customers"
          backing Customer::Record
          date_column :created_at
          # Same visibility rule as Resolvers.customer_ids: identified
          # customers plus today's anonymous walk-ins.
          scope ->(rel) { rel.identified.or(rel.anonymous.today) }

          column(:code, &:code)
          column(:full_name, &:full_name)
          column(:phone, &:msisdn)
          column(:email, &:email)
          column(:patronage, &:patronage)
          column(:created_at) { |c| c.created_at.iso8601 }

          filter "created_at", column: :created_at, kind: :date
          filter "customer",
            kind: :id,
            columns: %i[id],
            resolve_id: ->(ref) { Resolvers.customer_ids(ref) },
            conditions: ->(ids) { {id: ids} },
            not_found: "no customer found matching '%s'"
        end
      end
    end
  end
end
```

`app/domains/re_act/agents/tools/query/models/providers.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Tools
    class Query
      module Models
        class Providers < Base
          key "providers"
          backing Provider::Profile
          # Scoped associations on Provider::Profile — batch the projection's
          # availability/next_free_at reads instead of two queries per row.
          preload %i[in_session_events todays_absences]

          # The projection's richer availability: off_today (an absence
          # marker for today) outranks busy — a provider marked off may
          # still have a stale in_session event. Reads only the preloaded
          # associations.
          def self.provider_availability(provider)
            return "off_today" if provider.todays_absences.any?

            provider.in_session_events.any? ? "busy" : "available"
          end

          column(:code, &:code)
          column(:full_name, &:full_name)
          column(:status, &:status)
          column(:availability) { |p| provider_availability(p) }
          # next_free_at mirrors the retired find_provider payload: the end
          # of the provider's current in_session event, nil when free now.
          column(:next_free_at) { |p| p.in_session_events.map(&:ends_at).min&.iso8601 }

          filter "status", column: :status, kind: :enum
          filter "provider",
            kind: :id,
            columns: %i[id],
            resolve_id: ->(ref) { Resolvers.provider_ids(ref) },
            conditions: ->(ids) { {id: ids} },
            not_found: "no provider found matching '%s'"
          # Richer than Provider::Profile#availability (busy/available):
          # also folds in today's absence markers (mark_provider_unavailable
          # writes a Calendar::Schedule absence), so a provider marked off
          # never reads as free. :virtual — computed from events/schedules,
          # not a column; the scope lambda rewrites the relation for the
          # validated value.
          filter "availability",
            kind: :virtual,
            values: %w[available busy off_today],
            hint: "busy = currently in session; off_today = marked absent/sick/on leave today",
            scope: lambda { |rel, value|
              in_session = Calendar::Event.status_in_session
                .where(owner_type: "Provider::Profile").select(:owner_id)
              off_today  = Calendar::Schedule
                .where(owner_type: "Provider::Profile")
                .where(title: Calendar::Schedule::ABSENCE_TITLES.values, starts_at: Date.current.all_day)
                .select(:owner_id)
              case value
              when "busy" then rel.where(id: in_session)
              when "off_today" then rel.where(id: off_today)
              else rel.where.not(id: in_session).where.not(id: off_today)
              end
            }
        end
      end
    end
  end
end
```

`app/domains/re_act/agents/tools/query/models/orders.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Tools
    class Query
      module Models
        class Orders < Base
          key "orders"
          backing Commerce::Order
          date_column :created_at
          # Polymorphic associations — preload (not includes/eager_load) to
          # avoid an N+1 per row in the projection.
          preload %i[customer attendant]

          column(:code, &:hashid)
          column(:receipt_number, &:receipt_number)
          column(:status, &:status)
          column(:total) { |o| o.total.format }
          column(:customer_name) { |o| o.customer.try(:full_name) }
          column(:attendant_code) { |o| o.attendant.try(:code) }
          column(:created_at) { |o| o.created_at.iso8601 }
          column(:completed_at) { |o| o.completed_at&.iso8601 }

          filter "status", column: :status, kind: :enum
          filter "customer",
            kind: :id,
            columns: %i[customer_type customer_id], # polymorphic on orders too
            resolve_id: ->(ref) { Resolvers.customer_ids(ref) },
            conditions: ->(ids) { {customer_type: "Customer::Record", customer_id: ids} },
            not_found: "no customer found matching '%s'"
          filter "provider",
            kind: :id,
            columns: %i[attendant_type attendant_id], # attendant IS the provider
            resolve_id: ->(ref) { Resolvers.provider_ids(ref) },
            conditions: ->(ids) { {attendant_type: "Provider::Profile", attendant_id: ids} },
            not_found: "no provider found matching '%s'"
        end
      end
    end
  end
end
```

`app/domains/re_act/agents/tools/query/models/invoices.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Tools
    class Query
      module Models
        class Invoices < Base
          key "invoices"
          backing Commerce::Invoice
          date_column :created_at
          preload %i[recipient]

          column(:code, &:hashid)
          column(:receipt_number, &:receipt_number)
          column(:status, &:status)
          column(:direction, &:direction)
          column(:total) { |i| i.total.format }
          column(:recipient) { |i| i.recipient.try(:full_name) }
          column(:created_at) { |i| i.created_at.iso8601 }

          filter "status", column: :status, kind: :enum
          filter "direction", column: :direction, kind: :enum
          filter "created_at", column: :created_at, kind: :date
          # recipient is polymorphic (Customer / Provider) — the two person
          # filters pin recipient_type accordingly, same as the analyze twin.
          filter "customer",
            kind: :id,
            columns: %i[recipient_type recipient_id],
            resolve_id: ->(ref) { Resolvers.customer_ids(ref) },
            conditions: ->(ids) { {recipient_type: "Customer::Record", recipient_id: ids} },
            not_found: "no customer found matching '%s'"
          filter "provider",
            kind: :id,
            columns: %i[recipient_type recipient_id],
            resolve_id: ->(ref) { Resolvers.provider_ids(ref) },
            conditions: ->(ids) { {recipient_type: "Provider::Profile", recipient_id: ids} },
            not_found: "no provider found matching '%s'"
        end
      end
    end
  end
end
```

- [ ] **Step 4: Run the equivalence spec**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/query/models/equivalence_spec.rb`
Expected: `15 examples, 0 failures`. If a projection example fails, the mismatch output shows exactly which column's extractor diverges from the hash version — fix the extractor, never the expectation.

- [ ] **Step 5: Rubocop + commit**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/agents/tools/query/models spec/domains/re_act/agents/tools/query/models/equivalence_spec.rb
rtk git add app/domains/re_act/agents/tools/query/models spec/domains/re_act/agents/tools/query/models
rtk git commit -m "✨ Five query model classes, proven equivalent to the registry hash"
```

---

### Task 4: Swap Registry to the classes; Query accepts instances

**Files:**
- Modify: `app/domains/re_act/agents/tools/query/registry.rb` (hash → class lookup)
- Modify: `app/domains/re_act/agents/tools/query.rb` (`initialize`, `description`, `schema`, `call`, `model_block`)
- Modify: `spec/domains/re_act/agents/tools/query/registry_spec.rb` (reshape entry access)
- Modify: `spec/domains/re_act/agents/tools/query_spec.rb` (instance acceptance + scoped-view tests)
- Delete: `spec/domains/re_act/agents/tools/query/models/equivalence_spec.rb` (tautological once Registry IS the classes)

**Interfaces:**
- Consumes: `Models::*` classes (Task 3)
- Produces: `Registry::MODELS → {String => Class}`, `Registry.fetch(key) → entry Hash (default instance) | nil`, `Registry.model_keys → [String]`; `Query.new(models: [<String or Models::Base instance>, ...])`, `Query#models → [Models::Base] (frozen)`. The root-adoption plan relies on `Query#models`, `Models::Base#key`, `Models::Base#columns`.

- [ ] **Step 1: Add the failing query_spec examples** (append inside the existing `describe "construction"` and `describe "#description"` blocks)

```ruby
  # in "construction"
    it "accepts Models::Base instances alongside string keys" do
      tool = described_class.new(
        models: ["sessions", ReAct::Tools::Query::Models::Customers.new(columns: %i[code full_name])]
      )
      expect(tool.models.map(&:key)).to eq(%w[sessions customers])
    end

  # in "#description"
    it "advertises only a scoped instance's columns" do
      scoped = described_class.new(
        models: [ReAct::Tools::Query::Models::Customers.new(columns: %i[code full_name])]
      )
      expect(scoped.description).to include("customers — columns: code, full_name;")
      expect(scoped.description).not_to include("phone")
      expect(scoped.description).not_to include("email")
    end
```

- [ ] **Step 2: Run to verify the new examples fail**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/query_spec.rb`
Expected: 2 failures — `NoMethodError: undefined method 'models'` (or `key`) on the new examples; all others pass.

- [ ] **Step 3: Rewrite `registry.rb`**

```ruby
# frozen_string_literal: true

module ReAct
  module Tools
    class Query
      # Model lookup for the query tool: string key → Models class. The
      # per-model definitions (columns, filters, scopes, projections) live
      # in query/models/*.rb; fetch returns a full-column default
      # instance's entry so every hash-shaped consumer keeps working.
      module Registry
        module_function

        MODELS = {
          "sessions" => Models::Sessions,
          "customers" => Models::Customers,
          "providers" => Models::Providers,
          "orders" => Models::Orders,
          "invoices" => Models::Invoices
        }.freeze

        def fetch(key) = MODELS[key.to_s]&.new&.entry

        def model_keys = MODELS.keys
      end
    end
  end
end
```

- [ ] **Step 4: Update `query.rb`** — replace `initialize`, `description`, `schema`, `call`, and `model_block` with:

```ruby
      attr_reader :models

      def initialize(models:)
        refs    = models.map { |m| m.is_a?(Models::Base) ? m : m.to_s }
        unknown = refs.grep(String).reject { |key| Registry::MODELS.key?(key) }
        raise ArgumentError, "unknown query model(s): #{unknown.join(", ")}" if unknown.any?

        @models = refs.map { |m| m.is_a?(String) ? Registry::MODELS.fetch(m).new : m }.freeze
        super()
      end

      def name = "query"

      def description
        @description ||= <<~DESC
          Read-only record listing (CSV output, capped rows). Never invents data.
          model: #{@models.map(&:key).join("|")}
          #{@models.map { |instance| model_block(instance) }.join("\n")}
        DESC
      end

      def schema
        model_param            = {type: :string, description: "one of: #{@models.map(&:key).join(", ")}"}
        model_param[:required] = true if @models.size > 1
        {
          model: model_param,
          filters: {type: :string, description: "JSON array of {col,op,value}"},
          date_range: {type: :string, description: "preset name or {from,to} JSON"},
          limit: {type: :integer, description: "row cap (capped server-side)"}
        }
      end

      # rubocop:disable Lint/UnusedMethodArgument
      def call(context:, model: nil, filters: nil, date_range: nil, limit: nil)
        key      = (model.presence || @models.first.key).to_s
        instance = @models.find { |m| m.key == key }
        unless instance
          return Failure[:tool_error,
            "model #{key.inspect} not available to this agent; available: #{@models.map(&:key).join(", ")}"]
        end

        entry  = instance.entry
        result = Spec.call(entry:, filters:, date_range:, limit:)
        return Failure[:tool_error, result.error[:detail]] if result.error

        Success(render_csv(entry[:columns], Runner.call(result.query)))
      rescue => e
        Rails.logger.warn("[ReAct::Tools::Query] #{e.class}: #{e.message}")
        Failure[:tool_error, "query failed: #{e.message}"]
      end
      # rubocop:enable Lint/UnusedMethodArgument

      private

      def model_block(instance)
        entry = instance.entry
        block = ["#{instance.key} — columns: #{entry[:columns].join(", ")};"]
        block << "  filters: #{entry[:filters].map { |col, fdef| filter_doc(entry, col, fdef) }.join(", ")}."
        if entry[:date_column]
          block << "  date_range presets: #{Spec::PRESETS.keys.join(", ")}, or {\"from\",\"to\"} JSON."
        end
        block.join("\n")
      end
```

(`filter_doc` and `render_csv` are unchanged — leave them as they are.)

- [ ] **Step 5: Reshape `registry_spec.rb`** — the assertions stay; only entry access changes. Concretely:
  - `it "fetches the sessions entry with the required shape"` and the customers/providers/invoices/orders examples: no change needed — `fetch` still returns the entry hash.
  - `it "exposes only name-or-code person filters — never raw ids"` and `it "only declares index-backed filter columns"` and the drift guard: change `described_class::MODELS.each do |key, entry|` / `each_value` loops to instantiate: `described_class::MODELS.each do |key, klass|` with `entry = klass.new.entry` as the first line of the block body.
  - `it "freezes the model table"`: unchanged (`MODELS` is still frozen).
  - Delete the temporary equivalence spec: `rtk proxy rm spec/domains/re_act/agents/tools/query/models/equivalence_spec.rb`

- [ ] **Step 6: Run the whole query family + agent specs + description pinning**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/query spec/domains/re_act/agents/tools/query_spec.rb spec/domains/re_act/agents`
Expected: 0 failures. The description-pinning spec passing here is the byte-identical proof.

- [ ] **Step 7: Replay the FULL integration suite untouched (zero re-record proof)**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/integration`
Expected: `40 examples, 0 failures`, and `rtk git status` shows NO changes under `spec/cassettes/`.

- [ ] **Step 8: Rubocop + commit**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/agents/tools/query.rb app/domains/re_act/agents/tools/query/registry.rb spec/domains/re_act/agents/tools/query/registry_spec.rb spec/domains/re_act/agents/tools/query_spec.rb
rtk git add -A app/domains/re_act/agents/tools spec/domains/re_act/agents/tools
rtk git commit -m "♻️ Registry delegates to query model classes; Query accepts scoped instances"
```

---

### Task 5: Docs + final sweep

**Files:**
- Modify: `app/domains/re_act/ARCHITECTURE.md` (query section)

**Interfaces:**
- Consumes: everything above
- Produces: documented refactor; clean tree

- [ ] **Step 1: Update ARCHITECTURE.md** — in the `## The query tool (records-listing)` section, after the sentence ending "an unknown model key raises at construction, and a call for a model outside the wired whitelist is a corrective tool_error, not a crash.", insert:

```markdown
Registry models are declarative classes (`query/models/*.rb`, DSL in
`query/models/base.rb`): columns are declared once as name→extractor pairs,
and the CSV header, tool description, and projection all derive from that
one map. An agent may adopt a **column-scoped view** by passing an instance
instead of a string — `Tools::Query.new(models:
[Query::Models::Customers.new(columns: %i[code full_name])])` — a
structural capability boundary: the tool description and CSV simply do not
contain the unselected columns. A description-pinning spec keeps
full-column instances byte-identical to the pre-refactor rendering, so
leaf cassettes never re-record for this change.
```

- [ ] **Step 2: Full non-integration ReAct tree + graphify**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act --exclude-pattern "integration/**/*"`
Expected: 1 failure only — the pre-existing `chat_job_spec.rb:75`.
Then: `graphify update .`

- [ ] **Step 3: Commit**

```bash
rtk git add app/domains/re_act/ARCHITECTURE.md
rtk git commit -m "📝 ARCHITECTURE.md: query model classes and column-scoped views"
```
