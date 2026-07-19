# frozen_string_literal: true

require "rails_helper"

RSpec.describe Catalog::ItemReport do
  let(:service) { create(:catalog_service, name: "Haircut") }
  let(:provider) { create(:provider_profile, name: "Maria Cruz") }

  def completed_order_with_item(item, attendant: nil, completed_at: Time.current, amount_cents: 50_000)
    order = create(:commerce_order, attendant:)
    create(
      :commerce_order_item,
      order:,
      kind: item.kind,
      description: item.name,
      catalog_item: item,
      unit_price: Money.new(amount_cents),
      unit_qty: 1
    )
    order.update_columns(status: "completed", completed_at:)
    order
  end

  it "counts distinct completed orders within the window" do
    completed_order_with_item(service, attendant: provider)
    completed_order_with_item(service, attendant: provider, completed_at: 5.days.ago)

    report = described_class.new(item: service, days: 7).call

    expect(report[:orders_count]).to eq(2)
  end

  it "counts an order once even with multiple line items of the same item" do
    order = create(:commerce_order, attendant: provider)
    2.times do |n|
      create(
        :commerce_order_item,
        order:,
        kind: :service,
        description: "Haircut #{n}",
        catalog_item: service,
        unit_price: Money.new(10_000),
        unit_qty: 1
      )
    end
    order.update_columns(status: "completed", completed_at: Time.current)

    report = described_class.new(item: service, days: 7).call

    expect(report[:orders_count]).to eq(1)
    expect(report[:revenue_cents]).to eq(20_000)
  end

  it "excludes orders completed outside the window" do
    completed_order_with_item(service, completed_at: 40.days.ago)

    report = described_class.new(item: service, days: 30).call

    expect(report[:orders_count]).to eq(0)
    expect(report[:last_ordered_at]).to be_nil
  end

  it "excludes non-completed orders" do
    order = create(:commerce_order, attendant: provider)
    create(
      :commerce_order_item,
      order:,
      kind: :service,
      description: "Haircut",
      catalog_item: service,
      unit_price: Money.new(10_000),
      unit_qty: 1
    )

    report = described_class.new(item: service, days: 30).call

    expect(report[:orders_count]).to eq(0)
  end

  it "sums revenue for this item's line items only" do
    other = create(:catalog_service, name: "Massage")
    completed_order_with_item(service, amount_cents: 30_000)
    completed_order_with_item(other, amount_cents: 99_000)

    report = described_class.new(item: service, days: 30).call

    expect(report[:revenue_cents]).to eq(30_000)
  end

  it "groups attendant frequency with Unassigned bucket, sorted by count desc" do
    2.times { completed_order_with_item(service, attendant: provider) }
    completed_order_with_item(service)

    report = described_class.new(item: service, days: 30).call

    expect(report[:attendant_frequency]).to eq(
      [
        {name: "Maria Cruz", count: 2},
        {name: "Unassigned", count: 1}
      ]
    )
  end

  it "reports the most recent completed_at as last_ordered_at" do
    completed_order_with_item(service, completed_at: 3.days.ago)
    completed_order_with_item(service, completed_at: 1.day.ago)

    report = described_class.new(item: service, days: 30).call

    expect(report[:last_ordered_at]).to be_within(1.minute).of(1.day.ago)
  end

  it "falls back to 30 days for invalid days values" do
    expect(described_class.new(item: service, days: 999).call[:days]).to eq(30)
    expect(described_class.new(item: service, days: nil).call[:days]).to eq(30)
    expect(described_class.new(item: service, days: "7").call[:days]).to eq(7)
  end

  it "works for products" do
    product = create(:catalog_product, name: "Shampoo")
    completed_order_with_item(product, attendant: provider, amount_cents: 5_000)

    report = described_class.new(item: product, days: 7).call

    expect(report[:orders_count]).to eq(1)
    expect(report[:revenue_cents]).to eq(5_000)
    expect(report[:attendant_frequency]).to eq([{name: "Maria Cruz", count: 1}])
  end
end
