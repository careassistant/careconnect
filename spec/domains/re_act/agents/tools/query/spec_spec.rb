# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::Query::Spec do
  let(:entry) { ReAct::Tools::Query::Registry.fetch("sessions") }

  def call(**kwargs)
    described_class.call(entry:, **kwargs)
  end

  it "returns a Validated query with defaults for blank params" do
    result = call
    expect(result.error).to be_nil
    expect(result.query.entry).to eq(entry)
    expect(result.query.filters).to eq([])
    expect(result.query.date_range).to be_nil
    expect(result.query.limit).to eq(described_class::RECORD_CAP)
  end

  describe "virtual filters" do
    let(:providers) { ReAct::Tools::Query::Registry.fetch("providers") }

    it "accepts a whitelisted value and carries the registry's scope lambda" do
      result = described_class.call(entry: providers, filters: '[{"col":"availability","value":"busy"}]')
      expect(result.error).to be_nil
      filter = result.query.filters.first
      expect(filter[:scope]).to respond_to(:call)
      expect(filter[:value]).to eq("busy")
    end

    it "rejects a value outside the whitelist" do
      result = described_class.call(entry: providers, filters: '[{"col":"availability","value":"tired"}]')
      expect(result.error[:detail]).to eq('invalid value "tired"; allowed: available, busy, off_today')
    end

    it "rejects any op other than eq" do
      result = described_class.call(entry: providers, filters: '[{"col":"availability","op":"in","value":["busy"]}]')
      expect(result.error[:detail]).to eq("operator in not allowed on availability")
    end
  end

  describe "filters" do
    it "parses a valid enum filter and defaults op to eq" do
      result = call(filters: '[{"col":"status","value":"in_session"}]')
      expect(result.error).to be_nil
      expect(result.query.filters.first).to include(op: "eq", value: "in_session")
    end

    it "accepts in with an array value on an enum column" do
      result = call(filters: '[{"col":"status","op":"in","value":["upcoming","in_session"]}]')
      expect(result.error).to be_nil
      expect(result.query.filters.first).to include(op: "in", value: %w[upcoming in_session])
    end

    it "accepts date ops on a date column" do
      result = call(filters: '[{"col":"starts_at","op":"gte","value":"2026-07-01"}]')
      expect(result.error).to be_nil
    end

    it "normalizes a between filter to beginning_of_day..end_of_day, mirroring date_range" do
      result = call(filters: '[{"col":"starts_at","op":"between","value":["2026-07-01","2026-07-03"]}]')
      expect(result.error).to be_nil
      value  = result.query.filters.first[:value]
      expect(value).to eq([Time.zone.parse("2026-07-01").beginning_of_day, Time.zone.parse("2026-07-03").end_of_day])
    end

    it "rejects a between filter with fewer than 2 values" do
      result = call(filters: '[{"col":"starts_at","op":"between","value":["2026-07-01"]}]')
      expect(result.error[:detail]).to eq("between needs [from, to]")
    end

    it "rejects a between filter with unparsable dates" do
      result = call(filters: '[{"col":"starts_at","op":"between","value":["not-a-date","2026-07-08"]}]')
      expect(result.error[:detail]).to eq("between needs [from, to]")
    end

    it "rejects an unknown column" do
      result = call(filters: '[{"col":"state","op":"eq","value":"open"}]')
      expect(result.error[:detail]).to include('unknown filter column "state"')
    end

    it "rejects an invalid operator" do
      result = call(filters: '[{"col":"status","op":"like","value":"x"}]')
      expect(result.error[:detail]).to include('invalid operator "like"')
    end

    it "rejects an op not allowed for the column kind" do
      result = call(filters: '[{"col":"status","op":"gt","value":"x"}]')
      expect(result.error[:detail]).to include("operator gt not allowed on status")
    end

    it "rejects invalid JSON" do
      result = call(filters: "not json[")
      expect(result.error[:detail]).to include("filters not valid JSON")
    end

    it "wraps a single filter object (not wrapped in an array) into one filter" do
      result = call(filters: '{"col":"status","op":"eq","value":"in_session"}')
      expect(result.error).to be_nil
      expect(result.query.filters).to eq([{def: entry[:filters]["status"], op: "eq", value: "in_session"}])
    end

    it "rejects a filters array whose elements are not filter objects" do
      result = call(filters: '["not-a-hash"]')
      expect(result.error[:detail]).to eq("filters must be a JSON array of {col,op,value} objects")
    end

    it "still accepts a well-formed filter array" do
      result = call(filters: '[{"col":"status","op":"eq","value":"in_session"}]')
      expect(result.error).to be_nil
      expect(result.query.filters.first).to include(op: "eq", value: "in_session")
    end
  end

  describe "person filters (:id kind)" do
    it "resolves a provider code to pinned polymorphic owner conditions" do
      provider = create(:provider_profile)
      result   = call(filters: %([{"col":"provider","value":"#{provider.code}"}]))
      expect(result.error).to be_nil
      expect(result.query.filters.first).to eq(
        conditions: {owner_type: "Provider::Profile", owner_id: [provider.id]}
      )
    end

    it "strips a leading # from a code before resolving" do
      customer = create(:customer_record)
      result   = call(filters: %([{"col":"customer","value":"##{customer.code}"}]))
      expect(result.error).to be_nil
      expect(result.query.filters.first).to eq(
        conditions: {customer_type: "Customer::Record", customer_id: [customer.id]}
      )
    end

    it "resolves a name matching several people to all their ids" do
      alice1 = create(:customer_record, name: "Alice Reyes")
      alice2 = create(:customer_record, name: "Alice Cruz")
      result = call(filters: '[{"col":"customer","value":"Alice"}]')
      expect(result.error).to be_nil
      expect(result.query.filters.first[:conditions][:customer_id]).to include(alice1.id, alice2.id)
    end

    it "returns the not_found error for an unresolvable reference" do
      result = call(filters: '[{"col":"provider","value":"P-404"}]')
      expect(result.error[:detail]).to eq("no provider found matching 'P-404'")
    end

    it "resolves an in filter over several refs to the union of their ids" do
      alice  = create(:provider_profile)
      bruno  = create(:provider_profile)
      result = call(filters: %([{"col":"provider","op":"in","value":["##{alice.code}","#{bruno.code}"]}]))
      expect(result.error).to be_nil
      expect(result.query.filters.first[:conditions][:owner_id]).to contain_exactly(alice.id, bruno.id)
    end

    it "fails an in filter naming any unresolvable ref" do
      provider = create(:provider_profile)
      result   = call(filters: %([{"col":"provider","op":"in","value":["#{provider.code}","P-404"]}]))
      expect(result.error[:detail]).to eq("no provider found matching 'P-404'")
    end

    it "rejects date ops on a person filter" do
      result = call(filters: '[{"col":"provider","op":"gte","value":"P-A"}]')
      expect(result.error[:detail]).to include("operator gte not allowed on provider")
    end

    it "returns the not_found error for a blank person reference without querying" do
      expect(ReAct::Tools::Query::Resolvers).not_to receive(:provider_ids)
      result = call(filters: '[{"col":"provider","value":""}]')
      expect(result.error[:detail]).to eq("no provider found matching ''")
    end
  end

  describe "date_range" do
    it "resolves every preset to a Range" do
      described_class::PRESETS.each_key do |preset|
        result = call(date_range: preset)
        expect(result.error).to be_nil, "preset #{preset}: #{result.error&.fetch(:detail)}"
        expect(result.query.date_range).to be_a(Range)
      end
    end

    it "parses an explicit {from,to} JSON range" do
      result = call(date_range: '{"from":"2026-07-01","to":"2026-07-08"}')
      expect(result.error).to be_nil
      expect(result.query.date_range.first).to eq(Time.zone.parse("2026-07-01").beginning_of_day)
      expect(result.query.date_range.last).to eq(Time.zone.parse("2026-07-08").end_of_day)
    end

    it "rejects a garbage date_range" do
      result = call(date_range: "someday")
      expect(result.error[:detail]).to include("not a known preset")
    end

    it "rejects date_range for a model without a date column" do
      providers = ReAct::Tools::Query::Registry.fetch("providers")
      result    = described_class.call(entry: providers, date_range: "today")
      expect(result.error[:detail]).to include("date_range not supported")
    end
  end

  describe "limit" do
    it "caps at RECORD_CAP" do
      expect(call(limit: 9_999).query.limit).to eq(described_class::RECORD_CAP)
    end

    it "keeps a small explicit limit" do
      expect(call(limit: 5).query.limit).to eq(5)
    end

    it "falls back to the cap for non-positive limits" do
      expect(call(limit: 0).query.limit).to eq(described_class::RECORD_CAP)
    end
  end
end
