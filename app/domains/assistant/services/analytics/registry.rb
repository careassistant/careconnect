# frozen_string_literal: true

module Assistant
  module Analytics
    # Per-model whitelist. Pure data — no execution. Every column referenced in
    # :filters is index-backed (asserted by registry_spec). Models without an
    # indexed date column have date_column: nil and no :time groups.
    module Registry
      module_function

      PATRONAGE_SQL = "CASE WHEN email IS NULL AND msisdn IS NULL THEN 'walkin' ELSE 'regular' END"

      PROVIDER_RESOLVER = ->(ids) { Provider::Profile.where(id: ids.compact).index_by(&:id) }
      PROVIDER_LABEL    = ->(rec) { rec&.code || "—" }

      MODELS = {
        "orders" => {
          model: Commerce::Order,
          date_column: :created_at,
          aggregates: {
            "count" => [:count, nil],
            "revenue" => [:sum, :total_cents],
            "avg_total" => [:average, :total_cents]
          },
          money: %w[revenue avg_total],
          groups: {
            "status" => {type: :column, sql: "status"},
            "day" => {type: :time, unit: :day},
            "hour" => {type: :time, unit: :hour},
            "attendant" => {type: :belongs_to, fk: "attendant_id", resolve: PROVIDER_RESOLVER, label: PROVIDER_LABEL},
            "service" => {type: :line_item, item_type: "Catalog::Service"},
            "product" => {type: :line_item, item_type: "Catalog::Product"}
          },
          filters: {
            "status" => {column: :status, kind: :enum},
            "created_at" => {column: :created_at, kind: :date},
            "attendant_id" => {column: :attendant_id, kind: :id},
            "customer_id" => {column: :customer_id, kind: :id},
            "cashier_id" => {column: :cashier_id, kind: :id}
          },
          projection: lambda { |o|
            {
              code: o.hashid,
              receipt_number: o.receipt_number,
              status: o.status,
              total: o.total.format,
              customer_name: o.customer.try(:full_name),
              attendant_code: o.attendant.try(:code),
              created_at: o.created_at.iso8601,
              completed_at: o.completed_at&.iso8601
            }
          }
        },
        "invoices" => {
          model: Commerce::Invoice,
          date_column: :created_at,
          aggregates: {
            "count" => [:count, nil],
            "total" => [:sum, :total_cents]
          },
          money: %w[total],
          groups: {
            "status" => {type: :column, sql: "status"},
            "direction" => {type: :column, sql: "direction"},
            "day" => {type: :time, unit: :day}
          },
          filters: {
            "status" => {column: :status, kind: :enum},
            "direction" => {column: :direction, kind: :enum},
            "created_at" => {column: :created_at, kind: :date},
            "recipient_id" => {column: :recipient_id, kind: :id},
            "cashier_id" => {column: :cashier_id, kind: :id}
          },
          projection: lambda { |i|
            {
              code: i.hashid,
              receipt_number: i.receipt_number,
              status: i.status,
              direction: i.direction,
              total: i.total.format,
              # Organization recipients (anchor invoices) have name, not full_name.
              recipient_name: i.recipient.try(:full_name) || i.recipient.try(:name)
            }
          }
        },
        "cashiers" => {
          model: Commerce::Cashier,
          date_column: :created_at,
          aggregates: {"count" => [:count, nil]},
          money: [],
          groups: {
            "state" => {type: :column, sql: "state"},
            "day" => {type: :time, unit: :day}
          },
          filters: {
            "state" => {column: :state, kind: :enum},
            "created_at" => {column: :created_at, kind: :date},
            "account_id" => {column: :account_id, kind: :id}
          },
          projection: lambda { |c|
            {
              code: c.hashid,
              name: c.name,
              state: c.state,
              opening_cash: c.opening_cash.format,
              orders_total: c.orders_total.format,
              invoices_total: c.invoices_total.format,
              opened_at: c.opened_at&.iso8601
            }
          }
        },
        "sessions" => {
          model: Calendar::Event,
          date_column: :starts_at,
          aggregates: {
            "count" => [:count, nil],
            "avg_duration" => [:average, :duration]
          },
          money: [],
          groups: {
            "status" => {type: :column, sql: "status"},
            "day" => {type: :time, unit: :day},
            "hour" => {type: :time, unit: :hour},
            "provider" => {type: :belongs_to, fk: "owner_id", resolve: PROVIDER_RESOLVER, label: PROVIDER_LABEL}
          },
          filters: {
            "status" => {column: :status, kind: :enum},
            "starts_at" => {column: :starts_at, kind: :date},
            "list_date" => {column: :list_date, kind: :date},
            "owner_id" => {column: :owner_id, kind: :id},
            "customer_id" => {column: :customer_id, kind: :id}
          },
          projection: lambda { |e|
            {
              code: e.hashid,
              customer_name: e.customer_full_name,
              provider_code: e.pro_code,
              status: e.status,
              starts_at: e.starts_at.iso8601,
              duration: e.duration
            }
          }
        },
        "customers" => {
          model: Customer::Record,
          date_column: :created_at,
          aggregates: {"count" => [:count, nil]},
          money: [],
          groups: {
            "day" => {type: :time, unit: :day},
            "patronage" => {type: :column, sql: PATRONAGE_SQL}
          },
          filters: {
            "created_at" => {column: :created_at, kind: :date},
            "email" => {column: :email, kind: :presence},
            "msisdn" => {column: :msisdn, kind: :presence}
          },
          projection: lambda { |c|
            {
              code: c.code,
              full_name: c.full_name,
              patronage: c.patronage,
              created_at: c.created_at.iso8601
            }
          }
        },
        "providers" => {
          model: Provider::Profile,
          date_column: nil,
          aggregates: {"count" => [:count, nil]},
          money: [],
          groups: {"status" => {type: :column, sql: "status"}},
          filters: {"status" => {column: :status, kind: :enum}},
          projection: lambda { |p|
            {code: p.code, full_name: p.full_name, status: p.status, availability: p.availability}
          }
        },
        "services" => {
          model: Catalog::Service,
          date_column: nil,
          aggregates: {"count" => [:count, nil]},
          money: [],
          groups: {"status" => {type: :column, sql: "status"}},
          filters: {"status" => {column: :status, kind: :enum}},
          projection: lambda { |s|
            {code: s.code, name: s.name, price: s.price.format, status: s.status}
          }
        },
        "products" => {
          model: Catalog::Product,
          date_column: nil,
          aggregates: {"count" => [:count, nil]},
          money: [],
          groups: {"status" => {type: :column, sql: "status"}},
          filters: {"status" => {column: :status, kind: :enum}},
          projection: lambda { |p|
            {code: p.hashid, name: p.name, price: p.price.format, status: p.status}
          }
        }
      }.freeze

      def fetch(key) = MODELS[key.to_s]

      def model_keys = MODELS.keys
    end
  end
end
