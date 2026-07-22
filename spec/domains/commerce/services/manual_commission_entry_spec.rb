# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::ManualCommissionEntry do
  let(:provider) { create(:provider_profile) }
  let(:earned_on) { Date.current - 30 }

  def entry(**overrides)
    described_class.new(
      provider: provider, amount: Money.new(18_400_00, "PHP"), earned_on: earned_on, **overrides
    )
  end

  describe "#call" do
    it "creates a manual debit commission for the provider" do
      commission = entry.call

      expect(commission).to be_persisted
      expect(commission.recipient).to eq(provider)
      expect(commission.manual).to be(true)
      expect(commission.guarantee).to be(false)
      expect(commission.direction).to eq("debit")
      expect(commission.status).to eq("pending")
      expect(commission.commission_amount).to eq(Money.new(18_400_00, "PHP"))
      expect(commission.commission_rate).to eq(0)
      expect(commission.base_amount).to eq(Money.new(0, "PHP"))
      expect(commission.tip_amount).to eq(Money.new(0, "PHP"))
      expect(commission.earned_on).to eq(earned_on)
    end

    it "stores the note" do
      commission = entry(note: "May 2026 paper ledger").call

      expect(commission.note).to eq("May 2026 paper ledger")
    end

    it "anchors to an inbound issued invoice billed to the organization" do
      invoice = entry.call.invoice

      expect(invoice.direction).to eq("inbound")
      expect(invoice.status).to eq("issued")
      expect(invoice.recipient).to eq(Organization.current)
      expect(invoice.reference).to eq("MANUAL-#{earned_on.iso8601}")
    end

    it "reuses one anchor invoice across entries in the same period" do
      first  = entry.call
      second = entry(provider: create(:provider_profile), amount: Money.new(6_150_00, "PHP")).call

      expect(second.invoice_id).to eq(first.invoice_id)
      expect(Commerce::Invoice.where(reference: "MANUAL-#{earned_on.iso8601}").count).to eq(1)
    end

    it "uses a distinct anchor invoice per period" do
      first  = entry.call
      second = entry(earned_on: earned_on - 31).call

      expect(second.invoice_id).not_to eq(first.invoice_id)
    end

    it "rejects a non-positive amount" do
      expect { entry(amount: Money.new(0, "PHP")).call }
        .to raise_error(described_class::AmountInvalid)
    end

    it "rejects a negative amount" do
      expect { entry(amount: Money.new(-100, "PHP")).call }
        .to raise_error(described_class::AmountInvalid)
    end

    it "rejects a future earned_on" do
      expect { entry(earned_on: Date.current + 1).call }
        .to raise_error(described_class::EarnedOnInvalid)
    end

    it "rejects a blank earned_on" do
      expect { entry(earned_on: nil).call }
        .to raise_error(described_class::EarnedOnInvalid)
    end

    it "raises TenantMissing when no organization is current" do
      allow(Organization).to receive(:current).and_return(nil)

      expect { entry.call }.to raise_error(described_class::TenantMissing)
    end

    it "does not count toward the provider's outstanding until it is unpaid-checked" do
      commission = entry.call

      expect(commission.remaining_amount).to eq(Money.new(18_400_00, "PHP"))
      expect(commission.paid_amount).to eq(Money.new(0, "PHP"))
    end

    # `with_advisory_lock!(transaction: true)` raises ArgumentError unless a transaction
    # is already open (see with_advisory_lock's core_advisory.rb). Under RSpec's
    # transactional fixtures every example already runs inside an open transaction, so a
    # behavioral test cannot tell the difference between #call opening its own transaction
    # and #call relying on the ambient spec transaction — both pass either way. This
    # structural assertion pins the fix: #call must open its own transaction. Do not
    # replace this with a behavioral test; it cannot catch a regression here.
    #
    # anchor_invoice is stubbed to skip the real find_or_create_by! lookup: Rails 8's
    # create_or_find_by! internally wraps invoice creation in its own
    # ApplicationRecord.transaction call, which would satisfy a bare "received" expectation
    # even without this fix. Stubbing isolates the one explicit transaction #call itself
    # must open.
    it "opens its own transaction so the advisory lock does not depend on an ambient one" do
      service = entry
      invoice = create(:commerce_invoice, direction: :inbound, recipient: Organization.current, status: :issued)
      allow(service).to receive(:anchor_invoice).and_return(invoice)
      expect(ApplicationRecord).to receive(:transaction).once.and_call_original

      service.call
    end
  end
end
