# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ReactAgent::Interrupt do
  # Rails.cache is :null_store in test (config/environments/test.rb), so
  # force_abort!/force_abort? can't round-trip through it there — swap in a
  # real in-memory store just for this spec to prove the cache mechanics
  # themselves work (the actual codebase precedent, Orchestrator's own
  # `force_abort!` spec, sidesteps this the same way: it only asserts the
  # method gets called, never that force_abort? subsequently returns true).
  around do |example|
    original    = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    example.run
    Rails.cache = original
  end

  let(:chat) { create(:assistant_chat) }
  let(:agent) { Assistant::ReactAgent.new(chat: chat) }

  describe "#force_abort? / #force_abort! / #clear_abort!" do
    it "is false when nothing has been signalled" do
      expect(agent.force_abort?).to be false
    end

    it "is true once force_abort! has been called after this instance's run_at" do
      agent.force_abort!

      expect(agent.force_abort?).to be true
    end

    it "is false again after clear_abort!" do
      agent.force_abort!
      agent.clear_abort!

      expect(agent.force_abort?).to be false
    end

    it "does not affect a different chat's abort signal" do
      other_chat  = create(:assistant_chat)
      other_agent = Assistant::ReactAgent.new(chat: other_chat)

      agent.force_abort!

      expect(other_agent.force_abort?).to be false
    end

    it "is false for a later instance whose run_at postdates the abort signal" do
      agent.force_abort!
      later_agent = Assistant::ReactAgent.new(chat: chat, run_at: Time.current.to_f + 60)

      expect(later_agent.force_abort?).to be false
    end
  end

  describe "#raise_abort!" do
    it "raises AbortError" do
      expect { agent.raise_abort! }.to raise_error(Assistant::ReactAgent::Interrupt::AbortError)
    end
  end

  describe "#transaction" do
    it "runs the block and returns its value" do
      expect(agent.transaction { 42 }).to eq(42)
    end

    it "rolls back writes made inside when the block raises" do
      customer = create(:customer_record)

      expect do
        agent.transaction(requires_new: true) do
          customer.update!(name: "changed")
          raise Assistant::ReactAgent::Interrupt::AbortError, "boom"
        end
      end.to raise_error(Assistant::ReactAgent::Interrupt::AbortError)

      expect(customer.reload.name).not_to eq("changed")
    end
  end
end
