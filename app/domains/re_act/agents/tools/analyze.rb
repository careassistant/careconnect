# frozen_string_literal: true

require "csv"

module ReAct
  module Tools
    # Read-only, aggregation-only analytics scoped per agent to a whitelist of
    # Registry models — the aggregation twin of Tools::Query. Own registry
    # inside ReAct: zero Assistant::Analytics coupling. The description is
    # auto-generated from the registry (metrics with money marking, group_by
    # dimensions, filters with live enum values); person filters take names or
    # #-codes, never ids; output is CSV with a metadata footer. Records
    # listings belong to Tools::Query. See
    # docs/superpowers/specs/2026-07-10-react-analyze-aggregation-tool-design.md.
    class Analyze < Domain::Ports::Tool
      include Dry::Monads[:result]

      def initialize(models:)
        unknown = models - Registry.model_keys
        raise ArgumentError, "unknown analyze model(s): #{unknown.join(", ")}" if unknown.any?

        @models = models.map(&:to_s).freeze
        super()
      end

      def name = "analyze"

      def description
        @description ||= <<~DESC
          Read-only aggregation (counts/sums/averages as CSV, groups capped). Never invents numbers.
          Records listings are the query tool's job — this tool only aggregates.
          model: #{@models.join("|")}
          #{@models.map { |key| model_block(key) }.join("\n")}
        DESC
      end

      def schema
        model_param            = {type: :string, description: "one of: #{@models.join(", ")}"}
        model_param[:required] = true if @models.size > 1
        {
          model: model_param,
          metric: {type: :string, description: "aggregate alias; default count"},
          group_by: {type: :string, description: "dimension to group by"},
          filters: {type: :string, description: "JSON array of {col,op,value}"},
          date_range: {
            type: :string_or_hash,
            description: "preset name, or an explicit {from,to} range " \
                         "(JSON string or object)"
          },
          order: {type: :string, description: '"value desc" or "value asc"'},
          limit: {type: :integer, description: "group cap (capped server-side)"}
        }
      end

      # rubocop:disable Lint/UnusedMethodArgument, Metrics/ParameterLists
      def call(context:, model: nil, metric: nil, group_by: nil, filters: nil, date_range: nil,
               order: nil, limit: nil)
        key = model.presence || @models.first
        unless @models.include?(key.to_s)
          return Failure[:tool_error,
            "model #{key.to_s.inspect} not available to this agent; available: #{@models.join(", ")}"]
        end

        entry  = Registry.fetch(key)
        result = Spec.call(entry:, metric:, group_by:, filters:, date_range:, order:, limit:)
        return Failure[:tool_error, result.error[:detail]] if result.error

        Success(render_csv(Runner.call(result.query)))
      rescue => e
        Rails.logger.warn("[ReAct::Tools::Analyze] #{e.class}: #{e.message}")
        Failure[:tool_error, "analyze failed: #{e.message}"]
      end
      # rubocop:enable Lint/UnusedMethodArgument, Metrics/ParameterLists

      private

      def model_block(key)
        entry   = Registry.fetch(key)
        metrics = entry[:aggregates].keys.map do |a|
          entry[:money].include?(a) ? "#{a} (money)" : a
        end
        block   = ["#{key} — metrics: #{metrics.join(", ")};"]
        block << "  group_by: #{entry[:groups].keys.join(", ")};"
        block << "  filters: #{entry[:filters].map { |col, fdef| filter_doc(entry, col, fdef) }.join(", ")}."
        block << "  date_range presets: #{Spec::PRESETS.keys.join(", ")}, or {\"from\",\"to\"} JSON."
        block.join("\n")
      end

      def filter_doc(entry, col, fdef)
        case fdef[:kind]
        when :enum
          values = entry[:model].defined_enums[fdef[:column].to_s]&.keys || []
          "#{col} (eq/in: #{values.join("|")})"
        when :date
          "#{col} (date: #{Spec::DATE_OPS.join("/")})"
        when :id
          "#{col} (eq; #{col.tr("_", " ")} name or code)"
        end
      end

      def render_csv(result)
        return "no groups. recorded_at #{result[:recorded_at]}" if result[:groups].empty?

        result[:group_key] ? grouped_csv(result) : ungrouped_csv(result)
      end

      def ungrouped_csv(result)
        value = result[:groups].first.last
        "#{result[:metric]}\n#{value}\n# metric #{result[:metric]}, recorded_at #{result[:recorded_at]}"
      end

      def grouped_csv(result)
        csv     = CSV.generate do |out|
          out << [result[:group_key], result[:metric]]
          result[:groups].each { |row| out << row }
        end
        count   = result[:groups].size
        footer  = "# metric #{result[:metric]} grouped by #{result[:group_key]} " \
                  "(#{count} #{count == 1 ? "group" : "groups"})"
        footer += " (more groups exist — narrow filters or raise limit)" if result[:truncated]
        "#{csv}#{footer}, recorded_at #{result[:recorded_at]}"
      end
    end
  end
end
