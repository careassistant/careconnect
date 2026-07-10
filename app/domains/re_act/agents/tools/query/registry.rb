# frozen_string_literal: true

module ReAct
  module Tools
    class Query
      # Per-model whitelist for the query tool. Pure data — no execution, no
      # Assistant::Analytics reference. Every filter-backing column is
      # index-backed (asserted by registry_spec). :columns is the static
      # output contract: rendered into the tool description AND used as the
      # CSV header; a drift guard asserts it matches the projection's keys.
      # Agents deal exclusively in names and #-codes, so person filters are
      # :id kinds resolved through Resolvers — never raw ids. :scope is an
      # optional default scope the Runner applies when present.
      module Registry
        module_function

        MODELS = {
          "sessions" => {
            model: Calendar::Event,
            date_column: :starts_at,
            columns: %w[code customer_name provider_code service status starts_at duration],
            # Only customer-bearing events with known owner types: keeps
            # provider-owned AND generic-line (Organization-owned) queue
            # sessions visible, excludes provider blocking/late-marker events.
            scope: lambda { |rel|
              rel.where(owner_type: ["Provider::Profile", "Organization"])
                .where.not(customer_id: nil)
            },
            # Polymorphic associations — preload (not includes/eager_load) to
            # avoid an N+1 per row in the projection below.
            preload: %i[customer owner],
            filters: {
              "status" => {column: :status, kind: :enum},
              "starts_at" => {column: :starts_at, kind: :date},
              "list_date" => {column: :list_date, kind: :date},
              "provider" => {
                kind: :id,
                columns: %i[owner_type owner_id],
                resolve_id: ->(ref) { Resolvers.provider_ids(ref) },
                conditions: ->(ids) { {owner_type: "Provider::Profile", owner_id: ids} },
                not_found: "no provider found matching '%s'"
              },
              "customer" => {
                kind: :id,
                columns: %i[customer_type customer_id],
                resolve_id: ->(ref) { Resolvers.customer_ids(ref) },
                conditions: ->(ids) { {customer_type: "Customer::Record", customer_id: ids} },
                not_found: "no customer found matching '%s'"
              }
            },
            projection: lambda { |e|
              {
                code: e.hashid,
                customer_name: e.customer_full_name,
                provider_code: e.pro_code,
                service: e.service,
                status: e.status,
                starts_at: e.starts_at.iso8601,
                duration: e.duration
              }
            }
          },
          "customers" => {
            model: Customer::Record,
            date_column: :created_at,
            columns: %w[code full_name phone email patronage created_at],
            # Same visibility rule as Resolvers.customer_ids: identified
            # customers plus today's anonymous walk-ins.
            scope: ->(rel) { rel.identified.or(rel.anonymous.today) },
            filters: {
              "created_at" => {column: :created_at, kind: :date},
              "customer" => {
                kind: :id,
                columns: %i[id],
                resolve_id: ->(ref) { Resolvers.customer_ids(ref) },
                conditions: ->(ids) { {id: ids} },
                not_found: "no customer found matching '%s'"
              }
            },
            projection: lambda { |c|
              {
                code: c.code,
                full_name: c.full_name,
                phone: c.msisdn,
                email: c.email,
                patronage: c.patronage,
                created_at: c.created_at.iso8601
              }
            }
          },
          "providers" => {
            model: Provider::Profile,
            date_column: nil,
            columns: %w[code full_name status availability next_free_at],
            filters: {
              "status" => {column: :status, kind: :enum},
              "provider" => {
                kind: :id,
                columns: %i[id],
                resolve_id: ->(ref) { Resolvers.provider_ids(ref) },
                conditions: ->(ids) { {id: ids} },
                not_found: "no provider found matching '%s'"
              },
              # Mirrors Provider::Profile#availability: busy == owns an
              # in_session calendar event right now. :virtual — computed
              # from events, not a column; the scope lambda rewrites the
              # relation for the validated value.
              "availability" => {
                kind: :virtual,
                values: %w[available busy],
                hint: "busy = currently in session",
                scope: lambda { |rel, value|
                  in_session = Calendar::Event.status_in_session
                    .where(owner_type: "Provider::Profile").select(:owner_id)
                  value == "busy" ? rel.where(id: in_session) : rel.where.not(id: in_session)
                }
              }
            },
            # next_free_at mirrors the retired find_provider payload: the end
            # of the provider's current in_session event, nil when free now.
            projection: lambda { |p|
              {
                code: p.code,
                full_name: p.full_name,
                status: p.status,
                availability: p.availability,
                next_free_at: p.bookings.status_in_session.order(:ends_at).first&.ends_at&.iso8601
              }
            }
          },
          "orders" => {
            model: Commerce::Order,
            date_column: :created_at,
            columns: %w[code receipt_number status total customer_name attendant_code created_at completed_at],
            # Polymorphic associations — preload (not includes/eager_load) to
            # avoid an N+1 per row in the projection below.
            preload: %i[customer attendant],
            filters: {
              "status" => {column: :status, kind: :enum},
              "customer" => {
                kind: :id,
                columns: %i[customer_type customer_id], # polymorphic on orders too
                resolve_id: ->(ref) { Resolvers.customer_ids(ref) },
                conditions: ->(ids) { {customer_type: "Customer::Record", customer_id: ids} },
                not_found: "no customer found matching '%s'"
              },
              "provider" => {
                kind: :id,
                columns: %i[attendant_type attendant_id], # attendant IS the provider
                resolve_id: ->(ref) { Resolvers.provider_ids(ref) },
                conditions: ->(ids) { {attendant_type: "Provider::Profile", attendant_id: ids} },
                not_found: "no provider found matching '%s'"
              }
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
          }
        }.freeze

        def fetch(key) = MODELS[key.to_s]

        def model_keys = MODELS.keys
      end
    end
  end
end
