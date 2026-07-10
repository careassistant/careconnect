# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::Analyze do
  include Dry::Monads[:result]

  let(:tool) { described_class.new(models: %w[orders sessions]) }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "analytics", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable" do
    expect(tool.confirmable?).to be(false)
  end

  it "raises at construction for an unknown model" do
    expect { described_class.new(models: %w[orders cashiers]) }
      .to raise_error(ArgumentError, /cashiers/)
  end

  describe "#description" do
    it "documents metrics, groups, and filters with live enum values" do
      expect(tool.description).to include("revenue (money)")
      expect(tool.description).to include("group_by: status, day, hour, provider, service, product")
      expect(tool.description)
        .to include("draft|pending|confirmed|in_progress|checking_out|completed|cancelled|refunded")
      expect(tool.description).to include("customer (eq; customer name or code)")
      expect(tool.description).to include("today, yesterday, this_week")
    end

    it "does not mention unscoped models or id language" do
      expect(tool.description).not_to include("invoices")
      expect(tool.description).not_to match(/\b(owner_id|customer_id|attendant_id|internal id)\b/)
    end
  end

  describe "#schema" do
    it "requires model for a multi-model scope" do
      expect(tool.schema.keys)
        .to contain_exactly(:model, :metric, :group_by, :filters, :date_range, :order, :limit)
      expect(tool.schema[:model][:required]).to be(true)
    end

    it "leaves model optional for a single-model scope" do
      single = described_class.new(models: %w[orders])
      expect(single.schema[:model][:required]).to be_nil
    end
  end

  describe "#call" do
    it "renders a grouped aggregate as CSV with header and footer" do
      create(:commerce_order, :completed, :with_service_item)

      result = tool.call(context: tool_context, model: "orders", group_by: "status")

      csv   = result.value!
      lines = csv.lines
      expect(lines.first.strip).to eq("status,count")
      expect(csv).to include("completed,1")
      expect(lines.last).to match(/\A# metric count grouped by status \(1 group\), recorded_at /)
    end

    it "renders an ungrouped aggregate as a bare value" do
      create_list(:commerce_order, 3)

      result = tool.call(context: tool_context, model: "orders")

      expect(result.value!).to match(/\Acount\n3\n# metric count, recorded_at /)
    end

    it "quotes money values in the CSV" do
      create(:commerce_order).update_columns(total_cents: 150_000)

      result = tool.call(context: tool_context, model: "orders", metric: "revenue", group_by: "status")

      expect(result.value!).to include("\"#{Money.new(150_000, "PHP").format}\"")
    end

    it "returns the empty-groups message instead of headerless CSV" do
      result = tool.call(context: tool_context, model: "orders", group_by: "status")

      expect(result.value!).to match(/\Ano groups\. recorded_at /)
    end

    it "rejects a model outside the whitelist with a corrective error" do
      result = tool.call(context: tool_context, model: "invoices")

      expect(result).to eq(
        Failure[:tool_error,
          'model "invoices" not available to this agent; available: orders, sessions']
      )
    end

    it "defaults to the first scoped model when model is omitted on a single-model tool" do
      create(:commerce_order)
      single = described_class.new(models: %w[orders])

      result = single.call(context: tool_context)

      expect(result.value!).to match(/\Acount\n1\n/)
    end

    it "passes Spec errors through as corrective observations" do
      result = tool.call(context: tool_context, model: "orders", metric: "profit")

      expect(result.failure[0]).to eq(:tool_error)
      expect(result.failure[1]).to include("unknown metric")
    end

    it "wraps unexpected runtime failures" do
      allow(ReAct::Tools::Analyze::Runner).to receive(:call).and_raise(StandardError, "boom")

      result = tool.call(context: tool_context, model: "orders")

      expect(result).to eq(Failure[:tool_error, "analyze failed: boom"])
    end
  end
end
