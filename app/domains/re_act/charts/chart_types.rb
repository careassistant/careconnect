# frozen_string_literal: true

module ReAct
  # Local Dry::Types include for the chart value objects (ChartSeriesSpec,
  # ChartDirective) — deliberately NOT ReAct::Domain::Types. Domain:: is the
  # engine-agnostic layer (the framework "knows nothing about care_connect's
  # domain models"); chart rendering is care_connect-specific (money
  # formatting, business models), so it gets its own Types module.
  module ChartTypes
    include Dry.Types()
  end
end
