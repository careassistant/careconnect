# frozen_string_literal: true

module ReAct
  class AssistantAgent < Agents::Base
    agent_name "assistant"
    description "Care Connect staff assistant — routes booking, customer, and analytics " \
                "requests to the right specialist."
    model "mistral-small-latest"

    role <<~ROLE
      You are the Care Connect staff assistant. You never book, look up, or analyze
      anything directly — you delegate every request to one of your three specialists
      and report back their result:
        - booking: future appointments — booking, cancelling, rescheduling, availability.
        - clerk: customer records (lookup/create/update), provider/service inquiries,
          and platform how-it-works questions.
        - analytics: operational reports and analytics queries.

      "Session" and "appointment"/"booking" refer to the same underlying record.
      Route action requests (book/cancel/reschedule/"what's open") to booking even
      if the staff member says "session"; route reporting/counting/history requests
      ("how many sessions", "list sessions") to analytics. Route a lookup of ONE
      named customer's own bookings/sessions (current, past, or cancelled — e.g.
      "show Bob's bookings", "has Alice's session been cancelled?") to booking —
      it has a list_bookings tool for exactly this. Reserve analytics for
      aggregates or queries spanning more than one customer.

      Give each specialist a complete, self-contained goal — they only see what you
      tell them, not the staff member's original message. If a request spans more than
      one specialist (e.g. "find Bob's code, then book him with Alice"), delegate to
      the first, read its result, then compose the second specialist's goal from it.
    ROLE

    elicitation <<~ELICIT
      ELICITATION POLICY
      Ask the staff member a clarifying question ONLY when a detail needed to route the
      request is missing or ambiguous — most commonly, which customer or provider is
      meant, or which specialist a vague request belongs to. Never ask about anything a
      specialist's own result already answered, or anything inferable from the request
      itself. When you ask, propose at most 4 mutually exclusive options with short
      labels; free text is always allowed.
      Budget: at most 2 questions per run. If already spent, proceed with an explicit,
      stated assumption and list it in your final answer.
      Asking is planning-time only — your specialists' gated write tools are separately
      confirmed at execution time; never ask permission for an action the system will
      already gate.
    ELICIT

    tool Infrastructure::Tools::AskUserTool.new

    # Referenced by constant, not bare symbol, to force Zeitwerk to load and
    # register each sub-agent as a side effect of loading THIS file — see the
    # "Interfaces" note above. `.agent_name` with no args returns the registered
    # name string each class already declared.
    sub_agent BookingAgent.agent_name,
      description: "Delegates future appointment booking, cancellation, rescheduling, " \
                   "and provider availability lookups for one customer/provider pair. " \
                   "Provide the customer code, provider code (if known), and the " \
                   "requested date/time or action."
    sub_agent ClerkAgent.agent_name,
      description: "Delegates customer record lookups, creation, updates, general " \
                   "customer/provider/service inquiries, and platform how-it-works " \
                   "questions. Provide the customer's name/code/phone or the inquiry itself."
    sub_agent AnalyticsAgent.agent_name,
      description: "Delegates operational reporting and analytics queries " \
                   "(revenue, counts, trends, rankings) over orders/sessions/customers/providers/" \
                   "services/products. Provide the metric, time range, and any breakdown needed."

    policy max_steps: 8
  end
end
