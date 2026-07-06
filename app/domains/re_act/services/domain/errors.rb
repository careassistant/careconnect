# frozen_string_literal: true

module ReAct
  module Domain
    module Errors
      MaxStepsExceeded           = Class.new(StandardError)
      MaxDepthExceeded           = Class.new(StandardError)
      LlmUnavailable             = Class.new(StandardError)
      ConcurrentDelegation       = Class.new(StandardError)
      ReservedKeyCollision       = Class.new(StandardError)
      MissingElicitationContract = Class.new(StandardError)
    end
  end
end
