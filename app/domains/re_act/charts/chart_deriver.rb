# frozen_string_literal: true

module ReAct
  # Turns the `analyze` tool CALLS that ran during an AnalyticsAgent delegation
  # into ChartBuilder directives. Tool-call ARGUMENTS (not results) are the
  # reliable signal that chartable analysis happened. Any call with a
  # group_by becomes a chart; two calls that differ only in date_range merge
  # into a single comparison chart. Ports Assistant::ChartDeriver onto
  # ReAct::Tools::Analyze's own argument shape (no `mode` param — that tool is
  # aggregation-only, records listings are ReAct::Tools::Query's job).
  module ChartDeriver
    module_function

    TIME_GROUPS = %w[day hour].freeze

    # tool_calls: an Enumerable of argument hashes (string or symbol keys) —
    #   ChatJob passes ReAct::Domain::Steps::Action#arguments.
    # hint: the AnalyticsAgent's optional {type, emphasis} chart_hint — it
    #   only overrides the inferred chart type; numbers and assembly stay
    #   server-side.
    # Returns an Array of ChartDirective, silently skipping any call whose
    # arguments don't produce a valid ChartSeriesSpec (see #series_spec).
    def call(tool_calls:, hint: nil)
      hint_type = hint_type(hint)
      chartable = Array(tool_calls).map { |tc| normalize(tc) }.select { |a| chartable?(a) }.uniq
      return [] if chartable.empty?

      chartable.group_by { |a| [a["model"], metric(a), a["group_by"]] }
        .filter_map { |_key, calls| directive_for(calls, hint_type) }
    end

    def normalize(tool_call)
      raw = tool_call.respond_to?(:to_h) ? tool_call.to_h : {}
      raw.stringify_keys
    end
    private_class_method :normalize

    def chartable?(args)
      args["group_by"].present?
    end
    private_class_method :chartable?

    def directive_for(calls, hint_type)
      multi  = calls.size > 1
      series = calls.filter_map { |args| series_spec(args, multi:) }
      return nil if series.empty?

      ChartDirective.new(type: hint_type || chart_type(calls.first["group_by"]), title: title_for(calls.first), series:)
    end
    private_class_method :directive_for

    # nil (not raise) on a malformed args hash — one bad call degrades this
    # directive by one series, never kills the whole turn's charts.
    def series_spec(args, multi:)
      ChartSeriesSpec.new(
        label: multi ? range_label(args["date_range"]) : metric_label(metric(args)),
        model: args["model"],
        metric: args["metric"],
        group_by: args["group_by"],
        filters: args["filters"],
        date_range: args["date_range"]
      )
    rescue Dry::Struct::Error, Dry::Types::CoercionError
      nil
    end
    private_class_method :series_spec

    def chart_type(group_by)
      TIME_GROUPS.include?(group_by.to_s) ? "line" : "bar"
    end
    private_class_method :chart_type

    def hint_type(hint)
      type = hint.is_a?(Hash) ? (hint["type"] || hint[:type]).to_s : nil
      %w[bar line].include?(type) ? type : nil
    end
    private_class_method :hint_type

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
