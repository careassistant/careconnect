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
