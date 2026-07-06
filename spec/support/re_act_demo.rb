# frozen_string_literal: true

# Neutral demo tools + agent for ReAct Phase 3 (design §5). Spec support
# only — deliberately not coupled to any care_connect domain logic.
module ReActDemo
  class LookupTool < ReAct::Domain::Ports::Tool
    include Dry::Monads[:result]

    CODES = {"paris" => "ZX-99", "berlin" => "AQ-12"}.freeze

    def name = "lookup"
    def description = "Looks up the internal code for a city. Use whenever asked for a city code."
    def schema = {city: {type: :string, description: "City name", required: true}}.freeze

    # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
    def call(context:, **args)
      code = CODES[args[:city].to_s.downcase]
      return Failure[:tool_error, "no rows matched city '#{args[:city]}'"] unless code

      Success("code for #{args[:city]} is #{code}")
    end
    # rubocop:enable Lint/UnusedMethodArgument
  end

  class ArchiveTool < ReAct::Domain::Ports::Tool
    include Dry::Monads[:result]

    class << self
      def invocations = @invocations ||= []
      def reset! = invocations.clear
    end

    def name = "archive_city"
    def description = "Archives a city record. Irreversible — use only when explicitly asked to archive."
    def schema = {city: {type: :string, description: "City name", required: true}}.freeze
    def confirmable? = true

    # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
    def call(context:, **args)
      self.class.invocations << args
      Success("archived #{args[:city]}")
    end
    # rubocop:enable Lint/UnusedMethodArgument
  end

  # Satisfies the Phase 3 resolver convention (design §4.6): a class-name
  # string in chats.agent, constantized, answering .config with an AgentConfig.
  # Built on the Agents::Base DSL (Phase 4c) — agent_name registers.
  class DemoAgent < ReAct::Agents::Base
    agent_name "demo"
    description "Demo agent for ReAct Phase 3 integration tests"
    model "mistral-small-latest"
    role "You are a city-records assistant. Use your tools to look up or archive city records."
    elicitation ReAct::Elicitation::ZERO_BUDGET
    tool LookupTool.new
    tool ArchiveTool.new
    policy max_steps: 6
  end

  # Delegates city work to DemoAgent through the registry.
  class OrchestratorAgent < ReAct::Agents::Base
    agent_name "demo_orchestrator"
    description "Coordinates city work by delegating to the demo city-records agent"
    model "mistral-small-latest"
    role "You are an orchestrator. Delegate city-record work to your demo tool " \
         "with a complete goal, then report the result."
    elicitation ReAct::Elicitation::ZERO_BUDGET
    sub_agent :demo
    policy max_steps: 6
  end

  # May ask the user one question before looking a city up.
  class AskerAgent < ReAct::Agents::Base
    agent_name "asker"
    description "Demo agent that may ask the user one clarifying question"
    model "mistral-small-latest"
    role "You are a city assistant. Ask the user when the target city is ambiguous, " \
         "then look it up."
    elicitation "ELICITATION POLICY\n" \
                "Ask at most ONE question, only when the target city is missing or " \
                "ambiguous. Propose at most 4 options, each with a short label; free " \
                "text is always allowed. Budget: 1 question. If already spent, proceed " \
                "with an explicit assumption and state it in your final answer."
    tool ReAct::Infrastructure::Tools::AskUserTool.new
    tool LookupTool.new
    policy max_steps: 6
  end
end
