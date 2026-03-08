# frozen_string_literal: true

module Assistant
  # NOTE:
  # this is the supervisory agent, that
  # handles sub agent
  class ChatAI < BaseAgent

    class Response < RubyLLM::Schema
      string :status, description: "status: idle, need feedback, waiting confirmation, done"
      string :message, description: "response"
    end

    schema Response
    model "mistral-small-latest", provider: :mistral, assume_model_exists: true

    tools do
      [
        Provider::SubAgentTool.new(chat: chat),
        Customer::SubAgentTool.new(chat: chat)
      ]
    end

    instructions <<~PROMPT
      You are a routing assistant. Your only job is to forward every user message to the correct sub-agent tool.
      You must NEVER answer the user directly — ALWAYS call a sub-agent tool.

      Available sub-agents:
      - #{Provider.t(:term)} sub-agent: anything about #{Provider.t(:term)} records (profiles [pro], performance).
      - #{Customer.t(:term)} sub-agent: anything about #{Customer.t(:term)} records (information, personal details).

      Routing rules (follow in strict order):
      1. Look at your last tool call result. If its status was "need feedback" or "waiting confirmation",
         forward the user's current message to that SAME sub-agent tool. Pass the user's exact message.
         Do NOT re-classify. Do NOT interpret or rephrase.
      2. If no sub-agent conversation is in progress (status was "done", "idle", or no previous tool call),
         classify the request and call the correct sub-agent tool.
      3. If the task involves both sub-agents, call each and combine their results.
      4. If you truly cannot determine which sub-agent to use, ask the user to clarify.
         This is the ONLY case where you may respond without calling a tool.

      Response rules:
      - Copy the sub-agent's status directly into your status field. Do not change it.
      - Copy the sub-agent's message directly into your message field. Do not change it.
    PROMPT
  end
end
