# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ChartBuilder do
  def chart(type:, series:, title: "Chart")
    {"type" => type, "title" => title, "series" => series}
  end

  describe ".call" do
    it "builds a single categorical bar chart with server-computed magnitudes" do
      create(:commerce_order)               # draft
      create(:commerce_order, :completed)

      charts = described_class.call(
        charts: [
          chart(
            type: "bar",
            title: "Orders by status",
            series: [
              {"label" => "Orders", "model" => "orders", "metric" => "count", "group_by" => "status"}
            ]
          )
        ]
      )

      expect(charts.size).to eq(1)
      built   = charts.first
      expect(built[:type]).to eq("bar")
      expect(built[:title]).to eq("Orders by status")
      expect(built[:series]).to eq(["Orders"])
      buckets = built[:rows].to_h { |r| [r["x"], r["Orders"]] }
      expect(buckets["draft"]).to eq(1)
      expect(buckets["completed"]).to eq(1)
    end

    it "exposes numeric magnitudes and a formatted display cell for money metrics" do
      create(:commerce_order, :completed).update_columns(total_cents: 250_00, status: "completed")

      charts = described_class.call(
        charts: [
          chart(
            type: "bar",
            title: "Revenue",
            series: [
              {"label" => "Revenue", "model" => "orders", "metric" => "revenue", "group_by" => "status"}
            ]
          )
        ]
      )

      row = charts.first[:rows].find { |r| r["x"] == "completed" }
      expect(row["Revenue"]).to eq(250.0)
      expect(row["Revenue__display"]).to eq(Money.new(250_00, Organization.current.currency).format)
    end

    it "aligns two time-series ranges by position for a date-range comparison" do
      create(:commerce_order).update_columns(created_at: Time.zone.now.beginning_of_week + 1.hour)
      create(:commerce_order).update_columns(created_at: 1.week.ago.beginning_of_week + 1.hour)

      charts = described_class.call(
        charts: [
          chart(
            type: "line",
            title: "Orders this week vs last",
            series: [
              {"label" => "This week", "model" => "orders", "metric" => "count", "group_by" => "day", "date_range" => "this_week"},
              {"label" => "Last week", "model" => "orders", "metric" => "count", "group_by" => "day", "date_range" => "last_week"}
            ]
          )
        ]
      )

      built = charts.first
      expect(built[:type]).to eq("line")
      expect(built[:series]).to eq(["This week", "Last week"])
      # index-aligned: each row carries both series, even though absolute dates differ
      expect(built[:rows].first).to include("This week", "Last week")
    end

    it "drops a chart whose series spec is invalid without raising" do
      charts = described_class.call(
        charts: [
          chart(
            type: "bar",
            title: "Bad",
            series: [
              {"label" => "Nope", "model" => "not_a_model", "group_by" => "status"}
            ]
          )
        ]
      )
      expect(charts).to eq([])
    end

    it "drops a chart with no data rows" do
      charts = described_class.call(
        charts: [
          chart(
            type: "bar",
            title: "Empty",
            series: [
              {"label" => "Orders", "model" => "orders", "metric" => "count", "group_by" => "status", "date_range" => "today"}
            ]
          )
        ]
      )
      expect(charts).to eq([])
    end

    it "returns an empty array when given no charts" do
      expect(described_class.call(charts: nil)).to eq([])
      expect(described_class.call(charts: [])).to eq([])
    end
  end
end
