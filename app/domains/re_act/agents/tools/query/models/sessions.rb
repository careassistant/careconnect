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
