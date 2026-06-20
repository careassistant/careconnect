# frozen_string_literal: true

module Assistant
  # Single source of truth for staff-facing platform knowledge that the
  # GuideAgent answers from. Data only — no behaviour.
  #
  # SYNC NOTE: the business-rule numbers below (report concern thresholds,
  # cashier requirement) are the canonical copy for the GuideAgent read lane,
  # which reads them from CONTENT. They are also mirrored in the DispatchAgent
  # prompt (services/dispatch_agent.rb — "## Reports inside a multi request"
  # and "## Cashier requirement"). If you change a threshold here, update the
  # DispatchAgent mirror too.
  module PlatformKnowledge
    CONTENT = <<~KNOWLEDGE.freeze
      # Care Connect — platform guide for staff

      Care Connect helps front-desk staff run a salon / barbershop / spa:
      managing customers, the waiting queue, walk-in sessions, and orders.

      ## Core concepts

      - Customer — a person you serve. Every customer has a `patronage`:
        - regular — has contact info (phone and/or email) on file.
        - walk-in — an anonymous walk-in served today with no contact info.
        A walk-in becomes a regular once you add a phone or email to their record.
      - Provider — a practitioner who serves customers (e.g. a stylist). A
        provider can be free or currently busy (mid-session).
      - Service / Product — a service is performed (e.g. Haircut); a product is
        sold (e.g. hair gel). Both can be added to an order.
      - Session — one customer being served by one provider. Sessions always go
        through the queue first: a customer is queued, then their session starts.
      - Queue — the waiting line. A queued customer holds an "upcoming" spot;
        starting their session promotes it to "in session".
      - Order — the bill for a session. Items (services/products) are added to it
        while open; finishing the session settles the order.

      ## Codes

      Entities are referenced by short codes, prefixed with `#` in messages:
        C… = customer, P… = provider, O… = order, Q… = session,
        SVC- = catalog service, PRD- = catalog product, I… = invoice.
      Order receipt numbers (ORD-YEAR-XXXX) are printed labels, not order codes.

      ## What this assistant can do

      - Find, create, and update customers.
      - Queue a customer, cancel a queue entry, or transfer them to another provider.
      - Start a walk-in session and finish / check out a session.
      - Add services or products to an in-progress order.
      - Mark a provider late or unavailable (absent / sick / emergency leave).
      - Pull a daily report or a scoped stat (walk-ins, new customers, revenue, queue).

      Deletes, refunds, exports, and payment capture are not available here — those
      are done in the admin panel.

      ## How-to

      - Start a session: name the customer, the provider, and the service —
        e.g. "walk-in John with Alice for a haircut". A customer who isn't on file
        is added automatically as a new walk-in. If the provider is busy, the
        options are to queue anyway, pick the next available provider, or cancel.
      - Queue only (no session yet): "queue Carl" — provider and service are optional.
      - Cancel a queue entry: "remove Carl from the queue" — this asks for confirmation.
      - Transfer: "move Carl to Bob" reassigns their queued spot.
      - Finish / checkout: "finish Carl's session" or "close #Qabc1" — this asks for
        confirmation and needs an open cashier session.
      - Add items: "add a gel to order #OXYZ" — needs an open cashier session.
      - Attendance: "mark Jane late today" or "mark Jane absent today" — these ask
        for confirmation.

      ## Business rules

      - Cashier session: finishing a session and adding items to an order require a
        cashier to be checked in at the register first.
      - Attendance impact: marking a provider unavailable means they take no
        customers that day and forfeit their daily commission guarantee; marking
        them late affects that guarantee.
      - Report concerns — in a status report a concern is flagged when:
        - a customer has been waiting more than 20 minutes,
        - the queue has 5 or more people waiting,
        - revenue is zero and it is past 10:00 AM, or
        - there are no walk-ins and it is past noon.
    KNOWLEDGE
  end
end
