# frozen_string_literal: true

module ReAct
  module Domain
    module Steps
      class Thought < Dry::Struct
        attribute :text, Types::NonBlank
      end
    end
  end
end
