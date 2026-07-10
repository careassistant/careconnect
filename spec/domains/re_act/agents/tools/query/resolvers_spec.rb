# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::Query::Resolvers do
  describe ".customer_ids" do
    it "resolves a customer code to that customer's id" do
      customer = create(:customer_record)
      expect(described_class.customer_ids(customer.code)).to eq([customer.id])
    end

    it "resolves a name to ALL matching customers" do
      alice1 = create(:customer_record, name: "Alice Reyes")
      alice2 = create(:customer_record, name: "Alice Cruz")
      bob    = create(:customer_record, name: "Bob Santos")

      ids = described_class.customer_ids("Alice")

      expect(ids).to include(alice1.id, alice2.id)
      expect(ids).not_to include(bob.id)
    end

    it "returns an empty array for an unresolvable reference" do
      expect(described_class.customer_ids("C-404")).to eq([])
    end
  end

  describe ".provider_ids" do
    it "resolves a provider code to that provider's id" do
      provider = create(:provider_profile)
      expect(described_class.provider_ids(provider.code)).to eq([provider.id])
    end

    it "resolves a provider name" do
      provider = create(:provider_profile)
      expect(described_class.provider_ids(provider.full_name)).to include(provider.id)
    end

    it "returns an empty array for an unresolvable reference" do
      expect(described_class.provider_ids("P-404")).to eq([])
    end
  end
end
