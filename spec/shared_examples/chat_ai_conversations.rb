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
  context "creating pro" do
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
  context "updating pro" do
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
  context "queue customer" do
    let!(:customer) { create(:customer_record, :fixed_code, name: 'mark') }

    it "queue customer in the waiting list", :travel_to_morning do
      expect do
        env_llm_provider(:MISTRAL) do
          ask("queue customer juan dela cruz")
        end
      end.to change(Customer::Record.browse.anonymous.hybrid_search("juan"), :count).by(1)
        .and change(Calendar::Event.status_upcoming, :count).by(1)
    end

    it "queue new customer in the waiting list", :travel_to_morning do
      expect do
        env_llm_provider(:MISTRAL) do
          ask("queue new customer juan dela cruz")
        end
      end.to change(Customer::Record.browse.anonymous.hybrid_search("juan"), :count).by(1)
        .and change(Calendar::Event.status_upcoming, :count).by(1)
    end

    it "queue existing customer", :travel_to_morning do
      expect do
        env_llm_provider(:MISTRAL) do
          ask("queue customer #{customer.name} ##{customer.code}")
        end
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
          ask("create new customer John D")
          ask("proceed")
        end
      end.to change(Customer::Record.anonymous, :count).by(1)
        .and change(Calendar::Event.status_upcoming, :count).by(1)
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
  context "start haircut session" do
    let!(:pro) { create(:provider_profile, :fixed_code, name: "qen empaces") }
    let(:customer) { waiting_customer_queue.customer }
    let(:to_owner) { Organization.current }
    let(:waiting_customer_queue) do
      create(:calendar_event, :queued_customer, :fixed_queue_id)
    end

    let(:waiting_customers) do
      [
        create(
          :calendar_event,
          :queued_customer,
          :fixed_queue_id,
          customer: create(:customer_record, :fixed_code, name: "juan", email: nil, msisdn: nil)
        ),
        create(
          :calendar_event,
          :queued_customer,
          :fixed_queue_id,
          customer: create(:customer_record, :fixed_code, name: "juan D.", email: nil, msisdn: nil)
        )
      ]
    end

    it "starts the session for the waiting customer", :travel_to_morning do
      expect(waiting_customer_queue).to be_status_upcoming

      env_llm_provider(:MISTRAL) do
        ask("start haircut session #{customer.full_name}")
      end

      env_llm_provider(:DEEPSEEK) do
        ask("start haircut session #{customer.full_name}")
      end

      waiting_customer_queue.reload
      expect(waiting_customer_queue).to be_status_in_session
    end

    it "starts the session for two similar customer name", :travel_to_morning do
      expect(waiting_customers.count).to eq(2)
      ask("start haircut session juan")
      expect(Calendar::Event.status_in_session.first.customer.name).to include("Juan")
      expect(Calendar::Event.status_upcoming.first.customer.name).to include("Juan")
    end

    it "starts the session for a new walk-in customer", :travel_to_morning, :flaky do
      env_llm_provider(:MISTRAL) do
        ask("start a Haircut session with juan for #{pro.name} ##{pro.code}")
      end
      expect(Calendar::Event.status_in_session.count).to eq(1)
      expect(Customer::Record.browse.hybrid_search('juan').size).to eq(1)
    end
  end

  # WARN: './spec/ai_agents/assistant/chat_ai_spec.rb[1:7:1:8]'
  context "finish session" do
    let!(:pro) { create(:provider_profile, :fixed_code, name: "qen empaces") }
    let(:customer) { in_session.customer }
    let(:to_owner) { Organization.current }
    let(:in_session) do
      create(:calendar_event, :in_session_customer, :fixed_queue_id, starts_at: 30.minutes.ago)
    end

    it "finishes the session for the in-session customer", :travel_to_morning do
      expect(in_session).to be_status_in_session

      env_llm_provider(:MISTRAL) do
        ask("finish session #{customer.full_name} ##{in_session.hashid}")
      end

      env_llm_provider(:DEEPSEEK) do
        ask("finish session #{customer.full_name} ##{in_session.hashid}")
      end
      in_session.reload
      expect(in_session).to be_status_occured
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

      env_llm_provider(:MISTRAL) do
        ask("add #{service.name} #{service.code} to #{order.customer.name} #{order.receipt_number}")
      end

      env_llm_provider(:DEEPSEEK) do
        ask("add #{service.name} #{service.code} to #{order.customer.name} #{order.receipt_number}")
      end

      order.reload
      expect(order.line_items).to be_exists(catalog_item: service)
    end

    it "add or remove a product to order", :travel_to_morning do
      expect(order).to be_checking_out
      $pry=1

      env_llm_provider(:MISTRAL) do
        ask("add #{product.name} #{product.sku} x 3 to #{order.customer.name} #{order.receipt_number}")
      end

      env_llm_provider(:DEEPSEEK) do
        # binding.pry if $pry
        ask("add #{product.name} #{product.sku} x 3 to #{order.customer.name} #{order.receipt_number}")
      end

      binding.pry if $pry
      order.reload
      expect(order.line_items).to be_exists(catalog_item: product)
      item = order.line_items.find_by(catalog_item: product)
      expect(item.unit_qty).to eq(3)

      binding.pry if $pry
      env_llm_provider(:MISTRAL) do
        ask("remove #{product.name} #{product.sku} to #{order.receipt_number}")
      end

      env_llm_provider(:DEEPSEEK) do
        ask("remove #{product.name} #{product.sku} to #{order.receipt_number}")
      end

      binding.pry if $pry
      order.reload
      expect(order.line_items).not_to be_exists(catalog_item: product)
    end
  end
end
