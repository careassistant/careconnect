# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::Query::Registry do
  it "exposes the seeded model keys" do
    expect(described_class.model_keys)
      .to contain_exactly("sessions", "customers", "providers", "orders", "invoices")
  end

  it "returns nil for an unknown key" do
    expect(described_class.fetch("accounts")).to be_nil
  end

  it "fetches the sessions entry with the required shape" do
    entry = described_class.fetch("sessions")
    expect(entry[:model]).to eq(Calendar::Event)
    expect(entry[:date_column]).to eq(:starts_at)
    expect(entry[:columns]).to eq(%w[code customer_name provider_code service status starts_at duration])
    expect(entry[:filters].keys).to contain_exactly("status", "starts_at", "list_date", "provider", "customer")
    expect(entry[:scope]).to respond_to(:call)
    expect(entry[:projection]).to respond_to(:call)
  end

  it "scopes customers to identified-or-today's-anonymous with a name-or-code filter" do
    entry = described_class.fetch("customers")
    expect(entry[:scope]).to respond_to(:call)
    expect(entry[:filters].keys).to contain_exactly("created_at", "customer")
  end

  it "gives providers no date axis" do
    expect(described_class.fetch("providers")[:date_column]).to be_nil
  end

  it "exposes availability on providers as a virtual filter spanning busy AND today's absences" do
    fdef = described_class.fetch("providers")[:filters]["availability"]
    expect(fdef[:kind]).to eq(:virtual)
    expect(fdef[:values]).to eq(%w[available busy off_today])
    expect(fdef[:scope]).to respond_to(:call)
  end

  it "names person filters uniformly on invoices — polymorphic recipient exposed as customer/provider" do
    entry = described_class.fetch("invoices")
    expect(entry[:model]).to eq(Commerce::Invoice)
    expect(entry[:date_column]).to eq(:created_at)
    expect(entry[:filters].keys)
      .to contain_exactly("status", "direction", "created_at", "customer", "provider")
  end

  it "exposes a name-or-code provider filter on providers" do
    expect(described_class.fetch("providers")[:filters].keys)
      .to contain_exactly("status", "provider", "availability")
  end

  it "names person filters uniformly — orders' attendant association is exposed as provider" do
    expect(described_class.fetch("orders")[:filters].keys).to contain_exactly("status", "customer", "provider")
  end

  it "exposes only name-or-code person filters — never raw ids" do
    described_class::MODELS.each_value do |klass|
      entry = klass.new.entry
      expect(entry[:filters].keys.grep(/_id\z/)).to be_empty
    end
  end

  it "freezes the model table" do
    expect(described_class::MODELS).to be_frozen
  end

  # Drift guard: columns is the CSV header AND the description contract — it
  # must match what the projection actually emits, for every registry model.
  it "keeps columns in sync with the projection keys" do
    factories = {
      "sessions" => [:calendar_event, :in_session_customer],
      "customers" => [:customer_record],
      "providers" => [:provider_profile],
      "orders" => [:commerce_order],
      "invoices" => [:commerce_invoice]
    }
    described_class::MODELS.each do |key, klass|
      entry  = klass.new.entry
      record = create(*factories.fetch(key))
      expect(entry[:projection].call(record).keys.map(&:to_s)).to eq(entry[:columns]),
        "#{key}: projection keys drifted from columns:"
    end
  end

  # Guard: every column a filter touches must be backed by a DB index —
  # :column for plain kinds, the :columns array for :id kinds.
  it "only declares index-backed filter columns" do
    described_class::MODELS.each do |key, klass|
      entry   = klass.new.entry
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
