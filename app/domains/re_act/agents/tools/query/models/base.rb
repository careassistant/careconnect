# frozen_string_literal: true

module ReAct
  module Tools
    class Query
      module Models
        # Declarative base for the query registry's models (design doc
        # 2026-07-11-query-model-classes-design.md). The class-level DSL
        # declares the backing AR model, columns (name → extractor),
        # filters, scope, and preloads ONCE; instances take an optional
        # columns: subset and emit the same entry hash Spec/Runner have
        # always consumed — CSV header, tool description, and projection
        # all derive from the one column map, so they cannot drift apart.
        # Scalar attributes ride Dry::Core::ClassAttributes (`defines`) —
        # values, not blocks: `scope ->(rel) { ... }`, `preload %i[...]` —
        # matching the lambda-as-value style of the hash this replaces.
        class Base
          extend Dry::Core::ClassAttributes

          attr_reader :columns

          defines :key, coerce: proc(&:to_s)
          defines :backing
          defines :date_column
          defines :scope
          defines :preload

          # Unset ClassAttributes read as Dry's TRUTHY Undefined — these
          # Base-level nil defaults inherit down so Runner's
          # `if entry[:preload]`-style checks behave for a model that
          # declares no scope/preload/date_column.
          date_column nil
          scope nil
          preload nil

          class << self
            def column(name, &extractor)
              columns[name.to_s] = extractor
            end

            def filter(name, **spec)
              filters[name.to_s] = spec
            end

            def columns = @columns ||= {}

            def filters = @filters ||= {}

            def column_names = columns.keys
          end

          def initialize(columns: self.class.column_names)
            requested = columns.map(&:to_s)
            unknown   = requested - self.class.column_names
            if unknown.any?
              raise ArgumentError,
                "unknown column(s) for #{self.class.key}: #{unknown.join(", ")}"
            end

            @columns = requested.freeze
          end

          def key = self.class.key

          # The exact hash shape Spec/Runner consume (formerly a
          # Registry::MODELS value); :columns/:projection are sliced to this
          # instance's subset.
          def entry
            @entry ||= {
              model: self.class.backing,
              date_column: self.class.date_column,
              columns: @columns,
              scope: self.class.scope,
              preload: self.class.preload,
              filters: self.class.filters,
              projection: projection
            }.freeze
          end

          private

          # Built by iterating @columns (not the class map) so a reordered
          # subset projects in the subset's order — row keys always align
          # with the CSV header.
          def projection
            selected = @columns.to_h { |name| [name.to_sym, self.class.columns.fetch(name)] }
            ->(record) { selected.transform_values { |extract| extract.call(record) } }
          end
        end
      end
    end
  end
end
