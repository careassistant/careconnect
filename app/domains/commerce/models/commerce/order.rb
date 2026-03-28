# frozen_string_literal: true

module Commerce
  class Order < ApplicationRecord
    include OrderLineItems
    include InvoiceIssuance
    include ReceiptNumberSequencing
    include StampStatusAt
    include TransitionStatusTo

    TERMINAL_STATUSES = %w[completed cancelled refunded].freeze

    issue_invoice_to :customer, approve_commission_to: :attendant
    receipt_number_sequence prefix: "ORD"
    transition_status_to(
      draft: %i[pending cancelled],
      pending: %i[confirmed cancelled],
      confirmed: %i[in_progress cancelled],
      in_progress: %i[completed cancelled],
      completed: %i[refunded],
      cancelled: [],
      refunded: []
    )

    audited
    monetize :subtotal_cents
    monetize :total_cents

    enum :status,
      {
        draft: "draft", # waiting list
        pending: "pending", # in queue
        confirmed: "confirmed",
        in_progress: "in_progress",
        completed: "completed",
        cancelled: "cancelled",
        refunded: "refunded"
      },
      default: "draft"

    belongs_to :customer, polymorphic: true
    belongs_to :created_by, polymorphic: true, optional: true    # calendar/event, recurring model
    belongs_to :cashier, class_name: "Commerce::Cashier", optional: true
    belongs_to :attendant, polymorphic: true, optional: true     # provider/profile
    belongs_to :station, polymorphic: true, optional: true       # table/seat/garage port/room/cinema
    belongs_to :delivery_address, class_name: "Contact::Address", optional: true
    belongs_to :cancelled_by, polymorphic: true, optional: true

    validates :cancellation_reason, presence: true, if: :cancelled?

    after_update :on_completed, if: [:saved_change_to_status?, :completed?]

    delegate :with_advisory_lock, to: :class

    def modifiable?
      !status.in?(TERMINAL_STATUSES)
    end

    def with_order_lock(&)
      with_advisory_lock("#{Apartment::Tenant.current}/order_#{id}", disable_query_cache: true, &)
    end

    private

    def on_completed
      issue_invoice.dispatch_inbound
    end
  end
end
