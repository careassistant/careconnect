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

  describe 'assistant operations', type: :llm do
    describe 'Customer record procedure' do
      context 'when create new customer'
      context 'when updating customer'
      context 'when search customer' do
        context 'with name'
        context 'with address'
        context 'with birthday'
        context 'with creation date'
      end
    end

    describe 'Customer queue management procedure' do
      context 'when queueing a customer to any pro' do
        context 'with existing customer'
        context 'with new customer'
      end

      context 'when queueing a customer to a pro' do
        context 'with existing queued customer'
      end

      context 'when serving queued customer'

      context 'when showing all available pro'

      context 'when showing all queued customer'

      context 'when ending in session customer'
    end
  end
end
