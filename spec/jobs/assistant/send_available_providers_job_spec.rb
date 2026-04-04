# frozen_string_literal: true

require "rails_helper"

module Assistant
  RSpec.describe SendAvailableProvidersJob, type: :job do
    describe "#perform" do
      context "when there are providers" do
        let!(:provider) { create(:provider_profile) }

        it "broadcasts to the current tenant" do
          expect(ChatChannel).to receive(:broadcast_to).with(Organization.current, anything)
          described_class.new.perform
        end

        it "broadcasts a payload with the providers key" do
          broadcast_payload                                                                   = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_tenant, payload| broadcast_payload = payload }

          described_class.new.perform

          expect(broadcast_payload).to have_key(:providers)
        end

        it "includes the provider name and code in each entry" do
          broadcast_payload                                                                   = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_tenant, payload| broadcast_payload = payload }

          described_class.new.perform

          entry = broadcast_payload[:providers].find { |p| p["name"] == provider.name }
          expect(entry).to include("name" => provider.name, "code" => provider.code)
        end
      end

      context "when there are no providers" do
        it "broadcasts an empty providers list" do
          broadcast_payload                                                                   = nil
          allow(ChatChannel).to receive(:broadcast_to) { |_tenant, payload| broadcast_payload = payload }

          described_class.new.perform

          expect(broadcast_payload[:providers]).to be_empty
        end
      end
    end

    describe "#available_providers_today" do
      subject(:job) { described_class.new }

      let!(:provider_a) { create(:provider_profile) }
      let!(:provider_b) { create(:provider_profile) }

      it "returns a hash with indifferent access" do
        result = job.available_providers_today
        expect(result[:providers]).to eq(result["providers"])
      end

      it "returns all providers (Provider.available_today returns Profile.all)" do
        names = job.available_providers_today[:providers].pluck("name")
        expect(names).to include(provider_a.name, provider_b.name)
      end
    end

    describe "enqueueing" do
      it "can be enqueued" do
        expect { described_class.perform_later }.to have_enqueued_job(described_class)
      end
    end
  end
end
