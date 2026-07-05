# frozen_string_literal: true

module ReAct
  module Domain
    module Types
      include Dry.Types()

      NonBlank = Strict::String.constrained(min_size: 1)
      Depth    = Strict::Integer.constrained(gteq: 0)
    end
  end
end
