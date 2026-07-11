# frozen_string_literal: true

module ReAct
  # Turns ChartDeriver's directives into render-ready charts. The LLM only
  # supplied the query shape (the same params it passed to the `analyze`
  # tool) per series — never the numbers. Every series is recomputed fresh
  # through Tools::Analyze::Spec + Runner so the figures are server-computed
  # and faithful — mirrors Assistant::ChartBuilder's contract onto ReAct's own
  # analyze engine. Any invalid or empty series drops its chart; this never raises.
  module ChartBuilder
    module_function

    MAX_CHARTS = 2
    MAX_SERIES = 2

    # directives: Array of ReAct::ChartDirective.
    # Returns Array of {type:, title:, x_key:, series: [<labels>], rows: [...]}.
    def call(directives:)
      Array(directives).first(MAX_CHARTS).filter_map { |directive| build(directive) }
    end

    def build(directive)
      raw_series = directive.series.first(MAX_SERIES)
      computed   = raw_series.filter_map { |s| compute_series(s) }
      return nil if computed.empty?

      rows = merge(computed)
      return nil if rows.empty?

      {type: directive.type, title: directive.title, x_key: "x", series: computed.pluck(:label), rows:}
    end
    private_class_method :build

    # Returns {label:, group_by:, range_start:, groups: [{key:, value:, magnitude:}]} or nil.
    def compute_series(series)
      entry = ReAct::Tools::Analyze::Registry.fetch(series.model)
      return nil if entry.nil?

      result = ReAct::Tools::Analyze::Spec.call(
        entry:,
        metric: series.metric,
        group_by: series.group_by,
        filters: series.filters,
        date_range: series.date_range
      )
      return nil if result.error

      finalized = ReAct::Tools::Analyze::Runner.call(result.query)
      groups    = zipped_groups(finalized)
      return nil if groups.blank?

      {label: series.label, group_by: series.group_by, range_start: result.query.date_range&.begin&.to_date, groups:}
    rescue => e
      Rails.logger.warn("[ReAct::ChartBuilder] #{e.class}: #{e.message}")
      nil
    end
    private_class_method :compute_series

    # Runner returns groups (formatted display value) and raw_values (numeric
    # magnitude, already currency-scaled to major units for money metrics —
    # see Runner.finalize) as two arrays built from the same ordered/limited
    # list, in the same order — safe to zip by index (not by key, which could
    # collide on a belongs_to/line_item group).
    def zipped_groups(finalized)
      finalized[:groups].zip(finalized[:raw_values]).map do |(key, display), (_key, magnitude)|
        {key:, value: display, magnitude:}
      end
    end
    private_class_method :zipped_groups

    # --- row merging — generic over {key:, value:, magnitude:} groups, ported
    # verbatim from Assistant::ChartBuilder (no Analytics:: coupling there
    # either). ---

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
        computed.each { |s| assign_cell(row, s[:label], s[:groups].find { |grp| grp[:key] == key }) }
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
