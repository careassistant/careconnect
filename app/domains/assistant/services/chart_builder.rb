# frozen_string_literal: true

module Assistant
  # Turns the DeskAgent's chart directives into render-ready charts. The LLM only
  # supplies the query shape (the same params it passes to the `analyze` tool) per
  # series — never the numbers. We re-run each series through the canonical
  # Analytics::Spec + Analytics::Query path so the figures are server-computed and
  # faithful. Any invalid or empty series drops its chart; this never raises.
  module ChartBuilder
    module_function

    MAX_CHARTS = 2
    MAX_SERIES = 2

    # charts: Array of {type, title, series:[{label, model, metric, group_by, filters, date_range}]}
    # Returns Array of {type, title, x_key, series:[<labels>], rows:[...]}.
    def call(charts:)
      Array(charts).first(MAX_CHARTS).filter_map { |chart| build(chart) }
    end

    def build(chart)
      raw_series = Array(fetch(chart, :series)).first(MAX_SERIES)
      computed   = raw_series.filter_map { |s| compute_series(s) }
      return nil if computed.empty?

      rows = merge(computed)
      return nil if rows.empty?

      {
        type: chart_type(chart),
        title: fetch(chart, :title).to_s,
        x_key: "x",
        series: computed.pluck(:label),
        rows: rows
      }
    end
    private_class_method :build

    def chart_type(chart)
      type = fetch(chart, :type).to_s
      %w[bar line].include?(type) ? type : "bar"
    end
    private_class_method :chart_type

    # Returns {label:, group_by:, range_start:, groups:[{key, value, magnitude}]} or nil.
    def compute_series(series)
      result = Analytics::Spec.call(**spec_params(series))
      return nil if result.error

      groups = Analytics::Query.call(result.query)[:groups]
      return nil if groups.blank?

      {
        label: series_label(series),
        group_by: fetch(series, :group_by).to_s,
        range_start: result.query.date_range&.begin&.to_date,
        groups: groups
      }
    rescue => e
      Rails.logger.warn("[Assistant::ChartBuilder] #{e.class}: #{e.message}")
      nil
    end
    private_class_method :compute_series

    def spec_params(series)
      %i[model metric group_by filters date_range].index_with { |key| fetch(series, key) }
    end
    private_class_method :spec_params

    # Series/chart directives arrive with either string or symbol keys.
    def fetch(hash, key)
      hash[key.to_s] || hash[key.to_sym]
    end
    private_class_method :fetch

    def series_label(series)
      fetch(series, :label).to_s.presence || "Series"
    end
    private_class_method :series_label

    # Comparing two day-bucketed ranges: absolute dates differ, so align by the
    # day-offset from each series' range start. With equal-length, same-weekday
    # ranges (week vs week) this lines the weekdays up. Everything else merges by
    # key — categorical dimensions and hour buckets (hour-of-day is comparable
    # across ranges) align naturally, and single series just sort by key.
    def merge(computed)
      day_comparison?(computed) ? merge_by_day_offset(computed) : merge_by_key(computed)
    end
    private_class_method :merge

    def day_comparison?(computed)
      computed.size > 1 && computed.all? { |s| s[:group_by] == "day" && s[:range_start] }
    end
    private_class_method :day_comparison?

    def merge_by_day_offset(computed)
      reference_start = computed.first[:range_start]
      indexed         = computed.map { |s| [s, offset_map(s)] }
      offsets         = indexed.flat_map { |_s, map| map.keys }.uniq.sort
      offsets.map do |offset|
        row = {"x" => (reference_start + offset).strftime("%a")}
        indexed.each { |s, map| assign_cell(row, s[:label], map[offset]) }
        row
      end
    end
    private_class_method :merge_by_day_offset

    def offset_map(series)
      series[:groups].each_with_object({}) do |group, acc|
        date                                    = parse_date(group[:key])
        acc[(date - series[:range_start]).to_i] = group if date
      end
    end
    private_class_method :offset_map

    def merge_by_key(computed)
      group_by = computed.first[:group_by]
      ordered_keys(computed, group_by).map do |key|
        row = {"x" => x_label(group_by, key)}
        computed.each do |s|
          assign_cell(row, s[:label], s[:groups].find { |grp| grp[:key] == key })
        end
        row
      end
    end
    private_class_method :merge_by_key

    def ordered_keys(computed, group_by)
      keys = computed.flat_map { |s| s[:groups].map { |g| g[:key] } }.uniq
      case group_by
      when "day" then keys.sort_by { |k| parse_date(k) || Date.new(0) }
      when "hour" then keys.sort_by(&:to_i)
      else keys
      end
    end
    private_class_method :ordered_keys

    def x_label(group_by, key)
      case group_by
      when "day" then parse_date(key)&.strftime("%b %-d") || key.to_s
      when "hour" then format("%02d:00", key.to_i)
      else key.to_s
      end
    end
    private_class_method :x_label

    def parse_date(key)
      Date.parse(key.to_s)
    rescue ArgumentError, TypeError
      nil
    end
    private_class_method :parse_date

    def assign_cell(row, label, group)
      row[label]               = group ? group[:magnitude] : 0
      row["#{label}__display"] = group ? group[:value].to_s : nil
    end
    private_class_method :assign_cell
  end
end
