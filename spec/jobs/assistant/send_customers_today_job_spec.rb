# frozen_string_literal: true

require "rails_helper"

module Assistant
  RSpec.describe SendCustomersTodayJob, type: :job do
    describe "#perform" do
      it "broadcasts to the current tenant" do
        expect(ChatChannel).to receive(:broadcast_to).with(Organization.current, anything)
        described_class.new.perform
      end

      context "when customers with bookings exist today" do
        let!(:customer) { create(:customer_record) }
        let!(:booking) { create(:calendar_event, :queued_customer, customer: customer) }

        it "broadcasts a payload with the customers key" do
          broadcast_payload                                                                   = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_tenant, payload| broadcast_payload = payload }

          described_class.new.perform

          expect(broadcast_payload).to have_key(:customers)
        end

        it "includes id, name, and code for each customer entry" do
          broadcast_payload                                                                   = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_tenant, payload| broadcast_payload = payload }

          described_class.new.perform

          entry = broadcast_payload[:customers].find { |c| c["id"] == customer.id }
          expect(entry).to include("id" => customer.id, "name" => customer.name, "code" => customer.code)
        end

        it "includes bookings for each customer entry" do
          broadcast_payload                                                                   = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_tenant, payload| broadcast_payload = payload }

          described_class.new.perform

          entry = broadcast_payload[:customers].find { |c| c["id"] == customer.id }
          expect(entry["bookings"]).not_to be_nil
        end
      end

      context "when no customers have bookings today" do
        it "broadcasts an empty customers list" do
          broadcast_payload                                                                   = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_tenant, payload| broadcast_payload = payload }

          described_class.new.perform

          expect(broadcast_payload[:customers]).to be_empty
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

          described_class.new.perform([customer_a.id])

          ids = broadcast_payload[:customers].pluck("id")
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

          described_class.new.perform([])

          ids = broadcast_payload[:customers].pluck("id")
          expect(ids).to include(customer_a.id, customer_b.id)
        end
      end
    end

    describe "#customers_today" do
      subject(:job) { described_class.new }

      let!(:customer) { create(:customer_record) }
      let!(:booking) { create(:calendar_event, :queued_customer, customer: customer) }

      it "returns a hash with indifferent access" do
        result = job.customers_today([])
        expect(result[:customers]).to eq(result["customers"])
      end
    end

    describe "#query_customers_today" do
      subject(:job) { described_class.new }

      let!(:customer_a) { create(:customer_record) }
      let!(:customer_b) { create(:customer_record) }
      let!(:booking_a) { create(:calendar_event, :queued_customer, customer: customer_a) }
      let!(:booking_b) { create(:calendar_event, :queued_customer, customer: customer_b) }

      context "when filter_customer_ids is empty" do
        it "returns all customers with bookings today" do
          result = job.query_customers_today([])
          expect(result).to include(customer_a, customer_b)
        end
      end

      context "when filter_customer_ids is provided" do
        it "returns only the matching customers" do
          result = job.query_customers_today([customer_a.id])
          expect(result).to include(customer_a)
          expect(result).not_to include(customer_b)
        end
      end
    end

    describe "enqueueing" do
      it "can be enqueued without arguments" do
        expect { described_class.perform_later }.to have_enqueued_job(described_class)
      end

      it "can be enqueued with filter_customer_ids" do
        expect do
          described_class.perform_later([1, 2, 3])
        end.to have_enqueued_job(described_class).with([1, 2, 3])
      end
    end
  end
end
