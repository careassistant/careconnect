# frozen_string_literal: true

module ReAct
  module Domain
    # The value object every run consumes (spec §4.5). elicitation_prompt is
    # REQUIRED with no default — never-ask must be an explicit choice (§9.3).
    class AgentConfig < Dry::Struct
      attribute :name, Types::NonBlank
      attribute :description, Types::NonBlank
      attribute :model, Types::NonBlank
      # For models outside ruby_llm's registry (e.g. deepseek-v4-*): the
      # provider to pin and whether to skip registry validation — forwarded
      # verbatim to chat.with_model at both spawn sites.
      attribute :provider, Types::Strict::Symbol.optional.default(nil)
      attribute :assume_model_exists, Types::Strict::Bool.default(false)
      attribute :role_prompt, Types::NonBlank
      attribute :elicitation_prompt, Types::NonBlank
      attribute :tools, Types::Array.of(Types::Any).default([].freeze)
      attribute :policy, Policy.default { Policy.new }
      attribute :output_schema, Types::Any.optional.default(nil)
    end
  end
end
