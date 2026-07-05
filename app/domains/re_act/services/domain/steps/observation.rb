# frozen_string_literal: true

module ReAct
  module Domain
    module Steps
      # A tool's response — success payload OR recoverable error text.
      # Errors become observations (feedback the model replans around), never
      # exceptions (spec §4.2 design rationale).
      class Observation < Dry::Struct
        attribute :content, Types::Coercible::String
        attribute :success, Types::Bool.default(true)
      end
    end
  end
end
