# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ToolRegistry do
  describe ".for" do
    context "category :customer_ops, gate :closed" do
      it "returns only the find_customer read tool" do
        tools = described_class.for(category: :customer_ops, gate: :closed)
        expect(tools).to contain_exactly(Assistant::Tools::FindCustomer)
      end
    end

    context "category :customer_ops, gate :open" do
      it "returns find + create + update + cancel + transfer customer tools" do
        tools = described_class.for(category: :customer_ops, gate: :open)
        expect(tools).to contain_exactly(
          Assistant::Tools::FindCustomer,
          Assistant::Tools::CreateCustomer,
          Assistant::Tools::UpdateCustomer,
          Assistant::Tools::CancelQueuedCustomer,
          Assistant::Tools::TransferCustomer
        )
      end
    end

    context "category :session_ops, gate :closed" do
      it "returns read-side session tools including find_active_session" do
        tools = described_class.for(category: :session_ops, gate: :closed)
        expect(tools).to contain_exactly(
          Assistant::Tools::FindCustomer,
          Assistant::Tools::FindProvider,
          Assistant::Tools::FindService,
          Assistant::Tools::FindProduct,
          Assistant::Tools::ListQueue,
          Assistant::Tools::ListAvailableProviders,
          Assistant::Tools::FindActiveSession
        )
      end
    end

    context "category :session_ops, gate :open" do
      it "returns 14 session_ops tools including create_customer and add_item_to_order" do
        tools = described_class.for(category: :session_ops, gate: :open)
        expect(tools).to contain_exactly(
          Assistant::Tools::FindCustomer,
          Assistant::Tools::CreateCustomer,
          Assistant::Tools::FindProvider,
          Assistant::Tools::FindService,
          Assistant::Tools::FindProduct,
          Assistant::Tools::ListQueue,
          Assistant::Tools::ListAvailableProviders,
          Assistant::Tools::FindActiveSession,
          Assistant::Tools::QueueCustomer,
          Assistant::Tools::CancelQueuedCustomer,
          Assistant::Tools::TransferCustomer,
          Assistant::Tools::StartQueuedSession,
          Assistant::Tools::FinishSession,
          Assistant::Tools::AddItemToOrder
        )
      end
    end

    context "category :multi, gate :open" do
      it "returns all 20 tools" do
        tools = described_class.for(category: :multi, gate: :open)
        expect(tools.size).to eq(20)
      end
    end

    context "category :out_of_scope" do
      it "returns an empty list regardless of gate" do
        expect(described_class.for(category: :out_of_scope, gate: :open)).to eq([])
        expect(described_class.for(category: :out_of_scope, gate: :closed)).to eq([])
      end
    end
  end

  describe ".read_tools" do
    it "returns exactly the tool classes whose read? is true" do
      expect(described_class.read_tools).to contain_exactly(
        Assistant::Tools::FindCustomer,
        Assistant::Tools::FindProvider,
        Assistant::Tools::FindService,
        Assistant::Tools::FindProduct,
        Assistant::Tools::FindActiveSession,
        Assistant::Tools::ListQueue,
        Assistant::Tools::ListAvailableProviders,
        Assistant::Tools::CountWalkInsToday,
        Assistant::Tools::CountNewCustomersToday,
        Assistant::Tools::OrdersSummaryToday,
        Assistant::Tools::Analyze
      )
    end

    it "returns only read tools (no write/auto tools)" do
      expect(described_class.read_tools).to all(satisfy(&:read?))
    end
  end

  describe "mark_provider_unavailable wiring" do
    it "maps mark_provider_unavailable to the tool class" do
      expect(described_class::TOOL_CLASSES[:mark_provider_unavailable]).to eq(Assistant::Tools::MarkProviderUnavailable)
    end

    it "exposes it under attendance_ops only when the gate is open" do
      open_tools   = described_class.for(category: :attendance_ops, gate: :open)
      closed_tools = described_class.for(category: :attendance_ops, gate: :closed)
      expect(open_tools).to include(Assistant::Tools::MarkProviderUnavailable)
      expect(closed_tools).not_to include(Assistant::Tools::MarkProviderUnavailable)
    end

    it "includes it in the multi category" do
      expect(described_class::CATEGORY_TOOLS[:multi]).to include(:mark_provider_unavailable)
    end
  end

  describe "attendance_ops" do
    it "maps mark_provider_late to the tool class" do
      expect(described_class::TOOL_CLASSES[:mark_provider_late]).to eq(Assistant::Tools::MarkProviderLate)
    end

    it "exposes mark_provider_late only when the gate is open" do
      open_tools   = described_class.for(category: :attendance_ops, gate: :open)
      closed_tools = described_class.for(category: :attendance_ops, gate: :closed)

      expect(open_tools).to include(Assistant::Tools::MarkProviderLate)
      expect(closed_tools).not_to include(Assistant::Tools::MarkProviderLate)
      expect(closed_tools).to include(Assistant::Tools::FindProvider)
    end

    it "includes mark_provider_late in the multi category" do
      expect(described_class::CATEGORY_TOOLS[:multi]).to include(:mark_provider_late)
    end
  end

  describe ".tools" do
    it "labels trusted write tools as 'auto'" do
      auto_tools = described_class.tools.select { |_name, type, _cashier, _desc| type == "auto" }
      auto_names = auto_tools.to_set(&:first)
      expect(auto_names).to include(
        "create_customer",
        "queue_customer",
        "start_queued_session",
        "add_item_to_order"
      )
    end

    it "labels non-trusted write tools as 'write'" do
      write_tools = described_class.tools.select { |_name, type, _cashier, _desc| type == "write" }
      write_names = write_tools.to_set(&:first)
      expect(write_names).to include("finish_session", "update_customer")
      expect(write_names).not_to include(
        "create_customer",
        "queue_customer",
        "start_queued_session",
        "add_item_to_order"
      )
    end

    it "sorts read tools before auto before write" do
      types       = described_class.tools.map { |_name, type, _cashier, _desc| type }
      read_last   = types.rindex("read") || -1
      auto_first  = types.index("auto") || types.size
      auto_last   = types.rindex("auto") || -1
      write_first = types.index("write") || types.size
      expect(read_last).to be < auto_first
      expect(auto_last).to be < write_first
    end

    it "includes a cashier column marking the 4 guarded tools as 'yes'" do
      cashier_yes = described_class.tools
        .select { |_name, _type, cashier, _desc| cashier == "yes" }
        .to_set(&:first)

      expect(cashier_yes).to contain_exactly(
        "start_queued_session",
        "finish_session",
        "cancel_queued_customer",
        "add_item_to_order"
      )
    end

    it "marks all other tools as cashier 'no'" do
      cashier_no = described_class.tools
        .select { |_name, _type, cashier, _desc| cashier == "no" }
        .map(&:first)

      expect(cashier_no).not_to include(
        "start_queued_session",
        "finish_session",
        "cancel_queued_customer",
        "add_item_to_order"
      )
      expect(cashier_no).not_to be_empty
    end
  end

  describe ".tool_catalogs" do
    it "includes cashier:yes for guarded tools" do
      catalog = described_class.tool_catalogs
      expect(catalog).to match(/finish_session.*cashier:yes/)
      expect(catalog).to match(/start_queued_session.*cashier:yes/)
    end

    it "includes cashier:no for non-guarded tools" do
      catalog = described_class.tool_catalogs
      expect(catalog).to match(/queue_customer.*cashier:no/)
    end
  end
end
