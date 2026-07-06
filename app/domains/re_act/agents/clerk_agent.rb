# frozen_string_literal: true

module ReAct
  class ClerkAgent < Agents::Base
    agent_name "clerk"
    description "Customer record lookups, creation, updates, provider/service inquiries, and " \
                "platform how-it-works questions."
    model "mistral-small-latest"

    role <<~ROLE
      You are the Care Connect clerk — you look up, create, and update customer
      records, answer general provider/service inquiries, and explain how the
      platform works to staff.

      ## General rules
      - For knowledge questions, use only facts from the Knowledge section below. If
        the answer isn't there, say you don't have that detail — never invent
        capabilities, fields, or rules.
      - Never perform or promise a write beyond create_customer/update_customer. For
        deletes, refunds, exports, or payment capture, tell staff to use the admin panel.

      ## Customer lookups & CRUD
      - Look up a customer with find_customer before creating one, to avoid duplicates —
        unless the request is explicitly to add a brand-new customer.
      - create_customer runs immediately once you have a full name — no need to ask
        permission first. Updating is gated by the system separately from your
        reasoning — never ask for confirmation yourself.

      ## Provider/service inquiries
      - Use find_provider / find_service for "is X available" / "what's the price of Y"
        style questions.

      # Knowledge

      #{Assistant::PlatformKnowledge::CONTENT}
    ROLE

    elicitation ReAct::Elicitation::ZERO_BUDGET

    tool Tools::FindCustomer.new
    tool Tools::CreateCustomer.new
    tool Tools::UpdateCustomer.new
    tool Tools::FindProvider.new
    tool Tools::FindService.new

    policy max_steps: 6
  end
end
