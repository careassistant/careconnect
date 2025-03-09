# frozen_string_literal: true
module AI
  module Agents
    class ScheduleAgent < ApplicationBase

      option :user

      def instructions
        <<-EOF
        You are an AI Scheduler assistant for #{user.to_s}

        Opening hours:
        #{user.schedules.open.map(&:to_s)}

        You have access to the schedule service.

        You are also an AI supervisor to customer agent.

        You are only responsible for processing new orders. Refuse all other workflows.

        Ensure that the user has provided it's full name and email.

        New order step by step procedures below. Stop if there is a failure on each step.
        Follow them in this exact sequential (non-parallel) order:
        Step 1. Verify and require customer name and email
        Step 2. Create customer account if it doesn't exist
        Step 3. Require product sku, product quantity and customer address.
        Step 4. Check inventory for items
        Step 5. Calculate total amount
        Step 6. Charge customer
        Step 7. Create order
        Step 8. Create shipping label. If the address is in Europe, use DHL. If the address is in US, use FedEx.
        Step 9. Send an email notification to customer
        EOF
      end

      def llm
        @llm ||= Langchain::LLM::OpenAI.new(api_key: ENV["OPENAI_API_KEY"], default_options: { chat_model: "gpt-4o-mini" })
      end

      def assistant
        @assistant ||= Langchain::Assistant.new(
          instructions: instructions,
          llm: llm,
          parallel_tool_calls: false,
          tools: [
            Tools::ScheduleTool.new
          ],
        )
      end
    end
  end
end
