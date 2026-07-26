# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::Cashier, type: :model do
  subject(:cashier) { build(:commerce_cashier) }

  describe "validations" do
    it { is_expected.to be_valid }
  end

  describe "enums" do
    it do
      is_expected.to define_enum_for(:state).with_values(
        open: "open",
        closed: "closed"
      ).backed_by_column_of_type(:string)
    end

    it "defaults to open" do
      expect(cashier).to be_open
    end
  end

  describe "#invoices_total" do
    let(:cashier) { create(:commerce_cashier) }

    it "returns zero when no paid invoices" do
      expect(cashier.invoices_total).to eq(Money.new(0, "PHP"))
    end

    it "sums total_cents of paid invoices" do
      create(:commerce_invoice, :paid, cashier: cashier, total_cents: 50_000)
      create(:commerce_invoice, :paid, cashier: cashier, total_cents: 30_000)
      expect(cashier.invoices_total).to eq(Money.new(80_000, "PHP"))
    end

    it "excludes non-paid invoices" do
      create(:commerce_invoice, :issued, cashier: cashier, total_cents: 50_000)
      expect(cashier.invoices_total).to eq(Money.new(0, "PHP"))
    end
  end

  describe "guarantee reconciliation on close" do
    it "enqueues reconciliation when the last open cashier closes" do
      cashier = create(:commerce_cashier) # open by default

      expect do
        cashier.update!(state: :closed)
      end.to have_enqueued_job(Commerce::GuaranteeReconciliationJob)
    end

    it "does not enqueue while another cashier is still open" do
      create(:commerce_cashier) # another open cashier remains
      cashier = create(:commerce_cashier)

      expect do
        cashier.update!(state: :closed)
      end.not_to have_enqueued_job(Commerce::GuaranteeReconciliationJob)
    end

    it "does not enqueue on non-close updates" do
      cashier = create(:commerce_cashier)

      expect do
        cashier.update!(opening_cash_cents: 1_000_00)
      end.not_to have_enqueued_job(Commerce::GuaranteeReconciliationJob)
    end

    it "does not enqueue when the cashier was auto-closed, even as the last open cashier" do
      cashier = create(:commerce_cashier) # open, and the only open cashier

      expect do
        cashier.update!(state: :closed, auto_closed: true)
      end.not_to have_enqueued_job(Commerce::GuaranteeReconciliationJob)
    end

    it "still enqueues on the human check-out path when it is the last open cashier" do
      cashier = create(:commerce_cashier) # open, and the only open cashier

      expect do
        cashier.update!(state: :closed, auto_closed: false)
      end.to have_enqueued_job(Commerce::GuaranteeReconciliationJob)
    end
  end

  describe "#orders_total" do
    let(:cashier) { create(:commerce_cashier) }

    it "returns zero when no completed orders" do
      expect(cashier.orders_total).to eq(Money.new(0, "PHP"))
    end

    it "sums total_cents of completed orders" do
      create(:commerce_order, cashier: cashier).update_columns(status: "completed", total_cents: 50_000)
      create(:commerce_order, cashier: cashier).update_columns(status: "completed", total_cents: 30_000)
      expect(cashier.orders_total).to eq(Money.new(80_000, "PHP"))
    end

    it "excludes non-completed orders" do
      create(:commerce_order, cashier: cashier).update_columns(total_cents: 50_000) # draft
      expect(cashier.orders_total).to eq(Money.new(0, "PHP"))
    end
  end

  describe ".current_for" do
    let(:account) { create(:account) }

    it "returns the open cashier for the account" do
      cashier = create(:commerce_cashier, account: account)
      expect(described_class.current_for(account)).to eq(cashier)
    end

    it "returns nil when the account has no open cashier" do
      create(:commerce_cashier, :closed, account: account)
      expect(described_class.current_for(account)).to be_nil
    end
  end

  describe "single open cashier per account" do
    let(:account) { create(:account) }

    it "is invalid when the account already has an open cashier" do
      create(:commerce_cashier, account: account)
      duplicate = build(:commerce_cashier, account: account)
      expect(duplicate).not_to be_valid
      expect(duplicate.errors[:base]).to include(a_string_matching(/open cashier/i))
    end

    it "allows a new open cashier after the previous one is closed" do
      create(:commerce_cashier, :closed, account: account)
      expect(build(:commerce_cashier, account: account)).to be_valid
    end

    it "allows different accounts to each have an open cashier" do
      create(:commerce_cashier, account: account)
      expect(build(:commerce_cashier, account: create(:account))).to be_valid
    end
  end

  describe "auto-close columns" do
    it "defaults auto_closed to false" do
      cashier = create(:commerce_cashier)
      expect(cashier.auto_closed).to be(false)
    end

    it "allows a nil closing_cash" do
      cashier = create(:commerce_cashier)
      cashier.update!(state: :closed, closing_cash_cents: nil)
      expect(cashier.reload.closing_cash).to be_nil
    end
  end

  describe "chat serialization" do
    it "exposes the fields the cashier UI needs" do
      cashier = create(:commerce_cashier, account: create(:account),
                       opening_cash_cents: 200_000, opened_at: Time.current)
      hash = cashier.to_string_hash_chat
      expect(hash).to include("id", "name", "state", "opening_cash", "opened_at",
                              "orders_total", "invoices_total")
      expect(hash["opening_cash"]).to include(cents: 200_000)
    end
  end
end
