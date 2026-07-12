# frozen_string_literal: true

module ReAct
  module Tools
    class Query
      # Executes a Spec::Validated query as a read-only AR relation and
      # projects the rows. Never persists. The registry entry's :scope is
      # applied first when declared (default scope — e.g. sessions excludes
      # customer-less blocking/marker events). Deterministic newest-first
      # order (date column when the entry has one, primary key otherwise)
      # so the record cap keeps the most recent rows, not an arbitrary
      # slice.
      module Runner
        module_function

        def call(validated)
          entry = validated.entry
          rel   = entry[:model].all
          rel   = entry[:scope].call(rel) if entry[:scope]
          rel   = rel.preload(*entry[:preload]) if entry[:preload]
          rel   = rel.where(entry[:date_column] => validated.date_range) if validated.date_range

          validated.filters.each { |f| rel = apply_filter(rel, f) }

          rel  = rel.order(entry[:date_column] || entry[:model].primary_key => :desc)
          rows = rel.limit(validated.limit + 1).to_a

          {
            rows: rows.first(validated.limit).map { |r| entry[:projection].call(r) },
            truncated: rows.size > validated.limit,
            recorded_at: Time.current.iso8601
          }
        end

        def apply_filter(rel, filter)
          # Virtual filters (computed attributes) rewrite the relation
          # through the registry's scope lambda.
          return filter[:scope].call(rel, filter[:value]) if filter[:scope]
          # Person filters arrive pre-resolved by Spec as concrete conditions.
          return rel.where(filter[:conditions]) if filter[:conditions]

          column = filter[:def][:column]
          arel   = rel.klass.arel_table[column]
          case filter[:op]
          when "eq" then rel.where(column => filter[:value])
          when "in" then rel.where(column => Array(filter[:value]))
          when "gt" then rel.where(arel.gt(filter[:value]))
          when "lt" then rel.where(arel.lt(filter[:value]))
          when "gte" then rel.where(arel.gteq(filter[:value]))
          when "lte" then rel.where(arel.lteq(filter[:value]))
          when "between" then rel.where(column => Range.new(*Array(filter[:value]).first(2)))
          end
        end
        private_class_method :apply_filter
      end
    end
  end
end
