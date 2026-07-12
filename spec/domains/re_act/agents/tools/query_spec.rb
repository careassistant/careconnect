# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::Query do
  include Dry::Monads[:result]

  let(:tool) { described_class.new(models: %w[sessions]) }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "session", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable" do
    expect(tool.confirmable?).to be(false)
  end

  describe "construction" do
    it "raises on an unknown model key" do
      expect { described_class.new(models: %w[sessions nope]) }
        .to raise_error(ArgumentError, /nope/)
    end

    it "accepts Models::Base instances alongside string keys" do
      tool = described_class.new(
        models: ["sessions", ReAct::Tools::Query::Models::Customers.new(columns: %i[code full_name])]
      )
      expect(tool.models.map(&:key)).to eq(%w[sessions customers])
    end
  end

  describe "#description" do
    it "advertises the scoped model's columns, filters, live enum values, and presets" do
      expect(tool.description).to include("sessions")
      expect(tool.description).to include("code, customer_name, provider_code, service, status, starts_at, duration")
      expect(tool.description).to include("upcoming|cancelled|occured|in_session|tentative")
      expect(tool.description).to include("provider (eq, or in over several; provider name or code)")
      expect(tool.description).to include("customer (eq, or in over several; customer name or code)")
      expect(tool.description).to include("today, yesterday, this_week")
      expect(tool.description).not_to match(/\b(owner_id|customer_id|internal id)\b/)
    end

    it "does not mention unscoped registry models" do
      expect(tool.description).not_to include("orders")
      expect(tool.description).not_to include("providers —")
    end

    it "advertises only a scoped instance's columns" do
      scoped = described_class.new(
        models: [ReAct::Tools::Query::Models::Customers.new(columns: %i[code full_name])]
      )
      expect(scoped.description).to include("customers — columns: code, full_name;")
      expect(scoped.description).not_to include("phone")
      expect(scoped.description).not_to include("email")
    end
  end

  describe "#schema" do
    it "exposes only model/filters/date_range/limit, model optional for a single-model scope" do
      expect(tool.schema.keys).to contain_exactly(:model, :filters, :date_range, :limit)
      expect(tool.schema[:model][:required]).to be_nil
    end

    it "requires model for a multi-model scope" do
      multi = described_class.new(models: %w[sessions customers])
      expect(multi.schema[:model][:required]).to be(true)
    end
  end

  describe "#call" do
    it "renders matching records as CSV with header, quoting, and metadata footer" do
      # PersonalDetails#name= runs raw input through Nameable, which parses a
      # "Last, First" string into separate first/last fields and drops the
      # comma — so full_name never contains one. Write last_name directly
      # (bypassing that setter) to get a comma into the projected value and
      # exercise CSV quoting.
      customer = create(:customer_record, name: "Alice Reyes")
      customer.update_columns(last_name: "Reyes, Jr.")
      event    = create(:calendar_event, :in_session_customer, customer: customer)

      result = tool.call(
        context: tool_context,
        filters: '[{"col":"status","op":"eq","value":"in_session"}]'
      )

      csv   = result.value!
      lines = csv.lines
      expect(lines.first.strip).to eq("code,customer_name,provider_code,service,status,starts_at,duration")
      expect(csv).to include('"Alice Reyes, Jr."')
      expect(csv).to include(event.hashid)
      expect(lines.last).to match(/\A# 1 row, recorded_at /)
    end

    it "returns the empty-result message instead of headerless CSV" do
      result = tool.call(context: tool_context, filters: '[{"col":"status","op":"eq","value":"in_session"}]')
      expect(result.value!).to match(/\Ano matching records\. recorded_at /)
    end

    it "appends the truncation notice when rows exceed the limit" do
      create(:calendar_event, :queued_customer, booked_date: 1.hour.from_now)
      create(:calendar_event, :queued_customer, booked_date: 2.hours.from_now)

      result = tool.call(context: tool_context, limit: 1)

      expect(result.value!).to include("(more rows exist — narrow filters or raise limit)")
    end

    it "rejects a model outside the whitelist with a corrective error" do
      result = tool.call(context: tool_context, model: "orders")
      expect(result).to eq(Failure[:tool_error, 'model "orders" not available to this agent; available: sessions'])
    end

    it "passes Spec validation errors through as tool errors" do
      result = tool.call(context: tool_context, filters: '[{"col":"state","op":"eq","value":"x"}]')
      expect(result.failure[0]).to eq(:tool_error)
      expect(result.failure[1]).to include('unknown filter column "state"')
    end

    it "wraps unexpected runtime failures" do
      allow(ReAct::Tools::Query::Runner).to receive(:call).and_raise(StandardError, "boom")
      result = tool.call(context: tool_context)
      expect(result).to eq(Failure[:tool_error, "query failed: boom"])
    end
  end
end
