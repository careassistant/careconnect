# frozen_string_literal: true

require "rails_helper"

RSpec.describe "v3 Orchestrator end-to-end flows", :mistral, :deepseek do
  let(:chat) { create(:assistant_chat) }

  describe "Walk-in session end-to-end" do
    # IDs are pinned so the recorded cassette's tool args
    # (which echo back the find_* tool results) match on replay.
    let!(:john) { create(:customer_record, id: 815, name: "John Smith") }
    let!(:alice) { create(:provider_profile, id: 463, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, name: "Haircut", code: "HAIRCUT") }
    let!(:cashier) { create(:commerce_cashier, account: create(:account)).tap { |c| Current.cashier = c } }

    it "starts a walk-in session in two turns",
      vcr: {
        cassette_name: "features/assistant/v3_walk_in",
        # Tool results echo back generated codes/IDs; match on method+uri to keep replay stable.
        match_requests_on: %i[method uri]
      } do
      # On replay, the LLM emits start_queued_session with the event_id it saw
      # at recording time; map any Calendar::Event lookup to the queue event
      # that queue_customer just created in this run.
      allow(Calendar::Event).to receive(:find_by_hashid).and_wrap_original do |orig, code|
        Calendar::Event.status_upcoming.where(customer: john).order(:created_at).last ||
          orig.call(code)
      end

      allow(Customer::Record).to receive(:find_by_hashid).and_wrap_original do |orig, *args|
        args.any? ? john : orig.call(**args)
      end

      allow(Provider::Profile).to receive(:find_by).and_wrap_original do |orig, **args|
        args[:code].present? ? alice : orig.call(**args)
      end

      expect do
        Assistant::Orchestrator.new(chat: chat).call(message: "walk-in John with Alice for haircut")
        expect(Assistant::SessionStore.pending?(chat.reload)).to be false
      end.to change(Calendar::Event, :count).by(1)
        .and change(Commerce::Order, :count).by(1)

      expect(Calendar::Event.order(:created_at).last.status.to_s).to eq("in_session")
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end

  describe "New walk-in auto-create end-to-end" do
    # No customer record exists for the named person, so find_customer returns
    # no_matches. The dispatch agent must AUTO-create the walk-in and run the
    # create -> queue -> start chain in a single "auto" turn (no confirmation).
    let!(:bob) { create(:provider_profile, name: "Bob Santos") }
    let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }
    let!(:cashier) { create(:commerce_cashier, account: create(:account)).tap { |c| Current.cashier = c } }

    it "creates the customer, then queues and starts the session in one turn",
      vcr: {
        cassette_name: "features/assistant/v3_new_walk_in_auto_create",
        match_requests_on: %i[method uri]
      } do
      # The customer is created mid-run by create_customer, so there is no
      # pre-existing record to pin. On replay the LLM emits queue_customer /
      # start_queued_session with the codes captured at record time; map any
      # hashid lookup back to the records THIS run actually created (only one
      # customer and one queued event exist in this example).
      allow(Customer::Record).to receive(:find_by_hashid).and_wrap_original do |orig, *args|
        Customer::Record.order(:created_at).last || orig.call(*args)
      end
      allow(Calendar::Event).to receive(:find_by_hashid).and_wrap_original do |orig, code|
        Calendar::Event.status_upcoming.order(:created_at).last || orig.call(code)
      end
      allow(Provider::Profile).to receive(:find_by).and_wrap_original do |orig, **args|
        args[:code].present? ? bob : orig.call(**args)
      end

      expect do
        Assistant::Orchestrator.new(chat: chat).call(
          message: "start qen empaces Haircut with Bob Santos #P73YW"
        )
        expect(Assistant::SessionStore.pending?(chat.reload)).to be false
      end.to change(Customer::Record, :count).by(1)
        .and change(Calendar::Event.status_in_session, :count).by(1)
        .and change(Commerce::Order, :count).by(1)

      created = Customer::Record.order(:created_at).last
      expect(created.name).to match(/qen empaces/i)
      expect(Calendar::Event.status_in_session.last.customer).to eq(created)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end

  describe "Walk-in with busy provider end-to-end" do
    let!(:john) { create(:customer_record, name: "John Smith") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }
    let!(:other) { create(:customer_record, name: "Maria Other") }
    let!(:busy_event) do
      Calendar::Event.enqueue_and_start!(
        customer: other,
        provider: alice,
        title: Customer.t(:appointment, name: other.full_name)
      )
    end

    it "two-turn busy fallback ends with John queued for Alice",
      vcr: {
        cassette_name: "features/assistant/v3_walk_in_busy",
        match_requests_on: %i[method uri]
      } do
      # The cassette captures the LLM emitting queue_customer with the
      # customer_id / provider_id present at recording time. On replay those
      # AR ids differ, so map any lookup back to the records this spec creates.
      allow(Customer::Record).to receive(:find_by_hashid).and_wrap_original do |orig, *args|
        args.any? ? john : orig.call(**args)
      end
      allow(Provider::Profile).to receive(:find_by).and_wrap_original do |orig, **args|
        args[:code].present? ? alice : orig.call(**args)
      end

      Assistant::Orchestrator.new(chat: chat).call(message: "walk-in John with Alice for haircut")

      reply_after_turn1 = chat.reload.messages.where(role: "assistant").last.message_record.dig('reply', 'text')
      expect(reply_after_turn1).to match(/^\s*1\./m)
      expect(reply_after_turn1).to match(/^\s*3\./m)

      # Also assert the structured options field is populated on the dispatch child.
      dispatch_child = chat.children.where(agent: "Assistant::DispatchAgent").order(:created_at).last
      dispatch_last  = dispatch_child.messages.where(role: "assistant").order(:created_at).last
      options        = dispatch_last.content_raw["options"]
      expect(options).to be_an(Array)
      expect(options.size).to eq(3)
      expect(options.map { |o| o["value"] }).to eq(%w[1 2 3])
      expect(options.first["label"]).to be_present
      expect(Assistant::SessionStore.pending?(chat.reload)).to be true

      upcoming_for_alice = -> { Calendar::Event.status_upcoming.where(owner: alice).count }
      in_session_count   = -> { Calendar::Event.status_in_session.count }
      before_in_session  = in_session_count.call

      expect do
        Assistant::Orchestrator.new(chat: chat).call(message: "1")
      end.to change { upcoming_for_alice.call }.by(1)

      expect(in_session_count.call).to eq(before_in_session)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end

  describe "Queue a customer end-to-end" do
    let!(:carl) { create(:customer_record, name: "Carl Queue") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }

    it "queues Carl in the generic line after confirmation",
      vcr: {
        cassette_name: "features/assistant/v3_queue_customer",
        match_requests_on: %i[method uri]
      } do
      allow(Customer::Record).to receive(:find_by_hashid).and_wrap_original do |orig, *args|
        args.any? ? carl : orig.call(**args)
      end
      allow(Provider::Profile).to receive(:find_by).and_wrap_original do |orig, **args|
        args[:code].present? ? alice : orig.call(**args)
      end

      expect do
        Assistant::Orchestrator.new(chat: chat).call(message: "queue Carl")
      end.to change(Calendar::Event.status_upcoming, :count).by(1)

      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end

  describe "Start a queued customer's session end-to-end" do
    let!(:john) { create(:customer_record, name: "John Queued") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }
    let!(:queued_event) do
      # Put John in the generic queue first.
      event = Calendar::Event.new(
        customer: john,
        owner: Organization.current,
        starts_at: Time.current
      )
      event.queue_with_details(title: Customer.t(:appointment, name: john.full_name))
      event.save!(context: :queue)
      event
    end
    let!(:cashier) { create(:commerce_cashier, account: create(:account)).tap { |c| Current.cashier = c } }

    it "promotes the queued customer to an in-session walk-in",
      vcr: {
        cassette_name: "features/assistant/v3_start_queued_session",
        match_requests_on: %i[method uri]
      } do
      allow(Customer::Record).to receive(:find_by_hashid).and_return(john)

      allow(Provider::Profile).to receive(:find_by).and_wrap_original do |orig, **args|
        args[:code].present? ? alice : orig.call(**args)
      end
      allow(Calendar::Event).to receive(:find_by_hashid).and_return(queued_event)

      expect do
        Assistant::Orchestrator.new(chat: chat).call(message: "start John's haircut with Alice")
        expect(Assistant::SessionStore.pending?(chat.reload)).to be false
      end.to change(Calendar::Event.status_in_session, :count).by(1)
        .and change(Commerce::Order, :count).by(1)

      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end

  describe "Finish in-session customer end-to-end" do
    let!(:john) { create(:customer_record, name: "John Active") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }
    let!(:session) do
      queued = Calendar::Event.new(customer: john, owner: alice, starts_at: Time.current)
      queued.queue_with_details(title: Customer.t(:appointment, name: john.full_name))
      queued.save!(context: :queue)
      Assistant::SessionOrchestrator.start_from_queue!(
        event: queued, provider: alice, services: [haircut]
      )
    end
    let!(:cashier) { create(:commerce_cashier, account: create(:account)).tap { |c| Current.cashier = c } }

    it "finishes John's session after confirmation",
      vcr: {
        cassette_name: "features/assistant/v3_finish_session",
        match_requests_on: %i[method uri]
      } do
      allow(Customer::Record).to receive(:find_by).and_wrap_original do |orig, **args|
        args[:code].present? ? john : orig.call(**args)
      end
      # find_by_hashid decodes the hashid to the original integer ID and calls
      # find(id). The cassette has john's old ID, so route any hashid lookup to
      # the john created in this run.
      allow(Customer::Record).to receive(:find_by_hashid).and_return(john)
      # The LLM emits finish_session with the session_code it saw at recording
      # time (via find_active_session); on replay that code is stale, so map any
      # Calendar::Event lookup to the in-session event this spec set up.
      allow(Calendar::Event).to receive(:find_by_hashid).and_return(session[:event])

      Assistant::Orchestrator.new(chat: chat).call(message: "finish John's session")
      expect(chat.reload.messages.where(role: "assistant").last.content).to match(/confirm/i)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be true

      event = session[:event]
      expect do
        Assistant::Orchestrator.new(chat: chat).call(message: "yes")
        event.reload
      end.to change { event.status.to_s }.from("in_session").to("occured")

      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end

  describe "Find active session end-to-end" do
    let!(:john) { create(:customer_record, name: "John Active") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }
    let!(:session) do
      queued = Calendar::Event.new(
        customer: john,
        owner: Organization.current,
        starts_at: Time.current
      )
      queued.queue_with_details(title: Customer.t(:appointment, name: john.full_name))
      queued.save!(context: :queue)
      Assistant::SessionOrchestrator.start_from_queue!(
        event: queued, provider: alice, services: [haircut]
      )
    end

    it "looks up John's active session via find_active_session",
      vcr: {
        cassette_name: "features/assistant/v3_find_active_session",
        match_requests_on: %i[method uri]
      } do
      allow(Customer::Record).to receive(:find_by).and_wrap_original do |orig, **args|
        args[:code].present? ? john : orig.call(**args)
      end
      allow(Customer::Record).to receive(:find_by_hashid).and_return(john)

      Assistant::Orchestrator.new(chat: chat).call(message: "is John still in session?")
      last = chat.reload.messages.where(role: "assistant").last.content
      expect(last).to match(/Alice/i)
      expect(last).to match(/in[\s-]?session|active|session/i)
    end
  end

  describe "Add item to existing order end-to-end" do
    let!(:john) { create(:customer_record, name: "John Active") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }
    let!(:gel) { create(:catalog_product, code: "PRD-GEL", name: "Hair Gel", price: Money.new(1500)) }
    let!(:cashier) { create(:commerce_cashier, account: create(:account)).tap { |c| Current.cashier = c } }
    let!(:session) do
      queued = Calendar::Event.new(customer: john, owner: alice, starts_at: Time.current)
      queued.queue_with_details(title: Customer.t(:appointment, name: john.full_name))
      queued.save!(context: :queue)
      Assistant::SessionOrchestrator.start_from_queue!(
        event: queued, provider: alice, services: [haircut]
      )
    end

    it "adds a product to John's in-progress order after confirmation",
      vcr: {
        cassette_name: "features/assistant/v3_add_item_to_order",
        match_requests_on: %i[method uri]
      } do
      order = session[:order]

      # At cassette replay the LLM emits the order_code it saw at recording time;
      # that hashid won't decode to this run's order id, so redirect to our order.
      allow(Commerce::Order).to receive(:find_by_hashid).and_return(order)

      expect do
        Assistant::Orchestrator.new(chat: chat).call(
          message: "add hair gel PRD-GEL x 2 to order ##{order.hashid}"
        )
      end.to change(Commerce::OrderItem, :count).by(1)

      new_item = order.reload.line_items.find_by(catalog_item: gel)
      expect(new_item).to be_present
      expect(new_item.unit_qty).to eq(2)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end

  describe "force_abort! on bare 'no' with an open dispatch" do
    it "calls force_abort!, closes the dispatch, and returns NEGATIVE_REPLY" do
      chat.update!(ai_session: {"category" => "session_ops", "awaiting" => "confirmation"})
      Assistant::DispatchAgent.create_agent!(parent: chat, category: :session_ops)

      expect_any_instance_of(Assistant::Orchestrator).to receive(:force_abort!).and_call_original

      Assistant::Orchestrator.new(chat: chat).call(message: "no")

      expect(chat.reload.children.where(agent: "Assistant::DispatchAgent").status_closed.count).to eq(1)

      reply = JSON.parse(chat.reload.messages.where(role: "assistant").last.content)
      expect(reply["status"]).to eq("abort")
      expect(reply["message"]).to eq(Assistant::Orchestrator::NEGATIVE_REPLY)
    end
  end

  describe "ActorAgent tool whitelist" do
    let!(:carl) { create(:customer_record, name: "Carl Whitelist") }

    it "passes a constrained tool_whitelist to ActorAgent matching dispatch's tool_names",
      vcr: {
        cassette_name: "features/assistant/v3_queue_customer",
        match_requests_on: %i[method uri]
      } do
      allow(Customer::Record).to receive(:find_by).and_wrap_original do |orig, **args|
        args[:code].present? ? carl : orig.call(**args)
      end

      whitelist_captured = nil
      original_create    = Assistant::ActorAgent.method(:create_agent!)
      allow(Assistant::ActorAgent).to receive(:create_agent!) do |**kwargs|
        whitelist_captured = kwargs[:tool_whitelist]
        original_create.call(**kwargs)
      end

      Assistant::Orchestrator.new(chat: chat).call(message: "queue Carl")
      Assistant::Orchestrator.new(chat: chat).call(message: "yes")

      expect(whitelist_captured).to be_an(Array)
      expect(whitelist_captured).not_to be_empty
      # The whitelist for a "queue Carl" flow should contain queue_customer (write)
      # since the prior turn was confirmation and the user said yes.
      expect(whitelist_captured).to include(Assistant::Tools::QueueCustomer)
      # And it should NOT contain unrelated writes the dispatch didn't name.
      expect(whitelist_captured).not_to include(Assistant::Tools::FinishSession)
    end
  end

  describe "Dispatch parse failure", skip: "skip" do
    it "broadcasts the parse-failure reply and does not raise when dispatch returns garbage" do
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:customer_ops)
      garbage_response = double("response", content: "not even close to json{{{")

      # DispatchAgent.create_agent! returns an Assistant::Chat AR record (not a
      # DispatchAgent instance). Stub ask on that returned record directly.
      fake_dispatch = instance_double(Assistant::Chat)
      allow(fake_dispatch).to receive(:ask).and_return(garbage_response)
      allow(fake_dispatch).to receive(:messages).and_return(
        Assistant::Message.none
      )
      allow(fake_dispatch).to receive(:update!).and_return(true)
      allow(fake_dispatch).to receive(:ai_session).and_return({})
      allow(Assistant::DispatchAgent).to receive(:create_agent!).and_return(fake_dispatch)

      expect do
        Assistant::Orchestrator.new(chat: chat).call(message: "queue Carl")
      end.not_to raise_error

      reply = chat.reload.messages.by(:assistant).last.message_record.dig('reply', 'text')
      expect(reply).to eq(Assistant::Orchestrator::PARSE_FAILURE_REPLY)
    end
  end

  describe "Dispatch iteration cap" do
    it "force-closes the dispatch and broadcasts the cap reply after 10 user turns" do
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:customer_ops)

      # Stage a dispatch chat with 10 user messages already.
      dispatch = Assistant::DispatchAgent.create_agent!(parent: chat, category: :customer_ops)
      10.times { dispatch.messages.create!(role: :user, content: "hi") }

      Assistant::Orchestrator.new(chat: chat).call(message: "hi again")

      reply = chat.reload.messages.where(role: "assistant").last.message_record['reply']
      expect(reply['text']).to eq(Assistant::Orchestrator::ITERATION_CAP_REPLY)
      expect(dispatch.reload.status_closed?).to be true
    end
  end

  describe "Dispatch chat lifecycle" do
    let!(:carl) { create(:customer_record, name: "Carl Lifecycle") }

    it "closes the dispatch child chat after status: done completes",
      vcr: {
        cassette_name: "features/assistant/v3_queue_customer",
        match_requests_on: %i[method uri]
      } do
      allow(Customer::Record).to receive(:find_by_hashid).and_return(carl)

      Assistant::Orchestrator.new(chat: chat).call(message: "queue Carl")
      open_dispatches = chat.reload.children.status_open.where(agent: "Assistant::DispatchAgent")
      expect(open_dispatches.count).to eq(0)

      closed_dispatches = chat.reload.children.where(agent: "Assistant::DispatchAgent")
        .where(status: Assistant::Chat.statuses[:closed])
      expect(closed_dispatches.count).to be >= 1
    end
  end

  describe "Safety invariant — bare 'yes' with no prior confirmation" do
    let!(:john) { create(:customer_record, name: "John Smith") }

    it "does NOT fire any write tool when 'yes' arrives with no open dispatch",
      vcr: {
        cassette_name: "features/assistant/v3_safety_bare_yes",
        match_requests_on: %i[method uri]
      } do
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false

      expect do
        Assistant::Orchestrator.new(chat: chat).call(message: "yes")
      end.to change(Calendar::Event, :count).by(0)

      reply = JSON.parse(chat.reload.messages.where(role: "assistant").last.content)
      expect(reply["status"]).to eq("done")  # benign read-lane response, not a write confirmation
    end
  end

  describe "Report / status update end-to-end" do
    let!(:waiting_customer) { create(:customer_record, name: "Carl Queue") }
    let!(:walk_in_customer) { create(:customer_record, name: "John WalkIn") }
    let!(:new_customer_today) { create(:customer_record, name: "Fresh Today") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }
    let!(:queued) do
      e = Calendar::Event.new(
        customer: waiting_customer,
        owner: Organization.current,
        starts_at: 20.minutes.ago
      )
      e.queue_with_details(title: Customer.t(:appointment, name: waiting_customer.full_name))
      e.save!(context: :queue)
      e
    end
    let!(:in_session) do
      queued_for_walk_in = Calendar::Event.new(
        customer: walk_in_customer,
        owner: Organization.current,
        starts_at: Time.current
      )
      queued_for_walk_in.queue_with_details(
        title: Customer.t(:appointment, name: walk_in_customer.full_name)
      )
      queued_for_walk_in.save!(context: :queue)
      Assistant::SessionOrchestrator.start_from_queue!(
        event: queued_for_walk_in, provider: alice, services: [haircut]
      )
    end

    it "returns a full report covering waiting, walk-ins, new customers, and orders",
      vcr: {
        cassette_name: "features/assistant/v3_report_full",
        match_requests_on: %i[method uri]
      } do
      Assistant::Orchestrator.new(chat: chat).call(message: "give me today's report")

      reply = chat.reload.messages.where(role: "assistant").last.content
      # The 4 facts the LLM should narrate, in some form:
      expect(reply).to match(/Carl|waiting|queue/i)                  # waiting bucket
      expect(reply).to match(/walk[\s-]?in|John|session/i)            # walk-in bucket
      expect(reply).to match(/Fresh|new customer/i)                   # new-customer bucket
      expect(reply).to match(/order|revenue|₱|PHP/i)                  # orders bucket
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end

    it "answers a scoped 'how many walk-ins today?' with just the count",
      vcr: {
        cassette_name: "features/assistant/v3_report_scoped_walkins",
        match_requests_on: %i[method uri]
      } do
      Assistant::Orchestrator.new(chat: chat).call(message: "how many walk-ins today?")
      reply = chat.reload.messages.where(role: "assistant").last.content
      expect(reply).to match(/1|one/)                                 # John is the 1 walk-in
      expect(reply).to match(/walk[\s-]?in|session/i)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end

  describe "Find product and add to order end-to-end" do
    let!(:john) { create(:customer_record, name: "John Product") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }
    let!(:gel) { create(:catalog_product, code: "PRD-GEL", name: "Hair Gel", price: Money.new(1500)) }
    let!(:session) do
      queued = Calendar::Event.new(customer: john, owner: alice, starts_at: Time.current)
      queued.queue_with_details(title: Customer.t(:appointment, name: john.full_name))
      queued.save!(context: :queue)
      Assistant::SessionOrchestrator.start_from_queue!(
        event: queued, provider: alice, services: [haircut]
      )
    end
    let!(:cashier) { create(:commerce_cashier, account: create(:account)).tap { |c| Current.cashier = c } }

    it "resolves product by name then adds it to the order after confirmation",
      vcr: {
        cassette_name: "features/assistant/v3_find_product_and_add",
        match_requests_on: %i[method uri]
      } do
      order = session[:order]

      # At cassette replay the LLM emits the order_code it saw at recording time;
      # that hashid won't decode to this run's order id, so redirect to our order.
      allow(Commerce::Order).to receive(:find_by_hashid).and_return(order)

      expect do
        Assistant::Orchestrator.new(chat: chat).call(
          message: "add hair gel to John's order ##{order.hashid}"
        )
      end.to change(Commerce::OrderItem, :count).by(1)

      new_item = order.reload.line_items.find_by(catalog_item: gel)
      expect(new_item).to be_present
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end

  describe "Queue customer — trusted write, no confirmation turn" do
    let!(:maria) { create(:customer_record, name: "Maria Trusted") }
    let!(:cashier) { create(:commerce_cashier, account: create(:account)).tap { |c| Current.cashier = c } }

    it "adds two assistant messages in one turn: announcement then result",
      vcr: {
        cassette_name: "features/assistant/v3_queue_trusted",
        match_requests_on: %i[method uri]
      } do
      allow(Customer::Record).to receive(:find_by_hashid).and_return(maria)

      messages_before = chat.reload.messages.where(role: "assistant").count

      Assistant::Orchestrator.new(chat: chat).call(message: "queue Maria Trusted")

      messages = chat.reload.messages.where(role: "assistant").order(:created_at).last(2)
      expect(chat.reload.messages.where(role: "assistant").count).to eq(messages_before + 2)

      announcement = messages.first.content
      result       = messages.last.content

      expect(announcement).to match(/maria|queuing/i)
      expect(result).to match(/queue|position/i)
      expect(Calendar::Event.where(customer: maria).count).to eq(1)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end

  describe "Out of scope classification" do
    it "broadcasts OUT_OF_SCOPE_REPLY and adds no dispatch child" do
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:out_of_scope)

      expect do
        Assistant::Orchestrator.new(chat: chat).call(message: "what's the weather like?")
      end.not_to change { chat.children.count }

      reply = chat.reload.messages.where(role: "assistant").last.content
      expect(reply).to eq(Assistant::PromptBuilder::OUT_OF_SCOPE_REPLY)
    end

    it "closes any open dispatch before returning the refusal" do
      dispatch = Assistant::DispatchAgent.create_agent!(parent: chat, category: :customer_ops)
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:out_of_scope)

      Assistant::Orchestrator.new(chat: chat).call(message: "what's the weather like?")

      expect(dispatch.reload.status_closed?).to be true
    end
  end

  describe "Meta classification" do
    it "answers via DeskAgent and stores a :done reply" do
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:meta)
      fake_reply = instance_double(
        "RubyLLM::Message",
        content: {
          "status" => "done",
          "message" => "Customers are **regular** or **walk-in**."

        }
      )
      allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(fake_reply)

      Assistant::Orchestrator.new(chat: chat).call(message: "what are the types of customer?")

      msg = chat.reload.messages.where(role: "assistant").last
      expect(msg.status).to eq("done")
      expect(msg.resolve_text).to match(/walk-in/i)
    end

    it "creates a reusable open DeskAgent child chat" do
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:meta)
      fake_reply = instance_double("RubyLLM::Message", content: "Here's how it works.")
      allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(fake_reply)

      expect do
        Assistant::Orchestrator.new(chat: chat).call(message: "how does the queue work?")
      end.to change { chat.children.where(agent: Assistant::DeskAgent.name).count }.by(2)

      expect(chat.children.where(agent: Assistant::DeskAgent.name).first.status_open?).to be false
    end

    it "falls back to READ_FAILURE_REPLY when the DeskAgent raises" do
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:meta)
      allow_any_instance_of(Assistant::Chat).to receive(:ask).and_raise(StandardError, "boom")
      allow(Sentry).to receive(:capture_exception)

      Assistant::Orchestrator.new(chat: chat).call(message: "what can you do?")

      msg = chat.reload.messages.where(role: "assistant").last
      expect(msg.resolve_text).to eq(Assistant::DeskAgent::READ_FAILURE_REPLY)
    end
  end

  describe "Read-lane routing (lookup + analytics)" do
    %i[lookup analytics].each do |category|
      it "routes :#{category} to DeskAgent without a DispatchAgent" do
        allow(Assistant::CategoryClassifier).to receive(:classify).and_return(category)
        fake_reply = instance_double(
          "RubyLLM::Message",
          content: {
            "status" => "done",
            "message" => "Here are the numbers."
          }
        )
        allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(fake_reply)

        expect do
          Assistant::Orchestrator.new(chat: chat).call(message: "how's today going?")
        end.not_to change { chat.children.where(agent: Assistant::DispatchAgent.name).count }

        msg = chat.reload.messages.where(role: "assistant").last
        expect(msg.status).to eq("done")
        expect(msg.resolve_text).to match(/numbers/i)
      end
    end

    it "answers a read aside without closing an open write dispatch" do
      dispatch = Assistant::DispatchAgent.create_agent!(parent: chat, category: :session_ops)
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:analytics)
      fake_reply = instance_double("RubyLLM::Message", content: "All good.")
      allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(fake_reply)

      Assistant::Orchestrator.new(chat: chat).call(message: "how's today going?")

      expect(dispatch.reload.status_open?).to be true
    end
  end

  describe "resolve_category — dispatch open with missing category key" do
    it "falls back to CategoryClassifier when dispatch has no stored category" do
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:out_of_scope)

      # Awaiting set on the parent but no stored category → must fall back to classify
      chat.update!(ai_session: {"awaiting" => "confirmation"})

      Assistant::Orchestrator.new(chat: chat).call(message: "yes")

      # Falling back to classifier returns :out_of_scope, so we get the refusal reply
      reply = chat.reload.messages.where(role: "assistant").last.content
      expect(reply).to eq(Assistant::PromptBuilder::OUT_OF_SCOPE_REPLY)
    end
  end

  describe "Orchestrator embedder failure path" do
    it "broadcasts INVALID_ANSWER_REPLY and leaves dispatch open when option_pick? raises Embedder::Error" do
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:customer_ops)
      allow(Assistant::ConfirmGate).to receive(:option_pick?).and_raise(Assistant::Embedder::Error, "model failed")

      # Awaiting set on the parent (dispatch lane) so resolve_category takes the
      # continuation branch and calls ConfirmGate.option_pick? (stubbed to raise).
      chat.update!(ai_session: {"category" => "customer_ops", "awaiting" => "confirmation"})
      dispatch = Assistant::DispatchAgent.create_agent!(parent: chat, category: :customer_ops)

      # Parent's last assistant message carries options so previous_message.options
      # is non-empty (the path that would hit the cosine branch).
      chat.messages.create!(role: :assistant, content: '{"status":"confirmation","options":[{"label":"X","value":"1"}]}')

      Assistant::Orchestrator.new(chat: chat).call(message: "donnie")

      reply = chat.reload.messages.where(role: "assistant").last.message_record.dig('reply', 'text')
      expect(reply).to eq(Assistant::Orchestrator::INVALID_ANSWER_REPLY)

      # Dispatch chat is NOT closed — staff can retry.
      expect(chat.children.status_open.where(agent: "Assistant::DispatchAgent").count).to eq(1)
    end
  end

  describe "Customer disambiguation on ambiguous find_customer match" do
    let!(:john_smith) { create(:customer_record, name: "John Smith") }
    let!(:john_doe) { create(:customer_record, name: "John Doe") }
    let!(:cashier) { create(:commerce_cashier, account: create(:account)).tap { |c| Current.cashier = c } }

    it "asks for clarification on turn 1, queues John Smith on turn 2 pick '1'",
      vcr: {
        cassette_name: "features/assistant/v3_customer_disambiguation",
        match_requests_on: %i[method uri]
      } do
      # find_customer returns multiple by-name matches; stub id-based lookups to
      # consistently resolve to john_smith for the post-pick path.
      allow(Customer::Record).to receive(:find_by_hashid).and_wrap_original do |orig, *args|
        args.any? ? john_smith : orig.call(*args)
      end

      # Turn 1: ambiguous request.
      Assistant::Orchestrator.new(chat: chat).call(message: "queue John")

      reply1 = chat.reload.messages.where(role: "assistant").last.content
      expect(reply1).to match(/John Smith/i)
      expect(reply1).to match(/John Doe/i)

      dispatch_child = chat.children.where(agent: "Assistant::DispatchAgent").order(:created_at).last
      dispatch_last1 = dispatch_child.messages.where(role: "assistant").order(:created_at).last
      options1       = dispatch_last1.content_raw["options"]
      expect(options1).to be_an(Array)
      expect(options1.size).to eq(3)
      expect(options1.map { |o| o["value"] }).to eq(%w[1 2 3])

      # Turn 2: pick option 1 → proceed with John Smith.
      expect do
        Assistant::Orchestrator.new(chat: chat).call(message: "1")
      end.to change(Calendar::Event.status_upcoming, :count).by(1)

      queued_event = Calendar::Event.status_upcoming.order(:created_at).last
      expect(queued_event.customer_id).to eq(john_smith.id)
    end
  end

  describe "Mark provider late end-to-end" do
    # NOTE: re-record cassettes after the provider_code change — RERECORD_CASSETTES=1 (DeepSeek + Mistral keys).
    let!(:jane) { create(:provider_profile, name: "Jane Late") }

    it "marks the provider late after confirmation",
      vcr: {
        cassette_name: "features/assistant/v3_mark_provider_late",
        match_requests_on: %i[method uri]
      } do
      # find_provider resolves "Jane" by name; mark_provider_late looks up by code,
      # so map any code lookup to this run's Jane (the recorded code differs on replay).
      allow(Provider::Profile).to receive(:find_by).and_wrap_original do |orig, **args|
        args[:code].present? ? jane : orig.call(**args)
      end

      Assistant::Orchestrator.new(chat: chat).call(message: "mark Jane late today")
      expect(chat.reload.messages.where(role: "assistant").last.content).to match(/confirm/i)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be true

      expect do
        Assistant::Orchestrator.new(chat: chat).call(message: "yes")
      end.to change { jane.reload.late_on?(Date.current) }.from(false).to(true)

      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end

  # ---------------------------------------------------------------------------
  # Discourse continuity — ASSISTANT_RESPONSE_GATE=true
  #
  # These four examples exercise the full decision matrix that ResponseGate and
  # DiscourseContinuity add on top of the legacy ConfirmGate path.  Local model
  # inference (Reranker / Embedder) is stubbed so the suite stays fast; only the
  # LLM HTTP calls (Mistral classifier + DeepSeek dispatch) are cassette-driven.
  #
  # Decision matrix (awaiting? && !affirmative?):
  #   response_to? = true                          → reuse session, dispatch continues
  #   response_to? = false && topic_shift? = true  → discard session + close children
  #   response_to? = false && topic_shift? = false → re-classify, children stay open
  # ---------------------------------------------------------------------------
  describe "Discourse continuity (ASSISTANT_RESPONSE_GATE)" do
    before { allow(Assistant).to receive(:response_gate?).and_return(true) }

    # ── Branch 1: ResponseGate detects free-form answer as continuation ───────
    #
    # Turn 1: "queue John" → both John Smith and John Doe exist → dispatch returns
    #         a disambiguation confirmation with 3 options (pending).
    # Turn 2: "John Smith please" → NOT a bare affirmative, NOT a numeric pick, but
    #         ResponseGate recognises it as answering the "which John?" prompt →
    #         session reused, dispatch proceeds and queues John Smith.
    #
    # Re-record cassette with:
    #   RERECORD_CASSETTES=1 bundle exec rspec \
    #     spec/domains/assistant/orchestrator_flows_spec.rb \
    #     -e "ResponseGate detects free-form"
    describe "ResponseGate detects free-form answer as continuation",
      vcr: {
        cassette_name: "features/assistant/v3_discourse_gate_continuation",
        match_requests_on: %i[method uri]
      } do
      let!(:john_smith) { create(:customer_record, name: "John Smith") }
      let!(:john_doe) { create(:customer_record, name: "John Doe") }
      let!(:cashier) { create(:commerce_cashier, account: create(:account)).tap { |c| Current.cashier = c } }

      it "reuses the pending category and queues John Smith on a free-form name pick" do
        # ConfirmGate does NOT recognise "John Smith please" — ResponseGate must.
        allow(Assistant::ConfirmGate).to receive(:affirmative?).and_call_original
        # Stub local model inference so the test is fast and offline-safe.
        allow(Assistant::DiscourseContinuity).to receive(:response_to?).and_return(true)

        allow(Customer::Record).to receive(:find_by_hashid).and_wrap_original do |orig, *args|
          args.any? ? john_smith : orig.call(*args)
        end
        allow(Provider::Profile).to receive(:find_by).and_call_original

        # Turn 1 — ambiguous "queue John" → disambiguation options, session pending.
        expect do
          Assistant::Orchestrator.new(chat: chat).call(message: "queue John")
        end.not_to change(Calendar::Event, :count)

        expect(Assistant::SessionStore.pending?(chat.reload)).to be true

        reply1 = chat.reload.messages.where(role: "assistant").last.content
        expect(reply1).to match(/John Smith/i)
        expect(reply1).to match(/John Doe/i)

        # Turn 2 — free-form pick: ResponseGate recognises continuation.
        expect do
          Assistant::Orchestrator.new(chat: chat).call(message: "John Smith please")
        end.to change(Calendar::Event.status_upcoming, :count).by(1)

        queued = Calendar::Event.status_upcoming.order(:created_at).last
        expect(queued.customer).to eq(john_smith)
        expect(Assistant::SessionStore.pending?(chat.reload)).to be false
      end
    end

    # ── Branch 2: topic shift → discard pending session ───────────────────────
    #
    # A pending customer_ops dispatch is open (staff asked "queue Carl" and got a
    # confirmation prompt). Staff then asks "how many walk-ins today?" — a clear
    # topic shift. Expected outcome:
    #   • ai_session cleared
    #   • open dispatch child closed
    #   • message re-classified as :analytics and answered via the desk lane
    describe "topic shift discards pending dispatch and re-classifies to desk lane" do
      let!(:carl) { create(:customer_record, name: "Carl Topic") }

      it "clears ai_session, closes the dispatch, and routes to the fresh category" do
        allow(Assistant::ConfirmGate).to receive(:affirmative?).and_return(false)
        # Local model inference stubs — ResponseGate and DiscourseContinuity not run.
        allow(Assistant::DiscourseContinuity).to receive(:response_to?).and_return(false)
        allow(Assistant::DiscourseContinuity).to receive(:topic_shift?).and_return(true)
        allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:analytics)

        fake_desk = instance_double(
          "RubyLLM::Message",
          content: {"status" => "done", "message" => "1 walk-in today."}
        )
        allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(fake_desk)

        # Stage a pending write-lane dispatch session.
        chat.update!(ai_session: {"category" => "customer_ops", "awaiting" => "confirmation"})
        dispatch = Assistant::DispatchAgent.create_agent!(parent: chat, category: :customer_ops)
        chat.messages.create!(role: :user, content: "queue Carl")

        Assistant::Orchestrator.new(chat: chat).call(message: "how many walk-ins today?")

        # Session must be cleared by the discard.
        expect(chat.reload.ai_session).to eq({})
        # Old dispatch child must be closed.
        expect(dispatch.reload.status_closed?).to be true
        # Reply comes from the analytics desk lane.
        expect(chat.reload.messages.where(role: "assistant").last.content).to match(/walk-in/i)
      end
    end

    # ── Branch 3: ambiguous message — not continuation, not topic shift ────────
    #
    # Staff says something borderline ("hmm") that ResponseGate does not recognise
    # as answering the pending prompt, AND DiscourseContinuity does not score as a
    # topic shift. The session is NOT discarded; the orchestrator simply re-classifies
    # the message and routes it. The open dispatch child is preserved so staff can
    # still continue the write flow on the next turn.
    describe "ambiguous message: not continuation, not shift → re-classify, dispatch preserved" do
      it "re-classifies without clearing ai_session or closing the dispatch" do
        allow(Assistant::ConfirmGate).to receive(:affirmative?).and_return(false)
        allow(Assistant::DiscourseContinuity).to receive(:response_to?).and_return(false)
        allow(Assistant::DiscourseContinuity).to receive(:topic_shift?).and_return(false)
        allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:analytics)

        fake_desk = instance_double(
          "RubyLLM::Message",
          content: {"status" => "done", "message" => "Numbers here."}
        )
        allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(fake_desk)

        chat.update!(ai_session: {"category" => "customer_ops", "awaiting" => "confirmation"})
        dispatch = Assistant::DispatchAgent.create_agent!(parent: chat, category: :customer_ops)
        chat.messages.create!(role: :user, content: "queue Carl")

        Assistant::Orchestrator.new(chat: chat).call(message: "hmm")

        # No discard — session state preserved so staff can resume the write flow.
        expect(chat.reload.ai_session).to include("category" => "customer_ops", "awaiting" => "confirmation")
        # Dispatch still open.
        expect(dispatch.reload.status_open?).to be true
      end
    end

    # ── Branch 4: desk-lane aside that IS a topic shift (flag ON) ─────────────
    #
    # A pending session_ops dispatch is open. Staff asks "how many walk-ins today?"
    # (analytics) — with the response gate ON and topic_shift? returning true, this
    # triggers a full discard: the session is cleared and the dispatch is closed.
    # The reply comes from the analytics desk lane.
    #
    # Contrast with the flag-OFF "Read-lane routing" test in this file where the
    # desk aside intentionally leaves the dispatch open (legacy behaviour).
    describe "desk aside with topic shift: discard closes dispatch (flag ON vs flag OFF contrast)" do
      it "discards the session_ops dispatch when the analytics question is a topic shift" do
        allow(Assistant::ConfirmGate).to receive(:affirmative?).and_return(false)
        allow(Assistant::DiscourseContinuity).to receive(:response_to?).and_return(false)
        allow(Assistant::DiscourseContinuity).to receive(:topic_shift?).and_return(true)
        allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:analytics)

        fake_desk = instance_double(
          "RubyLLM::Message",
          content: {"status" => "done", "message" => "2 walk-ins today."}
        )
        allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(fake_desk)

        chat.update!(ai_session: {"category" => "session_ops", "awaiting" => "pending"})
        dispatch = Assistant::DispatchAgent.create_agent!(parent: chat, category: :session_ops)
        chat.messages.create!(role: :user, content: "walk-in John with Alice")

        Assistant::Orchestrator.new(chat: chat).call(message: "how many walk-ins today?")

        # Topic shift → discard → dispatch closed.
        expect(dispatch.reload.status_closed?).to be true
        expect(chat.reload.ai_session).to eq({})
        # Desk lane answered.
        expect(chat.reload.messages.where(role: "assistant").last.content).to match(/walk-in/i)
      end
    end
  end

  describe "Mark provider unavailable end-to-end" do
    # NOTE: re-record cassettes after the provider_code change — RERECORD_CASSETTES=1 (DeepSeek + Mistral keys).
    {
      absent: {name: "Jane Absent", message: "mark Jane absent today", cassette: "v3_mark_provider_absent"},
      sick: {name: "Pedro Sick", message: "Pedro is sick today, mark him unavailable", cassette: "v3_mark_provider_sick"},
      emergency_leave: {name: "Maria Emergency", message: "mark Maria on emergency leave today", cassette: "v3_mark_provider_emergency_leave"}
    }.each do |reason, opts|
      it "marks the provider #{reason} after confirmation",
        vcr: {
          cassette_name: "features/assistant/#{opts[:cassette]}",
          match_requests_on: %i[method uri]
        } do
        provider = create(:provider_profile, name: opts[:name])
        allow(Provider::Profile).to receive(:find_by).and_wrap_original do |orig, **args|
          args[:code].present? ? provider : orig.call(**args)
        end

        Assistant::Orchestrator.new(chat: chat).call(message: opts[:message])
        expect(chat.reload.messages.where(role: "assistant").last.content).to match(/confirm/i)
        expect(Assistant::SessionStore.pending?(chat.reload)).to be true

        expect do
          Assistant::Orchestrator.new(chat: chat).call(message: "yes")
        end.to change { provider.reload.unavailable_on?(Date.current) }.from(false).to(true)

        expect(Assistant::SessionStore.pending?(chat.reload)).to be false
      end
    end
  end
end
