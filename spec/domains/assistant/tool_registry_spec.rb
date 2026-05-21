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
      it "returns find + create + update customer tools" do
        tools = described_class.for(category: :customer_ops, gate: :open)
        expect(tools).to contain_exactly(
          Assistant::Tools::FindCustomer,
          Assistant::Tools::CreateCustomer,
          Assistant::Tools::UpdateCustomer
        )
      end
    end

    context "category :session_ops, gate :closed" do
      it "returns read-side session tools including list_available_providers" do
        tools = described_class.for(category: :session_ops, gate: :closed)
        expect(tools).to contain_exactly(
          Assistant::Tools::FindCustomer,
          Assistant::Tools::FindProvider,
          Assistant::Tools::FindService,
          Assistant::Tools::ListQueue,
          Assistant::Tools::ListAvailableProviders
        )
      end
    end

    context "category :session_ops, gate :open" do
      it "returns all 8 session_ops tools" do
        tools = described_class.for(category: :session_ops, gate: :open)
        expect(tools).to contain_exactly(
          Assistant::Tools::FindCustomer,
          Assistant::Tools::FindProvider,
          Assistant::Tools::FindService,
          Assistant::Tools::ListQueue,
          Assistant::Tools::ListAvailableProviders,
          Assistant::Tools::QueueCustomer,
          Assistant::Tools::StartWalkInSession,
          Assistant::Tools::FinishSession
        )
      end
    end

    context "category :multi, gate :open" do
      it "returns all 10 tools" do
        tools = described_class.for(category: :multi, gate: :open)
        expect(tools.size).to eq(10)
      end
    end

    context "category :out_of_scope" do
      it "returns an empty list regardless of gate" do
        expect(described_class.for(category: :out_of_scope, gate: :open)).to eq([])
        expect(described_class.for(category: :out_of_scope, gate: :closed)).to eq([])
      end
    end
  end
end
