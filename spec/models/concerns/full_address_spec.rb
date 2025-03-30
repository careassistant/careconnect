# frozen_string_literal: true

require "rails_helper"

RSpec.describe FullAddress, type: :model do
  with_model :TestModel do
    table do |t|
      t.string :address_line_1
      t.string :address_line_2
      t.string :city
      t.string :state
      t.string :country_code
      t.string :zipcode
    end

    model do
      include FullAddress
    end
  end

  describe "full_address=" do
    let(:instance) { TestModel.new }

    it "parses and sets the full address correctly" do
      instance.full_address = "123 Main St, Anytown, CA, 12345, USA"
      expect(instance.address_line_1).to include("123 main st")
      expect(instance.city).to eq("anytown")
      expect(instance.state).to eq("ca")
      expect(instance.zipcode).to eq("12345")
      expect(instance.country_code).to eq("US") # Assuming 'USA' maps to 'US'
    end

    it "handles blank address gracefully" do
      instance.full_address = ""
      expect(instance.address_line_1).to be_nil
      expect(instance.city).to be_nil
      expect(instance.state).to be_nil
      expect(instance.zipcode).to be_nil
    end
  end

  describe "full_address" do
    let(:instance) do
      TestModel.new(address_line_1: "123 Main St", city: "Anytown", state: "CA", zipcode: "12345", country_code: "US")
    end

    it "returns the full address as a string" do
      expect(instance.full_address).to eq("123 Main St, Anytown, CA, US 12345")
    end
  end
end
