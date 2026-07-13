# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Application::Contracts::ActionContract do
  include Dry::Monads[:result]

  let(:schema) do
    {
      city: {type: :string, description: "City name", required: true},
      limit: {type: :integer, description: "Max rows", required: false}
    }.freeze
  end

  subject(:contract) { described_class.for(schema) }

  it "passes valid args through, symbolized" do
    expect(contract.call("city" => "Paris", "limit" => 3)).to eq(Success(city: "Paris", limit: 3))
  end

  it "fails on a missing required key with the errors in the message" do
    result = contract.call("limit" => 3)
    expect(result).to be_failure
    # rubocop:disable Layout/ExtraSpacing
    reason, message = result.failure
    # rubocop:enable Layout/ExtraSpacing
    expect(reason).to eq(:tool_error)
    expect(message).to include("city")
  end

  it "fails on a type mismatch" do
    expect(contract.call("city" => "Paris", "limit" => "many")).to be_failure
  end

  it "tolerates an absent optional key" do
    expect(contract.call("city" => "Paris")).to eq(Success(city: "Paris"))
  end

  it "passes anything for an empty schema (tools without params)" do
    expect(described_class.for({}).call({})).to eq(Success({}))
  end

  it "validates array params" do
    contract = described_class.for({options: {type: :array}})
    expect(contract.call(options: %w[a b])).to be_success
    expect(contract.call(options: "not-an-array")).to be_failure
  end

  it "accepts either a string or a hash for a string_or_hash param" do
    contract = described_class.for({date_range: {type: :string_or_hash}})
    expect(contract.call(date_range: "last_7_days")).to be_success
    expect(contract.call(date_range: {"from" => "2026-06-29", "to" => "2026-07-05"})).to be_success
    expect(contract.call(date_range: 5)).to be_failure
  end
end
