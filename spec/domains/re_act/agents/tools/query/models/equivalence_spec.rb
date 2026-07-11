# frozen_string_literal: true

require "rails_helper"

# TEMPORARY (deleted in the Registry-swap task): proves each model class's
# entry is interchangeable with the hash entry it replaces, while both
# still exist side by side.
RSpec.describe "Query model class equivalence" do
  # rubocop:disable Lint/ConstantDefinitionInBlock -- temporary spec, deleted in the Registry-swap task
  CLASSES = {
    "sessions" => -> { ReAct::Tools::Query::Models::Sessions },
    "customers" => -> { ReAct::Tools::Query::Models::Customers },
    "providers" => -> { ReAct::Tools::Query::Models::Providers },
    "orders" => -> { ReAct::Tools::Query::Models::Orders },
    "invoices" => -> { ReAct::Tools::Query::Models::Invoices }
  }.freeze

  FACTORIES = {
    "sessions" => [:calendar_event, :in_session_customer],
    "customers" => [:customer_record],
    "providers" => [:provider_profile],
    "orders" => [:commerce_order],
    "invoices" => [:commerce_invoice]
  }.freeze
  # rubocop:enable Lint/ConstantDefinitionInBlock

  CLASSES.each do |key, klass|
    describe key do
      let(:old_entry) { ReAct::Tools::Query::Registry.fetch(key) }
      let(:new_entry) { klass.call.new.entry }

      it "matches the registry entry's static shape" do
        expect(new_entry[:model]).to eq(old_entry[:model])
        expect(new_entry[:date_column]).to eq(old_entry[:date_column])
        expect(new_entry[:columns]).to eq(old_entry[:columns])
        expect(new_entry[:preload]).to eq(old_entry[:preload])
        expect(new_entry[:scope].nil?).to eq(old_entry[:scope].nil?)
      end

      it "matches the registry entry's filters (keys, order, and specs minus lambdas)" do
        strip = ->(filters) { filters.transform_values { |f| f.except(:resolve_id, :conditions, :scope) } }
        expect(new_entry[:filters].keys).to eq(old_entry[:filters].keys)
        expect(strip.call(new_entry[:filters])).to eq(strip.call(old_entry[:filters]))
      end

      it "projects a record identically" do
        record = create(*FACTORIES.fetch(key))
        expect(new_entry[:projection].call(record)).to eq(old_entry[:projection].call(record))
      end
    end
  end
end
