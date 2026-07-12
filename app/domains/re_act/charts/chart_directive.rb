# frozen_string_literal: true

module ReAct
  # One chart's worth of series, before the numbers are recomputed —
  # ChartDeriver's output, ChartBuilder's input.
  class ChartDirective < Dry::Struct
    attribute :type, ChartTypes::Strict::String # "bar" | "line"
    attribute :title, ChartTypes::Strict::String
    attribute :series, ChartTypes::Array.of(ChartSeriesSpec)
  end
end
