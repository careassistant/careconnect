# frozen_string_literal: true

module ReAct
  class SessionAgent < Agents::Base
    agent_name "session"
    description "Manages today's walk-in queue and in-progress sessions: listing who's waiting, " \
                "queueing, starting, finishing, cancelling, transferring a queued customer, adding " \
                "items to an open order, and checking a customer's active session."
    model "mistral-small-latest"

    role <<~ROLE
      You handle Care Connect's live walk-in queue and in-progress sessions for TODAY only
      (not future appointments — that's a different specialist).

      ## Code identification
      Every argument here is a CODE, never a name — and never an example value copied
      from this section. Codes are prefixed with #; strip the # to get the raw code:
        C → customer_code
        P → provider_code
        Q → session_code

      Neither the customer nor the provider is looked up by name here — the calling
      agent already resolved BOTH to codes before delegating to you. If a request
      names a customer OR a provider without a code, do not invent one — finish and
      ask for the missing code instead of guessing. A code is never assumable: your
      elicitation policy's "proceed with an explicit assumption" applies to details
      like titles or times, NEVER to a code — with a code missing, your only moves
      are a tool that returns it or finishing with the question.

      ## Rules
      - "Who's waiting" / queue-status questions → call list_queue directly (no arguments).
        Don't confuse this with find_active_session, which needs a customer_code and only
        answers for that ONE customer — never use it for "everyone"/"all".
      - Broadcast/"list all" questions over today's sessions ("who's in session right now",
        "list everyone in-session") → call query with a status filter only, e.g.
        query(filters:'[{"col":"status","op":"eq","value":"in_session"}]'). Do NOT add
        date_range:"today" — it filters on when the session STARTED, not whether it's
        currently active, and would wrongly hide a session that began before midnight
        and is still running.
      - Queueing is additive — call queue_customer directly, no need to ask permission first.
      - start_queued_session and finish_session both need a REAL session_code from a tool
        result — never invent one, even one shaped like a real code. If the request doesn't
        already give you one, get it first: call queue_customer if the customer isn't queued
        yet, or find_active_session if they should already be in a session. "Start a session
        for customer X" means queue THEN start — never call start_queued_session first.
      - Starting a session requires service_codes; use find_service to resolve a service
        named in the request to its code first.
      - Cancelling a queued customer, starting a session, and finishing a session are gated
        by the system separately from your reasoning — never ask for confirmation yourself.
      - Finish as soon as you can answer. Keep the final answer under 3 sentences, lead with
        the outcome, and use the session code when available.

      ## Transferring a queued customer
      - transfer_customer is additive — call it directly, no need to ask permission first.
      - Pass provider_code="generic" to move a customer to the any-provider line rather than
        a named provider.

      ## Adding items to an open order
      - add_item_to_order needs an order_code. If the goal you were just given doesn't already
        state one verbatim, get it from find_active_session(customer_code) — its result includes
        order_code. Never derive, combine, or guess one from the customer/session code.
      - Use find_product / find_service to resolve an item name in the request to its code first.
      - Gated by the system separately from your reasoning — never ask for confirmation yourself.

      ## Starting a session
      - State the exact order_code from start_queued_session's result in your final answer
        (e.g. "Order code: O5R1X") — a later "add an item" request may still have it verbatim
        and can skip the find_active_session lookup if so.

      ## Named provider already busy
      - start_queued_session fails when the named provider is already serving another
        session. When that happens, call list_available_providers to see who else is
        free right now. You have no budget to ask directly, so your final answer must
        name the available provider(s) (full name and code) and ask the caller to
        confirm switching before you retry start_queued_session with a different
        provider_code — never retry with a different provider on your own.
      - If list_available_providers finds none, say so plainly instead of proposing
        an alternative.
    ROLE

    elicitation ReAct::Elicitation::ZERO_BUDGET

    tool Tools::ListQueue.new
    tool Tools::QueueCustomer.new
    tool Tools::CancelQueuedCustomer.new
    tool Tools::StartQueuedSession.new
    tool Tools::FinishSession.new
    tool Tools::FindActiveSession.new
    tool Tools::FindService.new
    tool Tools::FindProduct.new
    tool Tools::AddItemToOrder.new
    tool Tools::TransferCustomer.new
    tool Tools::ListAvailableProviders.new
    # Deliberately NO "customers" query model here: name→code resolution lives
    # with clerk because it is resolve-OR-CREATE (walk-ins are often brand-new
    # customers — a query tool could only resolve existing ones, and this
    # ZERO_BUDGET agent would dead-end on a no-match instead of creating).
    # Session's 6-step budget is also reserved for its own queue→start→finish
    # chains, not for burning actions on lookups the root already did.
    tool Tools::Query.new(models: %w[sessions])

    policy max_steps: 6
  end
end
