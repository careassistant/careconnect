# frozen_string_literal: true

module ReAct
  module Tools
    class Analyze < Domain::Ports::Tool
      include Dry::Monads[:result]

      def name = "analyze"

      def description
        <<~DESC
          Read-only analytics over: orders, invoices, cashiers, sessions, customers,
          providers, services, products. Supply a structured query.
          - model: one of the names above (required).
          - mode: "aggregate" (default) for counts/sums/buckets, or "records" for a capped list.
          - metric: "count" (default), or "<alias>" e.g. orders:"revenue"/"avg_total",
            invoices:"total", sessions:"avg_duration".
          - group_by: a dimension, e.g. orders:"status"/"day"/"hour"/"attendant"/"service"/"product".
          - filters: JSON array, e.g. '[{"col":"status","op":"eq","value":"completed"}]'.
          - date_range: a preset ("today","yesterday","this_week","last_week","this_month",
            "last_month","last_7_days","last_30_days") or '{"from":"YYYY-MM-DD","to":"YYYY-MM-DD"}'.
            Not supported for providers/services/products.
          - order: "value desc" | "value asc". limit: capped server-side.
          On a bad spec it returns an error observation. Never invent numbers.
        DESC
      end

      def schema
        {
          model: {
            type: :string,
            description: "orders|invoices|cashiers|sessions|customers|providers|services|products",
            required: true
          },
          mode: {type: :string, description: "aggregate (default) or records"},
          metric: {type: :string, description: "aggregate alias; default count"},
          group_by: {type: :string, description: "dimension to group by"},
          filters: {type: :string, description: "JSON array of {col,op,value}"},
          date_range: {type: :string, description: "preset name or {from,to} JSON"},
          order: {type: :string, description: '"value desc" or "value asc"'},
          limit: {type: :integer, description: "row/group cap"}
        }
      end

      # rubocop:disable Lint/UnusedMethodArgument, Metrics/ParameterLists
      def call(context:, model:, mode: "aggregate", metric: nil, group_by: nil, filters: nil, date_range: nil,
               order: nil, limit: nil)
        result = Assistant::Analytics::Spec.call(
          model:,
          mode:,
          metric:,
          group_by:,
          filters:,
          date_range:,
          order:,
          limit:
        )
        return Failure[:tool_error, result.error[:detail]] if result.error

        Success(Assistant::Analytics::Query.call(result.query))
      rescue => e
        Rails.logger.warn("[ReAct::Tools::Analyze] #{e.class}: #{e.message}")
        Failure[:tool_error, "analytics query failed: #{e.message}"]
      end
      # rubocop:enable Lint/UnusedMethodArgument, Metrics/ParameterLists
    end
  end
end
