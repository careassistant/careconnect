# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Analytics::Registry do
  it "exposes the eight model keys" do
    expect(described_class.model_keys).to contain_exactly(
      "customers", "providers", "sessions", "orders",
      "invoices", "cashiers", "services", "products"
    )
  end

  it "returns nil for an unknown key" do
    expect(described_class.fetch("accounts")).to be_nil
  end

  it "fetches a config with the required shape" do
    config = described_class.fetch("orders")
    expect(config[:model]).to eq(Commerce::Order)
    expect(config[:date_column]).to eq(:created_at)
    expect(config[:aggregates]).to include("count" => [:count, nil])
    expect(config[:projection]).to respond_to(:call)
  end

  it "gives no date axis to providers, services, products" do
    %w[providers services products].each do |key|
      expect(described_class.fetch(key)[:date_column]).to be_nil
    end
  end

  # Guard: every declared filter column must be backed by a DB index.
  it "only declares index-backed filter columns" do
    described_class::MODELS.each do |key, config|
      table   = config[:model].table_name
      indexed = ActiveRecord::Base.connection.indexes(table).flat_map(&:columns).map(&:to_s)
      indexed << config[:model].primary_key.to_s
      config[:filters].each_value do |f|
        expect(indexed).to include(f[:column].to_s),
          "#{key}: filter column #{f[:column]} is not indexed on #{table}"
      end
    end
  end
end
