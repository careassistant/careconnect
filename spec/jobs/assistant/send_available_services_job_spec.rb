# frozen_string_literal: true

require "rails_helper"

module Assistant
  RSpec.describe SendAvailableServicesJob, type: :job do
    let!(:account) { create(:account) }

    describe "#perform" do
      it "broadcasts to the correct account" do
        expect(ChatChannel).to receive(:broadcast_to).with(account, anything)

        described_class.new.perform(account.id)
      end

      context "when there are available and unavailable services" do
        let!(:available_service)   { create(:catalog_service, name: "Available Service") }
        let!(:unavailable_service) { create(:catalog_service, :unavailable, name: "Unavailable Service") }

        it "broadcasts only available services" do
          broadcast_payload = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_account, payload| broadcast_payload = payload }

          described_class.new.perform(account.id)

          names = broadcast_payload[:catalog_services].pluck("name")
          expect(names).to include("Available Service")
          expect(names).not_to include("Unavailable Service")
        end
      end

      context "when there are available services" do
        let!(:service) { create(:catalog_service) }

        it "broadcasts a payload with the catalog_services key" do
          broadcast_payload = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_account, payload| broadcast_payload = payload }

          described_class.new.perform(account.id)

          expect(broadcast_payload).to have_key(:catalog_services)
        end

        it "broadcasts each service with id, name, description, and price" do
          broadcast_payload = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_account, payload| broadcast_payload = payload }

          described_class.new.perform(account.id)

          entry = broadcast_payload[:catalog_services].find { |s| s["id"] == service.id }
          expect(entry).to include(
            "id"          => service.id,
            "name"        => service.name,
            "description" => service.description,
            "price"       => service.price
          )
        end
      end

      context "when there are no available services" do
        it "broadcasts an empty catalog_services list" do
          broadcast_payload = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_account, payload| broadcast_payload = payload }

          described_class.new.perform(account.id)

          expect(broadcast_payload[:catalog_services]).to be_empty
        end
      end
    end

    describe "#catalog_services" do
      subject(:job) { described_class.new }

      let!(:available_service)   { create(:catalog_service) }
      let!(:unavailable_service) { create(:catalog_service, :unavailable) }

      it "returns only available services" do
        ids = job.catalog_services[:catalog_services].pluck("id")
        expect(ids).to include(available_service.id)
        expect(ids).not_to include(unavailable_service.id)
      end

      it "returns a hash with indifferent access" do
        result = job.catalog_services
        expect(result[:catalog_services]).to eq(result["catalog_services"])
      end
    end
  end
end
