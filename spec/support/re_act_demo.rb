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
  class DemoAgent
    def self.config
      @config ||= ReAct::Domain::AgentConfig.new(
        name: "demo",
        description: "Demo agent for ReAct Phase 3 integration tests",
        model: "mistral-small-latest",
        role_prompt: "You are a city-records assistant. Use your tools to look up or archive city records.",
        elicitation_prompt: ReAct::Elicitation::ZERO_BUDGET,
        tools: [LookupTool.new, ArchiveTool.new],
        policy: ReAct::Domain::Policy.new(max_steps: 6)
      )
    end
  end

  ReAct::Agents::Registry.register(:demo, DemoAgent)

  # Pre-DSL orchestrator (rewritten on the DSL in Phase 4c): delegates city
  # work to DemoAgent through the registry.
  class OrchestratorAgent
    def self.config
      @config ||= ReAct::Domain::AgentConfig.new(
        name: "demo_orchestrator",
        description: "Coordinates city work by delegating to the demo city-records agent",
        model: "mistral-small-latest",
        role_prompt: "You are an orchestrator. Delegate city-record work to your demo tool " \
                     "with a complete goal, then report the result.",
        elicitation_prompt: ReAct::Elicitation::ZERO_BUDGET,
        tools: [ReAct::Infrastructure::Tools::AgentTool.new(agent_ref: :demo)],
        policy: ReAct::Domain::Policy.new(max_steps: 6)
      )
    end
  end

  ReAct::Agents::Registry.register(:demo_orchestrator, OrchestratorAgent)

  # Pre-DSL asker (rewritten on the DSL in Phase 4c): may ask the user one
  # question before looking a city up.
  class AskerAgent
    def self.config
      @config ||= ReAct::Domain::AgentConfig.new(
        name: "asker",
        description: "Demo agent that may ask the user one clarifying question",
        model: "mistral-small-latest",
        role_prompt: "You are a city assistant. Ask the user when the target city is ambiguous, " \
                     "then look it up.",
        elicitation_prompt: "ELICITATION POLICY\nAsk at most ONE question, only when the target " \
                            "city is missing or ambiguous. Propose at most 4 options.",
        tools: [ReAct::Infrastructure::Tools::AskUserTool.new, LookupTool.new],
        policy: ReAct::Domain::Policy.new(max_steps: 6)
      )
    end
  end

  ReAct::Agents::Registry.register(:asker, AskerAgent)
end
