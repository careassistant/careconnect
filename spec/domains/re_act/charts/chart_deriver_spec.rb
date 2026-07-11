# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::ChartDeriver do
  describe ".call" do
    it "derives a categorical bar chart from a grouped analyze call" do
      directives = described_class.call(
        tool_calls: [{"model" => "orders", "metric" => "revenue", "group_by" => "provider"}]
      )

      expect(directives.size).to eq(1)
      directive = directives.first
      expect(directive).to be_a(ReAct::ChartDirective)
      expect(directive.type).to eq("bar")
      expect(directive.title).to eq("Revenue by Provider")
      expect(directive.series.size).to eq(1)
      expect(directive.series.first).to be_a(ReAct::ChartSeriesSpec)
      expect(directive.series.first.model).to eq("orders")
      expect(directive.series.first.group_by).to eq("provider")
    end

    it "infers a line chart for a time-series group_by" do
      directives = described_class.call(
        tool_calls: [{"model" => "orders", "metric" => "revenue", "group_by" => "day"}]
      )
      expect(directives.first.type).to eq("line")
    end

    it "merges two date ranges of the same query into one comparison chart" do
      directives = described_class.call(
        tool_calls: [
          {"model" => "orders", "metric" => "revenue", "group_by" => "day", "date_range" => "this_week"},
          {"model" => "orders", "metric" => "revenue", "group_by" => "day", "date_range" => "last_week"}
        ]
      )

      expect(directives.size).to eq(1)
      expect(directives.first.series.map(&:label)).to eq(["This week", "Last week"])
    end

    it "labels an explicit {from,to} range with formatted dates" do
      directives = described_class.call(
        tool_calls: [
          {
            "model" => "orders",
            "metric" => "revenue",
            "group_by" => "provider",
            "date_range" => '{"from":"2026-06-08","to":"2026-06-21"}'
          },
          {"model" => "orders", "metric" => "revenue", "group_by" => "provider", "date_range" => "today"}
        ]
      )
      expect(directives.first.series.map(&:label)).to include("Jun 8 – Jun 21")
    end

    it "keeps unrelated grouped queries as separate charts" do
      directives = described_class.call(
        tool_calls: [
          {"model" => "orders", "metric" => "revenue", "group_by" => "provider"},
          {"model" => "orders", "metric" => "count", "group_by" => "status"}
        ]
      )
      expect(directives.size).to eq(2)
    end

    it "excludes calls without a group_by (scalar answers)" do
      directives = described_class.call(tool_calls: [{"model" => "orders", "metric" => "count"}])
      expect(directives).to eq([])
    end

    it "returns an empty array when no analyze calls ran" do
      expect(described_class.call(tool_calls: [])).to eq([])
      expect(described_class.call(tool_calls: nil)).to eq([])
    end

    it "skips a malformed call (group_by not string-coercible) without raising, keeping the rest of the turn's charts" do
      directives = described_class.call(
        tool_calls: [
          {"model" => "orders", "metric" => "revenue", "group_by" => ["oops"]}, # malformed — must not raise
          {"model" => "orders", "metric" => "revenue", "group_by" => "provider"}
        ]
      )
      expect(directives.size).to eq(1)
      expect(directives.first.series.first.group_by).to eq("provider")
    end

    context "with a chart_hint" do
      it "lets the hint type override the inferred type" do
        directives = described_class.call(
          tool_calls: [{"model" => "orders", "metric" => "revenue", "group_by" => "day"}],
          hint: {"type" => "bar"}
        )
        expect(directives.first.type).to eq("bar") # inferred would be "line"
      end

      it "falls back to the inferred type for an absent or invalid hint" do
        call = {"model" => "orders", "metric" => "revenue", "group_by" => "day"}
        expect(described_class.call(tool_calls: [call], hint: nil).first.type).to eq("line")
        expect(described_class.call(tool_calls: [call], hint: {"type" => "pie"}).first.type).to eq("line")
      end
    end
  end
end
