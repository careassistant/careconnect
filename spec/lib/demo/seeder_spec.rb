# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("lib/demo/seeder")

RSpec.describe Demo::Seeder do
  let(:cashier_account) { create(:account) }
  # Calendar::WorkingHour.default_for truncates minutes (Chronic#hour), so every
  # provider's default working hours end at 23:00 rather than 23:59 — a real
  # 23:00-24:00 gap. seed_queue_examples books a queue event at Time.zone.now, so
  # running this spec unguarded would intermittently fail depending on the wall
  # clock. Freeze to a safe mid-day time so the outcome is deterministic.
  let(:seeding_time) { Time.zone.local(2024, 3, 12, 10, 0, 0) }

  describe "#call" do
    it "seeds the catalog services and products" do
      travel_to(seeding_time) do
        expect { described_class.new(cashier_account: cashier_account).call }
          .to change(Catalog::Service, :count).by(3)
          .and change(Catalog::Product, :count).by(5)
      end
    end

    it "seeds the four named providers plus Eve from the queue examples" do
      travel_to(seeding_time) do
        described_class.new(cashier_account: cashier_account).call
        expect(Provider::Profile.pluck(:name)).to contain_exactly(
          "Alice Cruz", "Bob Santos", "Carol Reyes", "Dan Lopez", "Eve Tan"
        )
      end
    end

    it "builds a two-week commission debit history for the named providers" do
      travel_to(seeding_time) do
        described_class.new(cashier_account: cashier_account).call
        alice = Provider::Profile.find_by!(name: "Alice Cruz")
        expect(Commerce::Commission.debit.where(recipient: alice)).not_to be_empty
      end
    end

    it "tops up Alice's daily guarantee since her earnings are below her minimum" do
      travel_to(seeding_time) do
        described_class.new(cashier_account: cashier_account).call
        alice = Provider::Profile.find_by!(name: "Alice Cruz")
        expect(Commerce::Commission.where(guarantee: true, recipient: alice)).to exist
      end
    end

    it "marks Carol late and Dan unavailable for today" do
      travel_to(seeding_time) do
        described_class.new(cashier_account: cashier_account).call
        carol = Provider::Profile.find_by!(name: "Carol Reyes")
        dan   = Provider::Profile.find_by!(name: "Dan Lopez")
        expect(Calendar::Event.late_markers.where(owner: carol)).to exist
        expect(dan.schedules.where(title: "Sick")).to exist
      end
    end

    it "seeds a waiting, an in-session, and a finished walk-in" do
      travel_to(seeding_time) do
        described_class.new(cashier_account: cashier_account).call
        expect(Calendar::Event.where(title: "Walk-in — waiting", status: :upcoming)).to exist

        ian = Customer::Record.find_by!(name: "Ian Session")
        expect(Calendar::Event.where(customer: ian, status: :in_session)).to exist

        fred = Customer::Record.find_by!(name: "Fred Finished")
        expect(Calendar::Event.where(customer: fred, status: :occured)).to exist
      end
    end

    it "assigns a cashier owned by the given account as the current cashier" do
      travel_to(seeding_time) do
        described_class.new(cashier_account: cashier_account).call
        expect(Current.cashier.account).to eq(cashier_account)
      end
    end
  end
end
