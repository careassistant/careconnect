# frozen_string_literal: true

module Assistant
  def self.table_name_prefix
    "assistant_"
  end

  # Feature flag: route the orchestrator's pending-prompt continuation decision
  # through the cross-encoder ResponseGate (DiscourseContinuity#response_to?)
  # instead of the legacy ConfirmGate path. Default OFF; set per-env via
  # `config.x.assistant.response_gate` (ENV: ASSISTANT_RESPONSE_GATE).
  def self.response_gate?
    Rails.configuration.x.assistant.response_gate == true
  end
end
