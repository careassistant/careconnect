# frozen_string_literal: true

module Assistant
  # Turns the `analyze` tool CALLS that actually ran during a desk turn into
  # ChartBuilder directives. The structured tool-call arguments (jsonb) are the
  # reliable signal that chartable analysis happened — unlike a separate LLM
  # directive, which the model frequently omits. Any aggregate analyze call with
  # a group_by becomes a chart; two calls that differ only in date_range merge
  # into a single comparison chart.
  module ChartDeriver
    module_function

    # The persisted tool-call name RubyLLM derives for Assistant::Tools::Analyze.
    ANALYZE_TOOL_NAME = Assistant::Tools::Analyze.new.name
    TIME_GROUPS       = %w[day hour].freeze

    # tool_calls: an Enumerable of Assistant::ToolCall records (or argument hashes).
    # hint: the DeskAgent's optional {type, emphasis} reading of the request — it
    #   only overrides the inferred chart type; numbers and assembly stay server-side.
    # Returns an Array of ChartBuilder directives.
    def call(tool_calls:, hint: nil)
      hint_type = hint_type(hint)
      chartable = Array(tool_calls).map { |tc| arguments_for(tc) }.select { |a| chartable?(a) }.uniq
      return [] if chartable.empty?

      chartable.group_by { |a| [a["model"], metric(a), a["group_by"]] }
        .map { |_key, calls| chart_for(calls, hint_type) }
    end

    # Returns "bar"/"line" from the hint, or nil to fall back to the inferred type.
    def hint_type(hint)
      type = hint.is_a?(Hash) ? (hint["type"] || hint[:type]).to_s : nil
      %w[bar line].include?(type) ? type : nil
    end
    private_class_method :hint_type

    def arguments_for(tool_call)
      raw = tool_call.respond_to?(:arguments) ? tool_call.arguments : tool_call
      raw.to_h.stringify_keys
    end
    private_class_method :arguments_for

    def chartable?(args)
      args["mode"].to_s != "records" && args["group_by"].present?
    end
    private_class_method :chartable?

    def chart_for(calls, hint_type)
      multi = calls.size > 1
      {
        "type" => hint_type || chart_type(calls.first["group_by"]),
        "title" => title_for(calls.first),
        "series" => calls.map { |args| series_for(args, multi: multi) }
      }
    end
    private_class_method :chart_for

    def chart_type(group_by)
      TIME_GROUPS.include?(group_by.to_s) ? "line" : "bar"
    end
    private_class_method :chart_type

    def series_for(args, multi:)
      {
        "label" => multi ? range_label(args["date_range"]) : metric_label(metric(args)),
        "model" => args["model"],
        "metric" => args["metric"],
        "group_by" => args["group_by"],
        "filters" => args["filters"],
        "date_range" => args["date_range"]
      }
    end
    private_class_method :series_for

    def title_for(args)
      "#{metric_label(metric(args))} by #{humanize(args["group_by"])}"
    end
    private_class_method :title_for

    def metric(args)
      args["metric"].presence || "count"
    end
    private_class_method :metric

    def metric_label(alias_name)
      humanize(alias_name.to_s.split(":").first)
    end
    private_class_method :metric_label

    def humanize(token)
      token.to_s.tr("_", " ").capitalize
    end
    private_class_method :humanize

    # "this_week" -> "This week"; {from,to} JSON -> "Jun 8 – Jun 21"; blank -> "All time".
    def range_label(date_range)
      return "All time" if date_range.blank?

      preset = date_range.to_s
      return humanize(preset) unless preset.start_with?("{")

      explicit_range_label(preset)
    end
    private_class_method :range_label

    def explicit_range_label(json)
      parsed = JSON.parse(json)
      from   = Date.parse(parsed["from"].to_s).strftime("%b %-d")
      to     = Date.parse(parsed["to"].to_s).strftime("%b %-d")
      from == to ? from : "#{from} – #{to}"
    rescue JSON::ParserError, Date::Error, TypeError
      json
    end
    private_class_method :explicit_range_label
  end
end
