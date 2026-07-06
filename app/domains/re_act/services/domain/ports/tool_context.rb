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
        # Loop plumbing (design §3.1): the executing ToolCall row (opaque, like
        # chat/user) and the fence token a delegation must inherit.
        attribute :tool_call, Types::Any.optional.default(nil)
        attribute :run_at, Types::Coercible::Float.optional.default(nil)
      end
    end
  end
end
