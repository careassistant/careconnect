# frozen_string_literal: true

module ReAct
  module Domain
    module Ports
      # Injected by the adapter on every allowed?/call (spec §4.7). chat/user
      # are host records; the domain treats them as opaque references.
      class ToolContext < Dry::Struct
        attribute :chat, Types::Any
        attribute :user, Types::Any
        attribute :agent_name, Types::NonBlank
        attribute :depth, Types::Depth
      end
    end
  end
end
