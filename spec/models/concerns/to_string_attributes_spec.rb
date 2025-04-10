# frozen_string_literal: true

require "rails_helper"

describe ToStringAttributes, type: :model do
  with_model :TestModel do
    table do |t|
      t.string :name
      t.string :email
      t.integer :age
    end

    model do
      include ToStringAttributes
      include Translation

      to_string :contact, attributes: [:name, :email]
    end
  end

  let(:test_model) { TestModel.new(name: "John Doe", email: "john@example.com", age: 30) }

  describe "#to_s" do
    context "when no attributes are specified" do
      it "returns a string representation of all string attributes" do
        test_model.age = nil
        expect(test_model.to_s).to eq("Name: John Doe\nEmail: john@example.com")
      end
    end

    context "when specific attributes are specified" do
      it "returns a string representation of the specified attributes" do
        expect(test_model.to_s(:name)).to eq("Name: John Doe")
      end
    end

    context "when attributes are blank" do
      it "does not include blank attributes in the string representation" do
        test_model.name = ""
        test_model.age  = nil
        expect(test_model.to_s).to eq("Email: john@example.com")
      end
    end
  end

  describe ".to_s" do
    it "creates the dynamic method to_string_contact" do
      expect(test_model.to_string_contact).to include("John Doe")
    end
  end
end
