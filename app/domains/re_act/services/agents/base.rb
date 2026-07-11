# frozen_string_literal: true

module ReAct
  module Agents
    # Definitions DSL (spec §4.5, design §5.1): one class per agent;
    # declaring agent_name IS registering it. .config produces the
    # AgentConfig the Phase 3 Resolver convention already consumes
    # (chats.agent → constantize → .config). Agents subclass Base directly.
    class Base
      class << self
        def agent_name(value = nil)
          return @agent_name if value.nil?

          @agent_name = value.to_s
          Registry.register(@agent_name, self)
        end

        def description(value = nil) = dsl_attr(:description, value)

        # provider:/assume_model_exists: for models outside ruby_llm's
        # registry (e.g. model "deepseek-v4-flash", provider: :deepseek,
        # assume_model_exists: true) — mirrors chat.with_model's kwargs.
        def model(value = nil, provider: nil, assume_model_exists: false)
          return @model if value.nil?

          @model               = value
          @model_provider      = provider
          @assume_model_exists = assume_model_exists
        end

        def role(value = nil) = dsl_attr(:role, value)
        def elicitation(value = nil) = dsl_attr(:elicitation, value)
        def output_schema(value = nil) = dsl_attr(:output_schema, value)

        def tool(port) = tools << port

        # A lazy reference (spec §4.5): the AgentTool resolves the class at
        # call time, so definition/load order is irrelevant.
        def sub_agent(name, description: nil, confirmable: false)
          sub_agent_refs << name.to_s
          tools << Infrastructure::Tools::AgentTool.new(agent_ref: name, description:, confirmable:)
        end

        def policy(**options)
          return @policy_options || {} if options.empty?

          @policy_options = options
        end

        # Sugar over the facade: MyAgent.find_chat(account:) reads better at
        # host call sites than ReAct.find_chat(MyAgent, account:).
        def find_chat(account:) = ReAct.find_chat(self, account:)

        def tools = @tools ||= []

        def sub_agent_refs = @sub_agent_refs ||= []

        def config
          @config ||= Domain::AgentConfig.new(
            name: agent_name,
            description: @description,
            model: @model,
            provider: @model_provider,
            assume_model_exists: @assume_model_exists || false,
            role_prompt: @role,
            elicitation_prompt: @elicitation,
            tools: tools,
            policy: Domain::Policy.new(**policy),
            output_schema: @output_schema
          )
        end

        private

        def dsl_attr(key, value)
          return instance_variable_get(:"@#{key}") if value.nil?

          instance_variable_set(:"@#{key}", value)
        end
      end
    end
  end
end
