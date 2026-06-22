# frozen_string_literal: true

module Assistant
  # Turns the DeskAgent's chart directives into render-ready charts. The LLM only
  # supplies the query shape (the same params it passes to the `analyze` tool) per
  # series — never the numbers. We re-run each series through the canonical
  # Analytics::Spec + Analytics::Query path so the figures are server-computed and
  # faithful. Any invalid or empty series drops its chart; this never raises.
  module ChartBuilder
    module_function

    MAX_CHARTS  = 2
    MAX_SERIES  = 2
    TIME_GROUPS = %w[day hour].freeze

    # charts: Array of {type, title, series:[{label, model, metric, group_by, filters, date_range}]}
    # Returns Array of {type, title, x_key, series:[<labels>], rows:[...]}.
    def call(charts:)
      Array(charts).first(MAX_CHARTS).filter_map { |chart| build(chart) }
    end

    def build(chart)
      raw_series = Array(chart["series"] || chart[:series]).first(MAX_SERIES)
      computed   = raw_series.filter_map { |s| compute_series(s) }
      return nil if computed.empty?

      rows = merge(computed)
      return nil if rows.empty?

      {
        type: chart_type(chart),
        title: (chart["title"] || chart[:title]).to_s,
        x_key: "x",
        series: computed.pluck(:label),
        rows: rows
      }
    end
    private_class_method :build

    def chart_type(chart)
      type = (chart["type"] || chart[:type]).to_s
      %w[bar line].include?(type) ? type : "bar"
    end
    private_class_method :chart_type

    # Returns {label:, group_by:, groups:[{key, value, magnitude}]} or nil.
    def compute_series(series)
      result = Analytics::Spec.call(
        model: series["model"] || series[:model],
        metric: series["metric"] || series[:metric],
        group_by: series["group_by"] || series[:group_by],
        filters: series["filters"] || series[:filters],
        date_range: series["date_range"] || series[:date_range]
      )
      return nil if result.error

      data   = Analytics::Query.call(result.query)
      groups = data[:groups]
      return nil if groups.blank?

      {
        label: series_label(series),
        group_by: (series["group_by"] || series[:group_by]).to_s,
        groups: groups
      }
    rescue => e
      Rails.logger.warn("[Assistant::ChartBuilder] #{e.class}: #{e.message}")
      nil
    end
    private_class_method :compute_series

    def series_label(series)
      label = (series["label"] || series[:label]).to_s
      label.presence || "Series"
    end
    private_class_method :series_label

    # When every series is a time bucket (day/hour), absolute keys differ across
    # date ranges, so align by position (Day 1..N). Otherwise merge by key so
    # shared dimension values (service/status names) line up.
    def merge(computed)
      time_based?(computed) ? merge_by_index(computed) : merge_by_key(computed)
    end
    private_class_method :merge

    def time_based?(computed)
      computed.all? { |s| TIME_GROUPS.include?(s[:group_by]) }
    end
    private_class_method :time_based?

    def merge_by_key(computed)
      keys = computed.flat_map { |s| s[:groups].map { |g| g[:key] } }.uniq
      keys.map do |key|
        row = {"x" => key}
        computed.each do |s|
          g = s[:groups].find { |grp| grp[:key] == key }
          assign_cell(row, s[:label], g)
        end
        row
      end
    end
    private_class_method :merge_by_key

    def merge_by_index(computed)
      size   = computed.map { |s| s[:groups].size }.max
      labels = computed.first[:groups].pluck(:key)
      (0...size).map do |i|
        row = {"x" => labels[i] || (i + 1).to_s}
        computed.each do |s|
          assign_cell(row, s[:label], s[:groups][i])
        end
        row
      end
    end
    private_class_method :merge_by_index

    def assign_cell(row, label, group)
      row[label]               = group ? group[:magnitude] : 0
      row["#{label}__display"] = group ? group[:value].to_s : nil
    end
    private_class_method :assign_cell
  end
end
