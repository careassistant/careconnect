# frozen_string_literal: true

module ReAct
  module Tools
    class Analyze
      # Per-model whitelist for the analyze tool. Pure data — no execution, no
      # Assistant::Analytics reference. Aggregate values are [function, column];
      # a String column is a SQL expression the Runner wraps in Arel.sql.
      # Person filters are :id kinds resolved through the records twin's
      # Resolvers — agents deal exclusively in names and #-codes, never ids.
      # belongs_to groups carry a :pin because every grouped FK here is
      # polymorphic — grouping the raw id across owner/attendant types would
      # mislabel rows. :scope is an optional default scope the Runner applies
      # first when present.
      module Registry
        module_function

        PATRONAGE_SQL    = "CASE WHEN email IS NULL AND msisdn IS NULL THEN 'walkin' ELSE 'regular' END"
        AVG_DURATION_SQL = "EXTRACT(EPOCH FROM (ends_at - starts_at))"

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
              "provider" => {
                type: :belongs_to,
                fk: :attendant_id,
                pin: {attendant_type: "Provider::Profile"},
                resolve: PROVIDER_RESOLVER,
                label: PROVIDER_LABEL
              },
              "service" => {type: :line_item, item_type: "Catalog::Service"},
              "product" => {type: :line_item, item_type: "Catalog::Product"}
            },
            filters: {
              "status" => {column: :status, kind: :enum},
              "created_at" => {column: :created_at, kind: :date},
              "customer" => {
                kind: :id,
                columns: %i[customer_type customer_id],
                resolve_id: ->(ref) { Query::Resolvers.customer_ids(ref) },
                conditions: ->(ids) { {customer_type: "Customer::Record", customer_id: ids} },
                not_found: "no customer found matching '%s'"
              },
              "provider" => {
                kind: :id,
                columns: %i[attendant_type attendant_id],
                resolve_id: ->(ref) { Query::Resolvers.provider_ids(ref) },
                conditions: ->(ids) { {attendant_type: "Provider::Profile", attendant_id: ids} },
                not_found: "no provider found matching '%s'"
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
              # recipient is polymorphic (Customer / Provider) — the two person
              # filters pin recipient_type accordingly.
              "customer" => {
                kind: :id,
                columns: %i[recipient_type recipient_id],
                resolve_id: ->(ref) { Query::Resolvers.customer_ids(ref) },
                conditions: ->(ids) { {recipient_type: "Customer::Record", recipient_id: ids} },
                not_found: "no customer found matching '%s'"
              },
              "provider" => {
                kind: :id,
                columns: %i[recipient_type recipient_id],
                resolve_id: ->(ref) { Query::Resolvers.provider_ids(ref) },
                conditions: ->(ids) { {recipient_type: "Provider::Profile", recipient_id: ids} },
                not_found: "no provider found matching '%s'"
              }
            }
          },
          "sessions" => {
            model: Calendar::Event,
            date_column: :starts_at,
            # Same visibility rule as the records twin: only customer-bearing
            # events with known owner types — blocking/marker events never
            # inflate counts or avg_duration.
            scope: lambda { |rel|
              rel.where(owner_type: ["Provider::Profile", "Organization"])
                .where.not(customer_id: nil)
            },
            aggregates: {
              "count" => [:count, nil],
              "avg_duration" => [:average, AVG_DURATION_SQL]
            },
            money: [],
            groups: {
              "status" => {type: :column, sql: "status"},
              "day" => {type: :time, unit: :day},
              "hour" => {type: :time, unit: :hour},
              # Pin required: the scope admits Organization-owned (generic
              # queue) sessions whose owner_id would otherwise collide with
              # provider ids.
              "provider" => {
                type: :belongs_to,
                fk: :owner_id,
                pin: {owner_type: "Provider::Profile"},
                resolve: PROVIDER_RESOLVER,
                label: PROVIDER_LABEL
              }
            },
            filters: {
              "status" => {column: :status, kind: :enum},
              "starts_at" => {column: :starts_at, kind: :date},
              "list_date" => {column: :list_date, kind: :date},
              "provider" => {
                kind: :id,
                columns: %i[owner_type owner_id],
                resolve_id: ->(ref) { Query::Resolvers.provider_ids(ref) },
                conditions: ->(ids) { {owner_type: "Provider::Profile", owner_id: ids} },
                not_found: "no provider found matching '%s'"
              },
              "customer" => {
                kind: :id,
                columns: %i[customer_type customer_id],
                resolve_id: ->(ref) { Query::Resolvers.customer_ids(ref) },
                conditions: ->(ids) { {customer_type: "Customer::Record", customer_id: ids} },
                not_found: "no customer found matching '%s'"
              }
            }
          },
          "customers" => {
            model: Customer::Record,
            date_column: :created_at,
            # Deliberately UNSCOPED (unlike the records twin): aggregate
            # history must count anonymous walk-ins from past days — the
            # patronage group and "new customers by day" would undercount
            # otherwise.
            aggregates: {"count" => [:count, nil]},
            money: [],
            groups: {
              "day" => {type: :time, unit: :day},
              "patronage" => {type: :column, sql: PATRONAGE_SQL}
            },
            filters: {
              "created_at" => {column: :created_at, kind: :date}
            }
          }
        }.freeze

        def fetch(key) = MODELS[key.to_s]

        def model_keys = MODELS.keys
      end
    end
  end
end
