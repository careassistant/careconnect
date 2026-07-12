# frozen_string_literal: true

module ReAct
  # One analyze() call's shape, as chart input — never its numbers. label is
  # the series' display name (a metric name or a date_range's humanized
  # label); everything else passes straight through to
  # Tools::Analyze::Spec.call when ChartBuilder recomputes the real numbers.
  # model/metric/filters/date_range stay optional+nilable (not Strict) so a
  # malformed LLM tool call degrades to a droppable series (ChartDeriver
  # rescues construction), never a raised error for the whole turn.
  class ChartSeriesSpec < Dry::Struct
    attribute :label, ChartTypes::Strict::String
    attribute :model, ChartTypes::String.optional.default(nil)
    attribute :metric, ChartTypes::String.optional.default(nil)
    attribute :group_by, ChartTypes::Strict::String
    attribute :filters, ChartTypes::String.optional.default(nil)
    attribute :date_range, ChartTypes::String.optional.default(nil)
  end
end
