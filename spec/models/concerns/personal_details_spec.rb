# frozen_string_literal: true

require "rails_helper"

RSpec.describe PersonalDetails, type: :model do
  with_model :TestModel do
    table do |t|
      t.string :name
      t.string :first_name
      t.string :last_name
      t.string :middle_name
      t.string :name_prefix
      t.string :name_suffix
      t.integer :gender
      t.integer :civil_status
    end

    model do
      include PersonalDetails
      include Translation

      attr_accessor :first_name, :last_name, :middle_name, :name_prefix, :name_suffix, :gender
    end
  end

  let(:test_instance) { TestModel.new }

  describe "#name=" do
    it "parses and sets name components" do
      test_instance.name = "Dr. John A. Doe Jr."
      expect(test_instance.first_name).to eq("John")
      expect(test_instance.middle_name).to eq("A.")
      expect(test_instance.last_name).to eq("Doe")
      expect(test_instance.name_prefix).to eq("Dr.")
      expect(test_instance.name_suffix).to eq("Jr.")
    end
  end

  describe "#full_name" do
    it "returns the full name as a string" do
      test_instance.first_name  = "John"
      test_instance.middle_name = "A."
      test_instance.last_name   = "Doe"
      test_instance.name_prefix = "Dr."
      test_instance.name_suffix = "Jr."
      expect(test_instance.full_name).to eq("Dr. John A. Doe Jr.")
    end
  end
end
