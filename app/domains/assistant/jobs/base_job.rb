# frozen_string_literal: true

module Assistant
  class BaseJob < ApplicationJob
    queue_as :assistant
    retry_on RubyLLM::BadRequestError, wait: :polynomially_longer, attempts: 3

    delegate :broadcast_to, to: :cable_channel
    attr_reader :reply, :account

    protected
    def current_tenant
      Organization.current
    end

    private

    def cable_channel
      ChatChannel
    end
  end
end
