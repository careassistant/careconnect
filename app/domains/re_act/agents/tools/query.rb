# frozen_string_literal: true

require "csv"

module ReAct
  module Tools
    # Read-only, records-only listing tool scoped per agent to a whitelist of
    # Registry models. The description is auto-generated from the registry
    # (output columns, filter columns, live enum values) so the contract
    # travels with the tool; person filters take names or #-codes, never ids;
    # output is CSV (header = registry columns) with a metadata footer. Fully
    # self-contained in the ReAct domain — see
    # docs/superpowers/specs/2026-07-10-scoped-query-tool-design.md.
    class Query < Domain::Ports::Tool
      include Dry::Monads[:result]

      attr_reader :models

      def initialize(models:)
        refs    = models.map { |m| m.is_a?(Models::Base) ? m : m.to_s }
        unknown = refs.grep(String).reject { |key| Registry::MODELS.key?(key) }
        raise ArgumentError, "unknown query model(s): #{unknown.join(", ")}" if unknown.any?

        @models = refs.map { |m| m.is_a?(String) ? Registry::MODELS.fetch(m).new : m }.freeze
        super()
      end

      def name = "query"

      def description
        @description ||= <<~DESC
          Read-only record listing (CSV output, capped rows). Never invents data.
          model: #{@models.map(&:key).join("|")}
          #{@models.map { |instance| model_block(instance) }.join("\n")}
        DESC
      end

      def schema
        model_param            = {type: :string, description: "one of: #{@models.map(&:key).join(", ")}"}
        model_param[:required] = true if @models.size > 1
        {
          model: model_param,
          filters: {type: :string, description: "JSON array of {col,op,value}"},
          date_range: {
            type: :string_or_hash,
            description: "preset name, or an explicit {from,to} range " \
                         "(JSON string or object)"
          },
          limit: {type: :integer, description: "row cap (capped server-side)"}
        }
      end

      # rubocop:disable Lint/UnusedMethodArgument
      def call(context:, model: nil, filters: nil, date_range: nil, limit: nil)
        key      = (model.presence || @models.first.key).to_s
        instance = @models.find { |m| m.key == key }
        unless instance
          return Failure[:tool_error,
            "model #{key.inspect} not available to this agent; available: #{@models.map(&:key).join(", ")}"]
        end

        entry  = instance.entry
        result = Spec.call(entry:, filters:, date_range:, limit:)
        return Failure[:tool_error, result.error[:detail]] if result.error

        Success(render_csv(entry[:columns], Runner.call(result.query)))
      rescue => e
        Rails.logger.warn("[ReAct::Tools::Query] #{e.class}: #{e.message}")
        Failure[:tool_error, "query failed: #{e.message}"]
      end
      # rubocop:enable Lint/UnusedMethodArgument

      private

      def model_block(instance)
        entry = instance.entry
        block = ["#{instance.key} — columns: #{entry[:columns].join(", ")};"]
        block << "  filters: #{entry[:filters].map { |col, fdef| filter_doc(entry, col, fdef) }.join(", ")}."
        if entry[:date_column]
          block << "  date_range presets: #{Spec::PRESETS.keys.join(", ")}, or {\"from\",\"to\"} JSON."
        end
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
          "#{col} (eq, or in over several; #{col.tr("_", " ")} name or code)"
        when :virtual
          hint = fdef[:hint] ? "; #{fdef[:hint]}" : ""
          "#{col} (eq: #{fdef[:values].join("|")}#{hint})"
        end
      end

      def render_csv(columns, result)
        return "no matching records. recorded_at #{result[:recorded_at]}" if result[:rows].empty?

        csv     = CSV.generate do |out|
          out << columns
          result[:rows].each { |row| out << columns.map { |col| row[col.to_sym] } }
        end
        count   = result[:rows].size
        footer  = "# #{count} #{count == 1 ? "row" : "rows"}"
        footer += " (more rows exist — narrow filters or raise limit)" if result[:truncated]
        "#{csv}#{footer}, recorded_at #{result[:recorded_at]}"
      end
    end
  end
end
