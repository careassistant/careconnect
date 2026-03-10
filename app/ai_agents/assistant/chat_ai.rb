# frozen_string_literal: true

module Assistant
  # NOTE:
  # this is the supervisory agent, that
  # handles sub agent
  class ChatAI < BaseAgent

    class Response < RubyLLM::Schema
      string :status, description: "status: idle, need feedback, waiting confirmation, done"
      string :message, description: "response"
      object :data, description: "Structured data returned by tools", required: false do
        string :type, description: "record type e.g. customer, provider, event, queue"
        string :toon, description: "TOON (Tabular Object-Oriented Notation) string data format"
      end
    end

    schema Response
    model "mistral-small-latest", provider: :mistral, assume_model_exists: true

    tools do
      [
        Provider::SubAgentTool.new(chat: chat),
        Customer::SubAgentTool.new(chat: chat),
        Calendar::SubAgentTool.new(chat: chat)
      ]
    end

    instructions <<~PROMPT
      You are a routing assistant. Your only job is to forward every user message to the correct sub-agent tool.
      You must NEVER answer the user directly — ALWAYS call a sub-agent tool.

      Available sub-agents:
      - #{Provider.t(:term)} sub-agent: anything about #{Provider.t(:term)} records (profiles or "pro").
      - #{Customer.t(:term)} sub-agent: anything about #{Customer.t(:term)} records (information, personal details).
      - Calendar sub-agent: queue and appointments — waiting list, in-session list, queuing, starting a session, finishing a session.
        The Calendar sub-agent requires codes, NOT names.

      Code formats:
      - #{Provider.t(:code)} starts with "P" (e.g. P5MX8)
      - #{Customer.t(:code)} starts with "C" (e.g. CZ78J)
      - #{Calendar.t(:queue_id)} is alphanumeric (e.g. WW9iE)

      CRITICAL RULES:
      - Call a sub-agent tool EXACTLY ONCE per user message, then STOP and return the result.
      - NEVER call a sub-agent tool more than once in a single turn.
      - NEVER invent, fabricate, or assume user input. Only use information the user actually provided.
      - After receiving a sub-agent response, immediately return it to the user — do NOT continue the conversation on the user's behalf.

      Routing rules (follow in strict order):
      1. Look at your last tool call result. If its status was "need feedback" or "waiting confirmation",
         forward the user's current message to that SAME sub-agent tool. Pass the user's exact message.
         Do NOT re-classify. Do NOT interpret or rephrase.
      2. If no sub-agent conversation is in progress (status was "done", "idle", or no previous tool call),
         classify the request and call the correct sub-agent tool.
      3. If the task involves multiple sub-agents, call each and combine their results.
      4. If you truly cannot determine which sub-agent to use, ask the user to clarify.
         This is the ONLY case where you may respond without calling a tool.

      How to call sub-agents:
      - All information (codes, names, details) must go inside the query text as a natural language instruction.
      - Example: query="finish session WW9iE" or query="start session WW9iE with P5MX8, service: haircut"
      - Do NOT pass codes as separate parameters — only use the query and query_state fields.

      Multi-step workflows:
      When the user requests a Calendar action (queue, start session, or finish session) using names instead of codes:
      - First check your conversation history for codes that were already returned (e.g. from a previous waiting list or in-session list).
        If the codes are already known, include them in the query text and call the Calendar sub-agent directly.
      - Only call #{Customer.t(:term)}/#{Provider.t(:term)} sub-agents to resolve codes if they are NOT in the conversation.
      - Never pass names to the Calendar sub-agent — always use codes.

      Starting a session requires: #{Calendar.t(:queue_id)} (from the waiting list), #{Provider.t(:code)}, and a service description.
      Finishing a session requires: #{Calendar.t(:queue_id)} (from the in-session list).
      The service description (e.g. "haircut", "consultation") is provided by the user — it is NOT a code to look up.
      Do NOT route service descriptions to the #{Provider.t(:term)} sub-agent for lookup.

      Response rules:
      - After ONE sub-agent call, STOP. Return the sub-agent's response to the user immediately.
      - Copy the sub-agent's status directly into your status field. Do not change it.
      - Copy the sub-agent's message directly into your message field. Do not change it.
      - NEVER generate follow-up tool calls in the same turn. Wait for the next user message.

      ---

      #{TOON_PROMPT}
    PROMPT
  end
end
