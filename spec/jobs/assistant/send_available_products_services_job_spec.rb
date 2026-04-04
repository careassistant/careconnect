# frozen_string_literal: true

require "rails_helper"

module Assistant
  RSpec.describe SendAvailableProductsServicesJob, type: :job do
    describe "#perform" do
      it "broadcasts to the current tenant" do
        expect(ChatChannel).to receive(:broadcast_to).with(Organization.current, anything)
        described_class.new.perform
      end

      context "when there are available and unavailable services" do
        let!(:available_service) { create(:catalog_service, name: "Available Service") }
        let!(:unavailable_service) { create(:catalog_service, :unavailable, name: "Unavailable Service") }

        it "broadcasts only available services under catalog_services" do
          broadcast_payload                                                                   = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_tenant, payload| broadcast_payload = payload }

          described_class.new.perform

          names = broadcast_payload[:catalog_services].pluck("name")
          expect(names).to include("Available Service")
          expect(names).not_to include("Unavailable Service")
        end

        it "broadcasts only available services under catalog_products" do
          broadcast_payload                                                                   = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_tenant, payload| broadcast_payload = payload }

          described_class.new.perform

          names = broadcast_payload[:catalog_products].pluck("name")
          expect(names).to include("Available Service")
          expect(names).not_to include("Unavailable Service")
        end
      end

      context "when there are available services" do
        let!(:service) { create(:catalog_service) }

        it "broadcasts a payload with both catalog_services and catalog_products keys" do
          broadcast_payload                                                                   = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_tenant, payload| broadcast_payload = payload }

          described_class.new.perform

          expect(broadcast_payload).to have_key(:catalog_services)
          expect(broadcast_payload).to have_key(:catalog_products)
        end

        it "includes id, name, description, and price for each catalog_services entry" do
          broadcast_payload                                                                   = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_tenant, payload| broadcast_payload = payload }

          described_class.new.perform

          entry = broadcast_payload[:catalog_services].find { |s| s["id"] == service.id }
          expect(entry).to include(
            "id" => service.id,
            "name" => service.name,
            "description" => service.description,
            "price" => service.price
          )
        end

        it "catalog_products mirrors catalog_services (both come from Catalog::Service.available)" do
          broadcast_payload                                                                   = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_tenant, payload| broadcast_payload = payload }

          described_class.new.perform

          expect(broadcast_payload[:catalog_products]).to eq(broadcast_payload[:catalog_services])
        end
      end

      context "when there are no available services" do
        it "broadcasts empty lists for both keys" do
          broadcast_payload                                                                   = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_tenant, payload| broadcast_payload = payload }

          described_class.new.perform

          expect(broadcast_payload[:catalog_services]).to be_empty
          expect(broadcast_payload[:catalog_products]).to be_empty
        end
      end
    end

    describe "#catalog_services" do
      subject(:job) { described_class.new }

      let!(:available_service) { create(:catalog_service) }
      let!(:unavailable_service) { create(:catalog_service, :unavailable) }

      it "returns only available services under both keys" do
        result = job.catalog_services

        service_ids = result[:catalog_services].pluck("id")
        product_ids = result[:catalog_products].pluck("id")

        expect(service_ids).to include(available_service.id)
        expect(service_ids).not_to include(unavailable_service.id)

        expect(product_ids).to include(available_service.id)
        expect(product_ids).not_to include(unavailable_service.id)
      end

      it "returns a hash with indifferent access" do
        result = job.catalog_services
        expect(result[:catalog_services]).to eq(result["catalog_services"])
        expect(result[:catalog_products]).to eq(result["catalog_products"])
      end
    end

    describe "enqueueing" do
      it "can be enqueued" do
        expect { described_class.perform_later }.to have_enqueued_job(described_class)
      end
    end
  end
end
