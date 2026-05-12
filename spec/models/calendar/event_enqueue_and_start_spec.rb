# frozen_string_literal: true

require "rails_helper"

RSpec.describe Calendar::Event, ".enqueue_and_start!" do
  let(:customer) { create(:customer_record) }
  let(:provider) { create(:provider_profile) }

  it "creates an event in :in_session state with starts_at set" do
    event = described_class.enqueue_and_start!(
      customer: customer,
      provider: provider,
      title:    "Haircut"
    )
    expect(event).to be_persisted
    expect(event).to be_status_in_session
    expect(event.starts_at).to be_present
    expect(event.title).to eq("Haircut")
  end

  it "links the customer and the polymorphic owner correctly" do
    event = described_class.enqueue_and_start!(
      customer: customer,
      provider: provider,
      title:    "Haircut"
    )
    expect(event.customer).to eq(customer)
    expect(event.owner).to    eq(provider)
  end

  it "is transactional — failure to transition rolls back the event" do
    allow_any_instance_of(described_class).to receive(:status_in_session!).and_raise(ActiveRecord::RecordInvalid)

    expect {
      begin
        described_class.enqueue_and_start!(customer: customer, provider: provider, title: "X")
      rescue ActiveRecord::RecordInvalid
        # expected
      end
    }.not_to change(described_class, :count)
  end
end
