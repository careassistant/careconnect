# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::AI::Overview, ".collect_data" do
  let!(:provider) { create(:provider_profile) }

  it "counts waiting customers and their wait times" do
    juan = create(:customer_record, name: "Juan Dela Cruz")
    Calendar::Event.enqueue!(customer: juan, provider: provider)

    data = described_class.collect_data(double)

    expect(data[:waiting][:count]).to eq(1)
    expect(data[:waiting][:longest_wait_minutes]).to eq(0)
    expect(data[:waiting][:customers].first).to include(
      name: "Juan Dela Cruz",
      waiting_for_minutes: 0
    )
  end

  it "counts today's walk-ins (in_session or occured, today)" do
    customer = create(:customer_record)
    service  = create(:catalog_service, price: Money.new(250_00))
    Assistant::AI::SessionOrchestrator.start!(
      customer: customer, provider: provider, services: [service]
    )

    expect(described_class.collect_data(double)[:walk_ins_today]).to eq(1)
  end

  it "compares today's new customers to the last-7-day average" do
    create(:customer_record)
    travel_to 3.days.ago do
      4.times { create(:customer_record) }
    end

    data = described_class.collect_data(double)
    expect(data[:new_customers][:today]).to eq(1)
    expect(data[:new_customers][:last_7_days_avg]).to eq(0.6)
  end

  it "summarises today's orders by status and total cents" do
    customer = create(:customer_record)
    service  = create(:catalog_service, price: Money.new(250_00))
    Assistant::AI::SessionOrchestrator.start!(
      customer: customer, provider: provider, services: [service]
    )

    data = described_class.collect_data(double)
    expect(data[:orders][:today_count]).to eq(1)
    expect(data[:orders][:by_status]).to include("in_progress" => 1)
    expect(data[:orders][:total_revenue_cents]).to eq(25_000)
  end

  it "returns zero-shaped data when there's no activity" do
    data = described_class.collect_data(double)
    expect(data[:waiting][:count]).to eq(0)
    expect(data[:waiting][:longest_wait_minutes]).to eq(0)
    expect(data[:waiting][:customers]).to eq([])
    expect(data[:walk_ins_today]).to eq(0)
    expect(data[:new_customers][:today]).to eq(0)
    expect(data[:new_customers][:last_7_days_avg]).to eq(0.0)
    expect(data[:orders][:today_count]).to eq(0)
    expect(data[:orders][:by_status]).to eq({})
    expect(data[:orders][:total_revenue_cents]).to eq(0)
  end
end

RSpec.describe Assistant::AI::Overview, ".narrate" do
  let(:data) do
    {
      date: "2026-05-17",
      waiting: {
        count: 3,
        longest_wait_minutes: 28,
        customers: [
          { code: "C-JDC", name: "Juan Dela Cruz", waiting_for_minutes: 28 },
          { code: "C-MRA", name: "Maria Santos",   waiting_for_minutes: 12 },
          { code: "C-PED", name: "Pedro Reyes",    waiting_for_minutes: 5 }
        ]
      },
      walk_ins_today: 7,
      new_customers: { today: 5, last_7_days_avg: 3.2 },
      orders: {
        today_count: 12,
        by_status: { "in_progress" => 3, "checking_out" => 2, "completed" => 7 },
        total_revenue_cents: 4_250_000
      }
    }
  end

  it "returns the LLM-provided narrative when parsing succeeds" do
    chat = instance_double(RubyLLM::Chat)
    resp = instance_double(
      RubyLLM::Message,
      content: { narrative: "3 customers waiting — Juan has been there 28 minutes." }.to_json
    )
    allow(RubyLLM).to receive(:chat).and_return(chat)
    allow(chat).to receive(:with_schema).and_return(chat)
    allow(chat).to receive(:add_message)
    allow(chat).to receive(:ask).and_return(resp)

    expect(described_class.narrate(data)).to include("3 customers waiting")
  end

  it "falls back to the deterministic template on JSON parse failure" do
    chat = instance_double(RubyLLM::Chat)
    resp = instance_double(RubyLLM::Message, content: "not json at all")
    allow(RubyLLM).to receive(:chat).and_return(chat)
    allow(chat).to receive(:with_schema).and_return(chat)
    allow(chat).to receive(:add_message)
    allow(chat).to receive(:ask).and_return(resp)

    result = described_class.narrate(data)
    expect(result).to include("Waiting: 3", "Walk-ins today: 7", "₱42,500.00")
  end

  it "narrates real data (VCR — recorded inline)",
     vcr: { cassette_name: "assistant/ai/overview/narrate_busy_day" } do
    result = described_class.narrate(data)

    expect(result).to match(/3/).and match(/28/).and match(/5/).and match(/12/)
    expect(result.downcase).not_to include("handful", "around", "approximately")
  end
end
