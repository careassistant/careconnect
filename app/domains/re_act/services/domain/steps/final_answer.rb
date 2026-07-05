# frozen_string_literal: true

module ReAct
  module Domain
    module Steps
      class FinalAnswer < Dry::Struct
        attribute :text, Types::NonBlank
      end
    end
  end
end
