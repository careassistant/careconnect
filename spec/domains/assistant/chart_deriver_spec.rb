# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ChartDeriver do
  # Stand-in for an Assistant::ToolCall — only #arguments is read.
  def analyze_call(**args)
    instance_double(Assistant::ToolCall, arguments: args.stringify_keys)
  end

  describe ".call" do
    it "derives a categorical bar chart from a grouped analyze call" do
      directives = described_class.call(
        tool_calls: [
          analyze_call(model: "orders", metric: "revenue", group_by: "attendant")
        ]
      )

      expect(directives.size).to eq(1)
      chart = directives.first
      expect(chart["type"]).to eq("bar")
      expect(chart["title"]).to eq("Revenue by Attendant")
      expect(chart["series"].size).to eq(1)
      expect(chart["series"].first).to include("model" => "orders", "group_by" => "attendant")
    end

    it "infers a line chart for a time-series group_by" do
      directives = described_class.call(
        tool_calls: [
          analyze_call(model: "orders", metric: "revenue", group_by: "day")
        ]
      )
      expect(directives.first["type"]).to eq("line")
    end

    it "merges two date ranges of the same query into one comparison chart" do
      directives = described_class.call(
        tool_calls: [
          analyze_call(model: "orders", metric: "revenue", group_by: "day", date_range: "this_week"),
          analyze_call(model: "orders", metric: "revenue", group_by: "day", date_range: "last_week")
        ]
      )

      expect(directives.size).to eq(1)
      chart = directives.first
      expect(chart["series"].map { |s| s["label"] }).to eq(["This week", "Last week"])
    end

    it "labels an explicit {from,to} range with formatted dates" do
      directives = described_class.call(
        tool_calls: [
          analyze_call(
            model: "orders",
            metric: "revenue",
            group_by: "attendant",
            date_range: '{"from":"2026-06-08","to":"2026-06-21"}'
          ),
          analyze_call(model: "orders", metric: "revenue", group_by: "attendant", date_range: "today")
        ]
      )
      labels     = directives.first["series"].map { |s| s["label"] }
      expect(labels).to include("Jun 8 – Jun 21")
    end

    it "keeps unrelated grouped queries as separate charts" do
      directives = described_class.call(
        tool_calls: [
          analyze_call(model: "orders", metric: "revenue", group_by: "attendant"),
          analyze_call(model: "orders", metric: "count", group_by: "status")
        ]
      )
      expect(directives.size).to eq(2)
    end

    it "excludes calls without a group_by (scalar answers)" do
      directives = described_class.call(
        tool_calls: [
          analyze_call(model: "orders", metric: "count", date_range: "today")
        ]
      )
      expect(directives).to eq([])
    end

    it "excludes record-mode calls" do
      directives = described_class.call(
        tool_calls: [
          analyze_call(model: "orders", mode: "records", group_by: "status")
        ]
      )
      expect(directives).to eq([])
    end

    it "accepts plain argument hashes as well as tool-call records" do
      directives = described_class.call(
        tool_calls: [
          {"model" => "orders", "metric" => "count", "group_by" => "status"}
        ]
      )
      expect(directives.first["title"]).to eq("Count by Status")
    end

    it "returns an empty array when no analyze calls ran" do
      expect(described_class.call(tool_calls: [])).to eq([])
      expect(described_class.call(tool_calls: nil)).to eq([])
    end

    context "with a chart_hint" do
      it "lets the hint type override the inferred type" do
        directives = described_class.call(
          tool_calls: [analyze_call(model: "orders", metric: "revenue", group_by: "day")],
          hint: {"type" => "bar"}
        )
        expect(directives.first["type"]).to eq("bar") # inferred would be "line"
      end

      it "falls back to the inferred type for an absent or invalid hint" do
        call = analyze_call(model: "orders", metric: "revenue", group_by: "day")
        expect(described_class.call(tool_calls: [call], hint: nil).first["type"]).to eq("line")
        expect(described_class.call(tool_calls: [call], hint: {"type" => "pie"}).first["type"]).to eq("line")
      end
    end
  end
end
