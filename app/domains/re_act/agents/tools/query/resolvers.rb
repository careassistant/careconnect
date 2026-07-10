# frozen_string_literal: true

module ReAct
  module Tools
    class Query
      # Resolves a person reference (name or code) to internal ids for the
      # registry's :id filters: hybrid name search ∪ code lookup, deduped
      # (the same resolution the retired find_customer/find_provider tools
      # used). A name may legitimately match several people — the filter
      # becomes an IN over all of them (fuzzy list semantics, not a point
      # lookup). hybrid_search is bounded (BM25 needs a real match, the
      # vector arm has a distance ceiling), so garbage resolves to [].
      module Resolvers
        module_function

        NAME_MATCH_LIMIT = 8

        def customer_ids(ref)
          scope    = Customer::Record.identified.or(Customer::Record.anonymous.today)
          matches  = scope.hybrid_search(ref, match: "name", limit: NAME_MATCH_LIMIT).to_a
          matches += Array(customer_by_code(scope, ref))
          matches.compact.map(&:id).uniq
        end

        def provider_ids(ref)
          matches  = Provider::Profile.hybrid_search(ref, match: "name", limit: NAME_MATCH_LIMIT).to_a
          matches += Array(Provider::Profile.find_by(code: ref))
          matches.compact.map(&:id).uniq
        end

        def customer_by_code(scope, code)
          scope.find_by_hashid(code, skip_invalid: true)
        rescue ActiveRecord::RecordNotFound
          nil
        end
        private_class_method :customer_by_code
      end
    end
  end
end
