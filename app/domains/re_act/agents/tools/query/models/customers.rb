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
