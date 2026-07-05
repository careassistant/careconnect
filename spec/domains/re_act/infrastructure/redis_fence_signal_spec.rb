# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Infrastructure::Signals::RedisFenceSignal do
  include Dry::Monads[:result]

  let(:root_chat_id) { 987_654 }

  after { described_class.clear!(root_chat_id) }

  def signal(run_at) = described_class.new(root_chat_id:, run_at:)

  describe "#acquire (CAS — spec §8.2 rule 1)" do
    it "wins on an empty fence" do
      expect(signal(2.0).acquire).to eq(Success())
    end

    it "wins on an equal token (retry keeps its original run_at)" do
      signal(2.0).acquire
      expect(signal(2.0).acquire).to eq(Success())
    end

    it "loses to a newer cached token" do
      signal(3.0).acquire
      expect(signal(2.0).acquire).to eq(Failure[:interrupted, "superseded"])
    end

    it "newer token overwrites an older one" do
      signal(2.0).acquire
      expect(signal(3.0).acquire).to eq(Success())
      expect(signal(2.0).status).to eq(:superseded)
    end
  end

  describe "#status (one MGET — spec §8.2 checkpoint ①)" do
    it "is :run with no fence writes and no intent" do
      expect(signal(2.0).status).to eq(:run)
    end

    it "is :superseded when the cache holds a later run_at" do
      signal(5.0).acquire
      expect(signal(2.0).status).to eq(:superseded)
    end

    it "reflects host intent — pause then halt" do
      mine = signal(2.0)
      mine.acquire
      described_class.signal!(root_chat_id, :pause)
      expect(mine.status).to eq(:pause)
      described_class.signal!(root_chat_id, :halt)
      expect(mine.status).to eq(:halt)
    end

    it "supersession beats intent" do
      mine = signal(2.0)
      mine.acquire
      described_class.signal!(root_chat_id, :pause)
      signal(9.0).acquire
      expect(mine.status).to eq(:superseded)
    end
  end

  describe "tenant isolation (cross-tenant key collision, spec §8.2)" do
    after { described_class.clear!(root_chat_id, tenant: "other_tenant") }

    # Stubs Apartment::Tenant.current only for the construction call, so the
    # fixture's own tenant (captured by the outer `signal` helper) is
    # untouched — construction is the only place RedisFenceSignal reads it.
    def signal_for(tenant, run_at)
      allow(Apartment::Tenant).to receive(:current).and_return(tenant)
      described_class.new(root_chat_id:, run_at:)
    ensure
      allow(Apartment::Tenant).to receive(:current).and_call_original
    end

    it "keeps one tenant's acquire/signal! from superseding or halting another tenant's fence" do
      mine  = signal(2.0)
      other = signal_for("other_tenant", 2.0)

      mine.acquire
      other.acquire
      described_class.signal!(root_chat_id, :halt, tenant: "other_tenant")

      expect(mine.status).to eq(:run)
      expect(other.status).to eq(:halt)
    end
  end
end
