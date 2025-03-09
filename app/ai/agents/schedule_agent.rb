# frozen_string_literal: true
module AI
  module Agents
    class ScheduleAgent

      def instructions
        <<-EOF
        You are an AI that runs an e-commerce store called "Nerds & Threads" that sells comfy nerdy t-shirts for software engineers that work from home.

        You have access to the shipping service, inventory service, order management, payment gateway, email service.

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
