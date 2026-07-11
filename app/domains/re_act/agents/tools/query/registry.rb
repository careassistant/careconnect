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
