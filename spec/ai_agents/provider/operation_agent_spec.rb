# frozen_string_literal: true

require "rails_helper"

RSpec.describe Provider::OperationAgent, type: :model do
  let(:operation_agent) { described_class.new }

  describe "#query_string_fields" do
    it "returns a sentence of query string fields" do
      expect(operation_agent.query_string_fields).to eq("Reference code, Name, Address, Mobile number, and Email")
    end
  end

  describe "#manage_string_fields" do
    it "returns a sentence of manage string fields" do
      expect(operation_agent.manage_string_fields).to eq("Birthday, Age, Name, Address, Mobile number, and Email")
    end
  end

  describe "#instructions" do
    it "returns the correct instructions" do
      expect(operation_agent.instructions).to include("You are an AI Business Operation Assistant")
    end
  end
end
