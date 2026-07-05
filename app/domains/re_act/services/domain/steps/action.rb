# frozen_string_literal: true

module ReAct
  module Domain
    module Steps
      class Action < Dry::Struct
        attribute :tool_name, Types::NonBlank
        attribute :arguments, Types::Strict::Hash.default({}.freeze)
      end
    end
  end
end
