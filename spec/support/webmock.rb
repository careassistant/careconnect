# frozen_string_literal: true

require "webmock/rspec"
WebMock.disable_net_connect!(allow_localhost: true)

if ENV.fetch("LLM_BASE_URL", nil).present?
  # allow LLM_BASE_URL
  WebMock.disable_net_connect!(allow: ENV.fetch("LLM_BASE_URL"))
end
