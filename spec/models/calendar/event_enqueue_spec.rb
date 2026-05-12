# frozen_string_literal: true

require "rails_helper"

RSpec.describe Calendar::Event, ".enqueue!" do
  let(:customer) { create(:customer_record) }
  let(:provider) { create(:provider_profile) }

  it "creates an event in :upcoming state (queued, not yet started)" do
    event = described_class.enqueue!(customer: customer, provider: provider)
    expect(event).to be_persisted
    expect(event).to be_status_upcoming
    expect(event.starts_at).to be_present
  end

  it "links customer + polymorphic owner correctly" do
    event = described_class.enqueue!(customer: customer, provider: provider)
    expect(event.customer).to eq(customer)
    expect(event.owner).to eq(provider)
  end

  it "is transactional — failure to save rolls back the event" do
    allow_any_instance_of(described_class).to receive(:save!).and_raise(ActiveRecord::RecordInvalid)
    expect {
      begin
        described_class.enqueue!(customer: customer, provider: provider)
      rescue ActiveRecord::RecordInvalid
      end
    }.not_to change(described_class, :count)
  end
end
