# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::Query::Models::Base do
  # A tiny concrete model keeps this spec independent of the real registry
  # models (covered by the description-pinning and registry specs).
  let(:model_class) do
    Class.new(described_class) do
      key "widgets"
      backing Customer::Record
      date_column :created_at
      scope ->(rel) { rel.all }
      preload %i[contacts]

      column(:code, &:code)
      column(:full_name, &:full_name)
      column(:phone, &:msisdn)

      filter "created_at", column: :created_at, kind: :date
    end
  end

  it "emits the Spec/Runner entry hash shape from its declarations" do
    entry = model_class.new.entry
    expect(entry[:model]).to eq(Customer::Record)
    expect(entry[:date_column]).to eq(:created_at)
    expect(entry[:columns]).to eq(%w[code full_name phone])
    expect(entry[:scope]).to respond_to(:call)
    expect(entry[:preload]).to eq([:contacts])
    expect(entry[:filters].keys).to eq(%w[created_at])
    expect(entry[:projection]).to respond_to(:call)
  end

  it "projects declared columns in declaration order with symbol keys" do
    customer = create(:customer_record, name: "Pat Doe")
    row      = model_class.new.entry[:projection].call(customer)
    expect(row.keys).to eq(%i[code full_name phone])
    expect(row[:full_name]).to eq("Pat Doe")
    expect(row[:phone]).to eq(customer.msisdn)
  end

  it "slices columns AND projection to a subset, preserving subset order" do
    instance = model_class.new(columns: %i[full_name code])
    entry    = instance.entry
    expect(entry[:columns]).to eq(%w[full_name code])
    row      = entry[:projection].call(create(:customer_record))
    expect(row.keys).to eq(%i[full_name code])
    expect(row).not_to have_key(:phone)
  end

  it "raises ArgumentError at construction for an unknown column" do
    expect { model_class.new(columns: %i[code nope]) }
      .to raise_error(ArgumentError, /unknown column\(s\) for widgets: nope/)
  end

  it "exposes key and frozen columns as instance readers" do
    instance = model_class.new(columns: %i[code])
    expect(instance.key).to eq("widgets")
    expect(instance.columns).to eq(%w[code])
    expect(instance.columns).to be_frozen
  end
end
