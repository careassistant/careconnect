# frozen_string_literal: true

module Commerce
  class Order < ApplicationRecord
    include OrderLineItems
    include InvoiceIssuance
    include ReceiptNumberSequencing
    include StampStatusAt
    include TransitionStatusTo
    include ToStringAttributes

    TERMINAL_STATUSES = %w[completed cancelled refunded].freeze

    # NOTE: Configures InvoiceIssuance — invoices are grouped by :customer (one invoice per customer),
    # and commissions will be routed to the :attendant (the provider who serviced the order).
    issue_invoice_to :customer, approve_commission_to: :attendant
    receipt_number_sequence prefix: "ORD"
    transition_status_to(
      draft: %i[pending cancelled],
      pending: %i[confirmed cancelled],
      confirmed: %i[in_progress cancelled],
      in_progress: %i[checking_out cancelled],
      checking_out: %i[completed cancelled],
      completed: %i[refunded],
      cancelled: [],
      refunded: []
    )

    audited
    monetize :subtotal_cents
    monetize :total_cents

    to_string :chat,
      locale: false,
      attributes: [
        :hashid,
        :receipt_number,
        :status,
        :total,
        :created_at,
        :completed_at,
        :cancelled_at,
        :customer,
        :attendant,
        :line_items
      ]

    enum :status,
      {
        draft: "draft", # waiting list
        pending: "pending", # in queue
        confirmed: "confirmed",
        in_progress: "in_progress",
        checking_out: "checking_out",
        completed: "completed",
        cancelled: "cancelled",
        refunded: "refunded"
      },
      default: "draft"

    belongs_to :customer, polymorphic: true
    belongs_to :created_by, polymorphic: true, optional: true    # calendar/event, recurring model
    belongs_to :cashier, class_name: "Commerce::Cashier", optional: true, inverse_of: :orders
    belongs_to :attendant, polymorphic: true, optional: true     # provider/profile
    belongs_to :station, polymorphic: true, optional: true       # table/seat/garage port/room/cinema
    belongs_to :delivery_address, class_name: "Contact::Address", optional: true
    belongs_to :cancelled_by, polymorphic: true, optional: true
    belongs_to :invoice, class_name: "Commerce::Invoice", optional: true

    validates :cancellation_reason, presence: true, if: :cancelled?

    # NOTE: This is the trigger for the Order → Invoice → Commission chain.
    # When an order transitions to completed, it automatically issues an inbound invoice.
    # The invoice's on_paid callback then generates commissions for the attendant.
    after_update :on_completed, if: [:saved_change_to_status?, :completed?]

    scope :today, -> { where(created_at: Date.today.all_day) }
    scope :active, -> { checking_out.or(in_progress) }

    def modifiable?
      !status.in?(TERMINAL_STATUSES)
    end

    def hashid
      suffix = Hashids.new(created_at.to_f.to_s, 4, CodeHashids::CODE_CHARSET).encode(id.to_s)
      ['O', suffix].compact.join
    end

    private

    def on_completed
      # NOTE: Idempotency guard — only issue an invoice if this order hasn't been invoiced yet.
      # Uses a DB query (not in-memory) to avoid race conditions where invoice_id was set
      # by a concurrent process between the status change and this callback.
      return if self.class.where(id:, invoice_id: nil).none?

      issue_invoice.dispatch_inbound
    end
  end
end
