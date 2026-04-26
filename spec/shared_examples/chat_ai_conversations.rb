# frozen_string_literal: true

# NOTE: RERECORD_CASSETTES=1 bundle exec rspec './spec/ai_agents/assistant/chat_ai_spec.rb[1:7:1:7:3]'
RSpec.shared_examples "chat ai conversations" do
  around(:example, :travel_to_morning) do |example|
    travel_to Time.zone.local(2026, 4, 20, 10, 0, 0) do
      example.run
    end
  end

  after(:each) do |example|
    Rails.logger.info { chat_all_messages_and_tool_calls.join("\n") } if example.exception
  end

  # WARN: './spec/ai_agents/assistant/chat_ai_spec.rb[1:7:1:1]'
  context "creating pro", skip: 'disabled agent is read only' do
    it "creates the provider/pro" do
      expect do
        env_llm_provider(:MISTRAL) do
          ask("create new pro")
          ask("juan dela cruz. catmon, malolos bulacan. michael@example.com. 09471398999. 1980-01-01")
          ask("yes")
        end
      end.to change(Provider::Profile, :count).by(1)
    end
  end

  # WARN: './spec/ai_agents/assistant/chat_ai_spec.rb[1:7:1:2]'
  context "updating pro", skip: 'disabled agent is read only' do
    let!(:pro) { create(:provider_profile, :fixed_code, name: "qen empaces") }

    it "updates the pro" do
      expect do
        env_llm_provider(:MISTRAL) do
          ask("search profile #{pro.full_name}")
          ask("update #{pro.full_name} birthday to nov 29 1980")
          ask("update first name to quinney")
        end

        env_llm_provider(:DEEPSEEK) do
          ask("search profile #{pro.full_name}")
          ask("update #{pro.full_name} birthday to nov 29 1980")
          ask("confirm")
          ask("update first name to quinney")
          ask(pro.code)
          ask("confirm")
        end
        pro.reload
      end.to change(pro, :birth_date).to(eq(Chronic.parse("nov 29 1980").to_date))
        .and change(pro, :first_name).to(eq("Quinney"))
    end
  end

  # WARN: './spec/ai_agents/assistant/chat_ai_spec.rb[1:7:1:3]'
  context "creating new customer" do
    it "creates a new customer" do
      expect do
        env_llm_provider(:MISTRAL) do
          ask("add customer")
          ask("juan dela cruz")
          ask("none")
          ask("yes")
        end

        env_llm_provider(:DEEPSEEK) do
          ask("add customer")
          ask("juan dela cruz")
          ask("confirm")
        end
      end.to change(Customer::Record.anonymous, :count).by(1)
    end
  end

  # WARN: './spec/ai_agents/assistant/chat_ai_spec.rb[1:7:1:4]'
  context "update existing customer" do
    let!(:customer) { create(:customer_record, :fixed_code) }

    it "updates the customer" do
      expect do
        env_llm_provider(:MISTRAL) do
          ask("update customer #{customer.full_name} ##{customer.hashid} email to customer@example.com")
          ask("yes")
        end

        env_llm_provider(:DEEPSEEK) do
          ask("update customer #{customer.full_name} ##{customer.hashid} email to customer@example.com")
          ask("confirmed")
        end

        customer.reload
      end.to change(customer, :email).to(eq("customer@example.com"))
    end
  end

  # WARN: './spec/ai_agents/assistant/chat_ai_spec.rb[1:7:1:5]'
  context "queue customer", :travel_to_morning do
    let!(:customer) { create(:customer_record, :fixed_code, name: 'mark') }

    it "queue customer in the waiting list" do
      expect do
        ask("queue customer juan dela cruz")
      end.to change(Customer::Record.browse.anonymous.hybrid_search("juan"), :count).by(1)
        .and change(Calendar::Event.status_upcoming, :count).by(1)
    end

    it "queue new customer in the waiting list" do
      expect do
        ask("queue new customer juan dela cruz")
      end.to change(Customer::Record.browse.anonymous.hybrid_search("juan"), :count).by(1)
        .and change(Calendar::Event.status_upcoming, :count).by(1)
    end

    it "queue existing customer" do
      expect do
        ask("queue customer #{customer.name} ##{customer.code}")
      end.to change(Calendar::Event.status_upcoming, :count).by(1)
    end
  end

  # WARN: './spec/ai_agents/assistant/chat_ai_spec.rb[1:7:1:6]'
  context "queue customer to a pro" do
    let!(:pro) { create(:provider_profile, :fixed_code) }
    let(:customer) { create(:customer_record, :fixed_code, name: "juan", email: nil, msisdn: nil) }
    let(:to_owner) { Organization.current }
    let(:waiting_customer) do
      create(:calendar_event, :queued_customer, :fixed_queue_id, customer: customer)
    end

    it "queue customer in the waiting list", :travel_to_morning, :flaky do
      expect do
        env_llm_provider(:MISTRAL) do
          ask("queue customer john to #{pro.full_name}")
          ask("yes")
          ask("confirm")
        end

        env_llm_provider(:DEEPSEEK) do
          ask("queue customer john to #{pro.full_name}")
        end
      end.to change(Customer::Record.anonymous, :count).by(1)
        .and change(pro.events.list.status_upcoming, :count).by(1)
    end

    it "queue customer with similar name", :travel_to_morning do
      expect(waiting_customer).to be_status_upcoming
      expect do
        env_llm_provider(:MISTRAL) do
          ask("queue new customer juan to #{pro.full_name}")
          ask("yes")
          ask("D.")
          ask("yes")
        end

        env_llm_provider(:DEEPSEEK) do
          ask("queue new customer juan to #{pro.full_name}")
          ask("D.")
          ask("yes")
        end
      end.to change(Customer::Record.anonymous, :count).by(1)
        .and change(Calendar::Event.status_upcoming, :count).by(1)
    end
  end

  # WARN: './spec/ai_agents/assistant/chat_ai_spec.rb[1:7:1:7]'
  context "start haircut session", :travel_to_morning do
    let!(:pro) { create(:provider_profile, :fixed_code, name: "qen empaces") }
    let(:customer) { waiting_customer_queue.customer }
    let(:to_owner) { Organization.current }
    let(:waiting_customer_queue) do
      create(:calendar_event, :queued_customer, id: 1)
    end

    let(:waiting_customers) do
      [
        create(
          :calendar_event,
          :queued_customer,
          id: 2,
          customer: create(:customer_record, :fixed_code, name: "juan", email: nil, msisdn: nil)
        ),
        create(
          :calendar_event,
          :queued_customer,
          id: 3,
          customer: create(:customer_record, :fixed_code, name: "juan D.", email: nil, msisdn: nil)
        )
      ]
    end

    it "starts the session for the waiting customer" do
      expect(waiting_customer_queue).to be_status_upcoming

      ask("start haircut session #{customer.full_name}")

      waiting_customer_queue.reload
      expect(waiting_customer_queue).to be_status_in_session
    end

    it "starts the session for two similar customer name" do
      expect(waiting_customers.count).to eq(2)

      ask("start haircut session juan ##{waiting_customers.first.queue_id}")

      expect(Calendar::Event.status_in_session.first.customer.name).to include("Juan")
      expect(Calendar::Event.status_upcoming.first.customer.name).to include("Juan")
    end

    it "starts the session for a new walk-in customer", :flaky do
      ask("start a Haircut session with juan for #{pro.name} ##{pro.code}")
      expect(Calendar::Event.status_in_session.count).to eq(1)
      expect(Customer::Record.browse.hybrid_search('juan').size).to eq(1)
    end
  end

  # WARN: './spec/ai_agents/assistant/chat_ai_spec.rb[1:7:1:8]'
  context "finish session", :travel_to_morning do
    let!(:pro) { create(:provider_profile, :fixed_code, name: "qen empaces") }
    let(:customer) { in_session.customer }
    let(:to_owner) { Organization.current }
    let(:in_session) do
      create(:calendar_event, :in_session_customer, :fixed_queue_id, starts_at: 30.minutes.ago)
    end

    it "finishes the session for the in-session customer" do
      expect(in_session).to be_status_in_session

      ask("finish session #{customer.full_name} ##{in_session.hashid}")

      in_session.reload
      expect(in_session).to be_status_occured
    end
  end

  # WARN: './spec/ai_agents/assistant/chat_ai_spec.rb[1:7:1:10]'
  # Round-3 audit Task 14.2 — verifies the orchestrator's ESCAPE CLAUSE on rule 2.
  # Without the escape clause, replying with "never mind" while a sub-agent has
  # status "need feedback" would forward the message back to the same sub-agent,
  # trapping the user in a permanent confirmation loop.
  context "escape clause from confirmation loop" do
    it "abandons a pending customer create when the user signals a different intent" do
      expect do
        env_llm_provider(:MISTRAL) do
          ask("register patient John Doe")
          # Orchestrator forwards to Customer sub-agent → "Customer name: John Doe.
          # Proceed with creation?" (status: need feedback). Now the user pivots:
          ask("actually never mind, show me the waiting list")
        end

        env_llm_provider(:DEEPSEEK) do
          ask("register patient John Doe")
          ask("actually never mind, show me the waiting list")
        end
      end.not_to change(Customer::Record.anonymous, :count)
    end
  end

  # WARN: './spec/ai_agents/assistant/chat_ai_spec.rb[1:7:1:11]'
  # Round-3 audit Tasks 8 + 19 — verifies that an out-of-scope request resolves
  # to status "idle" terminally, instead of triggering the Mistral-small infinite
  # loop where ChatAI re-enters the same sub-agent until it exhausts retries.
  context "out-of-scope request resolves cleanly" do
    it "responds without creating any records or queue events" do
      expect do
        env_llm_provider(:MISTRAL) do
          ask("what's the weather today?")
        end

        env_llm_provider(:DEEPSEEK) do
          ask("what's the weather today?")
        end
      end.to not_change(Customer::Record.anonymous, :count)
        .and not_change(Calendar::Event, :count)
    end
  end

  # WARN: './spec/ai_agents/assistant/chat_ai_spec.rb[1:7:1:9]'
  context "add product/services to order", flaky: true do
    let!(:service) { create(:catalog_service) }
    let!(:product) { create(:catalog_product) }

    let!(:order) do
      create(:commerce_order, :checking_out, :with_service_item).tap do |o|
        o.update_column(:receipt_number, "ORD-2026-0001")
      end
    end

    it "add a service to order", :travel_to_morning do
      expect(order).to be_checking_out

      ask("add #{service.name} #{service.code} to #{order.customer.name} #{order.receipt_number}")

      order.reload
      expect(order.line_items).to be_exists(catalog_item: service)
    end

    it "add or remove a product to order", :travel_to_morning do
      expect(order).to be_checking_out

      ask("add #{product.name} #{product.sku} x 3 to #{order.customer.name} #{order.receipt_number}")

      order.reload
      expect(order.line_items).to be_exists(catalog_item: product)
      item = order.line_items.find_by(catalog_item: product)
      expect(item.unit_qty).to eq(3)

      ask("remove #{product.name} #{product.sku} to #{order.receipt_number}")

      order.reload
      expect(order.line_items).not_to be_exists(catalog_item: product)
    end
  end
end
