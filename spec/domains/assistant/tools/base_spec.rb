# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::Base do
  describe ".cashier_required?" do
    it "defaults to false" do
      expect(described_class.cashier_required?).to be false
    end
  end

  describe "#call" do
    let(:guarded_tool_class) do
      Class.new(described_class) do
        def self.cashier_required? = true
        def execute = {ok: true}
      end
    end

    let(:free_tool_class) do
      Class.new(described_class) do
        def execute = {ok: true}
      end
    end

    context "when Current.cashier is nil" do
      before { Current.cashier = nil }
      after { Current.reset }

      it "returns no_cashier for a cashier_required tool" do
        expect(guarded_tool_class.new.call({})).to eq({error: :no_cashier})
      end

      it "passes through for a tool that does not require a cashier" do
        expect(free_tool_class.new.call({})).to eq({ok: true})
      end
    end

    context "when Current.cashier is present" do
      let(:account) { create(:account) }
      let(:cashier) { create(:commerce_cashier, account: account) }

      before do
        Current.account = account
        Current.cashier = cashier
      end

      after { Current.reset }

      it "passes through for a cashier_required tool" do
        expect(guarded_tool_class.new.call({})).to eq({ok: true})
      end
    end

    context "when the LLM passes stray args to an argument-less tool" do
      it "ignores the extras instead of raising ArgumentError" do
        expect(free_tool_class.new.call({"query" => "anything"})).to eq({ok: true})
      end
    end

    context "when a tool declares keyword params" do
      let(:keyword_tool_class) do
        Class.new(described_class) do
          def execute(customer_code:) = {code: customer_code}
        end
      end

      it "forwards the declared args untouched" do
        expect(keyword_tool_class.new.call({"customer_code" => "CAAA1"})).to eq({code: "CAAA1"})
      end
    end
  end
end
