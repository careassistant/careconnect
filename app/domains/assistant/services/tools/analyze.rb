# frozen_string_literal: true

module Assistant
  module Tools
    # Read-only analytics query builder. The model supplies a structured spec;
    # Analytics::Spec validates it against the whitelist and Analytics::Query
    # executes it. Never writes. See Assistant::Analytics::Registry for the
    # queryable models and their allowed metrics/groups/filters.
    class Analyze < Base
      description <<~DESC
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
        On a bad spec it returns {error:"invalid_query", detail}. Never invent numbers.
      DESC

      param :model,
        type: :string,
        required: true,
        desc: "orders|invoices|cashiers|sessions|customers|providers|services|products"
      param :mode,
        type: :string,
        required: false,
        desc: "aggregate (default) or records"
      param :metric,
        type: :string,
        required: false,
        desc: "aggregate alias; default count"
      param :group_by,
        type: :string,
        required: false,
        desc: "dimension to group by"
      param :filters,
        type: :string,
        required: false,
        desc: "JSON array of {col,op,value}"
      param :date_range,
        type: :string,
        required: false,
        desc: "preset name or {from,to} JSON"
      param :order,
        type: :string,
        required: false,
        desc: '"value desc" or "value asc"'
      param :limit,
        type: :integer,
        required: false,
        desc: "row/group cap"

      def self.read?  = true
      def self.write? = false

      # rubocop:disable Metrics/ParameterLists
      def execute(model:, mode: "aggregate", metric: nil, group_by: nil,
                  filters: nil, date_range: nil, order: nil, limit: nil)
        result = Analytics::Spec.call(
          model: model,
          mode: mode,
          metric: metric,
          group_by: group_by,
          filters: filters,
          date_range: date_range,
          order: order,
          limit: limit
        )
        return {error: :invalid_query, detail: result.error[:detail]} if result.error

        Analytics::Query.call(result.query)
      rescue => e
        Rails.logger.warn("[Assistant::Tools::Analyze] #{e.class}: #{e.message}")
        {error: :query_failed, detail: e.message}
      end
      # rubocop:enable Metrics/ParameterLists
    end
  end
end
