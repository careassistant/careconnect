# frozen_string_literal: true

module Commerce
  module StampStatusAt
    extend ActiveSupport::Concern

    included do
      # NOTE: Automatically stamps a `{status}_at` timestamp column (e.g. completed_at, cancelled_at)
      # whenever the status changes, but only if the corresponding column exists on the table.
      # This avoids needing explicit timestamp-setting logic in every status transition.
      before_save :stamp_status_timestamp, if: [:status_changed?, :status_at_exists?]

      private

      def stamp_status_timestamp
        self["#{status}_at"] = Time.current
      end

      # NOTE: Guard that checks the column exists — not all statuses have a corresponding _at column
      # (e.g. Order has completed_at but not draft_at). Uses `attributes` hash, not `has_attribute?`,
      # so it works with the in-memory attribute set.
      def status_at_exists?
        attributes.key?("#{status}_at")
      end
    end
  end
end
