# frozen_string_literal: true

module ReAct
  module Domain
    module Steps
      class FinalAnswer < Dry::Struct
        attribute :text, Types::NonBlank
        attribute :data, Types::Hash.default({}.freeze)
      end
    end
  end
end
