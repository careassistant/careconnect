# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::ChartBuilder do
  def directive(type:, series:, title: "Chart")
    ReAct::ChartDirective.new(type:, title:, series: series.map { |s| ReAct::ChartSeriesSpec.new(**s) })
  end

  describe ".call" do
    it "builds a single categorical bar chart with server-computed magnitudes" do
      create(:commerce_order)               # draft
      create(:commerce_order, :completed)

      charts = described_class.call(
        directives: [
          directive(
            type: "bar",
            title: "Orders by status",
            series: [{label: "Orders", model: "orders", metric: "count", group_by: "status"}]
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
      create(:commerce_order, :completed).update_columns(total_cents: 250_00)

      charts = described_class.call(
        directives: [
          directive(
            type: "bar",
            title: "Revenue",
            series: [{label: "Revenue", model: "orders", metric: "revenue", group_by: "status"}]
          )
        ]
      )

      row = charts.first[:rows].find { |r| r["x"] == "completed" }
      expect(row["Revenue"]).to eq(250.0)
      expect(row["Revenue__display"]).to eq(Money.new(250_00, Organization.current.currency).format)
    end

    it "aligns two day-bucketed ranges by weekday for a date-range comparison" do
      this_tue = Time.zone.now.beginning_of_week + 1.day + 10.hours
      last_tue = this_tue - 1.week
      create(:commerce_order).update_columns(created_at: this_tue)
      create(:commerce_order).update_columns(created_at: last_tue)

      charts = described_class.call(
        directives: [
          directive(
            type: "line",
            title: "Orders this week vs last",
            series: [
              {label: "This week", model: "orders", metric: "count", group_by: "day", date_range: "this_week"},
              {label: "Last week", model: "orders", metric: "count", group_by: "day", date_range: "last_week"}
            ]
          )
        ]
      )

      built   = charts.first
      expect(built[:series]).to eq(["This week", "Last week"])
      tue_row = built[:rows].find { |r| r["x"] == "Tue" }
      expect(tue_row["This week"]).to eq(1)
      expect(tue_row["Last week"]).to eq(1)
    end

    it "sorts a single day-series chronologically with formatted x labels" do
      create(:commerce_order).update_columns(created_at: Time.zone.parse("2026-06-15 10:00"))
      create(:commerce_order).update_columns(created_at: Time.zone.parse("2026-06-17 10:00"))

      charts = described_class.call(
        directives: [
          directive(
            type: "line",
            title: "Orders by day",
            series: [
              {
                label: "Orders",
                model: "orders",
                metric: "count",
                group_by: "day",
                date_range: '{"from":"2026-06-15","to":"2026-06-21"}'
              }
            ]
          )
        ]
      )

      xs = charts.first[:rows].map { |r| r["x"] }
      expect(xs).to eq(["Jun 15", "Jun 17"])
    end

    it "drops a chart whose series spec references an unknown model without raising" do
      charts = described_class.call(
        directives: [directive(type: "bar", title: "Bad", series: [{label: "Nope", model: "not_a_model", group_by: "status"}])]
      )
      expect(charts).to eq([])
    end

    it "drops a chart with no data rows" do
      charts = described_class.call(
        directives: [
          directive(
            type: "bar",
            title: "Empty",
            series: [{label: "Orders", model: "orders", metric: "count", group_by: "status", date_range: "today"}]
          )
        ]
      )
      expect(charts).to eq([])
    end

    it "returns an empty array when given no directives" do
      expect(described_class.call(directives: nil)).to eq([])
      expect(described_class.call(directives: [])).to eq([])
    end
  end
end
