# frozen_string_literal: true

require "rails_helper"

module Assistant
  RSpec.describe SendBookingsTodayJob, type: :job do
    let!(:account) { create(:account) }

    describe "#perform" do
      context "when customers with bookings exist today" do
        let!(:customer) { create(:customer_record) }
        let!(:booking) { create(:calendar_event, :queued_customer, customer: customer) }

        it "broadcasts to the account's current tenant" do
          expect(ChatChannel).to receive(:broadcast_to).with(account.current_tenant, anything)
          described_class.new.perform(account.id)
        end

        it "broadcasts a payload with the booked_customers key" do
          broadcast_payload                                                                   = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_tenant, payload| broadcast_payload = payload }

          described_class.new.perform(account.id)

          expect(broadcast_payload).to have_key(:booked_customers)
        end

        it "includes id, name, and code for each booked customer entry" do
          broadcast_payload                                                                   = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_tenant, payload| broadcast_payload = payload }

          described_class.new.perform(account.id)

          entry = broadcast_payload[:booked_customers].find { |c| c["id"] == customer.id }
          expect(entry).to include("id" => customer.id, "name" => customer.name, "code" => customer.code)
        end

        it "includes bookings for each booked customer entry" do
          broadcast_payload                                                                   = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_tenant, payload| broadcast_payload = payload }

          described_class.new.perform(account.id)

          entry = broadcast_payload[:booked_customers].find { |c| c["id"] == customer.id }
          expect(entry["bookings"]).not_to be_nil
        end
      end

      context "when no customers have bookings today" do
        it "broadcasts an empty booked_customers list" do
          broadcast_payload                                                                   = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_tenant, payload| broadcast_payload = payload }

          described_class.new.perform(account.id)

          expect(broadcast_payload[:booked_customers]).to be_empty
        end
      end

      context "when filter_customer_ids is provided" do
        let!(:customer_a) { create(:customer_record) }
        let!(:customer_b) { create(:customer_record) }
        let!(:booking_a) { create(:calendar_event, :queued_customer, customer: customer_a) }
        let!(:booking_b) { create(:calendar_event, :queued_customer, customer: customer_b) }

        it "broadcasts only the filtered customers" do
          broadcast_payload                                                                   = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_tenant, payload| broadcast_payload = payload }

          described_class.new.perform(account.id, [customer_a.id])

          ids = broadcast_payload[:booked_customers].pluck("id")
          expect(ids).to include(customer_a.id)
          expect(ids).not_to include(customer_b.id)
        end
      end

      context "when filter_customer_ids is empty" do
        let!(:customer_a) { create(:customer_record) }
        let!(:customer_b) { create(:customer_record) }
        let!(:booking_a) { create(:calendar_event, :queued_customer, customer: customer_a) }
        let!(:booking_b) { create(:calendar_event, :queued_customer, customer: customer_b) }

        it "broadcasts all booked customers today" do
          broadcast_payload                                                                   = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_tenant, payload| broadcast_payload = payload }

          described_class.new.perform(account.id, [])

          ids = broadcast_payload[:booked_customers].pluck("id")
          expect(ids).to include(customer_a.id, customer_b.id)
        end
      end

      context "when the account does not exist" do
        it "raises ActiveRecord::RecordNotFound" do
          expect do
            described_class.new.perform(-1)
          end.to raise_error(ActiveRecord::RecordNotFound)
        end
      end
    end

    describe "enqueueing" do
      it "can be enqueued with an account_id" do
        expect do
          described_class.perform_later(account.id)
        end.to have_enqueued_job(described_class).with(account.id)
      end

      it "can be enqueued with filter_customer_ids" do
        expect do
          described_class.perform_later(account.id, [1, 2, 3])
        end.to have_enqueued_job(described_class).with(account.id, [1, 2, 3])
      end
    end
  end
end
