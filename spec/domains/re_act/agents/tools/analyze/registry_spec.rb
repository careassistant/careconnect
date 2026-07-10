# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::Analyze::Registry do
  it "exposes the seeded model keys" do
    expect(described_class.model_keys).to contain_exactly("orders", "invoices", "customers", "sessions")
  end

  it "returns nil for an unknown key" do
    expect(described_class.fetch("cashiers")).to be_nil
  end

  it "fetches the orders entry with the required shape" do
    entry = described_class.fetch("orders")
    expect(entry[:model]).to eq(Commerce::Order)
    expect(entry[:date_column]).to eq(:created_at)
    expect(entry[:aggregates].keys).to contain_exactly("count", "revenue", "avg_total")
    expect(entry[:groups].keys).to contain_exactly("status", "day", "hour", "provider", "service", "product")
    expect(entry[:filters].keys).to contain_exactly("status", "created_at", "customer", "provider")
  end

  it "scopes sessions like the records twin and pins the provider group" do
    entry = described_class.fetch("sessions")
    expect(entry[:scope]).to respond_to(:call)
    expect(entry[:groups]["provider"][:pin]).to eq(owner_type: "Provider::Profile")
    expect(entry[:groups]["provider"][:fk]).to eq(:owner_id)
  end

  it "pins the orders provider group on the polymorphic attendant" do
    gdef = described_class.fetch("orders")[:groups]["provider"]
    expect(gdef[:pin]).to eq(attendant_type: "Provider::Profile")
    expect(gdef[:fk]).to eq(:attendant_id)
  end

  it "leaves customers unscoped so historical walk-ins count in aggregates" do
    expect(described_class.fetch("customers")[:scope]).to be_nil
  end

  it "pins invoice person filters on the polymorphic recipient" do
    filters = described_class.fetch("invoices")[:filters]
    expect(filters["customer"][:conditions].call([1]))
      .to eq(recipient_type: "Customer::Record", recipient_id: [1])
    expect(filters["provider"][:conditions].call([2]))
      .to eq(recipient_type: "Provider::Profile", recipient_id: [2])
  end

  it "exposes only name-or-code person filters — never raw ids" do
    described_class::MODELS.each_value do |entry|
      expect(entry[:filters].keys.grep(/_id\z/)).to be_empty
    end
  end

  it "freezes the model table" do
    expect(described_class::MODELS).to be_frozen
  end

  it "declares money keys only for known aggregate aliases" do
    described_class::MODELS.each_value do |entry|
      next if entry[:money].empty?

      expect(entry[:aggregates].keys).to include(*entry[:money])
    end
  end

  it "gives every model with a :time group a date column" do
    described_class::MODELS.each do |key, entry|
      next unless entry[:groups].any? { |_, g| g[:type] == :time }

      expect(entry[:date_column]).not_to be_nil, "#{key}: :time group without date_column"
    end
  end

  # Guard: every column a filter touches must be backed by a DB index —
  # :column for plain kinds, the :columns array for :id kinds.
  it "only declares index-backed filter columns" do
    described_class::MODELS.each do |key, entry|
      table   = entry[:model].table_name
      indexed = ActiveRecord::Base.connection.indexes(table).flat_map(&:columns).map(&:to_s)
      indexed << entry[:model].primary_key.to_s
      entry[:filters].each_value do |f|
        Array(f[:columns] || f[:column]).each do |column|
          expect(indexed).to include(column.to_s),
            "#{key}: filter column #{column} is not indexed on #{table}"
        end
      end
    end
  end
end
