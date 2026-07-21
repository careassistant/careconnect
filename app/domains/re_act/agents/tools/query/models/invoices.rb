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
          # Recipient is polymorphic: Customer/Provider answer to full_name, but
          # Organization (recipient of GUARANTEE-/MANUAL- anchor invoices) only has name.
          column(:recipient) { |i| i.recipient.try(:full_name) || i.recipient.try(:name) }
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
