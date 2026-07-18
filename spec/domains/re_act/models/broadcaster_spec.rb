# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Broadcaster do
  before { described_class.reset }
  after { described_class.reset }

  describe ".push" do
    it "broadcasts the touched records to the organization channel" do
      described_class.customers << create(:customer_record)

      expect { described_class.push }
        .to have_broadcasted_to(Organization.current)
        .from_channel(Assistant::ChatChannel)
        .with(a_hash_including("customers"))
    end

    it "drains the buffer so the next turn emits only its own deltas" do
      described_class.customers << create(:customer_record)

      expect { described_class.push }
        .to change { described_class.customers }.to([])
    end

    it "excludes records that were never persisted" do
      described_class.customers << build(:customer_record)

      expect { described_class.push }
        .not_to have_broadcasted_to(Organization.current).from_channel(Assistant::ChatChannel)
    end

    it "does not broadcast when nothing was touched" do
      expect { described_class.push }
        .not_to have_broadcasted_to(Organization.current).from_channel(Assistant::ChatChannel)
    end

    it "includes bookings in the broadcast payload" do
      described_class.bookings << Calendar::Event.book!(
        customer: create(:customer_record),
        provider: create(:provider_profile),
        starts_at: Date.current.next_occurring(:monday).in_time_zone.change(hour: 10)
      )

      expect { described_class.push }
        .to have_broadcasted_to(Organization.current)
        .from_channel(Assistant::ChatChannel)
        .with(a_hash_including("bookings"))
    end
  end
end
